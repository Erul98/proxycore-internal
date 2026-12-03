import Foundation

#if DEBUG
/// WebSocket client for `/ws/sdk-ingest` with Exponential Backoff (1s -> 10s) and offline queue.
public final class WebSocketClient: @unchecked Sendable {
    private enum ConnectionState: Equatable, Sendable {
        case searching
        case connecting(URL)
        case connected(URL)
        case reconnecting(URL, String?)
        case disconnected(String?)

        var description: String {
            switch self {
            case .searching:
                return "Searching LAN (_proxycore._tcp)..."
            case .connecting(let url):
                return "Connecting (\(url.host ?? "hub"))..."
            case .connected(let url):
                return "Connected (\(url.host ?? "hub"))"
            case .reconnecting(let url, _):
                return "Reconnecting (\(url.host ?? "hub"))..."
            case .disconnected(let reason):
                if let reason, !reason.isEmpty {
                    return "Disconnected (\(reason))"
                }
                return "Disconnected"
            }
        }
    }

    private let lock = NSLock()
    private let delegateProxy: WebSocketDelegateProxy
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var targetURL: URL?
    private var state: ConnectionState = .searching
    private var isConnected = false
    private var isManuallyDisconnected = false
    private var reconnectAttempt = 0
    private var offlineQueue: [TrafficFlow] = []
    private let maxQueueSize = 200
    private var heartbeatTimer: DispatchSourceTimer?

    private let deviceProvider: @Sendable () -> DeviceInfo
    private let onRulesReceived: @Sendable ([MapLocalRule]) -> Void
    private let onStatusChanged: (@Sendable (String) -> Void)?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public var statusDescription: String {
        lock.withLock { state.description }
    }

    public init(
        deviceProvider: @escaping @Sendable () -> DeviceInfo,
        onRulesReceived: @escaping @Sendable ([MapLocalRule]) -> Void,
        onStatusChanged: (@Sendable (String) -> Void)? = nil
    ) {
        let config = URLSessionConfiguration.default
        config.protocolClasses = (config.protocolClasses ?? []).filter { $0 != ProxyCoreURLProtocol.self }
        let proxy = WebSocketDelegateProxy()
        self.delegateProxy = proxy
        self.session = URLSession(configuration: config, delegate: proxy, delegateQueue: nil)
        self.deviceProvider = deviceProvider
        self.onRulesReceived = onRulesReceived
        self.onStatusChanged = onStatusChanged
        proxy.client = self
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func connect(to url: URL) {
        let shouldConnect = lock.withLock { () -> Bool in
            if self.targetURL == url && !self.isManuallyDisconnected && (self.isConnected || self.task != nil) {
                return false
            }
            self.targetURL = url
            self.isManuallyDisconnected = false
            return true
        }
        if shouldConnect {
            openSocket(url: url)
        }
    }

    public func disconnect() {
        let (currentTask, timer, statusToEmit) = lock.withLock { () -> (URLSessionWebSocketTask?, DispatchSourceTimer?, String?) in
            self.isManuallyDisconnected = true
            self.isConnected = false
            let t = self.task
            let hb = self.heartbeatTimer
            self.task = nil
            self.heartbeatTimer = nil
            let changed = self.setStateLocked(.disconnected(nil))
            return (t, hb, changed)
        }
        timer?.cancel()
        currentTask?.cancel(with: .normalClosure, reason: nil)
        if let statusToEmit {
            onStatusChanged?(statusToEmit)
        }
    }

    public func resetToSearching() {
        let (currentTask, timer, statusToEmit) = lock.withLock { () -> (URLSessionWebSocketTask?, DispatchSourceTimer?, String?) in
            self.isManuallyDisconnected = true
            self.isConnected = false
            self.targetURL = nil
            self.reconnectAttempt = 0
            let t = self.task
            let hb = self.heartbeatTimer
            self.task = nil
            self.heartbeatTimer = nil
            let changed = self.setStateLocked(.searching)
            return (t, hb, changed)
        }
        timer?.cancel()
        currentTask?.cancel(with: .normalClosure, reason: nil)
        if let statusToEmit {
            onStatusChanged?(statusToEmit)
        }
    }

    public func sendFlow(_ flow: TrafficFlow) {
        sendFlowEvent(type: ProxyCoreEventType.flowCaptured.rawValue, flow: flow)
    }

    public func sendHandoff(_ flow: TrafficFlow) {
        sendFlowEvent(type: ProxyCoreEventType.handoffFocus.rawValue, flow: flow)
    }

    private func sendFlowEvent(type: String, flow: TrafficFlow) {
        let (connected, activeTask) = lock.withLock { () -> (Bool, URLSessionWebSocketTask?) in
            if !self.isConnected {
                self.offlineQueue.append(flow)
                if self.offlineQueue.count > self.maxQueueSize {
                    self.offlineQueue.removeFirst(self.offlineQueue.count - self.maxQueueSize)
                }
                return (false, nil)
            }
            return (true, self.task)
        }

        if connected, let activeTask {
            sendEnvelope(type: type, payload: flow, via: activeTask)
        }
    }

    private func openSocket(url: URL) {
        let (existingTask, existingTimer, statusToEmit) = lock.withLock { () -> (URLSessionWebSocketTask?, DispatchSourceTimer?, String?) in
            let oldTask = self.task
            let oldTimer = self.heartbeatTimer
            self.task = nil
            self.heartbeatTimer = nil
            self.isConnected = false
            let changed = self.setStateLocked(.connecting(url))
            return (oldTask, oldTimer, changed)
        }
        existingTimer?.cancel()
        existingTask?.cancel(with: .goingAway, reason: nil)
        if let statusToEmit {
            onStatusChanged?(statusToEmit)
        }

        let wsTask = session.webSocketTask(with: url)
        let shouldResume = lock.withLock { () -> Bool in
            guard !self.isManuallyDisconnected, self.targetURL == url else {
                return false
            }
            self.task = wsTask
            return true
        }
        guard shouldResume else {
            wsTask.cancel(with: .goingAway, reason: nil)
            return
        }
        wsTask.resume()
        receiveLoop(for: wsTask)
    }

    fileprivate func handleDidOpen(for webSocketTask: URLSessionWebSocketTask) {
        let (isValid, queued, statusToEmit) = lock.withLock { () -> (Bool, [TrafficFlow], String?) in
            guard self.task === webSocketTask, !self.isManuallyDisconnected, let url = self.targetURL else {
                return (false, [], nil)
            }
            self.isConnected = true
            self.reconnectAttempt = 0
            let copy = self.offlineQueue
            self.offlineQueue.removeAll()
            let changed = self.setStateLocked(.connected(url))
            return (true, copy, changed)
        }
        guard isValid else { return }
        if let statusToEmit {
            onStatusChanged?(statusToEmit)
        }

        // Send DEVICE_HELLO handshake after WebSocket upgrade completes.
        let hello = deviceProvider()
        sendEnvelope(type: ProxyCoreEventType.deviceHello.rawValue, payload: hello, via: webSocketTask)

        // Flush buffered flows.
        for flow in queued {
            sendEnvelope(type: ProxyCoreEventType.flowCaptured.rawValue, payload: flow, via: webSocketTask)
        }

        startHeartbeat(for: webSocketTask)
    }

    private func receiveLoop(for wsTask: URLSessionWebSocketTask) {
        wsTask.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    if let data = text.data(using: .utf8) {
                        self.handleInboundData(data)
                    }
                case .data(let data):
                    self.handleInboundData(data)
                @unknown default:
                    break
                }
                self.receiveLoop(for: wsTask)

            case .failure(let error):
                self.handleDisconnect(for: wsTask, reason: error.localizedDescription)
            }
        }
    }

    private func handleInboundData(_ data: Data) {
        guard let probe = try? decoder.decode(WSHeaderProbe.self, from: data) else {
            return
        }
        if probe.type == ProxyCoreEventType.syncRules.rawValue ||
           probe.type == ProxyCoreEventType.aliasRulesSync.rawValue {
            if let envelope = try? decoder.decode(WSEnvelope<RulesSyncPayload>.self, from: data) {
                onRulesReceived(envelope.payload.rules)
            }
        }
    }

    private func startHeartbeat(for wsTask: URLSessionWebSocketTask) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let devId = self.deviceProvider().id
            self.sendEnvelope(
                type: ProxyCoreEventType.heartbeat.rawValue,
                payload: HeartbeatPayload(deviceId: devId),
                via: wsTask
            )
        }
        let prevTimer = lock.withLock { () -> DispatchSourceTimer? in
            let old = self.heartbeatTimer
            self.heartbeatTimer = timer
            return old
        }
        prevTimer?.cancel()
        timer.resume()
    }

    fileprivate func handleDisconnect(for failedTask: URLSessionWebSocketTask, reason: String? = nil) {
        let (shouldReconnect, url, delaySeconds, timer, statusToEmit) = lock.withLock { () -> (Bool, URL?, Double, DispatchSourceTimer?, String?) in
            guard self.task === failedTask else {
                return (false, nil, 0, nil, nil)
            }
            self.isConnected = false
            self.task = nil
            let t = self.heartbeatTimer
            self.heartbeatTimer = nil

            if self.isManuallyDisconnected {
                let changed = self.state == .searching ? nil : self.setStateLocked(.disconnected(nil))
                return (false, nil, 0, t, changed)
            }
            guard let url = self.targetURL else {
                let changed = self.setStateLocked(.disconnected(reason))
                return (false, nil, 0, t, changed)
            }
            let attempt = self.reconnectAttempt
            self.reconnectAttempt += 1
            // Exponential Backoff: 1s -> 2s -> 4s -> 8s -> max 10s
            let delay = min(pow(2.0, Double(attempt)), 10.0)
            let changed = self.setStateLocked(.reconnecting(url, reason))
            return (true, url, delay, t, changed)
        }
        timer?.cancel()
        if let statusToEmit {
            onStatusChanged?(statusToEmit)
        }

        guard shouldReconnect, let url else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delaySeconds) { [weak self] in
            guard let self else { return }
            let targetToOpen = self.lock.withLock { () -> URL? in
                guard !self.isManuallyDisconnected, self.targetURL == url else { return nil }
                return url
            }
            if let targetToOpen {
                self.openSocket(url: targetToOpen)
            }
        }
    }

    private func setStateLocked(_ newState: ConnectionState) -> String? {
        let oldDesc = self.state.description
        self.state = newState
        let newDesc = newState.description
        return oldDesc != newDesc ? newDesc : nil
    }

    private func sendEnvelope<T: Codable & Sendable>(type: String, payload: T, via wsTask: URLSessionWebSocketTask) {
        let msg = WSEnvelope(type: type, payload: payload)
        guard let data = try? encoder.encode(msg),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        wsTask.send(.string(text)) { _ in }
    }
}

private final class WebSocketDelegateProxy: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private weak var _client: WebSocketClient?

    var client: WebSocketClient? {
        get { lock.withLock { _client } }
        set { lock.withLock { _client = newValue } }
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        client?.handleDidOpen(for: webSocketTask)
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        let reasonText = reason.flatMap { String(data: $0, encoding: .utf8) }
        let closeReason = (reasonText?.isEmpty == false) ? reasonText : "close code \(closeCode.rawValue)"
        client?.handleDisconnect(for: webSocketTask, reason: closeReason)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let wsTask = task as? URLSessionWebSocketTask else { return }
        client?.handleDisconnect(for: wsTask, reason: error?.localizedDescription)
    }
}
#endif

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Public entrypoint for ProxyCore iOS zero-cert debugging SDK.
/// In non-DEBUG builds all methods compile to zero-cost no-ops.
public final class ProxyCore: @unchecked Sendable {
    public static let shared = ProxyCore()

    private let lock = NSLock()
    private let maxLocalFlows = 200
    private var localFlows: [TrafficFlow] = []
    private var rules: [MapLocalRule] = []
    private var currentDevice: DeviceInfo

    #if DEBUG
    private static let manualHubDefaultsKey = "com.proxycore.manualHubURL"
    private var isStarted = false
    private var usingManualHub = false
    private var discovery: DesktopDiscovery?
    private var wsClient: WebSocketClient?
    private var flowObservers: [UUID: @Sendable ([TrafficFlow]) -> Void] = [:]
    private var statusObservers: [UUID: @Sendable (String) -> Void] = [:]
    #endif

    private init() {
        self.currentDevice = ProxyCore.buildDefaultDeviceInfo(appName: nil, appVersion: nil)
    }

    // MARK: - Static Convenience Entrypoints (No-Op in Release)

    public static func start(
        appName: String,
        appVersion: String? = nil,
        enableShakeInspector: Bool = true
    ) {
        #if DEBUG
        shared.start(appName: appName, appVersion: appVersion, enableShakeInspector: enableShakeInspector)
        #endif
    }

    public static func configure(sessionConfiguration: URLSessionConfiguration) {
        #if DEBUG
        shared.configure(sessionConfiguration: sessionConfiguration)
        #endif
    }

    public static func connectManually(wsURL: URL) {
        #if DEBUG
        shared.connectManually(wsURL: wsURL)
        #endif
    }

    public static func connectManually(urlString: String) {
        #if DEBUG
        shared.connectManually(urlString: urlString)
        #endif
    }

    @discardableResult
    public static func connectToHub(rawInput: String) -> URL? {
        #if DEBUG
        return shared.connectToHub(rawInput: rawInput)
        #else
        return nil
        #endif
    }

    public static func resetToAutoDiscovery() {
        #if DEBUG
        shared.resetToAutoDiscovery()
        #endif
    }

    public static func stop() {
        #if DEBUG
        shared.stop()
        #endif
    }

    public static func normalizeWebSocketURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return nil
        }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("ws://") || lower.hasPrefix("wss://") {
            let prefixLength = lower.hasPrefix("wss://") ? 6 : 5
            let normalizedScheme = lower.hasPrefix("wss://") ? "wss://" : "ws://"
            let candidate = normalizedScheme + String(trimmed.dropFirst(prefixLength))
            guard let url = URL(string: candidate),
                  let host = url.host,
                  !host.isEmpty else {
                return nil
            }
            return url
        }

        if trimmed.contains("://") {
            return nil
        }

        let hostPortPart: String
        let pathPart: String
        if let slashIndex = trimmed.firstIndex(of: "/") {
            hostPortPart = String(trimmed[..<slashIndex])
            let rawPath = String(trimmed[slashIndex...])
            pathPart = rawPath == "/" ? "/ws/sdk-ingest" : rawPath
        } else {
            hostPortPart = trimmed
            pathPart = "/ws/sdk-ingest"
        }
        guard !hostPortPart.isEmpty else { return nil }

        let host: String
        let port: UInt16
        if hostPortPart.hasPrefix("[") {
            guard let closeBracket = hostPortPart.firstIndex(of: "]") else { return nil }
            host = String(hostPortPart[...closeBracket])
            let remainder = hostPortPart[hostPortPart.index(after: closeBracket)...]
            if remainder.isEmpty {
                port = 8081
            } else if remainder.hasPrefix(":") {
                let portStr = String(remainder.dropFirst())
                guard let parsedPort = UInt16(portStr), parsedPort > 0 else { return nil }
                port = parsedPort
            } else {
                return nil
            }
        } else if let colonIndex = hostPortPart.lastIndex(of: ":") {
            guard hostPortPart.firstIndex(of: ":") == colonIndex else { return nil }
            host = String(hostPortPart[..<colonIndex])
            let portStr = String(hostPortPart[hostPortPart.index(after: colonIndex)...])
            guard !host.isEmpty, let parsedPort = UInt16(portStr), parsedPort > 0 else { return nil }
            port = parsedPort
        } else {
            host = hostPortPart
            port = 8081
        }

        let normalized = "ws://\(host):\(port)\(pathPart)"
        guard let url = URL(string: normalized),
              let parsedHost = url.host,
              !parsedHost.isEmpty else {
            return nil
        }
        return url
    }

    // MARK: - Instance API

    public var deviceInfo: DeviceInfo {
        lock.withLock { currentDevice }
    }

    public var deviceId: String {
        lock.withLock { currentDevice.id }
    }

    public var capturedFlows: [TrafficFlow] {
        lock.withLock { localFlows }
    }

    public var activeRules: [MapLocalRule] {
        lock.withLock { rules }
    }

    public var savedManualURLString: String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: Self.manualHubDefaultsKey)
        #else
        return nil
        #endif
    }

    public var isUsingManualHub: Bool {
        #if DEBUG
        return lock.withLock { usingManualHub }
        #else
        return false
        #endif
    }

    public var connectionStatus: String {
        #if DEBUG
        let client = lock.withLock { wsClient }
        return client?.statusDescription ?? "Disconnected"
        #else
        return "Disabled (Release)"
        #endif
    }

    /// Starts mDNS discovery (or reconnects saved manual hub), registers ProxyCoreURLProtocol, and optionally enables Shake Inspector.
    public func start(
        appName: String? = nil,
        appVersion: String? = nil,
        enableShakeInspector: Bool = true
    ) {
        #if DEBUG
        let device = ProxyCore.buildDefaultDeviceInfo(appName: appName, appVersion: appVersion)
        var shouldBoot = false
        lock.withLock {
            self.currentDevice = device
            if !self.isStarted {
                self.isStarted = true
                shouldBoot = true
            }
        }
        guard shouldBoot else { return }

        URLProtocol.registerClass(ProxyCoreURLProtocol.self)

        let client = WebSocketClient(
            deviceProvider: { [weak self] in
                self?.lock.withLock { self?.currentDevice } ?? device
            },
            onRulesReceived: { [weak self] newRules in
                self?.replaceRules(newRules)
            },
            onStatusChanged: { [weak self] status in
                self?.notifyStatusObservers(status)
            }
        )
        let mdns = DesktopDiscovery { [weak self] endpointURL in
            self?.wsClient?.connect(to: endpointURL)
        }

        let savedURL = savedManualURLString.flatMap { Self.normalizeWebSocketURL($0) }
        lock.withLock {
            self.wsClient = client
            self.discovery = mdns
            self.usingManualHub = (savedURL != nil)
        }
        if let savedURL {
            client.connect(to: savedURL)
        } else {
            mdns.start()
        }

        #if canImport(UIKit)
        if enableShakeInspector {
            Task { @MainActor in
                ShakeDetector.shared.install()
            }
        }
        #endif
        #endif
    }

    /// Stops discovery, WebSocket streaming, and unregisters ProxyCoreURLProtocol.
    public func stop() {
        #if DEBUG
        URLProtocol.unregisterClass(ProxyCoreURLProtocol.self)
        let (mdns, client) = lock.withLock { () -> (DesktopDiscovery?, WebSocketClient?) in
            self.isStarted = false
            self.usingManualHub = false
            let d = self.discovery
            let c = self.wsClient
            self.discovery = nil
            self.wsClient = nil
            return (d, c)
        }
        mdns?.stop()
        client?.disconnect()
        notifyStatusObservers(connectionStatus)
        #endif
    }

    /// Injects ProxyCoreURLProtocol into a custom URLSessionConfiguration (e.g. Alamofire / custom sessions).
    public func configure(sessionConfiguration: URLSessionConfiguration) {
        #if DEBUG
        var classes = sessionConfiguration.protocolClasses ?? []
        if !classes.contains(where: { $0 == ProxyCoreURLProtocol.self }) {
            classes.insert(ProxyCoreURLProtocol.self, at: 0)
            sessionConfiguration.protocolClasses = classes
        }
        #endif
    }

    /// Normalizes raw input (bare IP[:port], or ws:// / wss:// URL), persists it, and connects.
    @discardableResult
    public func connectToHub(rawInput: String) -> URL? {
        #if DEBUG
        guard let url = Self.normalizeWebSocketURL(rawInput) else {
            return nil
        }
        connectManually(wsURL: url)
        return url
        #else
        return nil
        #endif
    }

    /// Clears persisted manual hub URL and resumes LAN mDNS auto-discovery.
    public func resetToAutoDiscovery() {
        #if DEBUG
        UserDefaults.standard.removeObject(forKey: Self.manualHubDefaultsKey)
        let (oldDiscovery, client, started) = lock.withLock { () -> (DesktopDiscovery?, WebSocketClient?, Bool) in
            self.usingManualHub = false
            let d = self.discovery
            self.discovery = nil
            return (d, self.wsClient, self.isStarted)
        }
        oldDiscovery?.stop()
        client?.resetToSearching()

        if started {
            let mdns = DesktopDiscovery { [weak self] endpointURL in
                self?.wsClient?.connect(to: endpointURL)
            }
            lock.withLock {
                self.discovery = mdns
            }
            mdns.start()
        }
        notifyStatusObservers(connectionStatus)
        #endif
    }

    /// Manual/QR fallback connection using a parsed WebSocket URL.
    public func connectManually(wsURL: URL) {
        #if DEBUG
        UserDefaults.standard.set(wsURL.absoluteString, forKey: Self.manualHubDefaultsKey)
        let (mdns, client) = lock.withLock { () -> (DesktopDiscovery?, WebSocketClient?) in
            self.usingManualHub = true
            return (self.discovery, self.wsClient)
        }
        if let mdns {
            mdns.connectManually(wsURL: wsURL)
        } else {
            client?.connect(to: wsURL)
        }
        #endif
    }

    /// Manual/QR fallback connection from raw string (`ws://<LAN_IP>:8081/ws/sdk-ingest` or `<LAN_IP>[:port]`).
    public func connectManually(urlString: String) {
        #if DEBUG
        guard let url = Self.normalizeWebSocketURL(urlString) else {
            return
        }
        connectManually(wsURL: url)
        #endif
    }

    /// Records a captured flow locally (200-item FIFO ring buffer) and streams it to the Desktop Hub.
    public func recordFlow(_ flow: TrafficFlow) {
        #if DEBUG
        let (snapshot, observers, client) = lock.withLock {
            localFlows.append(flow)
            if localFlows.count > maxLocalFlows {
                localFlows.removeFirst(localFlows.count - maxLocalFlows)
            }
            return (localFlows, Array(flowObservers.values), wsClient)
        }
        client?.sendFlow(flow)
        for obs in observers {
            obs(snapshot)
        }
        #endif
    }

    /// Sends a flow handoff (`HANDOFF_FOCUS`) to highlight and inspect on Desktop Hub.
    public func sendFlowToDesktop(_ flow: TrafficFlow) {
        #if DEBUG
        let client = lock.withLock { wsClient }
        client?.sendHandoff(flow)
        #endif
    }

    public func clearLocalFlows() {
        #if DEBUG
        let observers = lock.withLock { () -> [@Sendable ([TrafficFlow]) -> Void] in
            localFlows.removeAll()
            return Array(flowObservers.values)
        }
        for obs in observers {
            obs([])
        }
        #endif
    }

    public func replaceRules(_ newRules: [MapLocalRule]) {
        #if DEBUG
        lock.withLock {
            self.rules = newRules
        }
        #endif
    }

    public func matchRule(method: String, url: String) -> MapLocalRule? {
        #if DEBUG
        let current = lock.withLock { rules }
        return current.first { $0.matches(method: method, url: url) }
        #else
        return nil
        #endif
    }

    @discardableResult
    public func addFlowObserver(_ observer: @escaping @Sendable ([TrafficFlow]) -> Void) -> UUID {
        #if DEBUG
        let token = UUID()
        let snapshot = lock.withLock { () -> [TrafficFlow] in
            flowObservers[token] = observer
            return localFlows
        }
        observer(snapshot)
        return token
        #else
        return UUID()
        #endif
    }

    public func removeFlowObserver(_ token: UUID) {
        #if DEBUG
        lock.withLock {
            _ = flowObservers.removeValue(forKey: token)
        }
        #endif
    }

    @discardableResult
    public func addStatusObserver(_ observer: @escaping @Sendable (String) -> Void) -> UUID {
        #if DEBUG
        let token = UUID()
        let client = lock.withLock { () -> WebSocketClient? in
            statusObservers[token] = observer
            return wsClient
        }
        observer(client?.statusDescription ?? "Disconnected")
        return token
        #else
        return UUID()
        #endif
    }

    public func removeStatusObserver(_ token: UUID) {
        #if DEBUG
        lock.withLock {
            _ = statusObservers.removeValue(forKey: token)
        }
        #endif
    }

    #if DEBUG
    private func notifyStatusObservers(_ status: String) {
        let observers = lock.withLock { Array(statusObservers.values) }
        for observer in observers {
            observer(status)
        }
    }
    #endif

    private static func buildDefaultDeviceInfo(appName: String?, appVersion: String?) -> DeviceInfo {
        let bundle = Bundle.main
        let resolvedName = appName
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "iOSApp"
        let shortVersion = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
        let buildNumber = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
        let resolvedVersion = appVersion ?? "\(shortVersion) (\(buildNumber))"

        let now = Int64(Date().timeIntervalSince1970 * 1000)

        #if canImport(UIKit)
        let deviceName = MainActor.assumeIsolatedIfPossible { UIDevice.current.name } ?? "iOS Device"
        let osVer = MainActor.assumeIsolatedIfPossible { "iOS \(UIDevice.current.systemVersion)" } ?? ProcessInfo.processInfo.operatingSystemVersionString
        let vendorId = MainActor.assumeIsolatedIfPossible {
            UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        } ?? UUID().uuidString
        return DeviceInfo(
            id: vendorId,
            name: deviceName,
            platform: "ios",
            osVersion: osVer,
            appName: resolvedName,
            appVersion: resolvedVersion,
            connectedAt: now
        )
        #else
        return DeviceInfo(
            id: UUID().uuidString,
            name: Host.current().localizedName ?? "macOS Test Host",
            platform: "ios",
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            appName: resolvedName,
            appVersion: resolvedVersion,
            connectedAt: now
        )
        #endif
    }
}

#if canImport(UIKit)
private extension MainActor {
    static func assumeIsolatedIfPossible<T: Sendable>(_ block: @MainActor () -> T) -> T? {
        if Thread.isMainThread {
            return MainActor.assumeIsolated(block)
        }
        return nil
    }
}
#endif

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Public entrypoint for ProxyCore iOS zero-cert debugging SDK.
///
/// The SDK is inert until `start(...)` is called: no `URLProtocol` interception, no swizzling,
/// no discovery and no sockets. It does not look at `DEBUG`; the host app decides at run time
/// (e.g. from an Info.plist flag) whether to call `start`, and which targets link the SDK at all.
public final class ProxyCore: @unchecked Sendable {
    public static let shared = ProxyCore()

    private let lock = NSLock()
    private let maxLocalFlows = 200
    private var localFlows: [TrafficFlow] = []
    private var rules: [MapLocalRule] = []
    private var currentDevice: DeviceInfo

    private static let manualHubDefaultsKey = "com.proxycore.manualHubURL"
    private var isStarted = false
    private var usingManualHub = false
    private var discovery: DesktopDiscovery?
    private var wsClient: WebSocketClient?
    private var flowObservers: [UUID: @Sendable ([TrafficFlow]) -> Void] = [:]
    private var statusObservers: [UUID: @Sendable (String) -> Void] = [:]
    private var interceptionActive = false
    private var policy: RedactionPolicy = .default

    private init() {
        self.currentDevice = ProxyCore.buildDefaultDeviceInfo(appName: nil, appVersion: nil)
    }

    // MARK: - Static Convenience Entrypoints

    /// Starts capturing. Call it only in builds where network debugging is allowed.
    /// - Parameters:
    ///   - interceptAllSessions: also capture sessions created with their own `URLSessionConfiguration`
    ///     (Alamofire, third-party SDKs) by injecting into `URLSessionConfiguration.default` / `.ephemeral`.
    ///     Only sessions created after this call are affected, so call `start` early in launch.
    ///   - redaction: header names and body/query keys masked before a flow is stored or streamed.
    public static func start(
        appName: String,
        appVersion: String? = nil,
        enableShakeInspector: Bool = true,
        interceptAllSessions: Bool = true,
        redaction: RedactionPolicy = .default
    ) {
        shared.start(
            appName: appName,
            appVersion: appVersion,
            enableShakeInspector: enableShakeInspector,
            interceptAllSessions: interceptAllSessions,
            redaction: redaction
        )
    }

    public static func configure(sessionConfiguration: URLSessionConfiguration) {
        shared.configure(sessionConfiguration: sessionConfiguration)
    }

    public static func connectManually(wsURL: URL) {
        shared.connectManually(wsURL: wsURL)
    }

    public static func connectManually(urlString: String) {
        shared.connectManually(urlString: urlString)
    }

    @discardableResult
    public static func connectToHub(rawInput: String) -> URL? {
        return shared.connectToHub(rawInput: rawInput)
    }

    public static func resetToAutoDiscovery() {
        shared.resetToAutoDiscovery()
    }

    public static func stop() {
        shared.stop()
    }

    /// Forgets the stored Hub pairing key; the SDK stops streaming until a Hub QR code is scanned again.
    public static func unpair() {
        shared.unpair()
    }

    public static func normalizeWebSocketURL(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keep a `?query` (e.g. the pairing key) aside while the bare `host[:port][/path]` form is parsed.
        var querySuffix = ""
        if !trimmed.contains("://"), let queryStart = trimmed.firstIndex(of: "?") {
            querySuffix = String(trimmed[queryStart...])
            trimmed = String(trimmed[..<queryStart])
        }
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

        let normalized = "ws://\(host):\(port)\(pathPart)\(querySuffix)"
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
        return UserDefaults.standard.string(forKey: Self.manualHubDefaultsKey)
    }

    public var isUsingManualHub: Bool {
        return lock.withLock { usingManualHub }
    }

    public var connectionStatus: String {
        let client = lock.withLock { wsClient }
        return client?.statusDescription ?? "Disconnected"
    }

    /// Whether a Hub pairing key is stored (from a scanned QR code or pasted pairing URL).
    public var isPaired: Bool {
        HubPairing.storedKey != nil
    }

    /// Whether `ProxyCoreURLProtocol` currently captures requests (between `start` and `stop`).
    public var isInterceptionActive: Bool {
        lock.withLock { interceptionActive }
    }

    /// The redaction policy applied to captured flows.
    public var redactionPolicy: RedactionPolicy {
        lock.withLock { policy }
    }

    /// Turns interception on or off without discovery or sockets. Used by unit tests.
    func setInterceptionActive(_ active: Bool, redaction: RedactionPolicy? = nil) {
        lock.withLock {
            interceptionActive = active
            if let redaction {
                policy = redaction
            }
        }
    }

    /// Starts mDNS discovery (or reconnects saved manual hub), registers ProxyCoreURLProtocol, and optionally enables Shake Inspector.
    public func start(
        appName: String? = nil,
        appVersion: String? = nil,
        enableShakeInspector: Bool = true,
        interceptAllSessions: Bool = true,
        redaction: RedactionPolicy = .default
    ) {
        let device = ProxyCore.buildDefaultDeviceInfo(appName: appName, appVersion: appVersion)
        var shouldBoot = false
        lock.withLock {
            self.currentDevice = device
            self.policy = redaction
            self.interceptionActive = true
            if !self.isStarted {
                self.isStarted = true
                shouldBoot = true
            }
        }
        guard shouldBoot else { return }

        URLProtocol.registerClass(ProxyCoreURLProtocol.self)
        if interceptAllSessions {
            SessionConfigurationInjector.install()
        }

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
    }

    /// Stops discovery, WebSocket streaming, and unregisters ProxyCoreURLProtocol.
    public func stop() {
        URLProtocol.unregisterClass(ProxyCoreURLProtocol.self)
        let (mdns, client) = lock.withLock { () -> (DesktopDiscovery?, WebSocketClient?) in
            self.isStarted = false
            self.interceptionActive = false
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
    }

    /// Injects ProxyCoreURLProtocol into a custom URLSessionConfiguration (e.g. Alamofire / custom sessions).
    /// Safe to call unconditionally: requests pass straight through while ProxyCore is stopped.
    public func configure(sessionConfiguration: URLSessionConfiguration) {
        SessionConfigurationInjector.inject(into: sessionConfiguration)
    }

    /// Normalizes raw input (bare IP[:port], or ws:// / wss:// URL, optionally with `?pk=<key>`),
    /// persists it, and connects. Returns the Hub URL without the pairing key.
    @discardableResult
    public func connectToHub(rawInput: String) -> URL? {
        guard let url = Self.normalizeWebSocketURL(rawInput) else {
            return nil
        }
        connectManually(wsURL: url)
        return HubPairing.extractKey(from: url).url
    }

    /// Clears persisted manual hub URL and resumes LAN mDNS auto-discovery.
    public func resetToAutoDiscovery() {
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
    }

    /// Manual/QR fallback connection using a parsed WebSocket URL.
    /// A `pk` query item (the Hub's pairing key, present in the Hub QR code) is stored and stripped:
    /// it is never sent to the Hub nor kept in the saved URL.
    public func connectManually(wsURL rawURL: URL) {
        let (wsURL, key) = HubPairing.extractKey(from: rawURL)
        if let key {
            HubPairing.store(key: key)
        }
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
    }

    /// Manual/QR fallback connection from raw string (`ws://<LAN_IP>:8081/ws/sdk-ingest` or `<LAN_IP>[:port]`).
    public func connectManually(urlString: String) {
        guard let url = Self.normalizeWebSocketURL(urlString) else {
            return
        }
        connectManually(wsURL: url)
    }

    /// Forgets the stored pairing key and drops the current Hub connection.
    public func unpair() {
        HubPairing.clearStoredKey()
        let client = lock.withLock { wsClient }
        client?.disconnect()
        notifyStatusObservers(connectionStatus)
    }

    /// Records a captured flow locally (200-item FIFO ring buffer) and streams it to the Desktop Hub.
    public func recordFlow(_ flow: TrafficFlow) {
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
    }

    /// Sends a flow handoff (`HANDOFF_FOCUS`) to highlight and inspect on Desktop Hub.
    public func sendFlowToDesktop(_ flow: TrafficFlow) {
        let client = lock.withLock { wsClient }
        client?.sendHandoff(flow)
    }

    public func clearLocalFlows() {
        let observers = lock.withLock { () -> [@Sendable ([TrafficFlow]) -> Void] in
            localFlows.removeAll()
            return Array(flowObservers.values)
        }
        for obs in observers {
            obs([])
        }
    }

    public func replaceRules(_ newRules: [MapLocalRule]) {
        lock.withLock {
            self.rules = newRules
        }
    }

    public func matchRule(method: String, url: String) -> MapLocalRule? {
        let current = lock.withLock { rules }
        return current.first { $0.matches(method: method, url: url) }
    }

    @discardableResult
    public func addFlowObserver(_ observer: @escaping @Sendable ([TrafficFlow]) -> Void) -> UUID {
        let token = UUID()
        let snapshot = lock.withLock { () -> [TrafficFlow] in
            flowObservers[token] = observer
            return localFlows
        }
        observer(snapshot)
        return token
    }

    public func removeFlowObserver(_ token: UUID) {
        lock.withLock {
            _ = flowObservers.removeValue(forKey: token)
        }
    }

    @discardableResult
    public func addStatusObserver(_ observer: @escaping @Sendable (String) -> Void) -> UUID {
        let token = UUID()
        let client = lock.withLock { () -> WebSocketClient? in
            statusObservers[token] = observer
            return wsClient
        }
        observer(client?.statusDescription ?? "Disconnected")
        return token
    }

    public func removeStatusObserver(_ token: UUID) {
        lock.withLock {
            _ = statusObservers.removeValue(forKey: token)
        }
    }

    private func notifyStatusObservers(_ status: String) {
        let observers = lock.withLock { Array(statusObservers.values) }
        for observer in observers {
            observer(status)
        }
    }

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

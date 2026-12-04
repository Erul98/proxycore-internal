import CryptoKit
import Foundation
import Network
import Testing
@testable import ProxyCoreKit

// Extension of the serialized suite: these tests share `ProxyCore.shared` and the global swizzle.
extension ProxyCoreKitTests {
    // MARK: - Fix 1: inert until start

    @Test("ProxyCoreURLProtocol passes everything through while ProxyCore is not started")
    func urlProtocolInertUntilStarted() throws {
        ProxyCore.shared.setInterceptionActive(false)
        let request = URLRequest(url: try #require(URL(string: "https://api.example.com/v1/profile")))
        #expect(ProxyCoreURLProtocol.canInit(with: request) == false)

        ProxyCore.shared.setInterceptionActive(true)
        #expect(ProxyCoreURLProtocol.canInit(with: request) == true)
        ProxyCore.shared.setInterceptionActive(false)
        #expect(ProxyCoreURLProtocol.canInit(with: request) == false)
    }

    // MARK: - Fix 2: capture sessions with their own configuration

    @Test("Injector adds ProxyCoreURLProtocol to new default/ephemeral configurations, never to SDK-internal ones")
    func injectorCoversNewConfigurations() {
        SessionConfigurationInjector.install()
        SessionConfigurationInjector.install() // idempotent: a second exchange would undo the first

        let defaultClasses = URLSessionConfiguration.default.protocolClasses ?? []
        let ephemeralClasses = URLSessionConfiguration.ephemeral.protocolClasses ?? []
        #expect(defaultClasses.first == ProxyCoreURLProtocol.self)
        #expect(ephemeralClasses.first == ProxyCoreURLProtocol.self)
        #expect(defaultClasses.filter { $0 == ProxyCoreURLProtocol.self }.count == 1)

        let internalClasses = SessionConfigurationInjector.makeInternalConfiguration().protocolClasses ?? []
        #expect(!internalClasses.contains { $0 == ProxyCoreURLProtocol.self })
    }

    @Test("A session built from its own URLSessionConfiguration is captured without configure(sessionConfiguration:)")
    func customSessionCapturedWithoutConfigure() async throws {
        SessionConfigurationInjector.install()
        ProxyCore.shared.setInterceptionActive(true, redaction: .default)
        defer { ProxyCore.shared.setInterceptionActive(false) }
        let rule = MapLocalRule(
            id: "custom-session-rule",
            name: "Custom session",
            enabled: true,
            method: "GET",
            urlPattern: "/v1/custom-session",
            statusCode: 200,
            responseHeaders: ["Content-Type": "application/json"],
            responseBody: #"{"ok":true}"#
        )
        ProxyCore.shared.clearLocalFlows()
        ProxyCore.shared.replaceRules([rule])
        defer {
            ProxyCore.shared.replaceRules([])
            ProxyCore.shared.clearLocalFlows()
        }

        // Same shape as Alamofire's `Session()`: its own configuration, no ProxyCore call.
        let session = URLSession(configuration: URLSessionConfiguration.default)
        let url = try #require(URL(string: "https://proxycore-unit-test.local/v1/custom-session"))
        let (_, response) = try await session.data(from: url)

        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(ProxyCore.shared.capturedFlows.count == 1)
        #expect(ProxyCore.shared.capturedFlows.first?.isMocked == true)
    }

    // MARK: - Fix 3: redaction

    @Test("Default policy masks sensitive headers case-insensitively and keeps the rest")
    func redactsHeaders() {
        let headers = [
            "Authorization": "Bearer eyJhbGciOi",
            "cookie": "session=abc",
            "X-Api-Key": "k-123",
            "Content-Type": "application/json",
        ]
        let out = Redactor.redactHeaders(headers, policy: .default)
        #expect(out["Authorization"] == RedactionPolicy.placeholder)
        #expect(out["cookie"] == RedactionPolicy.placeholder)
        #expect(out["X-Api-Key"] == RedactionPolicy.placeholder)
        #expect(out["Content-Type"] == "application/json")
        #expect(Redactor.redactHeaders(headers, policy: .none) == headers)
    }

    @Test("JSON bodies are masked structurally, including nested objects and arrays")
    func redactsJSONBody() throws {
        let body = #"{"user":{"phone":"0901","password":"p@ss"},"items":[{"otp":123456}],"access_token":"t-1","note":null}"#
        let out = Redactor.redactBody(body, contentType: "application/json; charset=utf-8", policy: .default)
        let json = try #require(JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
        let user = try #require(json["user"] as? [String: Any])
        let items = try #require(json["items"] as? [[String: Any]])
        #expect(user["password"] as? String == RedactionPolicy.placeholder)
        #expect(user["phone"] as? String == "0901")
        #expect(items.first?["otp"] as? String == RedactionPolicy.placeholder)
        #expect(json["access_token"] as? String == RedactionPolicy.placeholder)
        #expect(!out.contains("p@ss"))

        let untouched = #"{"orderId":"ORD-1"}"#
        #expect(Redactor.redactBody(untouched, contentType: "application/json", policy: .default) == untouched)
    }

    @Test("Truncated JSON, form bodies and URL query values are masked too")
    func redactsTruncatedFormAndQuery() {
        let truncated = #"{"refresh_token": "r-abc", "pin": 1234, "list": ["#
        let out = Redactor.redactBody(truncated, contentType: "application/json", policy: .default)
        #expect(!out.contains("r-abc"))
        #expect(!out.contains("1234"))

        let form = "username=qa&password=s%40cret&remember=1"
        #expect(
            Redactor.redactBody(form, contentType: "application/x-www-form-urlencoded", policy: .default)
                == "username=qa&password=<redacted>&remember=1"
        )

        let url = Redactor.redactURL("https://api.example.com/v1/login?token=abc&page=2", policy: .default)
        #expect(!url.contains("abc"))
        #expect(url.contains("page=2"))
    }

    @Test("Captured flows carry redacted headers and bodies")
    func capturedFlowIsRedacted() async throws {
        ProxyCore.shared.setInterceptionActive(true, redaction: .default(addingHeaderNames: ["X-Session-Id"]))
        defer { ProxyCore.shared.setInterceptionActive(false, redaction: .default) }
        ProxyCore.shared.replaceRules([])
        ProxyCore.shared.clearLocalFlows()
        defer { ProxyCore.shared.clearLocalFlows() }

        let server = try LoopbackEchoServer()
        defer { server.stop() }
        let port = try await server.start()

        let config = URLSessionConfiguration.ephemeral
        ProxyCore.configure(sessionConfiguration: config)
        let session = URLSession(configuration: config)

        var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(port)/v1/login")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer secret-token", forHTTPHeaderField: "Authorization")
        request.setValue("sid-1", forHTTPHeaderField: "X-Session-Id")
        let sent = #"{"username":"qa","password":"hunter2"}"#
        request.httpBody = Data(sent.utf8)

        let (data, _) = try await session.data(for: request)
        #expect(String(data: data, encoding: .utf8) == sent) // the app still sees real data

        let flow = try #require(ProxyCore.shared.capturedFlows.first)
        #expect(flow.request.headers["Authorization"] == RedactionPolicy.placeholder)
        #expect(flow.request.headers["X-Session-Id"] == RedactionPolicy.placeholder)
        #expect(!flow.request.body.contains("hunter2"))
        #expect(!flow.response.body.contains("hunter2"))
        #expect(flow.request.body.contains("\"username\":\"qa\""))
    }

    // MARK: - Fix 4: pairing

    @Test("HMAC proofs match the shared cross-language vectors (Go hub, Android SDK)")
    func pairingProofVectors() {
        let key = "0123456789abcdef0123456789abcdef"
        #expect(
            HubPairing.hubProof(key: key, clientNonce: "cnonce-1", hubNonce: "hnonce-1")
                == "8ffc9e33c868e8d298b7a638f0890aeeb0e5502a54a9ad59b11b9bd3572bfe07"
        )
        #expect(
            HubPairing.sdkProof(key: key, clientNonce: "cnonce-1", hubNonce: "hnonce-1")
                == "b1b3fa5379d5f6476fa6bbaa8a94c492f14805888436928a721a474c2f785d9d"
        )
        #expect(HubPairing.proofsMatch("abcd", "abcd"))
        #expect(!HubPairing.proofsMatch("abcd", "abce"))
        #expect(!HubPairing.proofsMatch("abcd", "abc"))
    }

    @Test("Scanning a pairing URL stores the key and keeps it out of the saved and dialed URL")
    func pairingURLStoresAndStripsKey() throws {
        ProxyCore.unpair()
        defer {
            ProxyCore.unpair()
            ProxyCore.shared.resetToAutoDiscovery()
        }
        #expect(ProxyCore.shared.isPaired == false)

        let connected = ProxyCore.shared.connectToHub(rawInput: "ws://192.168.1.10:8081/ws/sdk-ingest?pk=k-abc")
        #expect(connected?.absoluteString == "ws://192.168.1.10:8081/ws/sdk-ingest")
        #expect(ProxyCore.shared.savedManualURLString == "ws://192.168.1.10:8081/ws/sdk-ingest")
        #expect(HubPairing.storedKey == "k-abc")
        #expect(ProxyCore.shared.isPaired)

        // Bare host form with the key, as typed by hand.
        #expect(
            ProxyCore.normalizeWebSocketURL("192.168.1.10:8081?pk=k-def")?.absoluteString
                == "ws://192.168.1.10:8081/ws/sdk-ingest?pk=k-def"
        )

        let dialed = HubPairing.handshakeURL(
            for: try #require(URL(string: "ws://h:8081/ws/sdk-ingest?pk=leak")),
            clientNonce: "n1"
        )
        #expect(dialed.absoluteString == "ws://h:8081/ws/sdk-ingest?cnonce=n1")
    }

    @Test("A Hub that proves the pairing key gets AUTH_RESPONSE, then DEVICE_HELLO and queued flows")
    func genuineHubReceivesTrafficAfterProof() async throws {
        let key = "genuine-hub-key"
        let hub = try FakeWebSocketHub(behaviour: .prove(key: key))
        defer { hub.stop() }
        let port = try await hub.start()

        let client = makeClient(key: key)
        defer { client.disconnect() }
        client.sendFlow(Self.sampleFlow(id: "queued-before-connect"))
        client.connect(to: try #require(URL(string: "ws://127.0.0.1:\(port)/ws/sdk-ingest")))

        try await waitUntil { hub.receivedTypes.count >= 3 }
        #expect(hub.receivedTypes.prefix(3) == ["AUTH_RESPONSE", "DEVICE_HELLO", "FLOW_CAPTURED"])
        #expect(hub.sdkProofVerified)
        #expect(client.statusDescription.hasPrefix("Connected"))
    }

    @Test("A Hub without the pairing key (rogue mDNS host) receives no device info or flows")
    func rogueHubReceivesNothing() async throws {
        let hub = try FakeWebSocketHub(behaviour: .prove(key: "some-other-key"))
        defer { hub.stop() }
        let port = try await hub.start()

        let client = makeClient(key: "the-real-key")
        defer { client.disconnect() }
        client.sendFlow(Self.sampleFlow(id: "must-not-leak"))
        client.connect(to: try #require(URL(string: "ws://127.0.0.1:\(port)/ws/sdk-ingest")))

        try await waitUntil { client.statusDescription.hasPrefix("Pairing failed") }
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(hub.receivedTypes.isEmpty)
        #expect(hub.acceptedConnections == 1) // no reconnect loop against a rogue Hub
    }

    @Test("Without a stored pairing key the SDK does not dial any Hub")
    func unpairedClientDoesNotDial() async throws {
        let hub = try FakeWebSocketHub(behaviour: .prove(key: "k"))
        defer { hub.stop() }
        let port = try await hub.start()

        let client = makeClient(key: nil)
        defer { client.disconnect() }
        client.connect(to: try #require(URL(string: "ws://127.0.0.1:\(port)/ws/sdk-ingest")))

        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(hub.acceptedConnections == 0)
        #expect(client.statusDescription.hasPrefix("Not paired"))
    }

    // MARK: - Helpers

    private func makeClient(key: String?) -> WebSocketClient {
        WebSocketClient(
            deviceProvider: {
                DeviceInfo(id: "dev-1", name: "Test", osVersion: "iOS 18", appName: "T", appVersion: "1", connectedAt: 1)
            },
            pairingKeyProvider: { key },
            handshakeTimeout: 3,
            onRulesReceived: { _ in }
        )
    }

    private static func sampleFlow(id: String) -> TrafficFlow {
        TrafficFlow(
            id: id,
            device: nil,
            timestamp: 1,
            method: "GET",
            url: "https://api.example.com/x",
            host: "api.example.com",
            path: "/x",
            status: 200,
            durationMs: 1,
            request: FlowPayload(headers: [:], body: "", contentType: "", sizeBytes: 0),
            response: FlowPayload(headers: [:], body: "", contentType: "", sizeBytes: 0)
        )
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: @Sendable () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                Issue.record("Timed out waiting for condition")
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

// MARK: - Minimal loopback servers

/// Echoes the request body back as `application/json`.
private final class LoopbackEchoServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.proxycore.test.redaction-echo")

    init() throws {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        listener = try NWListener(using: params, on: .any)
    }

    func start() async throws -> UInt16 {
        try await startListener(listener, queue: queue) { conn in
            conn.start(queue: self.queue)
            readHTTPRequest(on: conn) { _, headers, body in
                let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                var out = Data(head.utf8)
                out.append(body)
                _ = headers
                conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
            }
        }
    }

    func stop() { listener.cancel() }
}

/// Speaks just enough RFC 6455 to play the Hub side of the pairing handshake.
private final class FakeWebSocketHub: @unchecked Sendable {
    enum Behaviour {
        case prove(key: String)
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.proxycore.test.fake-hub")
    private let behaviour: Behaviour
    private let lock = NSLock()
    private var types: [String] = []
    private var accepted = 0
    private var verified = false
    private var connections: [NWConnection] = []

    var receivedTypes: [String] { lock.withLock { types } }
    var acceptedConnections: Int { lock.withLock { accepted } }
    var sdkProofVerified: Bool { lock.withLock { verified } }

    init(behaviour: Behaviour) throws {
        self.behaviour = behaviour
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        listener = try NWListener(using: params, on: .any)
    }

    func start() async throws -> UInt16 {
        try await startListener(listener, queue: queue) { [weak self] conn in
            self?.accept(conn)
        }
    }

    func stop() {
        listener.cancel()
        lock.withLock { connections }.forEach { $0.cancel() }
    }

    private func accept(_ conn: NWConnection) {
        lock.withLock {
            accepted += 1
            connections.append(conn)
        }
        conn.start(queue: queue)
        readHTTPRequest(on: conn) { [weak self] path, headers, _ in
            guard let self else { return }
            let wsKey = headers["sec-websocket-key"] ?? ""
            let accept = Data(Insecure.SHA1.hash(data: Data((wsKey + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
            let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
            conn.send(content: Data(response.utf8), completion: .contentProcessed { _ in })

            let clientNonce = URLComponents(string: path)?.queryItems?.first { $0.name == "cnonce" }?.value ?? ""
            let hubNonce = "hub-nonce-\(UUID().uuidString)"
            guard case let .prove(key) = self.behaviour else { return }
            let proof = HubPairing.hubProof(key: key, clientNonce: clientNonce, hubNonce: hubNonce)
            let challenge = #"{"type":"AUTH_CHALLENGE","timestamp":1,"payload":{"hubNonce":"\#(hubNonce)","hubProof":"\#(proof)"}}"#
            conn.send(content: Self.serverTextFrame(challenge), completion: .contentProcessed { _ in })
            self.readFrames(on: conn, buffer: Data(), key: key, clientNonce: clientNonce, hubNonce: hubNonce)
        }
    }

    private func readFrames(on conn: NWConnection, buffer: Data, key: String, clientNonce: String, hubNonce: String) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, isComplete, error in
            guard let self, error == nil else { return }
            var data = buffer
            if let chunk { data.append(chunk) }
            while let (opcode, payload, used) = Self.parseClientFrame(data) {
                data.removeFirst(used)
                guard opcode == 0x1,
                      let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                      let type = object["type"] as? String else { continue }
                self.lock.withLock {
                    self.types.append(type)
                    if type == "AUTH_RESPONSE",
                       let p = object["payload"] as? [String: Any],
                       p["sdkProof"] as? String == HubPairing.sdkProof(key: key, clientNonce: clientNonce, hubNonce: hubNonce) {
                        self.verified = true
                    }
                }
            }
            if !isComplete {
                self.readFrames(on: conn, buffer: data, key: key, clientNonce: clientNonce, hubNonce: hubNonce)
            }
        }
    }

    private static func serverTextFrame(_ text: String) -> Data {
        let payload = Data(text.utf8)
        var frame = Data([0x81])
        if payload.count < 126 {
            frame.append(UInt8(payload.count))
        } else {
            frame.append(126)
            frame.append(UInt8((payload.count >> 8) & 0xff))
            frame.append(UInt8(payload.count & 0xff))
        }
        frame.append(payload)
        return frame
    }

    /// Returns (opcode, unmasked payload, bytes consumed) for one complete masked client frame.
    private static func parseClientFrame(_ data: Data) -> (UInt8, Data, Int)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return nil }
        let opcode = bytes[0] & 0x0f
        var length = Int(bytes[1] & 0x7f)
        var offset = 2
        if length == 126 {
            guard bytes.count >= 4 else { return nil }
            length = Int(bytes[2]) << 8 | Int(bytes[3])
            offset = 4
        } else if length == 127 {
            guard bytes.count >= 10 else { return nil }
            length = (2..<10).reduce(0) { $0 << 8 | Int(bytes[$1]) }
            offset = 10
        }
        let masked = bytes[1] & 0x80 != 0
        let maskLength = masked ? 4 : 0
        guard bytes.count >= offset + maskLength + length else { return nil }
        let mask = masked ? Array(bytes[offset..<offset + 4]) : [0, 0, 0, 0]
        let start = offset + maskLength
        let payload = (0..<length).map { bytes[start + $0] ^ mask[$0 % 4] }
        return (opcode, Data(payload), start + length)
    }
}

private func startListener(
    _ listener: NWListener,
    queue: DispatchQueue,
    onConnection: @escaping @Sendable (NWConnection) -> Void
) async throws -> UInt16 {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
        let once = OnceFlag()
        listener.newConnectionHandler = onConnection
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if let port = listener.port?.rawValue, once.claim() {
                    continuation.resume(returning: port)
                }
            case .failed(let error):
                if once.claim() {
                    continuation.resume(throwing: error)
                }
            default:
                break
            }
        }
        listener.start(queue: queue)
    }
}

/// Reads one HTTP request (head + Content-Length body) and hands back path, lowercased headers and body.
private func readHTTPRequest(
    on conn: NWConnection,
    buffer: Data = Data(),
    completion: @escaping @Sendable (String, [String: String], Data) -> Void
) {
    conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { chunk, _, isComplete, error in
        guard error == nil else { conn.cancel(); return }
        var data = buffer
        if let chunk { data.append(chunk) }
        guard let headEnd = data.range(of: Data("\r\n\r\n".utf8)) else {
            if !isComplete { readHTTPRequest(on: conn, buffer: data, completion: completion) }
            return
        }
        let head = String(data: data[..<headEnd.lowerBound], encoding: .utf8) ?? ""
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.isEmpty ? "" : lines.removeFirst()
        let path = requestLine.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        var headers: [String: String] = [:]
        for line in lines {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 {
                headers[parts[0].trimmingCharacters(in: .whitespaces).lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[headEnd.upperBound...]
        if body.count < length && !isComplete {
            readHTTPRequest(on: conn, buffer: data, completion: completion)
            return
        }
        completion(path, headers, Data(body.prefix(length)))
    }
}

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            if claimed { return false }
            claimed = true
            return true
        }
    }
}

// MARK: - Optional end-to-end check against a running Go Hub

extension ProxyCoreKitTests {
    /// Run with a local Hub: `PROXYCORE_E2E_HUB=127.0.0.1:18081 swift test --filter endToEnd`.
    @Test(
        "End-to-end: paired SDK streams to the real Go Hub; a wrong key is refused",
        .enabled(if: ProcessInfo.processInfo.environment["PROXYCORE_E2E_HUB"] != nil)
    )
    func endToEndPairingAgainstGoHub() async throws {
        let hubHost = try #require(ProcessInfo.processInfo.environment["PROXYCORE_E2E_HUB"])
        let infoURL = try #require(URL(string: "http://\(hubHost)/api/system/info"))
        let (infoData, _) = try await URLSession(configuration: SessionConfigurationInjector.makeInternalConfiguration())
            .data(from: infoURL)
        let info = try #require(JSONSerialization.jsonObject(with: infoData) as? [String: Any])
        let pairingString = try #require(info["pairingUrl"] as? String)
        let pairingURL = try #require(URL(string: pairingString))
        let key = try #require(HubPairing.extractKey(from: pairingURL).key)
        let wsURL = try #require(URL(string: "ws://\(hubHost)/ws/sdk-ingest"))

        let rogue = makeClient(key: "not-the-hub-key")
        rogue.connect(to: wsURL)
        try await waitUntil { rogue.statusDescription.hasPrefix("Pairing failed") }
        rogue.disconnect()

        let paired = makeClient(key: key)
        defer { paired.disconnect() }
        let flowID = "e2e-\(UUID().uuidString)"
        paired.connect(to: wsURL)
        try await waitUntil { paired.statusDescription.hasPrefix("Connected") }
        paired.sendFlow(Self.sampleFlow(id: flowID))

        let flowsURL = try #require(URL(string: "http://\(hubHost)/api/flows"))
        try await waitUntil {
            let semaphore = DispatchSemaphore(value: 0)
            let found = LockedBox(false)
            URLSession(configuration: SessionConfigurationInjector.makeInternalConfiguration())
                .dataTask(with: flowsURL) { data, _, _ in
                    found.value = data.map { String(decoding: $0, as: UTF8.self).contains(flowID) } ?? false
                    semaphore.signal()
                }.resume()
            semaphore.wait()
            return found.value
        }
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ value: T) { _value = value }
    var value: T {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

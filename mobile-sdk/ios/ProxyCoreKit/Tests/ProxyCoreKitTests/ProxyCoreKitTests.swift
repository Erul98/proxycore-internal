import Foundation
import Network
import Testing
@testable import ProxyCoreKit

@Suite("ProxyCoreKit Contract, Truncation & Interception Tests", .serialized)
struct ProxyCoreKitTests {
    @Test("WSEnvelope encodes and decodes TrafficFlow matching specs/02-api-contract.md")
    func contractEncodeDecodeRoundTrip() throws {
        let device = DeviceInfo(
            id: "ios-device-uuid",
            name: "iPhone 16 Pro - QA Lan",
            platform: "ios",
            osVersion: "iOS 18.2",
            appName: "Co.op Online Staging",
            appVersion: "3.4.1 (204)",
            connectedAt: 1733123456789
        )

        let flow = TrafficFlow(
            id: "flow-1",
            source: "ios-sdk",
            device: device,
            timestamp: 1733123456789,
            method: "POST",
            url: "https://api-staging.company.com/v1/cart/checkout",
            host: "api-staging.company.com",
            path: "/v1/cart/checkout",
            status: 500,
            durationMs: 312,
            request: FlowPayload(
                headers: ["Content-Type": "application/json"],
                body: "{\"id\":1}",
                contentType: "application/json",
                sizeBytes: 8
            ),
            response: FlowPayload(
                headers: ["Content-Type": "application/json"],
                body: "{\"error\":\"boom\"}",
                contentType: "application/json",
                sizeBytes: 16
            ),
            isMocked: false,
            mockRuleId: nil
        )

        let envelope = WSEnvelope(
            type: ProxyCoreEventType.flowCaptured.rawValue,
            timestamp: 1733123456789,
            payload: flow
        )
        let data = try JSONEncoder().encode(envelope)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(json["type"] as? String == "FLOW_CAPTURED")
        let payload = try #require(json["payload"] as? [String: Any])
        #expect(payload["source"] as? String == "ios-sdk")
        #expect(payload["status"] as? Int == 500)
        #expect(payload["isMocked"] as? Bool == false)

        let encodedDevice = try #require(payload["device"] as? [String: Any])
        #expect(encodedDevice["id"] as? String == "ios-device-uuid")
        #expect(encodedDevice["connectedAt"] as? Int64 == 1733123456789)

        let req = try #require(payload["request"] as? [String: Any])
        #expect(req["sizeBytes"] as? Int == 8)
        let res = try #require(payload["response"] as? [String: Any])
        #expect(res["sizeBytes"] as? Int == 16)

        // Decode round-trip verification
        let decoded = try JSONDecoder().decode(WSEnvelope<TrafficFlow>.self, from: data)
        #expect(decoded.payload == flow)
    }

    @Test("MapLocalRule matcher supports enabled toggle, ANY method, Regex, and substring")
    func mapLocalRuleMatcher() {
        let disabledRule = MapLocalRule(
            id: "r0",
            name: "Disabled",
            enabled: false,
            method: "ANY",
            urlPattern: "/v1/cart/checkout",
            statusCode: 200,
            responseHeaders: [:],
            responseBody: "{}"
        )
        #expect(!disabledRule.matches(method: "POST", url: "https://api.company.com/v1/cart/checkout"))

        let substringRule = MapLocalRule(
            id: "r1",
            name: "Bypass Checkout 500",
            enabled: true,
            method: "ANY",
            urlPattern: "/v1/cart/checkout",
            statusCode: 200,
            responseHeaders: ["Content-Type": "application/json"],
            responseBody: #"{"success":true}"#
        )

        #expect(substringRule.matches(method: "POST", url: "https://api-staging.company.com/v1/cart/checkout"))
        #expect(substringRule.matches(method: "GET", url: "https://api-staging.company.com/v1/cart/checkout?dry=1"))
        #expect(!substringRule.matches(method: "GET", url: "https://api-staging.company.com/v1/profile"))

        let regexRule = MapLocalRule(
            id: "r2",
            name: "Regex Users",
            enabled: true,
            method: "GET",
            urlPattern: #"^https://api\.example\.com/v1/users/\d+$"#,
            statusCode: 200,
            responseHeaders: ["Content-Type": "application/json"],
            responseBody: #"{"ok":true}"#
        )
        #expect(regexRule.matches(method: "GET", url: "https://api.example.com/v1/users/123"))
        #expect(!regexRule.matches(method: "GET", url: "https://api.example.com/v1/users/abc"))
        #expect(!regexRule.matches(method: "POST", url: "https://api.example.com/v1/users/123"))
    }

    @Test("BodySanitizer truncates payloads > 1MB and omits binary payloads")
    func bodyTruncationAndBinaryOmission() {
        let small = Data("{\"ok\":true}".utf8)
        #expect(BodySanitizer.sanitize(data: small, contentType: "application/json") == "{\"ok\":true}")

        // Over 1 MB UTF-8 string
        let oversizedCount = BodySanitizer.maxBodyBytes + 2048
        let oversizedData = Data(repeating: UInt8(ascii: "A"), count: oversizedCount)
        let truncated = BodySanitizer.sanitize(data: oversizedData, contentType: "application/json")
        #expect(truncated.hasSuffix("\n...[truncated at 1MB]"))
        #expect(truncated.utf8.count < oversizedCount)

        // Binary Content-Type
        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
        #expect(BodySanitizer.sanitize(data: pngBytes, contentType: "image/png") == "[binary payload omitted: 6 bytes]")

        // Invalid UTF-8 bytes even with text Content-Type
        let invalidUTF8 = Data([0xFF, 0xFE, 0xFD, 0x00])
        #expect(BodySanitizer.sanitize(data: invalidUTF8, contentType: "text/plain") == "[binary payload omitted: 4 bytes]")
    }

    @Test("ProxyCore local ring buffer caps at 200 flows FIFO and formats Jira Markdown")
    func localRingBufferCap200AndJiraExport() {
        ProxyCore.shared.clearLocalFlows()
        for i in 0..<250 {
            let flow = TrafficFlow(
                id: "flow-\(i)",
                source: "ios-sdk",
                device: nil,
                timestamp: 1733123456789,
                method: "GET",
                url: "https://api.company.com/items/\(i)",
                host: "api.company.com",
                path: "/items/\(i)",
                status: 200,
                durationMs: 12,
                request: FlowPayload(headers: ["X-Test": "QA's"], body: "", contentType: "", sizeBytes: 0),
                response: FlowPayload(headers: [:], body: "{\"id\":\(i)}", contentType: "application/json", sizeBytes: 10)
            )
            ProxyCore.shared.recordFlow(flow)
        }

        let stored = ProxyCore.shared.capturedFlows
        #expect(stored.count == 200)
        #expect(stored.first?.id == "flow-50")
        #expect(stored.last?.id == "flow-249")

        let jira = stored.last!.formatJiraMarkdown()
        #expect(jira.contains("### API Failure Report: `GET /items/249`"))
        #expect(jira.contains("-H 'X-Test: QA'\\''s'"))

        ProxyCore.shared.clearLocalFlows()
    }

    @Test("ProxyCoreURLProtocol intercepts requests and serves Map Local mock in RAM")
    func urlProtocolInRAMMockInterception() async throws {
        let rule = MapLocalRule(
            id: "mock-rule-1",
            name: "Bypass Profile",
            enabled: true,
            method: "GET",
            urlPattern: "/v1/profile",
            statusCode: 201,
            responseHeaders: ["Content-Type": "application/json"],
            responseBody: #"{"user":"neon","role":"engineer"}"#
        )

        ProxyCore.shared.setInterceptionActive(true, redaction: .default)
        defer { ProxyCore.shared.setInterceptionActive(false) }
        ProxyCore.shared.clearLocalFlows()
        ProxyCore.shared.replaceRules([rule])

        let config = URLSessionConfiguration.ephemeral
        ProxyCore.configure(sessionConfiguration: config)
        let session = URLSession(configuration: config)

        let url = try #require(URL(string: "https://proxycore-unit-test.local/v1/profile"))
        let (data, response) = try await session.data(from: url)
        let httpResp = try #require(response as? HTTPURLResponse)

        #expect(httpResp.statusCode == 201)
        #expect(httpResp.value(forHTTPHeaderField: "X-ProxyCore-Mocked") == "true")
        #expect(String(data: data, encoding: .utf8) == #"{"user":"neon","role":"engineer"}"#)

        let captured = ProxyCore.shared.capturedFlows
        #expect(captured.count == 1)
        #expect(captured.first?.source == "ios-sdk")
        #expect(captured.first?.status == 201)
        #expect(captured.first?.isMocked == true)
        #expect(captured.first?.mockRuleId == "mock-rule-1")

        ProxyCore.shared.replaceRules([])
        ProxyCore.shared.clearLocalFlows()
    }

    @Test("ProxyCoreURLProtocol forwards POST httpBody without timeout and captures request body")
    func urlProtocolForwardsPostBodyWithoutTimeout() async throws {
        ProxyCore.shared.setInterceptionActive(true, redaction: .default)
        defer { ProxyCore.shared.setInterceptionActive(false) }
        ProxyCore.shared.replaceRules([])
        ProxyCore.shared.clearLocalFlows()

        let server = try LoopbackHTTPEchoServer()
        defer { server.stop() }
        let port = try await server.start()

        let config = URLSessionConfiguration.ephemeral
        ProxyCore.configure(sessionConfiguration: config)
        let session = URLSession(configuration: config)

        let url = try #require(URL(string: "http://127.0.0.1:\(port)/v1/checkout"))
        let expectedJSON = #"{"orderId":"ORD-2417","amount":199000}"#
        let expectedData = Data(expectedJSON.utf8)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("proxycore-ios-test", forHTTPHeaderField: "X-Client-Header")
        request.httpBody = expectedData

        let (data, response) = try await session.data(for: request)
        let httpResp = try #require(response as? HTTPURLResponse)

        #expect(httpResp.statusCode == 200)
        #expect(data == expectedData)

        let captured = ProxyCore.shared.capturedFlows
        #expect(captured.count == 1)
        let flow = try #require(captured.first)
        #expect(flow.method == "POST")
        #expect(flow.status == 200)
        #expect(flow.request.sizeBytes == expectedData.count)
        #expect(flow.request.body == expectedJSON)
        #expect(flow.request.headers["Content-Type"] == "application/json")
        #expect(flow.request.headers["X-Client-Header"] == "proxycore-ios-test")
        #expect(flow.response.body == expectedJSON)
        #expect(flow.response.headers.contains { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame && $0.value == "application/json" })

        ProxyCore.shared.clearLocalFlows()
    }

    @Test("ProxyCore.normalizeWebSocketURL parses WS URLs, bare IPs, and rejects HTTP schemes")
    func webSocketURLNormalization() {
        #expect(
            ProxyCore.normalizeWebSocketURL("ws://192.168.30.37:8081/ws/sdk-ingest")?.absoluteString
            == "ws://192.168.30.37:8081/ws/sdk-ingest"
        )
        #expect(
            ProxyCore.normalizeWebSocketURL("  WSS://hub.example.com/ws/sdk-ingest \n")?.absoluteString.lowercased()
            == "wss://hub.example.com/ws/sdk-ingest"
        )
        #expect(
            ProxyCore.normalizeWebSocketURL("192.168.30.37:8081")?.absoluteString
            == "ws://192.168.30.37:8081/ws/sdk-ingest"
        )
        #expect(
            ProxyCore.normalizeWebSocketURL("192.168.30.37")?.absoluteString
            == "ws://192.168.30.37:8081/ws/sdk-ingest"
        )
        #expect(
            ProxyCore.normalizeWebSocketURL("192.168.30.37:9090/custom")?.absoluteString
            == "ws://192.168.30.37:9090/custom"
        )
        #expect(ProxyCore.normalizeWebSocketURL("https://example.com") == nil)
        #expect(ProxyCore.normalizeWebSocketURL("http://192.168.30.37:8081") == nil)
        #expect(ProxyCore.normalizeWebSocketURL("ws://bad host:8081") == nil)
        #expect(ProxyCore.normalizeWebSocketURL("   ") == nil)
    }

    @Test("TrafficFlow extracts decoded queryParameters and formats standalone cURL")
    func flowQueryParamsAndCURL() {
        let flow = TrafficFlow(
            id: "flow-query-1",
            source: "ios-sdk",
            device: nil,
            timestamp: 1733123456789,
            method: "POST",
            url: "https://api.company.com/v1/search?q=sua%20tuoi&page=2&empty",
            host: "api.company.com",
            path: "/v1/search?q=sua%20tuoi&page=2&empty",
            status: 200,
            durationMs: 42,
            request: FlowPayload(
                headers: [
                    "Host": "api.company.com",
                    "Content-Length": "12",
                    "Authorization": "Bearer abc",
                    "X-Custom": "O'Reilly"
                ],
                body: #"{"ok":true}"#,
                contentType: "application/json",
                sizeBytes: 11
            ),
            response: FlowPayload(headers: [:], body: "", contentType: "", sizeBytes: 0)
        )

        let params = flow.queryParameters
        #expect(params.count == 3)
        #expect(params[0].name == "q" && params[0].value == "sua tuoi")
        #expect(params[1].name == "page" && params[1].value == "2")
        #expect(params[2].name == "empty" && params[2].value == "")

        let curl = flow.formatCURL()
        #expect(curl.hasPrefix("curl -X POST \\\n  'https://api.company.com/v1/search?q=sua%20tuoi&page=2&empty'"))
        #expect(curl.contains("-H 'Authorization: Bearer abc'"))
        #expect(curl.contains("-H 'X-Custom: O'\\''Reilly'"))
        #expect(!curl.contains("Content-Length:"))
        #expect(!curl.contains("-H 'Host:"))
        #expect(curl.contains("--data-raw '{\"ok\":true}'"))

        let jira = flow.formatJiraMarkdown()
        #expect(jira.contains(flow.formatCURL(redactSecrets: true)))
        #expect(jira.contains("-H 'Authorization: Bearer <redacted>'"))
        #expect(!jira.contains("Bearer abc"))
        #expect(flow.formatJiraMarkdown(includeSecrets: true).contains(curl))
    }

    @Test("SensitiveHeaders matches the shared contract list and patterns")
    func sensitiveHeaderMatching() {
        for name in ["Authorization", "Cookie", "Set-Cookie", "X-Auth-Token", "x-access-token",
                     "X-Refresh-Token", "X-CSRF-Token", "X-Session-Id", "X-Client-Secret", "x-api_key"] {
            #expect(SensitiveHeaders.isSensitive(name), "\(name) should be sensitive")
        }
        for name in ["Content-Type", "Accept", "WWW-Authenticate", ":authority", "X-Request-Id"] {
            #expect(!SensitiveHeaders.isSensitive(name), "\(name) should not be sensitive")
        }
        #expect(SensitiveHeaders.extractToken("Bearer abc.def") == "abc.def")
        #expect(SensitiveHeaders.extractToken("abc.def") == nil)
        #expect(SensitiveHeaders.redact("Basic dXNlcg==") == "Basic <redacted>")
        #expect(SensitiveHeaders.redact("sid=1") == "<redacted>")
    }

    @Test("Folded Set-Cookie is split per cookie without breaking Expires dates")
    func setCookieSplitting() {
        let folded = "sid=abc; Path=/; Expires=Wed, 04 Dec 2026 10:00:00 GMT; HttpOnly, theme=dark; Max-Age=3600,lang=vi"
        #expect(SetCookieSplitter.normalize(folded) == """
        sid=abc; Path=/; Expires=Wed, 04 Dec 2026 10:00:00 GMT; HttpOnly
        theme=dark; Max-Age=3600
        lang=vi
        """)
        #expect(SetCookieSplitter.normalize("single=1") == "single=1")
    }

    @Test("ProxyCore persists manual hub URL and resets cleanly to auto discovery")
    func manualHubPersistenceAndReset() {
        ProxyCore.unpair()
        defer { ProxyCore.unpair() }
        ProxyCore.shared.resetToAutoDiscovery()
        #expect(ProxyCore.shared.savedManualURLString == nil)
        #expect(ProxyCore.shared.isUsingManualHub == false)

        let invalid = ProxyCore.shared.connectToHub(rawInput: "https://not-ws.example.com")
        #expect(invalid == nil)
        #expect(ProxyCore.shared.savedManualURLString == nil)

        let connected = ProxyCore.shared.connectToHub(rawInput: "192.168.30.37:8081")
        #expect(connected?.absoluteString == "ws://192.168.30.37:8081/ws/sdk-ingest")
        #expect(ProxyCore.shared.savedManualURLString == "ws://192.168.30.37:8081/ws/sdk-ingest")
        #expect(ProxyCore.shared.isUsingManualHub == true)

        ProxyCore.shared.resetToAutoDiscovery()
        #expect(ProxyCore.shared.savedManualURLString == nil)
        #expect(ProxyCore.shared.isUsingManualHub == false)
    }

    @Test("ProxyCoreURLProtocol ignores WebSocket Upgrade requests")
    func urlProtocolIgnoresWebSocketUpgrade() throws {
        ProxyCore.shared.setInterceptionActive(true)
        defer { ProxyCore.shared.setInterceptionActive(false) }
        let url = try #require(URL(string: "https://example.com/ws/sdk-ingest"))
        var wsRequest = URLRequest(url: url)
        wsRequest.setValue("websocket", forHTTPHeaderField: "Upgrade")
        #expect(ProxyCoreURLProtocol.canInit(with: wsRequest) == false)

        let normalRequest = URLRequest(url: url)
        #expect(ProxyCoreURLProtocol.canInit(with: normalRequest) == true)
    }
}

private final class LoopbackHTTPEchoServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.proxycore.test.echo-server")
    private let listener: NWListener
    private let lock = NSLock()
    private var connections: [NWConnection] = []

    init() throws {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        self.listener = try NWListener(using: params, on: .any)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            let resumed = LockedFlag()
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = self.listener.port?.rawValue, resumed.claim() {
                        continuation.resume(returning: port)
                    }
                case .failed(let error):
                    if resumed.claim() {
                        continuation.resume(throwing: error)
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
        let active = lock.withLock { () -> [NWConnection] in
            let copy = connections
            connections.removeAll()
            return copy
        }
        active.forEach { $0.cancel() }
    }

    private func handleConnection(_ conn: NWConnection) {
        lock.withLock { connections.append(conn) }
        conn.start(queue: queue)
        readRequest(on: conn, buffer: Data())
    }

    private func readRequest(on conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, isComplete, error in
            guard let self else { return }
            if error != nil {
                conn.cancel()
                return
            }

            var accumulated = buffer
            if let chunk {
                accumulated.append(chunk)
            }

            let separator = Data("\r\n\r\n".utf8)
            if let headerEnd = accumulated.range(of: separator) {
                let headerData = accumulated[..<headerEnd.lowerBound]
                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                let contentLength = Self.parseContentLength(in: headerText)
                let bodyStart = headerEnd.upperBound
                let bodySoFar = accumulated.count - bodyStart

                if bodySoFar >= contentLength || isComplete {
                    let bodySlice = accumulated[bodyStart..<min(accumulated.count, bodyStart + contentLength)]
                    let responseHead =
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(bodySlice.count)\r\nConnection: close\r\n\r\n"
                    var payload = Data(responseHead.utf8)
                    payload.append(bodySlice)
                    conn.send(content: payload, completion: .contentProcessed { _ in
                        conn.cancel()
                    })
                    return
                }
            }

            if isComplete {
                conn.cancel()
                return
            }
            self.readRequest(on: conn, buffer: accumulated)
        }
    }

    private static func parseContentLength(in headerText: String) -> Int {
        for line in headerText.split(separator: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2,
               parts[0].trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Content-Length") == .orderedSame,
               let length = Int(parts[1].trimmingCharacters(in: .whitespaces)) {
                return max(0, length)
            }
        }
        return 0
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func claim() -> Bool {
        lock.withLock {
            if flag { return false }
            flag = true
            return true
        }
    }
}

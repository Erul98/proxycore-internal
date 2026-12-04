import Foundation

public enum ProxyCoreEventType: String, Codable, Sendable {
    case deviceHello = "DEVICE_HELLO"
    case flowCaptured = "FLOW_CAPTURED"
    case handoffFocus = "HANDOFF_FOCUS"
    case syncRules = "SYNC_RULES"
    case heartbeat = "HEARTBEAT"
    case ack = "ACK"
    case authChallenge = "AUTH_CHALLENGE"
    case authResponse = "AUTH_RESPONSE"

    // Dotted contract aliases accepted on inbound sync frames
    case aliasRulesSync = "rules.sync"
}

/// Hub -> SDK, first frame on `/ws/sdk-ingest`: the Hub's nonce and its proof of the pairing key.
public struct AuthChallengePayload: Codable, Sendable, Equatable {
    public let hubNonce: String
    public let hubProof: String

    public init(hubNonce: String, hubProof: String) {
        self.hubNonce = hubNonce
        self.hubProof = hubProof
    }
}

/// SDK -> Hub, sent only after the Hub's proof checked out.
public struct AuthResponsePayload: Codable, Sendable, Equatable {
    public let sdkProof: String

    public init(sdkProof: String) {
        self.sdkProof = sdkProof
    }
}

public struct DeviceInfo: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let platform: String
    public let osVersion: String
    public let appName: String
    public let appVersion: String
    public let connectedAt: Int64

    public init(
        id: String,
        name: String,
        platform: String = "ios",
        osVersion: String,
        appName: String,
        appVersion: String,
        connectedAt: Int64
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.osVersion = osVersion
        self.appName = appName
        self.appVersion = appVersion
        self.connectedAt = connectedAt
    }
}

public struct FlowPayload: Codable, Sendable, Equatable {
    public let headers: [String: String]
    public let body: String
    public let contentType: String
    public let sizeBytes: Int

    public init(
        headers: [String: String],
        body: String,
        contentType: String,
        sizeBytes: Int
    ) {
        self.headers = headers
        self.body = body
        self.contentType = contentType
        self.sizeBytes = sizeBytes
    }
}

public struct TrafficFlow: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let source: String
    public let device: DeviceInfo?
    public let timestamp: Int64
    public let method: String
    public let url: String
    public let host: String
    public let path: String
    public let status: Int
    public let durationMs: Int64
    public let request: FlowPayload
    public let response: FlowPayload
    public let isMocked: Bool
    public let mockRuleId: String?

    public init(
        id: String = UUID().uuidString,
        source: String = "ios-sdk",
        device: DeviceInfo?,
        timestamp: Int64,
        method: String,
        url: String,
        host: String,
        path: String,
        status: Int,
        durationMs: Int64,
        request: FlowPayload,
        response: FlowPayload,
        isMocked: Bool = false,
        mockRuleId: String? = nil
    ) {
        self.id = id
        self.source = source
        self.device = device
        self.timestamp = timestamp
        self.method = method
        self.url = url
        self.host = host
        self.path = path
        self.status = status
        self.durationMs = durationMs
        self.request = request
        self.response = response
        self.isMocked = isMocked
        self.mockRuleId = mockRuleId
    }

    public var queryParameters: [(name: String, value: String)] {
        (URLComponents(string: url)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }
    }

    /// - Parameter redactSecrets: replace sensitive header values with "[REDACTED]" (for reports that get shared).
    public func formatCURL(redactSecrets: Bool = false) -> String {
        let escapeSingleQuotes: (String) -> String = { $0.replacingOccurrences(of: "'", with: "'\\''") }
        var headerArgs = ""
        for (key, rawValue) in request.headers.sorted(by: { $0.key < $1.key }) {
            let lower = key.lowercased()
            if lower == "host" || lower == "content-length" { continue }
            let value = redactSecrets && SensitiveHeaders.isSensitive(key) ? SensitiveHeaders.redact(rawValue) : rawValue
            let escaped = escapeSingleQuotes("\(key): \(value)")
            headerArgs += " \\\n  -H '\(escaped)'"
        }
        let escapedURL = escapeSingleQuotes(url)
        var curl = "curl -X \(method) \\\n  '\(escapedURL)'\(headerArgs)"
        if !request.body.isEmpty {
            let escapedBody = escapeSingleQuotes(request.body)
            curl += " \\\n  --data-raw '\(escapedBody)'"
        }
        return curl
    }

    /// Jira tickets are widely shared and long-lived, so secrets are redacted unless `includeSecrets` is true.
    public func formatJiraMarkdown(includeSecrets: Bool = false) -> String {
        let deviceLabel = device.map { "\($0.name) (\($0.osVersion), \($0.appName) \($0.appVersion))" } ?? "iOS Device"
        let reqBody = request.body.isEmpty ? "_(empty)_" : request.body
        let resBody = response.body.isEmpty ? "_(empty)_" : response.body
        let curl = formatCURL(redactSecrets: !includeSecrets)

        return """
        ### API Failure Report: `\(method) \(path)`

        | Field | Value |
        | :--- | :--- |
        | **URL** | `\(url)` |
        | **Status** | `\(status)` (\(durationMs) ms) |
        | **Source** | `\(source)`\(isMocked ? " (Map Local Mock)" : "") |
        | **Device** | \(deviceLabel) |

        #### Reproduce via cURL
        ```bash
        \(curl)
        ```

        #### Request Body
        ```json
        \(reqBody)
        ```

        #### Response Body
        ```json
        \(resBody)
        ```
        """
    }
}

public struct MapLocalRule: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let enabled: Bool
    public let method: String
    public let urlPattern: String
    public let statusCode: Int
    public let responseHeaders: [String: String]
    public let responseBody: String
    public let delayMs: Int

    public init(
        id: String,
        name: String,
        enabled: Bool,
        method: String = "ANY",
        urlPattern: String,
        statusCode: Int,
        responseHeaders: [String: String],
        responseBody: String,
        delayMs: Int = 0
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.method = method
        self.urlPattern = urlPattern
        self.statusCode = statusCode
        self.responseHeaders = responseHeaders
        self.responseBody = responseBody
        self.delayMs = delayMs
    }

    public func matches(method requestMethod: String, url rawURL: String) -> Bool {
        guard enabled else { return false }
        let normalizedRuleMethod = method.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !normalizedRuleMethod.isEmpty && normalizedRuleMethod != "ANY" && normalizedRuleMethod != "*" {
            if normalizedRuleMethod != requestMethod.uppercased() {
                return false
            }
        }
        if rawURL.contains(urlPattern) {
            return true
        }
        guard let regex = try? NSRegularExpression(pattern: urlPattern, options: []) else {
            return false
        }
        let range = NSRange(rawURL.startIndex..<rawURL.endIndex, in: rawURL)
        return regex.firstMatch(in: rawURL, options: [], range: range) != nil
    }
}

public struct RulesSyncPayload: Codable, Sendable {
    public let rules: [MapLocalRule]

    public init(rules: [MapLocalRule]) {
        self.rules = rules
    }
}

public struct HeartbeatPayload: Codable, Sendable {
    public let deviceId: String

    public init(deviceId: String) {
        self.deviceId = deviceId
    }
}

public struct WSEnvelope<Payload: Codable & Sendable>: Codable, Sendable {
    public let type: String
    public let timestamp: Int64
    public let payload: Payload

    public init(type: String, timestamp: Int64 = Int64(Date().timeIntervalSince1970 * 1000), payload: Payload) {
        self.type = type
        self.timestamp = timestamp
        self.payload = payload
    }
}

public typealias WSMessage<Payload: Codable & Sendable> = WSEnvelope<Payload>

struct WSHeaderProbe: Decodable {
    let type: String
}

public enum BodySanitizer: Sendable {
    public static let maxBodyBytes = 1 * 1024 * 1024 // 1 MB

    private static let binaryContentTypePrefixes = [
        "image/",
        "video/",
        "audio/",
        "font/",
        "application/octet-stream",
        "application/zip",
        "application/pdf",
    ]

    public static func sanitize(data: Data, contentType: String) -> String {
        guard !data.isEmpty else { return "" }

        let lowerCT = contentType.lowercased()
        if binaryContentTypePrefixes.contains(where: { lowerCT.contains($0) }) {
            return "[binary payload omitted: \(data.count) bytes]"
        }

        if data.count <= maxBodyBytes {
            if let utf8 = String(data: data, encoding: .utf8) {
                return utf8
            }
            return "[binary payload omitted: \(data.count) bytes]"
        }

        // Truncate at up to maxBodyBytes while respecting UTF-8 multi-byte boundaries (0..3 bytes back).
        for trim in 0...3 {
            let endIdx = max(0, maxBodyBytes - trim)
            let slice = data.prefix(endIdx)
            if let utf8 = String(data: slice, encoding: .utf8) {
                return utf8 + "\n...[truncated at 1MB]"
            }
        }
        return "[binary payload omitted: \(data.count) bytes]"
    }
}

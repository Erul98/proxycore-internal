import Foundation

/// Which values ProxyCore masks before a flow is stored locally or streamed to the Desktop Hub.
/// Matching is case-insensitive and exact on the header name / key name.
public struct RedactionPolicy: Sendable, Equatable {
    public static let placeholder = "<redacted>"

    /// Request and response header names whose values are masked.
    public var headerNames: Set<String>
    /// JSON object keys, form-urlencoded field names and URL query names whose values are masked.
    public var keys: Set<String>

    public init(headerNames: Set<String>, keys: Set<String>) {
        self.headerNames = Set(headerNames.map { $0.lowercased() })
        self.keys = Set(keys.map { $0.lowercased() })
    }

    public static let defaultHeaderNames: Set<String> = [
        "authorization",
        "proxy-authorization",
        "cookie",
        "set-cookie",
        "x-api-key",
        "x-auth-token",
        "x-access-token",
        "x-refresh-token",
    ]

    public static let defaultKeys: Set<String> = [
        "password",
        "passcode",
        "pin",
        "otp",
        "token",
        "access_token",
        "accesstoken",
        "refresh_token",
        "refreshtoken",
        "id_token",
        "idtoken",
        "client_secret",
        "secret",
        "api_key",
        "apikey",
    ]

    /// Masks the default sensitive headers and keys.
    public static let `default` = RedactionPolicy(headerNames: defaultHeaderNames, keys: defaultKeys)

    /// Masks nothing. Use only on an isolated network with test accounts.
    public static let none = RedactionPolicy(headerNames: [], keys: [])

    /// The default policy plus the given extra header names and keys.
    public static func `default`(addingHeaderNames extraHeaders: Set<String> = [], keys extraKeys: Set<String> = []) -> RedactionPolicy {
        RedactionPolicy(
            headerNames: defaultHeaderNames.union(extraHeaders),
            keys: defaultKeys.union(extraKeys)
        )
    }
}

/// Applies a `RedactionPolicy` to captured headers, bodies and URLs.
enum Redactor {
    static func redactHeaders(_ headers: [String: String], policy: RedactionPolicy) -> [String: String] {
        guard !policy.headerNames.isEmpty else { return headers }
        var out = headers
        for key in headers.keys where policy.headerNames.contains(key.lowercased()) {
            out[key] = RedactionPolicy.placeholder
        }
        return out
    }

    /// Masks query values whose name is in `policy.keys`. Returns the input unchanged when nothing matched.
    static func redactURL(_ rawURL: String, policy: RedactionPolicy) -> String {
        guard !policy.keys.isEmpty,
              var components = URLComponents(string: rawURL),
              let items = components.queryItems, !items.isEmpty else {
            return rawURL
        }
        var changed = false
        let redacted = items.map { item -> URLQueryItem in
            guard policy.keys.contains(item.name.lowercased()) else { return item }
            changed = true
            return URLQueryItem(name: item.name, value: RedactionPolicy.placeholder)
        }
        guard changed else { return rawURL }
        components.queryItems = redacted
        return components.string ?? rawURL
    }

    /// Masks sensitive values in a body that has already been decoded to text.
    /// JSON is handled structurally when it parses, and by pattern when it does not (e.g. truncated at 1 MB).
    static func redactBody(_ body: String, contentType: String, policy: RedactionPolicy) -> String {
        guard !policy.keys.isEmpty, !body.isEmpty else { return body }
        let lowerCT = contentType.lowercased()

        if lowerCT.contains("application/x-www-form-urlencoded") {
            return redactFormBody(body, policy: policy)
        }

        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let looksLikeJSON = lowerCT.contains("json") || trimmed.hasPrefix("{") || trimmed.hasPrefix("[")
        guard looksLikeJSON else { return body }

        if let data = body.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            var changed = false
            let redacted = redactJSONValue(object, policy: policy, changed: &changed)
            guard changed else { return body }
            if let out = try? JSONSerialization.data(withJSONObject: redacted, options: [.withoutEscapingSlashes]),
               let text = String(data: out, encoding: .utf8) {
                return text
            }
        }
        return redactJSONByPattern(body, policy: policy)
    }

    private static func redactJSONValue(_ value: Any, policy: RedactionPolicy, changed: inout Bool) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (key, child) in dict {
                if policy.keys.contains(key.lowercased()), !(child is NSNull) {
                    out[key] = RedactionPolicy.placeholder
                    changed = true
                } else {
                    out[key] = redactJSONValue(child, policy: policy, changed: &changed)
                }
            }
            return out
        }
        if let array = value as? [Any] {
            return array.map { redactJSONValue($0, policy: policy, changed: &changed) }
        }
        return value
    }

    /// Fallback for JSON that does not parse: masks `"key": "string"` and `"key": number|true|false`.
    private static func redactJSONByPattern(_ body: String, policy: RedactionPolicy) -> String {
        let names = policy.keys.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = #"("(?:"# + names + #")"\s*:\s*)("(?:[^"\\]|\\.)*"|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|true|false)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return body
        }
        let range = NSRange(body.startIndex..., in: body)
        return regex.stringByReplacingMatches(
            in: body,
            options: [],
            range: range,
            withTemplate: "$1\"\(RedactionPolicy.placeholder)\""
        )
    }

    private static func redactFormBody(_ body: String, policy: RedactionPolicy) -> String {
        var changed = false
        let pairs = body.split(separator: "&", omittingEmptySubsequences: false).map { pair -> String in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let rawName = String(parts[0])
            let name = (rawName.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? rawName).lowercased()
            guard parts.count == 2, policy.keys.contains(name) else { return String(pair) }
            changed = true
            return "\(rawName)=\(RedactionPolicy.placeholder)"
        }
        return changed ? pairs.joined(separator: "&") : body
    }
}

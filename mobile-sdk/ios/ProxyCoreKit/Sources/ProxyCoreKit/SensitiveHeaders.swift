import Foundation

/// Single source of truth for which headers the inspector treats as secrets.
/// Keep in sync with specs/02-api-contract.md §"Sensitive headers" (web: ui/src/utils/sensitiveHeaders.ts).
public enum SensitiveHeaders {
    public static let mask = "••••••••"
    /// Same placeholder the SDK writes at capture time, so reports read the same either way.
    public static let redacted = RedactionPolicy.placeholder

    private static let names: Set<String> = [
        "authorization",
        "proxy-authorization",
        "cookie",
        "set-cookie",
        "x-api-key",
        "x-auth-token",
        "x-access-token",
        "x-refresh-token",
        "x-csrf-token",
        "x-xsrf-token",
    ]

    /// Same fragments as the web pattern `(auth|token|cookie|session|secret|api[-_]?key|signature|csrf|xsrf)`.
    private static let fragments = [
        "auth", "token", "cookie", "session", "secret",
        "apikey", "api-key", "api_key", "signature", "csrf", "xsrf",
    ]

    /// Contain a fragment but carry no secret (challenges, pseudo-headers).
    private static let nonSensitiveNames: Set<String> = [
        "www-authenticate",
        "proxy-authenticate",
        ":authority",
    ]

    private static let authSchemes: Set<String> = ["bearer", "basic", "token", "digest", "jwt"]

    public static func isSensitive(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespaces).lowercased()
        if nonSensitiveNames.contains(lower) { return false }
        return names.contains(lower) || fragments.contains { lower.contains($0) }
    }

    /// The credential without its scheme ("Bearer abc" → "abc"), or nil when there is no scheme.
    public static func extractToken(_ value: String) -> String? {
        splitScheme(value)?.token
    }

    /// Masks a value but keeps the auth scheme so reports stay readable ("Bearer <redacted>").
    public static func redact(_ value: String, placeholder: String = redacted) -> String {
        guard let parts = splitScheme(value) else { return placeholder }
        return "\(parts.scheme) \(placeholder)"
    }

    private static func splitScheme(_ value: String) -> (scheme: String, token: String)? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let space = trimmed.firstIndex(where: { $0.isWhitespace }) else { return nil }
        let scheme = String(trimmed[..<space])
        let token = trimmed[space...].trimmingCharacters(in: .whitespaces)
        guard authSchemes.contains(scheme.lowercased()), !token.isEmpty else { return nil }
        return (scheme, token)
    }
}

/// Foundation folds repeated `Set-Cookie` lines into one comma-joined string, but `Expires=Wed, 04 Dec …`
/// also contains commas. Splits only on a comma that starts a new `name=` pair and rejoins with `\n`
/// (the contract's separator for multi-value `Set-Cookie`).
enum SetCookieSplitter {
    static func normalize(_ folded: String) -> String {
        var cookies: [String] = []
        for segment in folded.components(separatedBy: ",") {
            if cookies.isEmpty || !startsNewCookie(segment) {
                if cookies.isEmpty {
                    cookies.append(segment)
                } else {
                    cookies[cookies.count - 1] += "," + segment
                }
            } else {
                cookies.append(segment.trimmingCharacters(in: .whitespaces))
            }
        }
        return cookies.joined(separator: "\n")
    }

    /// `name=` where name has no `;`, `=` or whitespace (cookie-name per RFC 6265).
    private static func startsNewCookie(_ segment: String) -> Bool {
        let trimmed = segment.drop { $0 == " " || $0 == "\t" }
        guard let eq = trimmed.firstIndex(of: "="), eq != trimmed.startIndex else { return false }
        return !trimmed[..<eq].contains { $0 == ";" || $0.isWhitespace }
    }
}

import CryptoKit
import Foundation

/// Pairing between the SDK and one Desktop Hub (see specs/02-api-contract.md, "SDK pairing handshake").
///
/// The Hub shows its pairing key only in the QR / connect URL on the Desktop (`?pk=<key>`). The SDK stores
/// the key and never sends it: on every connection both sides prove they know it with HMAC-SHA256 over
/// two fresh nonces, and the SDK sends no device info or flows until the Hub has proven it first.
/// A host that merely advertises `_proxycore._tcp` on the LAN therefore receives nothing.
enum HubPairing {
    static let keyQueryName = "pk"
    static let clientNonceQueryName = "cnonce"
    static let defaultsKey = "com.proxycore.hubPairingKey"

    private static let hubLabel = "proxycore-hub"
    private static let sdkLabel = "proxycore-sdk"

    static var storedKey: String? {
        let value = UserDefaults.standard.string(forKey: defaultsKey)
        return (value?.isEmpty == false) ? value : nil
    }

    static func store(key: String) {
        UserDefaults.standard.set(key, forKey: defaultsKey)
    }

    static func clearStoredKey() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    /// Splits a pairing URL into the connect URL (without `pk`) and the key, if any.
    static func extractKey(from url: URL) -> (url: URL, key: String?) {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems, !items.isEmpty else {
            return (url, nil)
        }
        let key = items.first { $0.name == keyQueryName }?.value
        let rest = items.filter { $0.name != keyQueryName }
        components.queryItems = rest.isEmpty ? nil : rest
        let stripped = components.url ?? url
        return (stripped, (key?.isEmpty == false) ? key : nil)
    }

    /// Appends the client nonce to the WebSocket URL the SDK dials.
    static func handshakeURL(for url: URL, clientNonce: String) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = (components.queryItems ?? []).filter { $0.name != clientNonceQueryName && $0.name != keyQueryName }
        items.append(URLQueryItem(name: clientNonceQueryName, value: clientNonce))
        components.queryItems = items
        return components.url ?? url
    }

    static func makeNonce() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
    }

    static func hubProof(key: String, clientNonce: String, hubNonce: String) -> String {
        proof(label: hubLabel, key: key, clientNonce: clientNonce, hubNonce: hubNonce)
    }

    static func sdkProof(key: String, clientNonce: String, hubNonce: String) -> String {
        proof(label: sdkLabel, key: key, clientNonce: clientNonce, hubNonce: hubNonce)
    }

    /// Constant-time comparison of two hex proofs.
    static func proofsMatch(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    private static func proof(label: String, key: String, clientNonce: String, hubNonce: String) -> String {
        let symmetricKey = SymmetricKey(data: Data(key.utf8))
        let message = Data("\(label)|\(clientNonce)|\(hubNonce)".utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: symmetricKey)
        return mac.map { String(format: "%02x", $0) }.joined()
    }
}

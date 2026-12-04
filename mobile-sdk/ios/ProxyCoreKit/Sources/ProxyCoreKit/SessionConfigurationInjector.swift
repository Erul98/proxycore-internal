import Foundation
import ObjectiveC

/// Injects `ProxyCoreURLProtocol` into every `URLSessionConfiguration.default` / `.ephemeral`
/// handed out after `install()`, so sessions with their own configuration (Alamofire `Session`,
/// third-party SDKs) are captured without each one calling `ProxyCore.configure(sessionConfiguration:)`.
///
/// The swizzle is installed once and never removed; whether a request is actually intercepted is
/// decided at request time by `ProxyCoreURLProtocol.canInit(with:)`, which returns `false` while
/// ProxyCore is stopped. Sessions created before `install()` keep their original configuration.
enum SessionConfigurationInjector {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var installed = false

    static var isInstalled: Bool {
        lock.withLock { installed }
    }

    static func install() {
        let shouldInstall = lock.withLock { () -> Bool in
            guard !installed else { return false }
            installed = true
            return true
        }
        guard shouldInstall else { return }

        exchangeClassGetter(
            original: #selector(getter: URLSessionConfiguration.default),
            replacement: #selector(getter: URLSessionConfiguration.proxycore_default)
        )
        exchangeClassGetter(
            original: #selector(getter: URLSessionConfiguration.ephemeral),
            replacement: #selector(getter: URLSessionConfiguration.proxycore_ephemeral)
        )
    }

    /// Adds `ProxyCoreURLProtocol` at the front of `protocolClasses` if it is not there yet.
    static func inject(into configuration: URLSessionConfiguration) {
        var classes = configuration.protocolClasses ?? []
        guard !classes.contains(where: { $0 == ProxyCoreURLProtocol.self }) else { return }
        classes.insert(ProxyCoreURLProtocol.self, at: 0)
        configuration.protocolClasses = classes
    }

    /// Returns a configuration that never routes through `ProxyCoreURLProtocol`,
    /// for the SDK's own passthrough and WebSocket sessions.
    static func makeInternalConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.protocolClasses = (config.protocolClasses ?? []).filter { $0 != ProxyCoreURLProtocol.self }
        return config
    }

    private static func exchangeClassGetter(original: Selector, replacement: Selector) {
        guard let metaClass = object_getClass(URLSessionConfiguration.self),
              let originalMethod = class_getInstanceMethod(metaClass, original),
              let replacementMethod = class_getInstanceMethod(metaClass, replacement) else {
            return
        }
        method_exchangeImplementations(originalMethod, replacementMethod)
    }
}

extension URLSessionConfiguration {
    // After the exchange, calling `proxycore_default` runs the original `default` getter.
    @objc dynamic class var proxycore_default: URLSessionConfiguration {
        let config = self.proxycore_default
        SessionConfigurationInjector.inject(into: config)
        return config
    }

    @objc dynamic class var proxycore_ephemeral: URLSessionConfiguration {
        let config = self.proxycore_ephemeral
        SessionConfigurationInjector.inject(into: config)
        return config
    }
}

import Foundation
import Network

#if DEBUG
/// Discovers the ProxyCore Desktop Hub over LAN via `_proxycore._tcp` Bonjour/mDNS,
/// and supports manual QR fallback connection.
public final class DesktopDiscovery: @unchecked Sendable {
    public static let serviceType = "_proxycore._tcp"
    public static let defaultWSPort: UInt16 = 8081

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.company.proxycore.discovery")
    private var browser: NWBrowser?
    private var resolvedConnection: NWConnection?
    private let onHubDiscovered: @Sendable (URL) -> Void

    public init(onHubDiscovered: @escaping @Sendable (URL) -> Void) {
        self.onHubDiscovered = onHubDiscovered
    }

    public func start() {
        let params = NWParameters()
        params.includePeerToPeer = true
        let descriptor = NWBrowser.Descriptor.bonjour(type: Self.serviceType, domain: "local.")
        let nwBrowser = NWBrowser(for: descriptor, using: params)

        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            if let first = results.first {
                self.resolveEndpoint(first.endpoint, metadata: first.metadata)
            }
        }

        lock.withLock {
            self.browser = nwBrowser
        }
        nwBrowser.start(queue: queue)
    }

    /// Manual QR fallback override when LAN mDNS is blocked.
    public func connectManually(wsURL: URL) {
        stop()
        onHubDiscovered(wsURL)
    }

    public func stop() {
        let (b, conn) = lock.withLock { () -> (NWBrowser?, NWConnection?) in
            let oldB = self.browser
            let oldC = self.resolvedConnection
            self.browser = nil
            self.resolvedConnection = nil
            return (oldB, oldC)
        }
        b?.cancel()
        conn?.cancel()
    }

    private func resolveEndpoint(_ endpoint: NWEndpoint, metadata: NWBrowser.Result.Metadata) {
        var wsPortOverride: UInt16?
        if case let .bonjour(txtRecord) = metadata,
           let portEntry = txtRecord.getEntry(for: "ws_port"),
           case let .string(val) = portEntry,
           let parsed = UInt16(val) {
            wsPortOverride = parsed
        }

        let conn = NWConnection(to: endpoint, using: .tcp)
        lock.withLock {
            self.resolvedConnection?.cancel()
            self.resolvedConnection = conn
        }

        let capturedPort = wsPortOverride
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .ready = state {
                if let remoteEndpoint = conn.currentPath?.remoteEndpoint,
                   case let .hostPort(host, port) = remoteEndpoint {
                    let cleanHost = Self.formatHost(host)
                    let finalPort = capturedPort ?? port.rawValue
                    let urlString = "ws://\(cleanHost):\(finalPort)/ws/sdk-ingest"
                    if let url = URL(string: urlString) {
                        self.onHubDiscovered(url)
                    }
                }
                conn.cancel()
            }
        }
        conn.start(queue: queue)
    }

    private static func formatHost(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let addr):
            return "\(addr)".split(separator: "%").first.map(String.init) ?? "\(addr)"
        case .ipv6(let addr):
            let raw = "\(addr)".split(separator: "%").first.map(String.init) ?? "\(addr)"
            return "[\(raw)]"
        case .name(let hostname, _):
            return hostname
        @unknown default:
            return "127.0.0.1"
        }
    }
}
#endif

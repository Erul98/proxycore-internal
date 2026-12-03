import AppKit
import SwiftUI
import WebKit

/// Embeds the local ProxyCore Web Hub inside a `WKWebView` with download, external-link, and JS dialog support.
@MainActor
public struct HubWebView: NSViewRepresentable {
    public let url: URL
    public let reloadToken: UUID
    public let onLoadFailed: ((String) -> Void)?
    public let onLoadSucceeded: (() -> Void)?

    public init(
        url: URL,
        reloadToken: UUID,
        onLoadFailed: ((String) -> Void)? = nil,
        onLoadSucceeded: (() -> Void)? = nil
    ) {
        self.url = url
        self.reloadToken = reloadToken
        self.onLoadFailed = onLoadFailed
        self.onLoadSucceeded = onLoadSucceeded
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        let macAppFlagScript = WKUserScript(
            source: "window.__PROXYCORE_MAC_APP__ = true;",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        configuration.userContentController.addUserScript(macAppFlagScript)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.underPageBackgroundColor = NSColor(
            calibratedRed: 2.0 / 255.0,
            green: 6.0 / 255.0,
            blue: 23.0 / 255.0,
            alpha: 1.0
        )

        if #available(macOS 13.3, *) {
            webView.isInspectable = true
        }

        context.coordinator.webView = webView
        context.coordinator.onLoadFailed = onLoadFailed
        context.coordinator.onLoadSucceeded = onLoadSucceeded
        context.coordinator.lastLoadedURL = url
        context.coordinator.lastReloadToken = reloadToken
        context.coordinator.lastNavigationFailed = false
        webView.load(URLRequest(url: url))
        return webView
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.webView = webView
        context.coordinator.onLoadFailed = onLoadFailed
        context.coordinator.onLoadSucceeded = onLoadSucceeded

        if context.coordinator.lastLoadedURL != url {
            context.coordinator.lastLoadedURL = url
            context.coordinator.lastReloadToken = reloadToken
            context.coordinator.lastNavigationFailed = false
            webView.load(URLRequest(url: url))
        } else if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            if webView.url != nil && !context.coordinator.lastNavigationFailed {
                webView.reload()
            } else {
                context.coordinator.lastNavigationFailed = false
                webView.load(URLRequest(url: url))
            }
        }
    }

    @MainActor
    public final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        var lastLoadedURL: URL?
        var lastReloadToken: UUID?
        var lastNavigationFailed = false
        weak var webView: WKWebView?
        var onLoadFailed: ((String) -> Void)?
        var onLoadSucceeded: (() -> Void)?
        private var downloadDestinations: [ObjectIdentifier: URL] = [:]

        // MARK: - WKNavigationDelegate

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            lastNavigationFailed = false
            onLoadSucceeded?()
        }

        public func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation!,
            withError error: any Error
        ) {
            handleNavigationFailure(error)
        }

        public func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: any Error
        ) {
            handleNavigationFailure(error)
        }

        public func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            if navigationAction.shouldPerformDownload {
                return .download
            }

            guard let requestURL = navigationAction.request.url else {
                return .allow
            }

            if isCertificateDownloadPath(requestURL) {
                return .download
            }

            if navigationAction.targetFrame == nil {
                NSWorkspace.shared.open(requestURL)
                return .cancel
            }

            if let scheme = requestURL.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                if !isLoopbackHost(requestURL.host) {
                    NSWorkspace.shared.open(requestURL)
                    return .cancel
                }
            }

            return .allow
        }

        public func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse
        ) async -> WKNavigationResponsePolicy {
            if !navigationResponse.canShowMIMEType {
                return .download
            }

            if let httpResponse = navigationResponse.response as? HTTPURLResponse,
               let contentDisposition = httpResponse.value(forHTTPHeaderField: "Content-Disposition"),
               contentDisposition.localizedCaseInsensitiveContains("attachment")
            {
                return .download
            }

            return .allow
        }

        public func webView(
            _ webView: WKWebView,
            navigationAction: WKNavigationAction,
            didBecome download: WKDownload
        ) {
            download.delegate = self
        }

        public func webView(
            _ webView: WKWebView,
            navigationResponse: WKNavigationResponse,
            didBecome download: WKDownload
        ) {
            download.delegate = self
        }

        // MARK: - WKDownloadDelegate

        public func download(
            _ download: WKDownload,
            decideDestinationUsing response: URLResponse,
            suggestedFilename: String
        ) async -> URL? {
            let panel = NSSavePanel()
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = suggestedFilename.isEmpty ? "proxycore-ca.crt" : suggestedFilename

            let destination: URL?
            if let window = webView?.window {
                let panelResponse = await panel.beginSheetModal(for: window)
                destination = panelResponse == .OK ? panel.url : nil
            } else {
                let panelResponse = panel.runModal()
                destination = panelResponse == .OK ? panel.url : nil
            }

            if let destination {
                downloadDestinations[ObjectIdentifier(download)] = destination
            }
            return destination
        }

        public func downloadDidFinish(_ download: WKDownload) {
            if let destination = downloadDestinations.removeValue(forKey: ObjectIdentifier(download)) {
                NSWorkspace.shared.activateFileViewerSelecting([destination])
            }
        }

        public func download(
            _ download: WKDownload,
            didFailWithError error: any Error,
            resumeData: Data?
        ) {
            downloadDestinations.removeValue(forKey: ObjectIdentifier(download))
        }

        // MARK: - WKUIDelegate

        public func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
            }
            return nil
        }

        public func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo
        ) async {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = message
            alert.addButton(withTitle: "OK")

            if let window = webView.window {
                _ = await alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        }

        public func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo
        ) async -> Bool {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")

            if let window = webView.window {
                return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
            } else {
                return alert.runModal() == .alertFirstButtonReturn
            }
        }

        // MARK: - Helpers

        private func handleNavigationFailure(_ error: any Error) {
            if isCancelledOrPolicyInterruptedError(error) {
                return
            }
            lastNavigationFailed = true
            onLoadFailed?(error.localizedDescription)
        }

        private func isCancelledOrPolicyInterruptedError(_ error: any Error) -> Bool {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                return true
            }
            if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
                return true
            }
            return false
        }

        private func isLoopbackHost(_ host: String?) -> Bool {
            guard let normalized = host?.lowercased() else {
                return false
            }
            return normalized == "127.0.0.1" || normalized == "localhost" || normalized == "::1"
        }

        private func isCertificateDownloadPath(_ url: URL) -> Bool {
            url.path == "/api/cert" || url.path.hasPrefix("/api/cert/")
        }
    }
}

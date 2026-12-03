import AppKit
import SwiftUI

/// Root window content displaying the ProxyCore Hub loading, web, or failure state.
public struct ContentView: View {
    @ObservedObject public var engine: EngineProcessManager
    public let reloadToken: UUID

    @State private var pageErrorMessage: String?
    @State private var localReloadToken = UUID()
    @State private var didCopyLogs = false
    @State private var copyLogsResetTask: Task<Void, Never>?

    private static let backgroundColor = Color(
        red: 2.0 / 255.0,
        green: 6.0 / 255.0,
        blue: 23.0 / 255.0
    )

    public init(engine: EngineProcessManager, reloadToken: UUID) {
        self.engine = engine
        self.reloadToken = reloadToken
    }

    public var body: some View {
        ZStack {
            Self.backgroundColor
                .ignoresSafeArea()

            switch engine.state {
            case .starting:
                startingView
            case .running(let url, _):
                ZStack {
                    HubWebView(
                        url: url,
                        reloadToken: localReloadToken,
                        onLoadFailed: { message in
                            pageErrorMessage = message
                        },
                        onLoadSucceeded: {
                            pageErrorMessage = nil
                        }
                    )
                    .ignoresSafeArea()

                    if let errorMessage = pageErrorMessage {
                        webLoadErrorOverlay(message: errorMessage)
                    }
                }
            case .failed(let message, let logs):
                failedView(message: message, logs: logs)
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: reloadToken) { _ in
            pageErrorMessage = nil
            localReloadToken = UUID()
        }
        .onChange(of: engine.state) { _ in
            pageErrorMessage = nil
        }
    }

    private var startingView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)

            Text("Starting ProxyCore Hub...")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)

            Text("127.0.0.1:\(engine.currentHubPort)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(32)
    }

    private func failedView(message: String, logs: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.yellow)

                VStack(alignment: .leading, spacing: 4) {
                    Text("ProxyCore Hub Failed to Start")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)

                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            if !logs.isEmpty {
                ScrollView {
                    Text(logs)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .frame(maxWidth: 720, maxHeight: 280)
                .background(Color.black.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
            }

            HStack(spacing: 12) {
                if !logs.isEmpty {
                    Button {
                        copyToPasteboard(logs)
                        triggerCopyLogsFeedback()
                    } label: {
                        if didCopyLogs {
                            Label("Copied!", systemImage: "checkmark")
                        } else {
                            Text("Copy Logs")
                        }
                    }
                }

                Button("Retry") {
                    engine.restart()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(32)
        .frame(maxWidth: 760)
    }

    private func webLoadErrorOverlay(message: String) -> some View {
        ZStack {
            Self.backgroundColor.opacity(0.96)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.yellow)

                VStack(spacing: 6) {
                    Text("Unable to Load ProxyCore Hub")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)

                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .frame(maxWidth: 460)
                }

                HStack(spacing: 12) {
                    Button("Reload UI") {
                        pageErrorMessage = nil
                        localReloadToken = UUID()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Restart Engine") {
                        pageErrorMessage = nil
                        engine.restart()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(32)
        }
    }

    private func triggerCopyLogsFeedback() {
        didCopyLogs = true
        copyLogsResetTask?.cancel()
        copyLogsResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            didCopyLogs = false
        }
    }

    private func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

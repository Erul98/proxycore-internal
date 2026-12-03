import AppKit
import SwiftUI

/// Application delegate responsible for cleanly stopping the bundled engine on app termination.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var engine: EngineProcessManager?

    func applicationWillTerminate(_ notification: Notification) {
        engine?.stop()
    }
}

/// Entry point for the ProxyCore macOS desktop application.
@main
struct ProxyCoreMacApp: App {
    @StateObject private var engine = EngineProcessManager()
    @State private var reloadToken = UUID()
    @State private var didCopyWSURL = false
    @State private var copyWSURLResetTask: Task<Void, Never>?
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("ProxyCore Hub", id: "main") {
            ContentView(engine: engine, reloadToken: reloadToken)
                .frame(minWidth: 960, minHeight: 640)
                .onAppear {
                    appDelegate.engine = engine
                    engine.start()
                }
        }
        .defaultSize(width: 1280, height: 840)
        .commands {
            CommandMenu("Hub") {
                Button("Reload UI") {
                    reloadToken = UUID()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Restart Hub Engine") {
                    engine.restart()
                }
            }
        }

        MenuBarExtra("ProxyCore", systemImage: "network") {
            menuStatusSection

            Divider()

            Button(didCopyWSURL ? "Copied WS URL ✓" : "Copy SDK WS URL") {
                if case .running(_, let info) = engine.state {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(info.wsUrl, forType: .string)
                    triggerCopyWSURLFeedback()
                }
            }
            .disabled(!isRunning)

            Button("Open ProxyCore Window") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }

            Button("Open in Default Browser") {
                if case .running(let url, _) = engine.state {
                    NSWorkspace.shared.open(url)
                }
            }
            .disabled(!isRunning)

            Button("Restart Hub Engine") {
                engine.restart()
            }

            Divider()

            Button("Quit ProxyCore") {
                NSApp.terminate(nil)
            }
        }
    }

    @ViewBuilder
    private var menuStatusSection: some View {
        switch engine.state {
        case .running(_, let info):
            Text("Running • \(info.lanIp):\(engine.currentHubPort)")
            if info.sandboxed == true {
                Label("Sandboxed", systemImage: "lock.shield")
            }
        case .starting:
            Text("Starting...")
        case .failed:
            Text("Stopped")
        }
    }

    private var isRunning: Bool {
        if case .running = engine.state {
            return true
        }
        return false
    }

    private func triggerCopyWSURLFeedback() {
        didCopyWSURL = true
        copyWSURLResetTask?.cancel()
        copyWSURLResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            didCopyWSURL = false
        }
    }
}

import SwiftUI
import ProxyCoreKit

private final class DemoAPIClient: Sendable {
    static let shared = DemoAPIClient()

    let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        ProxyCore.configure(sessionConfiguration: config)
        self.session = URLSession(configuration: config)
    }
}

struct ContentView: View {
    @State private var hubStatus: String = ProxyCore.shared.connectionStatus
    @State private var rulesCount: Int = ProxyCore.shared.activeRules.count
    @State private var manualWSURL: String = "ws://127.0.0.1:8081/ws/sdk-ingest"
    @State private var flows: [TrafficFlow] = ProxyCore.shared.capturedFlows
    @State private var observerToken: UUID?
    @State private var isInspectorPresented = false
    @State private var lastActionMessage: String = "Ready"
    @State private var didAutoConnect = false

    private let timer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationView {
            List {
                Section("Desktop Hub Connection") {
                    HStack {
                        Circle()
                            .fill(hubStatus.hasPrefix("Connected") ? Color.green : Color.orange)
                            .frame(width: 10, height: 10)
                        Text(hubStatus)
                            .font(.subheadline.monospaced())
                        Spacer()
                        Text("\(rulesCount) rules")
                            .font(.caption.monospaced())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.cyan.opacity(0.15))
                            .foregroundColor(.cyan)
                            .cornerRadius(6)
                    }

                    HStack(spacing: 8) {
                        TextField("ws://127.0.0.1:8081/ws/sdk-ingest", text: $manualWSURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)

                        Button("Connect") {
                            connectToHub()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    Text(lastActionMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section("Test API Calls (Zero-Cert)") {
                    Button {
                        triggerRequest(
                            title: "Hub System Info",
                            method: "GET",
                            urlString: "http://127.0.0.1:8081/api/system/info"
                        )
                    } label: {
                        Label("GET 200 — Hub System Info", systemImage: "desktopcomputer")
                    }

                    Button {
                        triggerRequest(
                            title: "Public HTTPS Post",
                            method: "GET",
                            urlString: "https://jsonplaceholder.typicode.com/posts/1"
                        )
                    } label: {
                        Label("GET 200 — Public HTTPS Post", systemImage: "globe")
                    }

                    Button {
                        let json = #"{"product":"ProxyCore Pro","qty":2,"source":"ios-demo"}"#
                        triggerRequest(
                            title: "Create Order JSON",
                            method: "POST",
                            urlString: "https://jsonplaceholder.typicode.com/posts",
                            body: Data(json.utf8)
                        )
                    } label: {
                        Label("POST 201 — Create Order JSON", systemImage: "paperplane")
                    }

                    Button {
                        triggerRequest(
                            title: "Error 404 (Handoff Test)",
                            method: "GET",
                            urlString: "http://127.0.0.1:8081/api/demo-not-found"
                        )
                    } label: {
                        Label("GET 404 — Error (Test Handoff)", systemImage: "exclamationmark.triangle")
                            .foregroundColor(.orange)
                    }

                    Button {
                        triggerRequest(
                            title: "Staging Checkout (Map Local)",
                            method: "GET",
                            urlString: "https://api.staging.internal/v2/checkout"
                        )
                    } label: {
                        Label("GET — Checkout (Test Map Local)", systemImage: "bolt.shield")
                            .foregroundColor(.purple)
                    }
                }

                Section("SDK Quick Inspector") {
                    Button {
                        isInspectorPresented = true
                    } label: {
                        Label("Open ProxyCore Inspector (Shake ⌘⌃Z)", systemImage: "waveform.path.ecg")
                            .font(.body.weight(.semibold))
                    }
                }

                Section("Recent Requests (\(flows.count))") {
                    if flows.isEmpty {
                        Text("No requests captured yet. Tap any API test button above.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(flows.reversed()) { flow in
                            HStack(spacing: 10) {
                                Text("\(flow.status)")
                                    .font(.caption.monospaced().bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(statusColor(flow.status).opacity(0.18))
                                    .foregroundColor(statusColor(flow.status))
                                    .cornerRadius(4)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(flow.method)
                                            .font(.caption.monospaced().bold())
                                        Text(flow.host)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                        if flow.isMocked {
                                            Text("MOCK")
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(Color.purple.opacity(0.2))
                                                .foregroundColor(.purple)
                                                .cornerRadius(3)
                                        }
                                    }
                                    Text(flow.path)
                                        .font(.caption2.monospaced())
                                        .lineLimit(1)
                                }

                                Spacer()

                                VStack(alignment: .trailing, spacing: 4) {
                                    Text("\(flow.durationMs)ms")
                                        .font(.caption2.monospaced())
                                        .foregroundColor(.secondary)

                                    Button("Send") {
                                        ProxyCore.shared.sendFlowToDesktop(flow)
                                        lastActionMessage = "Sent \(flow.method) \(flow.path) to Desktop"
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("ProxyCore Demo")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Clear") {
                        ProxyCore.shared.clearLocalFlows()
                    }
                }
            }
            #if DEBUG
            .sheet(isPresented: $isInspectorPresented) {
                InspectorSheetView()
            }
            #endif
        }
        .onAppear {
            observerToken = ProxyCore.shared.addFlowObserver { updated in
                Task { @MainActor in
                    self.flows = updated
                }
            }
            refreshStatus()

            #if targetEnvironment(simulator)
            if !didAutoConnect {
                didAutoConnect = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    if !ProxyCore.shared.connectionStatus.hasPrefix("Connected") {
                        connectToHub()
                    }
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    triggerRequest(
                        title: "Initial Ping",
                        method: "GET",
                        urlString: "http://127.0.0.1:8081/api/system/info"
                    )
                }
            }
            #endif
        }
        .onDisappear {
            if let token = observerToken {
                ProxyCore.shared.removeFlowObserver(token)
                observerToken = nil
            }
        }
        .onReceive(timer) { _ in
            refreshStatus()
        }
    }

    private func refreshStatus() {
        hubStatus = ProxyCore.shared.connectionStatus
        rulesCount = ProxyCore.shared.activeRules.count
    }

    private func connectToHub() {
        let trimmed = manualWSURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            lastActionMessage = "Invalid WebSocket URL"
            return
        }
        ProxyCore.connectManually(wsURL: url)
        lastActionMessage = "Connecting to \(trimmed)..."
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            refreshStatus()
        }
    }

    private func triggerRequest(title: String, method: String, urlString: String, body: Data? = nil) {
        guard let url = URL(string: urlString) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 10
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        lastActionMessage = "Sending \(method) \(title)..."
        Task {
            do {
                let (data, resp) = try await DemoAPIClient.shared.session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                await MainActor.run {
                    lastActionMessage = "\(title) -> HTTP \(code) (\(data.count)B)"
                    refreshStatus()
                }
            } catch {
                await MainActor.run {
                    lastActionMessage = "\(title) error: \(error.localizedDescription)"
                    refreshStatus()
                }
            }
        }
    }

    private func statusColor(_ status: Int) -> Color {
        switch status {
        case 200..<300: return .green
        case 300..<400: return .blue
        case 400..<500: return .orange
        case 500..<600: return .red
        default: return .gray
        }
    }
}

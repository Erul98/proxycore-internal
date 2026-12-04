#if DEBUG
import CoreFoundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
#if canImport(UIKit) && canImport(AVFoundation)
import AVFoundation
#endif

private enum FlowQuickFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case errors = "Errors"
    case mocked = "Mocked"
    case get = "GET"
    case post = "POST"

    var id: String { rawValue }

    func matches(_ flow: TrafficFlow) -> Bool {
        switch self {
        case .all:
            return true
        case .errors:
            return flow.status == 0 || flow.status >= 400
        case .mocked:
            return flow.isMocked
        case .get:
            return flow.method.uppercased() == "GET"
        case .post:
            return flow.method.uppercased() == "POST"
        }
    }
}

@MainActor
public struct InspectorSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var flows: [TrafficFlow] = ProxyCore.shared.capturedFlows
    @State private var searchText: String = ""
    @State private var selectedFilter: FlowQuickFilter = .all
    @State private var manualURL: String = ""
    @State private var statusText: String = ProxyCore.shared.connectionStatus
    @State private var isManualMode: Bool = ProxyCore.shared.isUsingManualHub
    @State private var connectionError: String?
    @State private var connectionNotice: String?
    @State private var isHubBarExpanded: Bool = false
    @State private var showClearConfirm: Bool = false
    @State private var observerToken: UUID?
    @State private var statusObserverToken: UUID?
    @State private var noticeTask: Task<Void, Never>?
    @FocusState private var isURLFieldFocused: Bool
    /// Sheet-scoped so one reveal covers request + response of every flow; resets when the sheet closes.
    @State private var revealSecrets = false
    #if canImport(UIKit) && canImport(AVFoundation)
    @State private var showQRScanner = false
    @State private var showCameraUnavailableAlert = false
    @State private var cameraAlertMessage = ""
    #endif

    public init() {}

    private var filteredFlows: [TrafficFlow] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let reversed = flows.reversed()
        return reversed.filter { flow in
            guard selectedFilter.matches(flow) else { return false }
            guard !q.isEmpty else { return true }
            let statusDisplay = flow.status == 0 ? "err 0" : String(flow.status)
            return flow.url.lowercased().contains(q)
                || flow.method.lowercased().contains(q)
                || statusDisplay.contains(q)
        }
    }

    private func count(for filter: FlowQuickFilter) -> Int {
        if filter == .all { return flows.count }
        return flows.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
    }

    public var body: some View {
        navigationContainer
            .onAppear {
                statusText = ProxyCore.shared.connectionStatus
                isManualMode = ProxyCore.shared.isUsingManualHub
                if manualURL.isEmpty, let saved = ProxyCore.shared.savedManualURLString {
                    manualURL = saved
                }
                if observerToken == nil {
                    observerToken = ProxyCore.shared.addFlowObserver { updated in
                        Task { @MainActor in
                            self.flows = updated
                        }
                    }
                }
                if statusObserverToken == nil {
                    statusObserverToken = ProxyCore.shared.addStatusObserver { newStatus in
                        Task { @MainActor in
                            self.statusText = newStatus
                            self.isManualMode = ProxyCore.shared.isUsingManualHub
                            if newStatus.hasPrefix("Connected"), !self.isURLFieldFocused {
                                self.isHubBarExpanded = false
                            }
                        }
                    }
                }
            }
            .onDisappear {
                noticeTask?.cancel()
                noticeTask = nil
                if let token = observerToken {
                    ProxyCore.shared.removeFlowObserver(token)
                    observerToken = nil
                }
                if let token = statusObserverToken {
                    ProxyCore.shared.removeStatusObserver(token)
                    statusObserverToken = nil
                }
            }
    }

    @ViewBuilder
    private var navigationContainer: some View {
        let nav = NavigationView {
            inspectorContent
        }
        #if canImport(UIKit)
        nav.navigationViewStyle(.stack)
        #else
        nav
        #endif
    }

    private var inspectorContent: some View {
        VStack(spacing: 0) {
            hubConnectionBar
            quickFilterBar
            Divider()
            flowsListSection
        }
        .navigationTitle("ProxyCore Inspector")
        #if canImport(UIKit)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .searchable(text: $searchText, prompt: "Filter URL, method, status")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    showClearConfirm = true
                } label: {
                    Image(systemName: "trash")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(flows.isEmpty)
                .accessibilityLabel("Clear captured requests")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    dismiss()
                } label: {
                    Text("Done")
                        .fontWeight(.semibold)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
        }
        .confirmationDialog(
            "Clear \(flows.count) captured requests?",
            isPresented: $showClearConfirm,
            titleVisibility: .visible
        ) {
            Button("Clear All Requests", role: .destructive) {
                ProxyCore.shared.clearLocalFlows()
            }
            Button("Cancel", role: .cancel) {}
        }
        #if canImport(UIKit) && canImport(AVFoundation)
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheetView { scannedURL in
                let raw = scannedURL.absoluteString
                manualURL = raw
                connectManualHub(rawInput: raw)
                showQRScanner = false
            }
        }
        .alert("Camera Unavailable", isPresented: $showCameraUnavailableAlert) {
            Button("Paste & Connect from Clipboard") {
                pasteAndConnectFromClipboard()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(cameraAlertMessage)
        }
        #endif
    }

    @ViewBuilder
    private var flowsListSection: some View {
        if flows.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 38))
                    .foregroundColor(.secondary)
                Text("No Requests Captured")
                    .font(.headline)
                    .foregroundColor(.primary)
                Text("Use the app normally to capture HTTP/HTTPS requests")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        } else if filteredFlows.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 36))
                    .foregroundColor(.secondary)
                Text("No Matching Flows")
                    .font(.headline)
                    .foregroundColor(.primary)
                Text("Try adjusting your search query or quick filter.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Button {
                    searchText = ""
                    selectedFilter = .all
                } label: {
                    Text("Clear Filters")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        } else {
            List(filteredFlows) { flow in
                NavigationLink {
                    FlowDetailView(
                        flow: flow,
                        isHubConnected: statusText.hasPrefix("Connected"),
                        revealSecrets: $revealSecrets
                    )
                } label: {
                    flowRow(flow)
                }
            }
            .listStyle(.plain)
        }
    }

    private func flowRow(_ flow: TrafficFlow) -> some View {
        let statusLabel = flow.status == 0 ? "ERR" : "\(flow.status)"
        let timeLabel = FlowTimestampFormatter.formatShortTime(milliseconds: Double(flow.timestamp))

        return HStack(spacing: 10) {
            Text(statusLabel)
                .font(.caption.monospaced().bold())
                .monospacedDigit()
                .frame(minWidth: 40)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(statusColor(flow.status).opacity(0.18))
                .foregroundColor(statusColor(flow.status))
                .cornerRadius(4)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(flow.method)
                        .font(.caption.monospaced().bold())
                        .foregroundColor(.primary)
                    Text(flow.host)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    if flow.isMocked {
                        Text("MOCK")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.18))
                            .foregroundColor(.orange)
                            .cornerRadius(4)
                    }
                }
                Text(flow.path)
                    .font(.caption2.monospaced())
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(flow.durationMs)ms")
                    .font(.caption2.monospaced())
                    .monospacedDigit()
                    .foregroundColor(.secondary)
                Text(timeLabel)
                    .font(.caption2.monospaced())
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(flow.method) \(flow.host)\(flow.path), status \(flow.status == 0 ? "error" : "\(flow.status)"), \(flow.durationMs) milliseconds\(flow.isMocked ? ", mocked" : "")"
        )
    }

    private var quickFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(FlowQuickFilter.allCases) { filter in
                    let isSelected = selectedFilter == filter
                    let itemCount = count(for: filter)
                    Button {
                        selectedFilter = filter
                    } label: {
                        Text("\(filter.rawValue) (\(itemCount))")
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .monospacedDigit()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                isSelected
                                    ? Color.accentColor
                                    : semanticSubtleBackground
                            )
                            .foregroundColor(isSelected ? .white : .primary)
                            .clipShape(Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(filter.rawValue), \(itemCount) requests")
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }
            .padding(.horizontal, 12)
        }
        .background(semanticCardBackground.opacity(0.45))
    }

    private var hubConnectionBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isHubBarExpanded.toggle()
                        if isHubBarExpanded {
                            isURLFieldFocused = true
                        } else {
                            isURLFieldFocused = false
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(hubIndicatorColor(for: statusText))
                            .frame(width: 8, height: 8)
                        Text(statusText)
                            .font(.caption.monospaced())
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        if !statusText.hasPrefix("Connected"), !isHubBarExpanded {
                            Text("Manual / QR")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.14))
                                .foregroundColor(.accentColor)
                                .clipShape(Capsule())
                        }
                        Spacer(minLength: 4)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hub connection status: \(statusText)")
                .accessibilityHint(isHubBarExpanded ? "Collapse manual hub connection bar" : "Expand to enter hub URL manually")

                #if canImport(UIKit) && canImport(AVFoundation)
                Button {
                    handleQRAction()
                } label: {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.body)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundColor(.accentColor)
                .accessibilityLabel("Scan QR or Paste Hub URL")
                #endif

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isHubBarExpanded.toggle()
                        isURLFieldFocused = isHubBarExpanded
                    }
                } label: {
                    Image(systemName: isHubBarExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isHubBarExpanded ? "Collapse Hub URL editor" : "Expand Hub URL editor")
            }

            if isHubBarExpanded {
                HStack(spacing: 8) {
                    manualURLTextField

                    Button {
                        connectManualHub(rawInput: manualURL)
                    } label: {
                        Text("Connect")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    if isManualMode {
                        Button {
                            ProxyCore.shared.resetToAutoDiscovery()
                            isManualMode = ProxyCore.shared.isUsingManualHub
                            statusText = ProxyCore.shared.connectionStatus
                            connectionError = nil
                            isURLFieldFocused = false
                            showConnectionNotice("Switched to Auto (mDNS)")
                        } label: {
                            Text("Auto")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel("Auto mDNS Discovery")
                    }
                }
                .padding(.bottom, 4)
            }

            if let connectionError {
                Text(connectionError)
                    .font(.caption2)
                    .foregroundColor(.red)
                    .padding(.bottom, 4)
            } else if let connectionNotice {
                Text(connectionNotice)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.green)
                    .padding(.bottom, 4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
        .background(semanticCardBackground)
    }

    @ViewBuilder
    private var manualURLTextField: some View {
        let field = TextField("192.168.1.10:8081 or ws://...", text: $manualURL)
            .textFieldStyle(.roundedBorder)
            .font(.caption.monospaced())
            .autocorrectionDisabled()
            .focused($isURLFieldFocused)
            .submitLabel(.go)
            .onSubmit {
                connectManualHub(rawInput: manualURL)
            }
            .onChange(of: isURLFieldFocused) { focused in
                if focused && !isHubBarExpanded {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isHubBarExpanded = true
                    }
                }
            }
        #if canImport(UIKit)
        field
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
        #else
        field
        #endif
    }

    private func connectManualHub(rawInput: String) {
        if let url = ProxyCore.shared.connectToHub(rawInput: rawInput) {
            manualURL = url.absoluteString
            isManualMode = true
            connectionError = nil
            isURLFieldFocused = false
            triggerLightHaptic()
            withAnimation(.easeInOut(duration: 0.2)) {
                isHubBarExpanded = false
            }
            showConnectionNotice("Connecting to \(url.host ?? url.absoluteString)…")
        } else {
            connectionNotice = nil
            connectionError = "Invalid ws://, wss://, or host:port URL"
            withAnimation(.easeInOut(duration: 0.2)) {
                isHubBarExpanded = true
            }
        }
    }

    private func showConnectionNotice(_ message: String) {
        noticeTask?.cancel()
        connectionNotice = message
        noticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            connectionNotice = nil
        }
    }

    #if canImport(UIKit) && canImport(AVFoundation)
    private func handleQRAction() {
        if QRScannerAvailability.canScan {
            showQRScanner = true
            return
        }

        let reason = QRScannerAvailability.unavailableReason ?? "Camera unavailable"
        cameraAlertMessage = "\(reason)\n\nCopy a ws:// or wss:// Hub URL (or IP:port) to your clipboard, then tap Paste & Connect from Clipboard."
        showCameraUnavailableAlert = true
    }

    private func pasteAndConnectFromClipboard() {
        let raw = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else {
            connectionNotice = nil
            connectionError = "Clipboard is empty. Enter a Hub URL or IP:port."
            withAnimation(.easeInOut(duration: 0.2)) {
                isHubBarExpanded = true
            }
            return
        }
        if let connected = ProxyCore.shared.connectToHub(rawInput: raw) {
            manualURL = connected.absoluteString
            isManualMode = ProxyCore.shared.isUsingManualHub
            connectionError = nil
            isURLFieldFocused = false
            triggerLightHaptic()
            withAnimation(.easeInOut(duration: 0.2)) {
                isHubBarExpanded = false
            }
            showConnectionNotice("Connecting to \(connected.host ?? connected.absoluteString)…")
        } else {
            manualURL = raw
            connectionNotice = nil
            connectionError = "Clipboard text is not a valid ws://, wss://, or host:port URL."
            withAnimation(.easeInOut(duration: 0.2)) {
                isHubBarExpanded = true
            }
        }
    }
    #endif

    private func hubIndicatorColor(for status: String) -> Color {
        if status.hasPrefix("Connected") {
            return .green
        }
        if status.hasPrefix("Connecting") || status.hasPrefix("Reconnecting") {
            return .orange
        }
        if status.hasPrefix("Searching") {
            return .cyan
        }
        return .gray
    }
}

private enum FlowDetailTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case request = "Request"
    case response = "Response"

    var id: String { rawValue }
}

@MainActor
private struct FlowDetailView: View {
    let flow: TrafficFlow
    let isHubConnected: Bool
    @Binding var revealSecrets: Bool

    @State private var selectedTab: FlowDetailTab = .overview
    @State private var sentFeedback = false
    @State private var copiedCURLFeedback = false
    @State private var copiedJiraFeedback = false
    @State private var sentFeedbackTask: Task<Void, Never>?
    @State private var curlFeedbackTask: Task<Void, Never>?
    @State private var jiraFeedbackTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 12) {
            actionBar
                .padding(.horizontal)

            Picker("Detail Section", selection: $selectedTab) {
                ForEach(FlowDetailTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .overview:
                        FlowOverviewTab(flow: flow)
                    case .request:
                        FlowMessageTab(
                            headersTitle: "Request Headers",
                            headers: flow.request.headers,
                            bodyTitle: "Request Body",
                            bodyText: flow.request.body,
                            sizeBytes: Int(flow.request.sizeBytes),
                            revealSecrets: $revealSecrets
                        )
                    case .response:
                        FlowMessageTab(
                            headersTitle: "Response Headers",
                            headers: flow.response.headers,
                            bodyTitle: "Response Body",
                            bodyText: flow.response.body,
                            sizeBytes: Int(flow.response.sizeBytes),
                            revealSecrets: $revealSecrets
                        )
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 16)
            }
        }
        .padding(.top, 8)
        .navigationTitle("\(flow.method) \(flow.status == 0 ? "ERR" : "\(flow.status)")")
        #if canImport(UIKit)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onDisappear {
            sentFeedbackTask?.cancel()
            curlFeedbackTask?.cancel()
            jiraFeedbackTask?.cancel()
        }
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            Button {
                ProxyCore.shared.sendFlowToDesktop(flow)
                triggerLightHaptic()
                triggerFeedback($sentFeedback, taskStore: $sentFeedbackTask)
            } label: {
                Label(sentFeedback ? "Sent!" : "Desktop", systemImage: sentFeedback ? "checkmark" : "paperplane.fill")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderedProminent)
            .disabled(!isHubConnected)
            .opacity(isHubConnected ? 1.0 : 0.55)
            .accessibilityHint(isHubConnected ? "Sends this flow to ProxyCore Desktop Hub" : "Connect to Desktop Hub to send")

            Button {
                copyToClipboard(flow.formatCURL())
                triggerLightHaptic()
                triggerFeedback($copiedCURLFeedback, taskStore: $curlFeedbackTask)
            } label: {
                Label(copiedCURLFeedback ? "Copied!" : "Copy cURL", systemImage: copiedCURLFeedback ? "checkmark" : "terminal")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)

            Button {
                copyToClipboard(flow.formatJiraMarkdown())
                triggerLightHaptic()
                triggerFeedback($copiedJiraFeedback, taskStore: $jiraFeedbackTask)
            } label: {
                Label(copiedJiraFeedback ? "Copied!" : "Copy Jira", systemImage: copiedJiraFeedback ? "checkmark" : "ladybug.fill")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .contextMenu {
                Button {
                    copyToClipboard(flow.formatJiraMarkdown(includeSecrets: true))
                    triggerLightHaptic()
                    triggerFeedback($copiedJiraFeedback, taskStore: $jiraFeedbackTask)
                } label: {
                    Label("Copy Jira with secrets", systemImage: "key")
                }
            }
            .accessibilityHint("Tokens and cookies are redacted. Long-press to include them.")
        }
    }

    private func triggerFeedback(_ flag: Binding<Bool>, taskStore: Binding<Task<Void, Never>?>) {
        taskStore.wrappedValue?.cancel()
        flag.wrappedValue = true
        taskStore.wrappedValue = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            flag.wrappedValue = false
        }
    }
}

@MainActor
private struct FlowOverviewTab: View {
    let flow: TrafficFlow
    @State private var copiedURL = false
    @State private var copiedParamIndex: Int?
    @State private var urlCopyTask: Task<Void, Never>?
    @State private var paramCopyTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            metadataCard
            urlCard
            queryParametersCard
        }
        .onDisappear {
            urlCopyTask?.cancel()
            paramCopyTask?.cancel()
        }
    }

    private var metadataCard: some View {
        let statusDisplay = flow.status == 0 ? "ERR" : "\(flow.status)"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(flow.method)
                    .font(.caption.monospaced().bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.blue.opacity(0.16))
                    .foregroundColor(.blue)
                    .cornerRadius(6)

                Text(statusDisplay)
                    .font(.caption.monospaced().bold())
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(statusColor(flow.status).opacity(0.18))
                    .foregroundColor(statusColor(flow.status))
                    .cornerRadius(6)

                if flow.isMocked {
                    Label("MOCKED", systemImage: "tag.fill")
                        .font(.caption2.bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.18))
                        .foregroundColor(.orange)
                        .cornerRadius(6)
                }

                Spacer()

                Text("\(flow.durationMs) ms")
                    .font(.caption.monospaced().weight(.semibold))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }

            Divider()

            metadataRow(label: "Timestamp", value: FlowTimestampFormatter.format(milliseconds: Double(flow.timestamp)))
            metadataRow(label: "Request Size", value: formatByteSize(Int(flow.request.sizeBytes)))
            metadataRow(label: "Response Size", value: formatByteSize(Int(flow.response.sizeBytes)))
            if flow.isMocked {
                metadataRow(label: "Mock Rule", value: "Matched local mock rule")
            }
        }
        .padding(12)
        .background(semanticCardBackground)
        .cornerRadius(10)
    }

    private func metadataRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospaced())
                .foregroundColor(.primary)
                .multilineTextAlignment(.trailing)
        }
    }

    private var urlCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Full URL")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    copyToClipboard(flow.url)
                    triggerLightHaptic()
                    urlCopyTask?.cancel()
                    copiedURL = true
                    urlCopyTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        guard !Task.isCancelled else { return }
                        copiedURL = false
                    }
                } label: {
                    Label(copiedURL ? "Copied!" : "Copy URL", systemImage: copiedURL ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Text(flow.url)
                .font(.caption.monospaced())
                .foregroundColor(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(semanticCardBackground)
                .cornerRadius(8)
        }
    }

    private var queryParametersCard: some View {
        let params = flow.queryParameters
        return VStack(alignment: .leading, spacing: 8) {
            Text("Query Parameters (\(params.count))")
                .font(.subheadline.weight(.semibold))

            if params.isEmpty {
                Text("No query parameters")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(semanticCardBackground)
                    .cornerRadius(8)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(params.enumerated()), id: \.offset) { index, param in
                        Button {
                            copyToClipboard("\(param.name)=\(param.value)")
                            triggerLightHaptic()
                            paramCopyTask?.cancel()
                            copiedParamIndex = index
                            paramCopyTask = Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                guard !Task.isCancelled else { return }
                                if copiedParamIndex == index {
                                    copiedParamIndex = nil
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(param.name)
                                        .font(.caption.monospaced().weight(.semibold))
                                        .foregroundColor(.primary)
                                    Spacer()
                                    if copiedParamIndex == index {
                                        Text("Copied")
                                            .font(.caption2.bold())
                                            .foregroundColor(.green)
                                    } else {
                                        Image(systemName: "doc.on.doc")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                Text(param.value.isEmpty ? "(empty)" : param.value)
                                    .font(.caption.monospaced())
                                    .foregroundColor(.secondary)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Query parameter \(param.name), value \(param.value)")
                        .accessibilityHint("Tap to copy query parameter")

                        if index < params.count - 1 {
                            Divider()
                        }
                    }
                }
                .background(semanticCardBackground)
                .cornerRadius(8)
            }
        }
    }
}

@MainActor
private struct FlowMessageTab: View {
    let headersTitle: String
    let headers: [String: String]
    let bodyTitle: String
    let bodyText: String
    let sizeBytes: Int
    @Binding var revealSecrets: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HeadersView(
                title: headersTitle,
                headers: headers,
                onCopy: copyToClipboard,
                revealSensitive: $revealSecrets
            )
            Divider()
            BodySectionView(title: bodyTitle, bodyText: bodyText, sizeBytes: sizeBytes, onCopy: copyToClipboard)
        }
    }
}

@MainActor
private struct HeadersView: View {
    let title: String
    let headers: [String: String]
    let onCopy: @MainActor (String) -> Void
    @Binding var revealSensitive: Bool

    @State private var isExpanded = true
    @State private var copiedAll = false
    @State private var copiedKey: String?
    @State private var copyAllTask: Task<Void, Never>?
    @State private var copyRowTask: Task<Void, Never>?

    private var sortedKeys: [String] {
        headers.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var hasSensitiveHeaders: Bool {
        headers.keys.contains { SensitiveHeaders.isSensitive($0) }
    }

    private func isSensitive(_ key: String) -> Bool {
        SensitiveHeaders.isSensitive(key)
    }

    private func displayedValue(for key: String) -> String {
        let raw = headers[key] ?? ""
        if isSensitive(key) && !revealSensitive {
            return SensitiveHeaders.mask
        }
        return raw
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.secondary)
                        Text("\(title) (\(headers.count))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                if !headers.isEmpty && hasSensitiveHeaders {
                    Button {
                        revealSensitive.toggle()
                    } label: {
                        Image(systemName: revealSensitive ? "eye.slash" : "eye")
                            .font(.caption.weight(.medium))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel(revealSensitive ? "Hide sensitive headers" : "Show sensitive headers")
                }

                if !headers.isEmpty {
                    Button {
                        // Copy always yields raw values: masking guards the screen, not the clipboard.
                        let formatted = sortedKeys
                            .map { "\($0): \(headers[$0] ?? "")" }
                            .joined(separator: "\n")
                        onCopy(formatted)
                        triggerLightHaptic()
                        copyAllTask?.cancel()
                        copiedAll = true
                        copyAllTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_800_000_000)
                            guard !Task.isCancelled else { return }
                            copiedAll = false
                        }
                    } label: {
                        Label(copiedAll ? "Copied!" : "Copy All", systemImage: copiedAll ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if isExpanded {
                if headers.isEmpty {
                    Text("No headers")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(semanticCardBackground)
                        .cornerRadius(8)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(sortedKeys.enumerated()), id: \.element) { index, key in
                            let rawValue = headers[key] ?? ""
                            let visibleValue = displayedValue(for: key)
                            Button {
                                onCopy(rawValue)
                                triggerLightHaptic()
                                copyRowTask?.cancel()
                                copiedKey = key
                                copyRowTask = Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                                    guard !Task.isCancelled else { return }
                                    if copiedKey == key {
                                        copiedKey = nil
                                    }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(key)
                                            .font(.caption.monospaced().weight(.semibold))
                                            .foregroundColor(.primary)
                                        Spacer()
                                        if copiedKey == key {
                                            Text("Copied")
                                                .font(.caption2.bold())
                                                .foregroundColor(.green)
                                        } else {
                                            Image(systemName: "doc.on.doc")
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    Text(visibleValue)
                                        .font(.caption.monospaced())
                                        .foregroundColor(.secondary)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(key): \(isSensitive(key) && !revealSensitive ? "masked" : rawValue)")
                            .accessibilityHint("Tap to copy value. Long-press for more copy options.")
                            .contextMenu {
                                Button {
                                    onCopy(rawValue)
                                    triggerLightHaptic()
                                } label: {
                                    Label("Copy value", systemImage: "doc.on.doc")
                                }
                                Button {
                                    onCopy("\(key): \(rawValue)")
                                    triggerLightHaptic()
                                } label: {
                                    Label("Copy as header line", systemImage: "text.alignleft")
                                }
                                if isSensitive(key), let token = SensitiveHeaders.extractToken(rawValue) {
                                    Button {
                                        onCopy(token)
                                        triggerLightHaptic()
                                    } label: {
                                        Label("Copy token only", systemImage: "key")
                                    }
                                }
                            }

                            if index < sortedKeys.count - 1 {
                                Divider()
                            }
                        }
                    }
                    .background(semanticCardBackground)
                    .cornerRadius(8)
                }
            }
        }
        .onDisappear {
            copyAllTask?.cancel()
            copyRowTask?.cancel()
        }
    }
}

private enum BodyDisplayMode: String, CaseIterable, Identifiable {
    case pretty = "Pretty"
    case raw = "Raw"

    var id: String { rawValue }
}

@MainActor
private struct BodySectionView: View {
    private static let maxPreviewChars = 100_000

    let title: String
    let bodyText: String
    let sizeBytes: Int
    let onCopy: @MainActor (String) -> Void

    @State private var mode: BodyDisplayMode = .pretty
    @State private var copied = false
    @State private var showFullBody = false
    @State private var copyTask: Task<Void, Never>?

    private var parsedJSON: Any? {
        guard !bodyText.isEmpty,
              let data = bodyText.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        return obj
    }

    private var isLargeBody: Bool {
        bodyText.count > Self.maxPreviewChars
    }

    private var displayedRawText: String {
        if !showFullBody && isLargeBody {
            return String(bodyText.prefix(Self.maxPreviewChars)) + "\n…[truncated preview at 100,000 chars]"
        }
        return bodyText
    }

    var body: some View {
        let jsonObject = parsedJSON
        let hasJSON = jsonObject != nil

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(title) (\(formatByteSize(sizeBytes)))")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !bodyText.isEmpty {
                    Button {
                        onCopy(textForCopy(jsonObject: jsonObject))
                        triggerLightHaptic()
                        copyTask?.cancel()
                        copied = true
                        copyTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_800_000_000)
                            guard !Task.isCancelled else { return }
                            copied = false
                        }
                    } label: {
                        Label(copied ? "Copied!" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if !bodyText.isEmpty && hasJSON {
                Picker("Body View Mode", selection: $mode) {
                    ForEach(BodyDisplayMode.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }

            Group {
                if bodyText.isEmpty {
                    Text("(empty)")
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                } else if hasJSON, mode == .pretty, let jsonObject {
                    if isLargeBody && !showFullBody {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Large JSON payload (\(formatByteSize(sizeBytes))).")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text(displayedRawText)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        JSONTreeView(jsonObject: jsonObject)
                    }
                } else {
                    Text(displayedRawText)
                        .font(.caption.monospaced())
                        .foregroundColor(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(semanticCardBackground)
            .cornerRadius(8)

            if isLargeBody {
                Button {
                    showFullBody.toggle()
                } label: {
                    Text(showFullBody ? "Collapse Large Body" : "Show Full Body (\(formatByteSize(sizeBytes)))")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
            }
        }
        .onDisappear {
            copyTask?.cancel()
        }
    }

    private func textForCopy(jsonObject: Any?) -> String {
        guard mode == .pretty,
              let jsonObject,
              let prettyData = try? JSONSerialization.data(withJSONObject: jsonObject, options: [.prettyPrinted, .sortedKeys]),
              let prettyString = String(data: prettyData, encoding: .utf8)
        else {
            return bodyText
        }
        return prettyString
    }
}

@MainActor
private struct JSONTreeView: View {
    let jsonObject: Any

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 4) {
                if let dict = jsonObject as? [String: Any] {
                    if dict.isEmpty {
                        Text("{}")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(dict.keys.sorted(), id: \.self) { k in
                            JSONNodeView(key: k, value: dict[k] ?? NSNull(), depth: 0)
                        }
                    }
                } else if let arr = jsonObject as? [Any] {
                    if arr.isEmpty {
                        Text("[]")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(arr.indices, id: \.self) { idx in
                            JSONNodeView(key: "[\(idx)]", value: arr[idx], depth: 0)
                        }
                    }
                } else {
                    JSONScalarValueView(value: jsonObject)
                }
            }
            .font(.caption.monospaced())
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

@MainActor
private struct JSONNodeView: View {
    let key: String
    let value: Any
    let depth: Int
    @State private var expanded: Bool

    init(key: String, value: Any, depth: Int = 0) {
        self.key = key
        self.value = value
        self.depth = depth
        self._expanded = State(initialValue: depth < 1)
    }

    var body: some View {
        if let dict = value as? [String: Any] {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(dict.keys.sorted(), id: \.self) { k in
                        JSONNodeView(key: k, value: dict[k] ?? NSNull(), depth: depth + 1)
                            .padding(.leading, 8)
                    }
                }
            } label: {
                Text("\"\(key)\": { \(dict.count) }")
                    .foregroundColor(.blue)
            }
        } else if let arr = value as? [Any] {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(arr.indices, id: \.self) { idx in
                        JSONNodeView(key: "[\(idx)]", value: arr[idx], depth: depth + 1)
                            .padding(.leading, 8)
                    }
                }
            } label: {
                Text("\"\(key)\": [ \(arr.count) ]")
                    .foregroundColor(.purple)
            }
        } else {
            HStack(alignment: .top, spacing: 4) {
                Text("\"\(key)\":")
                    .foregroundColor(.secondary)
                JSONScalarValueView(value: value)
            }
        }
    }
}

@MainActor
private struct JSONScalarValueView: View {
    let value: Any

    var body: some View {
        if value is NSNull {
            Text("null")
                .italic()
                .foregroundColor(.gray)
                .textSelection(.enabled)
        } else if let str = value as? String {
            Text("\"\(str)\"")
                .foregroundColor(.green)
                .textSelection(.enabled)
        } else if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                Text(num.boolValue ? "true" : "false")
                    .fontWeight(.semibold)
                    .foregroundColor(.purple)
                    .textSelection(.enabled)
            } else {
                Text("\(num)")
                    .foregroundColor(.cyan)
                    .textSelection(.enabled)
            }
        } else {
            Text(String(describing: value))
                .foregroundColor(.primary)
                .textSelection(.enabled)
        }
    }
}

@MainActor
private enum FlowTimestampFormatter {
    private static let fullFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return df
    }()

    private static let shortTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    static func format(milliseconds: Double) -> String {
        let date = Date(timeIntervalSince1970: milliseconds / 1000.0)
        return fullFormatter.string(from: date)
    }

    static func formatShortTime(milliseconds: Double) -> String {
        let date = Date(timeIntervalSince1970: milliseconds / 1000.0)
        return shortTimeFormatter.string(from: date)
    }
}

private var semanticCardBackground: Color {
    #if canImport(UIKit)
    Color(uiColor: .secondarySystemBackground)
    #elseif canImport(AppKit)
    Color(nsColor: .controlBackgroundColor)
    #else
    Color.secondary.opacity(0.1)
    #endif
}

private var semanticSubtleBackground: Color {
    #if canImport(UIKit)
    Color(uiColor: .tertiarySystemFill)
    #else
    Color.secondary.opacity(0.12)
    #endif
}

private func statusColor(_ code: Int) -> Color {
    switch code {
    case 100..<200: return .indigo
    case 200..<300: return .green
    case 300..<400: return .blue
    case 400..<500: return .orange
    default: return .red
    }
}

private func formatByteSize(_ bytes: Int) -> String {
    if bytes < 1024 {
        return "\(bytes) B"
    }
    let kb = Double(bytes) / 1024.0
    if kb < 1024.0 {
        return String(format: "%.1f KB (%d B)", kb, bytes)
    }
    let mb = kb / 1024.0
    return String(format: "%.2f MB (%d B)", mb, bytes)
}

@MainActor
private func triggerLightHaptic() {
    #if canImport(UIKit)
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    #endif
}

@MainActor
private func copyToClipboard(_ text: String) {
    #if canImport(UIKit)
    UIPasteboard.general.string = text
    #elseif canImport(AppKit)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}
#endif

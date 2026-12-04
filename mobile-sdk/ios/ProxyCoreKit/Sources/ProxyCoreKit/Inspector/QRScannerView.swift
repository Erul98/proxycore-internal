#if canImport(UIKit) && canImport(AVFoundation)
import AVFoundation
import SwiftUI
import UIKit

/// Availability checks for QR code scanning on the current device and host app configuration.
@MainActor
public enum QRScannerAvailability {
    /// Whether the host app's `Info.plist` includes `NSCameraUsageDescription`.
    public static var hasCameraUsageDescription: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil
    }

    /// Whether a default video capture device is available on this device.
    public static var hasCameraDevice: Bool {
        AVCaptureDevice.default(for: .video) != nil
    }

    /// Whether QR code scanning can be presented safely.
    public static var canScan: Bool {
        hasCameraUsageDescription && hasCameraDevice
    }

    /// Human-readable reason when QR scanning is unavailable, or `nil` if supported.
    public static var unavailableReason: String? {
        if !hasCameraUsageDescription {
            return "Host app is missing NSCameraUsageDescription in Info.plist"
        }
        if !hasCameraDevice {
            return "Camera is unavailable on this device/simulator"
        }
        return nil
    }
}

/// Modal QR code scanner sheet for pairing with a ProxyCore Desktop Hub WebSocket endpoint.
@MainActor
public struct QRScannerSheetView: View {
    private let onScanned: @MainActor (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var coordinator = QRScannerCoordinator()
    @State private var pasteFeedbackMessage: String?

    public init(onScanned: @escaping @MainActor (URL) -> Void) {
        self.onScanned = onScanned
    }

    public var body: some View {
        NavigationView {
            contentView
                .navigationTitle("Scan Desktop Hub QR")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            coordinator.pauseSession()
                            dismiss()
                        } label: {
                            Text("Cancel")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        if QRScannerAvailability.canScan,
                           coordinator.authorizationStatus == .authorized,
                           coordinator.hasTorch {
                            Button {
                                coordinator.toggleTorch()
                            } label: {
                                Image(systemName: coordinator.isTorchOn ? "bolt.fill" : "bolt.slash.fill")
                                    .foregroundColor(coordinator.isTorchOn ? .yellow : .primary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(coordinator.isTorchOn ? "Turn off flashlight" : "Turn on flashlight")
                        }
                    }
                }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
        .onAppear {
            coordinator.onValidURL = { url in
                onScanned(url)
                dismiss()
            }
            coordinator.refreshAuthorizationStatus()
        }
        .task {
            await coordinator.requestAccessIfNeeded()
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                coordinator.refreshAuthorizationStatus()
            }
        }
        .onDisappear {
            coordinator.pauseSession()
        }
    }

    @ViewBuilder
    private var contentView: some View {
        if let reason = QRScannerAvailability.unavailableReason {
            unavailableView(reason: reason)
        } else {
            switch coordinator.authorizationStatus {
            case .authorized:
                authorizedScannerView
            case .notDetermined:
                ZStack {
                    Color.black.ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(.white)
                        Text("Requesting Camera Access…")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.85))
                    }
                }
            case .denied:
                permissionDeniedView
            case .restricted:
                permissionRestrictedView
            @unknown default:
                permissionDeniedView
            }
        }
    }

    private var authorizedScannerView: some View {
        GeometryReader { proxy in
            let cutoutSize = min(240, min(proxy.size.width, proxy.size.height) * 0.62)
            let cutoutRect = CGRect(
                x: (proxy.size.width - cutoutSize) / 2,
                y: (proxy.size.height - cutoutSize) / 2,
                width: cutoutSize,
                height: cutoutSize
            )

            ZStack {
                QRScannerPreviewRepresentable(
                    controller: coordinator.sessionController,
                    cutoutRect: cutoutRect
                )

                QRViewfinderOverlay(cutoutSize: cutoutSize)

                VStack(spacing: 12) {
                    if let warning = coordinator.invalidBannerMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.yellow)
                            Text(warning)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.red.opacity(0.88), in: Capsule())
                        .transition(.move(edge: .top).combined(with: .opacity))
                    } else if let cameraError = coordinator.cameraError {
                        HStack(spacing: 8) {
                            Image(systemName: "camera.fill")
                                .foregroundColor(.orange)
                            Text(cameraError)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.78), in: Capsule())
                    }

                    Spacer()

                    Text("Scan the QR code in ProxyCore Desktop\n(Connect & Certs) to pair this device")
                        .font(.footnote.weight(.medium))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(
                            Color.black.opacity(0.68),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .padding(.bottom, 24)
                }
                .padding(.top, 12)
                .padding(.horizontal, 20)
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private var permissionDeniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.system(size: 44))
                .foregroundColor(.secondary)

            Text("Camera Access Required")
                .font(.headline)

            Text("Allow camera access in Settings to scan the QR code displayed in ProxyCore Desktop Hub.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Button {
                guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else { return }
                openURL(settingsURL)
            } label: {
                Text("Open Settings")
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }

    private var permissionRestrictedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "video.slash.fill")
                .font(.system(size: 44))
                .foregroundColor(.secondary)

            Text("Camera Access Restricted")
                .font(.headline)

            Text("Camera access is restricted on this device (for example by Screen Time or device management). Copy the Hub URL and paste it below.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            pasteHubURLButton

            if let pasteFeedbackMessage {
                Text(pasteFeedbackMessage)
                    .font(.caption)
                    .foregroundColor(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }

    private func unavailableView(reason: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "video.slash.fill")
                .font(.system(size: 44))
                .foregroundColor(.secondary)

            Text("QR Scanner Unavailable")
                .font(.headline)

            Text(reason)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            pasteHubURLButton

            if let pasteFeedbackMessage {
                Text(pasteFeedbackMessage)
                    .font(.caption)
                    .foregroundColor(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }

    private var pasteHubURLButton: some View {
        Button {
            pasteFromClipboardAndConnect()
        } label: {
            Label("Paste Hub URL", systemImage: "doc.on.clipboard")
                .font(.body.weight(.semibold))
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderedProminent)
    }

    private func pasteFromClipboardAndConnect() {
        let raw = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else {
            pasteFeedbackMessage = "Clipboard is empty. Copy a ws:// or wss:// Hub URL first."
            return
        }
        if let url = ProxyCore.shared.connectToHub(rawInput: raw) {
            pasteFeedbackMessage = nil
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onScanned(url)
            dismiss()
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            pasteFeedbackMessage = "Clipboard does not contain a valid Hub URL (ws://, wss://, or host:port)."
        }
    }
}

// MARK: - Viewfinder Overlay

private struct QRViewfinderOverlay: View {
    let cutoutSize: CGFloat
    private let cornerRadius: CGFloat = 20

    var body: some View {
        ZStack {
            ZStack {
                Color.black.opacity(0.55)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .frame(width: cutoutSize, height: cutoutSize)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()

            QRCornerFrameShape(cornerLength: 28, cornerRadius: cornerRadius)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                .frame(width: cutoutSize, height: cutoutSize)
        }
        .allowsHitTesting(false)
    }
}

private struct QRCornerFrameShape: Shape {
    let cornerLength: CGFloat
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = min(cornerRadius, min(rect.width, rect.height) / 2)
        let l = max(cornerLength, r)

        // Top-left
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + l))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + r, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))

        // Top-right
        path.move(to: CGPoint(x: rect.maxX - l, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + r),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))

        // Bottom-right
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - r, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))

        // Bottom-left
        path.move(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - r),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))

        return path
    }
}

// MARK: - MainActor Coordinator

@MainActor
private final class QRScannerCoordinator: ObservableObject {
    @Published var authorizationStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var invalidBannerMessage: String?
    @Published var cameraError: String?
    @Published var isTorchOn = false

    var onValidURL: ((URL) -> Void)?
    let sessionController: QRScannerSessionController

    var hasTorch: Bool {
        AVCaptureDevice.default(for: .video)?.hasTorch == true
    }

    private var didEmitResult = false
    private var lastInvalidToastDate: Date?
    private var bannerDismissTask: Task<Void, Never>?

    init() {
        let controller = QRScannerSessionController()
        self.sessionController = controller

        controller.setHandlers(
            onCodeScanned: { [weak self] payload in
                Task { @MainActor [weak self] in
                    self?.handleScannedPayload(payload)
                }
            },
            onCameraError: { [weak self] message in
                Task { @MainActor [weak self] in
                    self?.cameraError = message
                }
            }
        )
    }

    func refreshAuthorizationStatus() {
        authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    }

    func requestAccessIfNeeded() async {
        guard QRScannerAvailability.canScan else { return }
        let current = AVCaptureDevice.authorizationStatus(for: .video)
        authorizationStatus = current
        guard current == .notDetermined else { return }

        let granted = await AVCaptureDevice.requestAccess(for: .video)
        authorizationStatus = granted ? .authorized : .denied
    }

    func pauseSession() {
        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        isTorchOn = false
        sessionController.pause()
    }

    func toggleTorch() {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if device.torchMode == .on {
                device.torchMode = .off
                isTorchOn = false
            } else {
                try device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
                isTorchOn = true
            }
        } catch {
            isTorchOn = device.torchMode == .on
        }
    }

    private func handleScannedPayload(_ raw: String) {
        guard !didEmitResult else { return }

        if let url = ProxyCore.normalizeWebSocketURL(raw) {
            didEmitResult = true
            bannerDismissTask?.cancel()
            bannerDismissTask = nil
            isTorchOn = false
            sessionController.latchSuccessAndStop()
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
            onValidURL?(url)
            return
        }

        let now = Date()
        if let lastToast = lastInvalidToastDate, now.timeIntervalSince(lastToast) < 1.5 {
            return
        }
        lastInvalidToastDate = now

        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.warning)

        withAnimation(.easeInOut(duration: 0.2)) {
            invalidBannerMessage = "Invalid QR: expected ws://.../ws/sdk-ingest"
        }

        bannerDismissTask?.cancel()
        bannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                self?.invalidBannerMessage = nil
            }
        }
    }
}

// MARK: - AVCaptureSession Controller

private final class QRScannerSessionController: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    let captureSession = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.proxycore.qr.session")

    private var onCodeScanned: (@Sendable (String) -> Void)?
    private var onCameraError: (@Sendable (String) -> Void)?
    private var onSessionRunning: (@Sendable () -> Void)?
    private var metadataOutput: AVCaptureMetadataOutput?
    private var pendingRectOfInterest: CGRect?
    private var isConfigured = false
    private var isStopped = false
    private var isLatchedSuccess = false

    func setHandlers(
        onCodeScanned: @escaping @Sendable (String) -> Void,
        onCameraError: @escaping @Sendable (String) -> Void
    ) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.onCodeScanned = onCodeScanned
            self.onCameraError = onCameraError
        }
    }

    func setOnSessionRunning(_ handler: @escaping @Sendable () -> Void) {
        sessionQueue.async { [weak self] in
            self?.onSessionRunning = handler
        }
    }

    func start() {
        sessionQueue.async { [weak self] in
            guard let self, !self.isLatchedSuccess else { return }
            self.isStopped = false
            if !self.isConfigured {
                self.configureSessionOnQueue()
            }
            if self.isConfigured && !self.captureSession.isRunning {
                self.captureSession.startRunning()
                if let rect = self.pendingRectOfInterest {
                    self.metadataOutput?.rectOfInterest = rect
                }
                self.onSessionRunning?()
            }
        }
    }

    func pause() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.isStopped = true
            if self.captureSession.isRunning {
                self.captureSession.stopRunning()
            }
        }
    }

    func latchSuccessAndStop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.isLatchedSuccess = true
            self.isStopped = true
            if self.captureSession.isRunning {
                self.captureSession.stopRunning()
            }
        }
    }

    func updateRectOfInterest(_ rect: CGRect) {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let clamped = rect.intersection(unit)
        guard !clamped.isNull, clamped.width > 0.05, clamped.height > 0.05 else { return }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.pendingRectOfInterest = clamped
            if self.captureSession.isRunning {
                self.metadataOutput?.rectOfInterest = clamped
            }
        }
    }

    private func configureSessionOnQueue() {
        captureSession.beginConfiguration()
        defer { captureSession.commitConfiguration() }

        if captureSession.canSetSessionPreset(.high) {
            captureSession.sessionPreset = .high
        }

        guard let videoDevice = AVCaptureDevice.default(for: .video) else {
            onCameraError?("Camera is unavailable on this device/simulator")
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: videoDevice)
            guard captureSession.canAddInput(input) else {
                onCameraError?("Unable to configure camera input")
                return
            }
            captureSession.addInput(input)
        } catch {
            onCameraError?(error.localizedDescription)
            return
        }

        let output = AVCaptureMetadataOutput()
        guard captureSession.canAddOutput(output) else {
            onCameraError?("Unable to configure QR metadata output")
            return
        }
        captureSession.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: sessionQueue)
        if output.availableMetadataObjectTypes.contains(.qr) {
            output.metadataObjectTypes = [.qr]
        }
        self.metadataOutput = output
        if let rect = pendingRectOfInterest {
            output.rectOfInterest = rect
        }

        isConfigured = true
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !isLatchedSuccess, !isStopped else { return }
        guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              readable.type == .qr,
              let rawValue = readable.stringValue else {
            return
        }

        let payload = rawValue
        onCodeScanned?(payload)
    }
}

// MARK: - UIViewControllerRepresentable Camera Preview

private struct QRScannerPreviewRepresentable: UIViewControllerRepresentable {
    let controller: QRScannerSessionController
    let cutoutRect: CGRect

    func makeUIViewController(context: Context) -> QRScannerPreviewViewController {
        QRScannerPreviewViewController(controller: controller, cutoutRect: cutoutRect)
    }

    func updateUIViewController(_ uiViewController: QRScannerPreviewViewController, context: Context) {
        uiViewController.updateCutoutRect(cutoutRect)
    }
}

@MainActor
private final class QRScannerPreviewViewController: UIViewController {
    private let controller: QRScannerSessionController
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var cutoutRect: CGRect

    init(controller: QRScannerSessionController, cutoutRect: CGRect) {
        self.controller = controller
        self.cutoutRect = cutoutRect
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let layer = AVCaptureVideoPreviewLayer(session: controller.captureSession)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        self.previewLayer = layer

        controller.setOnSessionRunning { [weak self] in
            Task { @MainActor [weak self] in
                self?.syncOrientationAndRectOfInterest()
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        controller.start()
        syncOrientationAndRectOfInterest()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
        syncOrientationAndRectOfInterest()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        controller.pause()
    }

    func updateCutoutRect(_ rect: CGRect) {
        guard cutoutRect != rect else { return }
        cutoutRect = rect
        syncRectOfInterest()
    }

    private func syncOrientationAndRectOfInterest() {
        updatePreviewOrientation()
        syncRectOfInterest()
    }

    private func updatePreviewOrientation() {
        guard let connection = previewLayer?.connection,
              connection.isVideoOrientationSupported,
              let interfaceOrientation = view.window?.windowScene?.interfaceOrientation else {
            return
        }

        let videoOrientation: AVCaptureVideoOrientation?
        switch interfaceOrientation {
        case .portrait:
            videoOrientation = .portrait
        case .portraitUpsideDown:
            videoOrientation = .portraitUpsideDown
        case .landscapeLeft:
            videoOrientation = .landscapeLeft
        case .landscapeRight:
            videoOrientation = .landscapeRight
        default:
            videoOrientation = nil
        }

        if let videoOrientation, connection.videoOrientation != videoOrientation {
            connection.videoOrientation = videoOrientation
        }
    }

    private func syncRectOfInterest() {
        guard let previewLayer,
              !previewLayer.bounds.isEmpty,
              !cutoutRect.isEmpty,
              controller.captureSession.isRunning else {
            return
        }
        let converted = previewLayer.metadataOutputRectConverted(fromLayerRect: cutoutRect)
        controller.updateRectOfInterest(converted)
    }
}
#endif

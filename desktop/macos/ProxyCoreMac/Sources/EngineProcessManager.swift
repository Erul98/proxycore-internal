import Darwin
import Foundation

/// Metadata returned by the bundled ProxyCore engine's `/api/system/info` endpoint.
public struct EngineSystemInfo: Codable, Sendable, Equatable {
    public let os: String
    public let arch: String
    public let lanIp: String
    public let wsUrl: String
    public let proxyPort: Int
    public let systemProxyEnabled: Bool
    public let certInstalled: Bool
    public let sandboxed: Bool?
    public let certPath: String?

    public init(
        os: String,
        arch: String,
        lanIp: String,
        wsUrl: String,
        proxyPort: Int,
        systemProxyEnabled: Bool,
        certInstalled: Bool,
        sandboxed: Bool? = nil,
        certPath: String? = nil
    ) {
        self.os = os
        self.arch = arch
        self.lanIp = lanIp
        self.wsUrl = wsUrl
        self.proxyPort = proxyPort
        self.systemProxyEnabled = systemProxyEnabled
        self.certInstalled = certInstalled
        self.sandboxed = sandboxed
        self.certPath = certPath
    }
}

/// Lifecycle state of the local ProxyCore engine process.
public enum EngineState: Equatable, Sendable {
    case starting
    case running(url: URL, info: EngineSystemInfo)
    case failed(message: String, logs: String)
}

/// Thread-safe bounded ring buffer capturing recent stdout/stderr lines from the engine process.
private final class EngineLogBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let maxLines: Int
    private var lines: [String] = []
    private var partialLine = ""

    init(maxLines: Int = 120) {
        self.maxLines = maxLines
    }

    func append(_ data: Data) -> String {
        guard !data.isEmpty else {
            return snapshot()
        }
        let chunk = String(decoding: data, as: UTF8.self)
        lock.lock()
        defer { lock.unlock() }

        let combined = partialLine + chunk
        var segments = combined.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        partialLine = segments.popLast() ?? ""

        for line in segments {
            let trimmed = line.hasSuffix("\r") ? String(line.dropLast()) : line
            lines.append(trimmed)
        }
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
        return formattedLocked()
    }

    func flushPartial() -> String {
        lock.lock()
        defer { lock.unlock() }

        if !partialLine.isEmpty {
            let trimmed = partialLine.hasSuffix("\r") ? String(partialLine.dropLast()) : partialLine
            lines.append(trimmed)
            partialLine = ""
            if lines.count > maxLines {
                lines.removeFirst(lines.count - maxLines)
            }
        }
        return formattedLocked()
    }

    func snapshot() -> String {
        lock.lock()
        defer { lock.unlock() }
        return formattedLocked()
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        lines.removeAll(keepingCapacity: true)
        partialLine = ""
    }

    private func formattedLocked() -> String {
        if partialLine.isEmpty {
            return lines.joined(separator: "\n")
        }
        if lines.isEmpty {
            return partialLine
        }
        return (lines + [partialLine]).joined(separator: "\n")
    }
}

/// Manages the lifecycle, port selection, log capture, and health polling of the bundled `proxycore-engine`.
@MainActor
public final class EngineProcessManager: ObservableObject {
    @Published public private(set) var state: EngineState = .starting
    @Published public private(set) var logsText: String = ""
    @Published public private(set) var currentHubPort: Int = 8081

    private var process: Process?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private var pollTask: Task<Void, Never>?
    private var isStopping = false
    private let logBuffer = EngineLogBuffer(maxLines: 120)

    private lazy var healthSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.5
        config.timeoutIntervalForResource = 1.0
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    public init() {}

    /// Starts the bundled engine process if not already starting or running.
    public func start() {
        if case .running = state {
            return
        }
        if process != nil || pollTask != nil {
            return
        }

        isStopping = false
        state = .starting

        let engineURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/proxycore-engine")
        guard FileManager.default.isExecutableFile(atPath: engineURL.path) else {
            state = .failed(
                message: "Bundled ProxyCore engine helper was not found or is not executable at \(engineURL.path).",
                logs: logBuffer.snapshot()
            )
            return
        }

        let dataDir: URL
        do {
            dataDir = try resolveDataDirectory()
        } catch {
            state = .failed(
                message: "Failed to prepare ProxyCore data directory: \(error.localizedDescription)",
                logs: logBuffer.snapshot()
            )
            return
        }

        let hubPort = findAvailablePort(startingAt: 8081)
        let proxyPort = findAvailablePort(startingAt: 8888, excluding: [hubPort])
        currentHubPort = Int(hubPort)

        let child = Process()
        child.executableURL = engineURL
        child.arguments = [
            "--no-browser",
            "--port", "\(hubPort)",
            "--proxy-port", "\(proxyPort)",
            "--data-dir", dataDir.path,
        ]

        let outPipe = Pipe()
        let errPipe = Pipe()
        child.standardOutput = outPipe
        child.standardError = errPipe

        installLogHandler(on: outPipe)
        installLogHandler(on: errPipe)

        child.terminationHandler = { [weak self] terminated in
            let status = terminated.terminationStatus
            let reason = terminated.terminationReason
            Task { @MainActor [weak self] in
                self?.handleTermination(of: terminated, status: status, reason: reason)
            }
        }

        do {
            try child.run()
        } catch {
            cleanupPipes(outPipe, errPipe)
            state = .failed(
                message: "Failed to launch ProxyCore engine: \(error.localizedDescription)",
                logs: logBuffer.snapshot()
            )
            return
        }

        self.process = child
        self.stdoutPipe = outPipe
        self.stderrPipe = errPipe

        startReadinessPolling(hubPort: hubPort)
    }

    /// Terminates the running engine process and cleans up associated pipes and tasks.
    public func stop() {
        isStopping = true
        pollTask?.cancel()
        pollTask = nil

        cleanupPipes(stdoutPipe, stderrPipe)
        stdoutPipe = nil
        stderrPipe = nil

        if let child = process {
            child.terminationHandler = nil
            if child.isRunning {
                child.terminate()
                let deadline = Date().addingTimeInterval(0.5)
                while child.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.02)
                }
            }
        }
        process = nil
    }

    /// Stops any active engine process and starts a fresh instance.
    public func restart() {
        stop()
        isStopping = false
        logBuffer.clear()
        logsText = ""
        state = .starting
        start()
    }

    // MARK: - Private Helpers

    private func resolveDataDirectory() throws -> URL {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let proxyCoreDir = appSupport.appendingPathComponent("ProxyCore", isDirectory: true)
        try FileManager.default.createDirectory(at: proxyCoreDir, withIntermediateDirectories: true)
        return proxyCoreDir
    }

    private func findAvailablePort(startingAt preferred: UInt16, excluding: Set<UInt16> = []) -> UInt16 {
        let start = UInt32(preferred)
        let upperBound = min(start + 30, UInt32(UInt16.max) + 1)

        for candidate in start..<upperBound {
            let port = UInt16(candidate)
            if excluding.contains(port) {
                continue
            }
            if isTCPPortAvailable(port) {
                return port
            }
        }
        return preferred
    }

    private func isTCPPortAvailable(_ port: UInt16) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            return false
        }
        defer {
            Darwin.close(fd)
        }

        var reuse: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)

        let bindResult = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.bind(fd, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return bindResult == 0
    }

    private func installLogHandler(on pipe: Pipe) {
        let buffer = logBuffer
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                let snapshot = buffer.flushPartial()
                Task { @MainActor [weak self] in
                    self?.logsText = snapshot
                }
                return
            }
            let snapshot = buffer.append(data)
            Task { @MainActor [weak self] in
                self?.logsText = snapshot
            }
        }
    }

    private func cleanupPipes(_ pipes: Pipe?...) {
        for pipe in pipes {
            guard let pipe else { continue }
            pipe.fileHandleForReading.readabilityHandler = nil
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
        }
    }

    private func startReadinessPolling(hubPort: UInt16) {
        pollTask?.cancel()
        guard let hubURL = URL(string: "http://127.0.0.1:\(hubPort)") else {
            state = .failed(message: "Invalid Hub URL for port \(hubPort).", logs: logBuffer.snapshot())
            return
        }
        let infoURL = hubURL.appendingPathComponent("api/system/info")

        pollTask = Task { [weak self] in
            guard let self else { return }
            let decoder = JSONDecoder()

            for _ in 0..<50 {
                if Task.isCancelled || self.isStopping {
                    return
                }

                if let (data, response) = try? await self.healthSession.data(from: infoURL),
                   let httpResponse = response as? HTTPURLResponse,
                   httpResponse.statusCode == 200,
                   let info = try? decoder.decode(EngineSystemInfo.self, from: data)
                {
                    if !Task.isCancelled && !self.isStopping {
                        self.state = .running(url: hubURL, info: info)
                    }
                    return
                }

                try? await Task.sleep(nanoseconds: 200_000_000)
            }

            guard !Task.isCancelled && !self.isStopping else { return }
            if case .starting = self.state {
                let logs = self.logBuffer.snapshot()
                self.stop()
                self.isStopping = false
                self.state = .failed(
                    message: "ProxyCore engine timed out waiting for http://127.0.0.1:\(hubPort)/api/system/info.",
                    logs: logs
                )
            }
        }
    }

    private func handleTermination(of terminated: Process, status: Int32, reason: Process.TerminationReason) {
        guard terminated === process else {
            return
        }

        pollTask?.cancel()
        pollTask = nil
        cleanupPipes(stdoutPipe, stderrPipe)
        stdoutPipe = nil
        stderrPipe = nil
        process = nil

        guard !isStopping else {
            return
        }

        // Ignore SIGTERM exits; report any unexpected non-SIGTERM termination.
        if reason == .uncaughtSignal && status == SIGTERM {
            return
        }

        let snapshot = logBuffer.flushPartial()
        logsText = snapshot
        let reasonDescription = reason == .uncaughtSignal ? "signal \(status)" : "exit code \(status)"
        state = .failed(
            message: "ProxyCore engine exited unexpectedly (\(reasonDescription)).",
            logs: snapshot
        )
    }
}

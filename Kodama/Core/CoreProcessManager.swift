import Foundation
import Observation

/// Owns the yamabiko binary and process lifecycle: which core to use, how to
/// obtain it, starting/stopping it, and deriving a state from both the process
/// and the Control API. Presentation stays in `CoreController`.
@MainActor
@Observable
final class CoreProcessManager {
    // MARK: - Observable state

    var source: CoreSource
    private(set) var processState: CoreProcessState = .stopped
    private(set) var updateState: CoreUpdateState = .idle
    private(set) var activeBinary: CoreBinary?
    private(set) var bundledBinary: CoreBinary?
    private(set) var downloadedBinary: CoreBinary?
    private(set) var availableRelease: CoreRelease?
    private(set) var lastCheckAt: Date?
    private(set) var lastStatus: CoreStatus?
    private(set) var recentLogs: [LogEntry] = []
    private(set) var notice: String?
    private(set) var controlPort: Int
    private(set) var bytesUpPerSec: UInt64 = 0
    private(set) var bytesDownPerSec: UInt64 = 0

    private var startedAt: Date?
    private var lastBytesUp: UInt64 = 0
    private var lastBytesDown: UInt64 = 0
    private var lastSampleAt: Date?

    var uptimeText: String? {
        guard isRunning, let startedAt else { return nil }
        let seconds = Int(Date().timeIntervalSince(startedAt))
        return String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
    }

    // MARK: - Collaborators

    private let settings: Settings
    private let store: CoreBinaryStore
    private let fetcher: CoreReleaseFetcher
    private var client: ControlAPIClient

    // MARK: - Process

    private var process: Process?
    private var outputPipe: Pipe?
    private var adopted = false
    private var pollTask: Task<Void, Never>?
    private var lastLogN: UInt64 = 0
    private var localLogCounter: UInt64 = 0

    init(settings: Settings) {
        self.settings = settings
        self.source = settings.coreSource
        self.controlPort = settings.controlPort
        self.store = CoreBinaryStore()
        self.fetcher = CoreReleaseFetcher()
        self.client = ControlAPIClient(port: settings.controlPort)
    }

    /// Shared with CoreController so status / switch / nodes use the same
    /// loopback client (and the same port derived from the config).
    var apiClient: ControlAPIClient { client }

    var isRunning: Bool {
        switch processState {
        case .running, .degraded: return true
        default: return false
        }
    }

    // MARK: - Configuration

    func configure(controlPort: Int) {
        guard controlPort != self.controlPort else { return }
        self.controlPort = controlPort
        client = ControlAPIClient(port: controlPort)
    }

    /// Re-resolve both sources after a settings change.
    func prepare() {
        bundledBinary = store.bundledBinary()
        downloadedBinary = store.downloadedBinary(manualPath: settings.corePath)
        activeBinary = store.activeBinary(for: source, manualPath: settings.corePath)
        if activeBinary == nil {
            notice = source == .bundled
                ? "内置内核未打包或不可执行；可在设置里切换到外部内核。"
                : "外部内核不可用；请在设置中下载或指定路径。"
        }
    }

    // MARK: - Source switching

    func setSource(_ newSource: CoreSource) async {
        guard newSource != source else { return }
        if isRunning || processState == .starting || processState == .stopping {
            await stop()
        }
        source = newSource
        settings.coreSource = newSource
        prepare()
        processState = .stopped
        if activeBinary != nil {
            notice = newSource == .bundled ? "已切换到内置内核。" : "已切换到外部内核。"
        }
    }

    // MARK: - Lifecycle

    /// Adopt a core the user started outside Kodama.
    func attachIfRunning() async {
        guard process == nil, !adopted, await client.healthz() else { return }
        adopted = true
        processState = .running
        lastStatus = try? await client.status()
        startedAt = Date() // approximate; Kodama did not launch this process
        notice = "已接管外部启动的 yamabiko；仍可通过 Kodama 切换出口或停止。"
        startPolling()
    }

    func start(configPath: String) async throws {
        guard !isRunning else { return }

        guard let binary = activeBinary else {
            throw CoreManagerError.binaryUnavailable(
                source == .bundled ? "内置内核不可用" : "外部内核未下载或未指定路径"
            )
        }
        guard FileManager.default.fileExists(atPath: configPath) else {
            throw CoreManagerError.invalidConfig("配置文件不存在：\(configPath)")
        }
        guard let info = ConfigInspector.load(at: configPath) else {
            throw CoreManagerError.invalidConfig("无法读取：\(configPath)")
        }
        guard info.isProxyMode else {
            throw CoreManagerError.invalidConfig("配置没有 socks-listen；P0 仅支持代理模式")
        }
        guard info.hasControl else {
            throw CoreManagerError.invalidConfig("配置缺少 control，例如 control = \"127.0.0.1:9301\"")
        }
        configure(controlPort: ConfigInspector.controlPort(from: info.controlAddress, fallback: controlPort))

        processState = .starting
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary.path)
        process.arguments = ["-config", configPath] + (settings.coreVerbose ? ["-v"] : [])

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            processState = .failed(error.localizedDescription)
            throw error
        }

        self.process = process
        self.outputPipe = pipe
        self.adopted = false

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.appendLocalLog(text) }
        }

        process.terminationHandler = { [weak self] ended in
            Task { @MainActor in
                self?.handleTermination(ended)
            }
        }

        // The control plane can take a moment; wait for it instead of sleeping.
        for _ in 0..<30 {
            if await client.healthz() {
                processState = .running
                lastStatus = try? await client.status()
                startedAt = Date()
                notice = nil
                startPolling()
                return
            }
            if !process.isRunning { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        if process.isRunning {
            processState = .failed("核心已启动，但 127.0.0.1:\(client.port) 的控制地址无响应")
        }
    }

    func stop() async {
        guard process != nil || adopted || isRunning || processState == .starting else {
            stopPolling()
            processState = .stopped
            return
        }
        stopPolling()
        processState = .stopping

        do {
            try await client.quit()
        } catch {
            appendLocalLog("POST /quit 失败：\(error.localizedDescription)\n")
        }

        if let process {
            for _ in 0..<25 {
                if !process.isRunning { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            if process.isRunning {
                process.terminate() // SIGTERM only; yamabiko restores routes/DNS itself
                appendLocalLog("停止超时，已发送 SIGTERM。\n")
            }
        } else {
            // Adopted core: wait for the control plane to disappear.
            for _ in 0..<25 {
                if !(await client.healthz()) { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }

        outputPipe?.fileHandleForReading.readabilityHandler = nil
        outputPipe = nil
        process = nil
        adopted = false
        processState = .stopped
        lastStatus = nil
        startedAt = nil
        bytesUpPerSec = 0
        bytesDownPerSec = 0
        notice = "yamabiko 已停止；路由与 DNS 应由核心自行恢复。"
    }

    /// Best-effort synchronous shutdown for app termination. Prefer graceful
    /// POST /quit so yamabiko restores routes/DNS itself; never SIGKILL.
    func stopSynchronouslyOnTerminate() {
        let shouldStop = process != nil || adopted || isRunning || processState == .starting
        guard shouldStop else {
            stopPolling()
            return
        }
        stopPolling()
        processState = .stopping

        let port = client.port
        postQuitSynchronously(port: port)

        if let process {
            waitForExit(process, timeout: 5)
            if process.isRunning {
                process.terminate() // SIGTERM only; no SIGKILL
                waitForExit(process, timeout: 2)
            }
        } else {
            // Adopted/external core: wait for control plane to disappear.
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline {
                if !healthzSynchronously(port: port) { break }
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.2))
            }
        }

        outputPipe?.fileHandleForReading.readabilityHandler = nil
        outputPipe = nil
        process = nil
        adopted = false
        processState = .stopped
        lastStatus = nil
        startedAt = nil
    }

    private func waitForExit(_ process: Process, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.1))
        }
    }

    private func postQuitSynchronously(port: Int) {
        guard let url = URL(string: "http://127.0.0.1:\(port)/quit") else { return }
        let sem = DispatchSemaphore(value: 0)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        let session = URLSession(configuration: config)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 2
        session.dataTask(with: req) { _, _, _ in sem.signal() }.resume()
        _ = sem.wait(timeout: .now() + 2.5)
        session.invalidateAndCancel()
    }

    private func healthzSynchronously(port: Int) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/healthz") else { return false }
        let sem = DispatchSemaphore(value: 0)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1
        let session = URLSession(configuration: config)
        var ok = false
        var req = URLRequest(url: url)
        req.timeoutInterval = 1
        session.dataTask(with: req) { _, resp, _ in
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) { ok = true }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 1.5)
        session.invalidateAndCancel()
        return ok
    }

    func restart(configPath: String) async throws {
        await stop()
        try? await Task.sleep(nanoseconds: 400_000_000)
        try await start(configPath: configPath)
    }

    private func handleTermination(_ ended: Process) {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        guard process === ended else { return }
        outputPipe = nil
        process = nil
        lastStatus = nil
        startedAt = nil
        bytesUpPerSec = 0
        bytesDownPerSec = 0
        stopPolling()
        if case .stopping = processState {
            processState = .stopped
        } else {
            processState = .failed("yamabiko 意外退出（状态 \(ended.terminationStatus)）")
            notice = "核心意外退出，请查看日志。"
        }
    }

    // MARK: - Update / install

    func checkForUpdates() async throws {
        updateState = .checking
        do {
            let release = try await fetcher.latest(arch: currentArch)
            availableRelease = release
            lastCheckAt = Date()
            updateState = .idle
        } catch {
            updateState = .failed(error.localizedDescription)
            throw error
        }
    }

    func installLatest() async throws {
        if availableRelease == nil { try await checkForUpdates() }
        guard let release = availableRelease else { return }

        updateState = .downloading(0)
        let archive = try await fetcher.download(release) { [weak self] fraction in
            Task { @MainActor in self?.updateState = .downloading(fraction) }
        }
        defer { try? FileManager.default.removeItem(at: archive) }

        updateState = .verifying
        try fetcher.verify(archive, against: release)

        updateState = .installing
        let extracted = try fetcher.extractBinary(from: archive, release: release)
        defer { try? FileManager.default.removeItem(at: extracted.deletingLastPathComponent()) }

        let binary = try store.install(version: release.version,
                                       binaryURL: extracted,
                                       sourceURL: release.archiveURL.absoluteString)
        updateState = .idle
        downloadedBinary = binary
        if source == .downloaded {
            activeBinary = binary
        }
        notice = "已安装内核 \(binary.version) (\(binary.arch))；重启核心后生效。"
    }

    func rollback() async throws {
        updateState = .installing
        do {
            if let binary = try store.rollback() {
                downloadedBinary = binary
                if source == .downloaded { activeBinary = binary }
                notice = "已回退到内核 \(binary.version)；重启核心后生效。"
            }
            updateState = .idle
        } catch {
            updateState = .failed(error.localizedDescription)
            throw error
        }
    }

    // MARK: - Polling (Control API decides running vs degraded)

    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.pollOnce()
                let seconds = max(1, self.settings.pollInterval)
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func refreshLogsOnce() async {
        await fetchCoreLogs()
    }

    private func pollOnce() async {
        guard process != nil || adopted else {
            stopPolling()
            return
        }

        let healthy = await client.healthz()
        if !healthy {
            if process?.isRunning == true || adopted {
                processState = .degraded("控制地址无响应，正在重试")
            }
        } else {
            do {
                let status = try await client.status()
                lastStatus = status
                sampleRates(status)
                processState = status.finishing == true
                    ? .degraded("核心正在结束会话")
                    : .running
            } catch {
                processState = .degraded("状态读取失败：\(error.localizedDescription)")
            }
        }
        await fetchCoreLogs()
    }

    private func fetchCoreLogs() async {
        guard let result = try? await client.logs(after: lastLogN) else { return }
        if result.last < lastLogN {
            recentLogs.removeAll { $0.source == .core }
            lastLogN = 0
        }
        lastLogN = result.last
        recentLogs.append(contentsOf: result.lines.map {
            LogEntry(n: $0.n, text: $0.text, source: .core)
        })
        trimLogs()
    }

    private func appendLocalLog(_ text: String) {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard !line.isEmpty else { continue }
            localLogCounter += 1
            recentLogs.append(LogEntry(n: localLogCounter, text: String(line), source: .local))
        }
        trimLogs()
    }

    private func trimLogs() {
        if recentLogs.count > 800 {
            recentLogs.removeFirst(recentLogs.count - 800)
        }
    }

    private func sampleRates(_ status: CoreStatus) {
        let now = Date()
        let up = status.stats?.bytesUp ?? 0
        let down = status.stats?.bytesDown ?? 0
        defer {
            lastSampleAt = now
            lastBytesUp = up
            lastBytesDown = down
        }
        guard let previous = lastSampleAt, now.timeIntervalSince(previous) >= 0.5 else { return }
        let elapsed = now.timeIntervalSince(previous)
        if up >= lastBytesUp { bytesUpPerSec = UInt64(Double(up - lastBytesUp) / elapsed) }
        if down >= lastBytesDown { bytesDownPerSec = UInt64(Double(down - lastBytesDown) / elapsed) }
    }

    private var currentArch: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }
}

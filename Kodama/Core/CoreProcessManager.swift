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
    /// PID of a core started with administrator rights (TUN/adapter mode).
    private var elevatedPID: pid_t?
    private var elevatedLogURL: URL?
    /// While the menu is open SwiftUI rebuilds it on every change, which resets
    /// hover state; only process-state changes are published then.
    private var menuOpen = false
    private var lastStatusSignature = ""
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
                ? L("内置内核未打包或不可执行；可在设置里切换到外部内核。")
                : L("外部内核不可用；请在设置中下载或指定路径。")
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
            notice = newSource == .bundled ? L("已切换到内置内核。") : L("已切换到外部内核。")
        }
    }

    // MARK: - Lifecycle

    /// Adopt a core the user started outside Kodama.
    func attachIfRunning() async {
        guard process == nil, !adopted, elevatedPID == nil, await client.healthz() else { return }
        adopted = true
        processState = .running
        lastStatus = try? await client.status()
        startedAt = Date() // approximate; Kodama did not launch this process
        notice = L("已接管外部启动的 yamabiko；仍可通过 Kodama 切换出口或停止。")
        startPolling()
    }

    func start(configPath: String, mode: CoreMode = .proxy) async throws {
        guard !isRunning else { return }

        guard let binary = activeBinary else {
            throw CoreManagerError.binaryUnavailable(
                source == .bundled ? L("内置内核不可用") : L("外部内核未下载或未指定路径")
            )
        }
        guard FileManager.default.fileExists(atPath: configPath) else {
            throw CoreManagerError.invalidConfig(L("配置文件不存在：") + configPath)
        }
        guard let info = ConfigInspector.load(at: configPath) else {
            throw CoreManagerError.invalidConfig(L("无法读取：") + configPath)
        }
        guard info.hasControl else {
            throw CoreManagerError.invalidConfig(L("配置缺少 control，例如 control = \"127.0.0.1:9301\""))
        }
        configure(controlPort: ConfigInspector.controlPort(from: info.controlAddress, fallback: controlPort))

        if mode == .tun {
            guard !info.isProxyMode else {
                throw CoreManagerError.invalidConfig(L("配置里仍有 socks-listen；请先在菜单切换到网卡模式以自动修改配置"))
            }
            guard info.isTunMode else {
                throw CoreManagerError.invalidConfig(L("网卡模式需要 tun-addr，例如 tun-addr = \"10.9.0.2/24\""))
            }
            try await startElevated(binary: binary, configPath: configPath)
            return
        }
        guard info.isProxyMode else {
            throw CoreManagerError.invalidConfig(L("配置没有 socks-listen；请在菜单切换到网卡模式，或补上 socks-listen"))
        }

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
            processState = .failed(L("核心已启动，但控制地址无响应：") + "127.0.0.1:\(client.port)")
        }
    }

    /// Adapter (TUN) mode needs root. Without a privileged helper we ask for
    /// administrator rights once through osascript, run the core detached with
    /// its output in a log file, and keep managing it over the control API.
    private func startElevated(binary: CoreBinary, configPath: String) async throws {
        processState = .starting

        let logDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Kodama", isDirectory: true)
        try? FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        let logURL = logDir.appendingPathComponent("tun-core.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        elevatedLogURL = logURL

        let verbose = settings.coreVerbose ? " -v" : ""
        let command = "\(Self.shellQuote(binary.path)) -config \(Self.shellQuote(configPath))\(verbose)"
            + " >> \(Self.shellQuote(logURL.path)) 2>&1 & echo $!"
        let script = "do shell script \(Self.appleScriptQuote(command)) with administrator privileges"

        let osa = Process()
        osa.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        osa.arguments = ["-e", script]
        let out = Pipe()
        let err = Pipe()
        osa.standardOutput = out
        osa.standardError = err
        let outHandle = out.fileHandleForReading
        let errHandle = err.fileHandleForReading
        // The password prompt can stay up for a while: never block the main actor.
        let terminationStatus: Int32
        do {
            terminationStatus = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        try osa.run()
                        osa.waitUntilExit()
                        continuation.resume(returning: osa.terminationStatus)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } catch {
            processState = .failed(error.localizedDescription)
            throw error
        }

        let outText = String(data: outHandle.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if terminationStatus != 0 {
            let errText = String(data: errHandle.readDataToEndOfFile(), encoding: .utf8) ?? ""
            processState = .stopped
            let trimmed = errText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.contains("-128") || trimmed.lowercased().contains("cancel") {
                throw CoreManagerError.invalidConfig(L("已取消管理员授权"))
            }
            throw CoreManagerError.invalidConfig(trimmed.isEmpty ? L("无法以管理员权限启动核心") : trimmed)
        }
        elevatedPID = pid_t(outText.trimmingCharacters(in: .whitespacesAndNewlines))
        adopted = false

        // The control plane can take a moment (routes/DNS are set first).
        for _ in 0..<50 {
            if await client.healthz() {
                processState = .running
                lastStatus = try? await client.status()
                startedAt = Date()
                notice = L("网卡模式已启动（管理员权限）；退出时会通过 POST /quit 恢复路由与 DNS。")
                startPolling()
                return
            }
            if let pid = elevatedPID, !Self.isAlive(pid) { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        processState = .failed(L("核心已启动，但控制地址无响应：") + "127.0.0.1:\(client.port)")
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptQuote(_ value: String) -> String {
        "\"" + value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            + "\""
    }

    /// `kill(pid, 0)` reports EPERM for a live root-owned process.
    private static func isAlive(_ pid: pid_t) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    func stop() async {
        guard process != nil || adopted || elevatedPID != nil || isRunning || processState == .starting else {
            stopPolling()
            processState = .stopped
            return
        }
        stopPolling()
        processState = .stopping

        do {
            try await client.quit()
        } catch {
            appendLocalLog(L("POST /quit 失败：") + error.localizedDescription + "\n")
        }

        if let process {
            for _ in 0..<25 {
                if !process.isRunning { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            if process.isRunning {
                process.terminate() // SIGTERM only; yamabiko restores routes/DNS itself
                appendLocalLog(L("停止超时，已发送 SIGTERM。") + "\n")
            }
        } else {
            // Adopted or elevated core: wait for the control plane to disappear.
            for _ in 0..<50 {
                if !(await client.healthz()) { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            if let elevatedPID, await client.healthz() {
                appendLocalLog(L("核心仍在运行（管理员进程）") + " \(elevatedPID)：" + L("可重试，或在终端执行 sudo kill") + " \(elevatedPID)。\n")
            }
        }

        outputPipe?.fileHandleForReading.readabilityHandler = nil
        outputPipe = nil
        process = nil
        adopted = false
        elevatedPID = nil
        processState = .stopped
        lastStatus = nil
        lastStatusSignature = ""
        startedAt = nil
        bytesUpPerSec = 0
        bytesDownPerSec = 0
        notice = L("yamabiko 已停止；路由与 DNS 应由核心自行恢复。")
    }

    /// Best-effort synchronous shutdown for app termination. Prefer graceful
    /// POST /quit so yamabiko restores routes/DNS itself; never SIGKILL.
    func stopSynchronouslyOnTerminate() {
        let shouldStop = process != nil || adopted || elevatedPID != nil || isRunning || processState == .starting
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
        elevatedPID = nil
        processState = .stopped
        lastStatus = nil
        lastStatusSignature = ""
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

    func restart(configPath: String, mode: CoreMode = .proxy) async throws {
        await stop()
        // The old core (root, in adapter mode) can outlive POST /quit for a
        // moment; starting the next one while its ports are held makes it
        // exit at once. Wait for the control plane, then refuse if it lingers.
        for _ in 0..<50 {
            if !(await client.healthz()) { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        if await client.healthz() {
            throw CoreManagerError.invalidConfig(
                L("核心还没有退出（控制端口仍被占用）；请稍后重试，或在终端停止它"))
        }
        try? await Task.sleep(nanoseconds: 400_000_000)
        try await start(configPath: configPath, mode: mode)
    }

    private func handleTermination(_ ended: Process) {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        guard process === ended else { return }
        outputPipe = nil
        process = nil
        lastStatus = nil
        lastStatusSignature = ""
        startedAt = nil
        bytesUpPerSec = 0
        bytesDownPerSec = 0
        stopPolling()
        if case .stopping = processState {
            processState = .stopped
        } else {
            processState = .failed(L("yamabiko 意外退出（状态）") + " \(ended.terminationStatus)")
            notice = L("核心意外退出，请查看日志。")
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
        notice = L("已安装内核") + " \(binary.version) (\(binary.arch))" + L("；重启核心后生效。")
    }

    func rollback() async throws {
        updateState = .installing
        do {
            if let binary = try store.rollback() {
                downloadedBinary = binary
                if source == .downloaded { activeBinary = binary }
                notice = L("已回退到内核") + " \(binary.version)" + L("；重启核心后生效。")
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

    /// Called by the menu: pauses publishing of the churny status fields while
    /// it is open. The poll keeps running, so state changes still show up.
    func setMenuOpen(_ open: Bool) {
        menuOpen = open
        if !open, isRunning || processState == .starting {
            startPolling() // resume if the poll had stopped
        }
    }

    private func setState(_ newState: CoreProcessState) {
        if processState != newState { processState = newState }
    }

    private func pollOnce() async {
        guard process != nil || adopted || elevatedPID != nil else {
            stopPolling()
            return
        }

        let healthy = await client.healthz()
        if !healthy {
            if let pid = elevatedPID, !Self.isAlive(pid) {
                elevatedPID = nil
                setState(.failed(L("网卡模式核心已退出（PID）") + " \(pid)"))
                notice = "核心意外退出，请查看日志。"
                stopPolling()
                return
            }
            if process?.isRunning == true || adopted || elevatedPID != nil {
                setState(.degraded(L("控制地址无响应，正在重试")))
            }
        } else {
            do {
                let status = try await client.status()
                sampleRates(status, publish: !menuOpen)
                setState(status.isFinishing
                    ? .degraded(L("核心正在结束会话"))
                    : .running)
                if !menuOpen {
                    // Publish only when something visible actually changed.
                    let signature = Self.signature(of: status)
                    if signature != lastStatusSignature {
                        lastStatusSignature = signature
                        lastStatus = status
                    }
                }
            } catch {
                setState(.degraded(L("状态读取失败：") + error.localizedDescription))
            }
        }
        if !menuOpen {
            await fetchCoreLogs()
        }
    }

    private static func signature(of status: CoreStatus) -> String {
        let stats = status.stats
        var parts: [String] = []
        parts.append(status.active ?? "")
        parts.append(status.version ?? "")
        parts.append((status.exits ?? []).joined(separator: ","))
        parts.append(String(status.isFinishing))
        parts.append(status.finishing.map(\.name).joined(separator: ","))
        parts.append(String(stats?.bytesUp ?? 0))
        parts.append(String(stats?.bytesDown ?? 0))
        parts.append(String(stats?.rttMs ?? 0))
        parts.append(String(stats?.lossPct ?? 0))
        parts.append(String(status.lanes?.count ?? 0))
        parts.append(String(status.paths?.count ?? 0))
        return parts.joined(separator: "|")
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

    private func sampleRates(_ status: CoreStatus, publish: Bool = true) {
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
        if up >= lastBytesUp {
            let rate = UInt64(Double(up - lastBytesUp) / elapsed)
            if publish, rate != bytesUpPerSec { bytesUpPerSec = rate }
        }
        if down >= lastBytesDown {
            let rate = UInt64(Double(down - lastBytesDown) / elapsed)
            if publish, rate != bytesDownPerSec { bytesDownPerSec = rate }
        }
    }

    private var currentArch: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }
}

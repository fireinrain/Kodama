import Foundation
import Observation

enum CoreMode: String {
    case proxy
    case tun
}

enum CorePhase: Equatable {
    case stopped
    case starting
    case running
    case switching
    case stopping
    case degraded(String)
    case error(String)
}

/// Presentation-facing state. Process/binary lifecycle and Control-API health
/// live in `CoreProcessManager`; this class only adapts them for the menus.
@MainActor
@Observable
final class CoreController {
    let manager: CoreProcessManager
    private let settings: Settings

    var mode: CoreMode = .proxy
    var configPath: String = ""
    var nodes: [Node] = []
    var restartRecommended = false

    private var switching = false
    private var operationError: String?
    private var lastNodesRefreshAt: Date?

    init(settings: Settings, manager: CoreProcessManager) {
        self.settings = settings
        self.manager = manager
        redetect()
    }

    // MARK: - Derived state

    var phase: CorePhase {
        if switching { return .switching }
        switch manager.processState {
        case .stopped: return .stopped
        case .starting: return .starting
        case .running: return .running
        case .stopping: return .stopping
        case .degraded(let message): return .degraded(message)
        case .failed(let message): return .error(message)
        }
    }

    var isRunning: Bool { manager.isRunning }

    var isBusy: Bool {
        if switching { return true }
        switch manager.processState {
        case .starting, .stopping: return true
        default: return false
        }
    }

    var isError: Bool {
        if case CorePhase.error = phase { return true }
        return false
    }

    var status: CoreStatus? { manager.lastStatus }
    var logs: [LogEntry] { manager.recentLogs }

    var lastError: String? {
        if let operationError { return operationError }
        if case CorePhase.error(let message) = phase { return message }
        return nil
    }

    var coreVersion: String { manager.activeBinary?.version ?? "未找到 yamabiko 核心" }
    var detectedCorePath: String { manager.activeBinary?.path ?? "" }
    var activeSource: CoreSource { manager.source }

    var currentExit: String { status?.activeExit ?? "" }
    var modeText: String { mode == .proxy ? "代理模式" : "网卡模式" }
    var uptimeText: String? { manager.uptimeText }
    var bytesUpPerSec: UInt64 { manager.bytesUpPerSec }
    var bytesDownPerSec: UInt64 { manager.bytesDownPerSec }

    static func formatRate(_ bytesPerSecond: UInt64) -> String {
        guard bytesPerSecond > 0 else { return "0 B/s" }
        let units = ["B/s", "KB/s", "MB/s", "GB/s"]
        var value = Double(bytesPerSecond)
        var index = 0
        while value >= 1000 && index < units.count - 1 {
            value /= 1000
            index += 1
        }
        let number = value >= 100 ? String(format: "%.0f", value)
            : value >= 10 ? String(format: "%.1f", value)
            : String(format: "%.2f", value)
        return "\(number) \(units[index])"
    }

    // MARK: - Setup

    func redetect() {
        configPath = settings.configPath
        manager.prepare()
        if let info = ConfigInspector.load(at: configPath) {
            manager.configure(
                controlPort: ConfigInspector.controlPort(from: info.controlAddress, fallback: settings.controlPort)
            )
            mode = info.isProxyMode ? .proxy : .tun
        }
    }

    func attachIfRunning() async {
        await manager.attachIfRunning()
    }

    func startPolling() { manager.startPolling() }
    func stopPolling() { manager.stopPolling() }
    func refreshLogs() async { await manager.refreshLogsOnce() }

    // MARK: - Lifecycle delegation

    func toggle() async {
        if isRunning || phase == .starting { await stop() } else { await start() }
    }

    func start() async {
        operationError = nil
        noticeOverride = nil
        do {
            try await manager.start(configPath: configPath)
        } catch {
            operationError = error.localizedDescription
        }
    }

    func stop() async {
        operationError = nil
        noticeOverride = nil
        await manager.stop()
    }

    func restart() async {
        operationError = nil
        noticeOverride = nil
        do {
            try await manager.restart(configPath: configPath)
        } catch {
            operationError = error.localizedDescription
        }
    }

    // MARK: - Control operations

    func switchExit(_ name: String, lane: String? = nil) async {
        guard !name.isEmpty else { return }
        switching = true
        defer { switching = false }

        do {
            switch try await manager.apiClient.switchExit(name, lane: lane) {
            case .switched(let newStatus):
                // The manager's poll will publish the same status shortly; set it
                // now so the menu reacts immediately.
                operationError = nil
                noticeOverride = "已切换到 \(name)；已有连接会在原出口自然结束。"
                _ = newStatus
            case .restartPending(let text):
                restartRecommended = true
                noticeOverride = "节点 \(name) 已记入配置，需要重启核心：\(text)"
            }
        } catch {
            operationError = "切换失败：\(error.localizedDescription)"
        }
    }

    /// A short-lived notice for switch results, superseding the manager's own.
    var notice: String? { noticeOverride ?? manager.notice }
    private var noticeOverride: String?

    func refreshNodes() async {
        guard isRunning else {
            nodes = []
            return
        }
        lastNodesRefreshAt = Date()
        do {
            nodes = try await manager.apiClient.nodes()
        } catch {
            operationError = "读取节点失败：\(error.localizedDescription)"
        }
    }

    func refreshNodesIfStale() async {
        if let lastNodesRefreshAt, Date().timeIntervalSince(lastNodesRefreshAt) < 30 { return }
        await refreshNodes()
    }
}

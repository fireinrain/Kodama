import AppKit
import SwiftUI

struct MenuView: View {
    @Environment(CoreController.self) private var controller
    @Environment(\.openWindow) private var openWindow

    @AppStorage("panelLang") private var langRaw = PanelLang.zh.rawValue
    private var lang: PanelLang { PanelLang(rawValue: langRaw) ?? .zh }
    private func tr(_ zh: String) -> String { PanelStrings.tr(zh, language: lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Task { await controller.toggle() }
            } label: {
                Label(controller.isRunning
                        ? tr("停止 yamabiko")
                        : (controller.mode == .tun ? tr("启动 yamabiko（需管理员）") : tr("启动 yamabiko")),
                      systemImage: controller.isRunning ? "stop.circle" : "play.circle")
            }
            .disabled(controller.isBusy)
            .keyboardShortcut("S")

            Button {
                Task { await controller.restart() }
            } label: {
                Label(tr("重启核心"), systemImage: "arrow.clockwise")
            }
            .disabled(controller.isBusy || !controller.isRunning)

            if controller.restartRecommended {
                Button {
                    Task { await controller.restart() }
                } label: {
                    Label(tr("需要重启以应用新节点"), systemImage: "exclamationmark.circle")
                }
                .foregroundStyle(.orange)
            }

            Divider()
            coreStatusRow
            messageRow
            modeMenu
            exitMenu
            nodesMenu
            lanesMenu

            Divider()
            Button {
                openWindow(id: "panel")
                // An already-open window stays behind other apps: bring it up.
                DispatchQueue.main.async {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows
                        .first { $0.identifier?.rawValue.contains("panel") == true }?
                        .makeKeyAndOrderFront(nil)
                }
            } label: {
                Label(tr("面板"), systemImage: "rectangle.grid.1x2")
            }
            .keyboardShortcut("P")

            configMenu

            Button {
                openWindow(id: "logs")
            } label: {
                Label(tr("查看日志"), systemImage: "doc.text.magnifyingglass")
            }
            .keyboardShortcut("L")

            Divider()
            Button {
                openWindow(id: "about")
            } label: {
                Label(tr("关于"), systemImage: "info.circle")
            }

            Button(tr("退出")) {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("Q")
        }
        .onAppear {
            // Menu-open detection lives in AppDelegate (NSMenu tracking
            // notifications): onAppear/onDisappear do not reliably pair here.
            Task {
                await controller.refreshNodesIfStale()
                await controller.refreshLogs()
            }
        }
    }

    // MARK: - Core status row

    private var coreState: String {
        if controller.detectedCorePath.isEmpty { return tr("缺失") }
        switch controller.phase {
        case .running, .switching: return tr("运行中")
        case .degraded: return tr("降级")
        case .starting, .stopping, .stopped, .error: return tr("未运行")
        }
    }

    private var coreStateColor: Color {
        if controller.detectedCorePath.isEmpty { return .red }
        switch controller.phase {
        case .running: return .green
        case .degraded, .starting, .switching, .stopping: return .orange
        case .stopped: return .secondary
        case .error: return .red
        }
    }

    private var coreStatusDetail: String? {
        guard controller.isRunning else { return nil }
        var parts: [String] = []
        if let uptime = controller.uptimeText { parts.append(uptime) }
        parts.append("↓ \(CoreController.formatRate(controller.bytesDownPerSec)) ↑ \(CoreController.formatRate(controller.bytesUpPerSec))")
        return parts.joined(separator: " · ")
    }

    private var coreStatusRow: some View {
        var text = AttributedString(tr("核心状态："))
        text.foregroundColor = .secondary
        var state = AttributedString(coreState)
        state.foregroundColor = coreStateColor
        text.append(state)
        if let detail = coreStatusDetail {
            var suffix = AttributedString(" · \(detail)")
            suffix.foregroundColor = .secondary
            text.append(suffix)
        }
        return Text(text)
    }

    @ViewBuilder
    private var messageRow: some View {
        if let error = controller.lastError, !error.isEmpty {
            Text(error)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(2)
        } else if let notice = controller.notice, !notice.isEmpty {
            Text(notice)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    // MARK: - Menus

    private var modeMenu: some View {
        Menu {
            Button {
                controller.setMode(.proxy)
            } label: {
                HStack {
                    if controller.mode == .proxy { Image(systemName: "checkmark") }
                    Text(tr("代理模式（无需管理员）"))
                }
            }
            Button {
                controller.setMode(.tun)
            } label: {
                HStack {
                    if controller.mode == .tun { Image(systemName: "checkmark") }
                    Text(tr("网卡模式（需管理员授权）"))
                }
            }
        } label: {
            Label(tr("运行模式：") + tr(controller.modeText), systemImage: "arrow.left.arrow.right")
        }
        .disabled(controller.isBusy)
    }

    private var exitMenu: some View {
        Menu {
            let exits = controller.status?.exits ?? []
            if exits.isEmpty {
                Text(controller.isRunning ? tr("配置中没有 exits / nodes") : tr("启动后可用"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(exits, id: \.self) { exit in
                    Button {
                        Task { await controller.switchExit(exit) }
                    } label: {
                        HStack {
                            if exit == controller.currentExit { Image(systemName: "checkmark") }
                            Text(exit)
                        }
                    }
                }
            }
        } label: {
            Label(tr("出口：") + (controller.currentExit.isEmpty ? "—" : controller.currentExit),
                  systemImage: "server.rack")
        }
        .disabled(!controller.isRunning)
    }

    private var nodesMenu: some View {
        Menu {
            if controller.nodes.isEmpty {
                Text(tr("未获取到节点")).foregroundStyle(.secondary)
            }
            ForEach(controller.nodes) { node in
                Button {
                    Task { await controller.switchExit(node.displayName) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: node.ok ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundStyle(node.ok ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(node.displayName)
                            Text("\(node.transport) · \(node.rttMs) ms")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Divider()
            Button {
                Task { await controller.refreshNodes() }
            } label: {
                Label(tr("刷新节点状态"), systemImage: "arrow.clockwise")
            }
        } label: {
            Label(tr("节点（tsubasa://）"), systemImage: "list.bullet")
        }
        .disabled(!controller.isRunning)
    }

    private var lanesMenu: some View {
        Menu {
            let lanes = controller.status?.lanes ?? []
            let exits = controller.status?.exits ?? []
            if lanes.isEmpty {
                Text(tr("当前配置没有 lanes")).foregroundStyle(.secondary)
            } else {
                ForEach(lanes) { lane in
                    Menu {
                        ForEach(exits, id: \.self) { exit in
                            Button {
                                Task { await controller.switchExit(exit, lane: lane.name) }
                            } label: {
                                HStack {
                                    if lane.exit == exit { Image(systemName: "checkmark") }
                                    Text(exit)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: lane.closed ? "exclamationmark.circle" : "circle.fill")
                                .foregroundStyle(lane.closed ? .orange : .green)
                            Text("\(lane.name) → \(lane.exit)")
                        }
                    }
                }
            }
        } label: {
            Label(tr("Lane 线路"), systemImage: "network")
        }
        .disabled(!controller.isRunning || (controller.status?.lanes?.isEmpty ?? true))
    }

    private var configMenu: some View {
        Menu {
            Button {
                let url = URL(fileURLWithPath: controller.configPath)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Label(tr("在 Finder 中显示配置文件"), systemImage: "folder")
            }
            .disabled(!FileManager.default.fileExists(atPath: controller.configPath))

            Button {
                NSWorkspace.shared.open(URL(fileURLWithPath: controller.configPath))
            } label: {
                Label(tr("用文本编辑器打开配置"), systemImage: "square.and.pencil")
            }
            .disabled(!FileManager.default.fileExists(atPath: controller.configPath))

            Divider()
            Button {
                openWindow(id: "settings")
            } label: {
                Label(tr("设置…"), systemImage: "gearshape")
            }
        } label: {
            Label(tr("配置"), systemImage: "doc.text")
        }
        // Lock the whole configuration entry while the core runs.
        .disabled(controller.isRunning || controller.isBusy)
    }
}

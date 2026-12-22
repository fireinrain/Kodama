import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(CoreController.self) private var controller
    @Environment(CoreProcessManager.self) private var manager
    @Environment(Settings.self) private var settings

    @AppStorage("panelLang") private var langRaw = PanelLang.zh.rawValue
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginNote: String?
    private var lang: PanelLang { PanelLang(rawValue: langRaw) ?? .zh }
    private func tr(_ zh: String) -> String { PanelStrings.tr(zh, language: lang) }

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker(tr("来源"), selection: Binding(
                    get: { manager.source },
                    set: { newValue in Task { await manager.setSource(newValue) } }
                )) {
                    Text(tr("内置内核")).tag(CoreSource.bundled)
                    Text(tr("外部内核")).tag(CoreSource.downloaded)
                }
                .pickerStyle(.menu)

                LabeledContent(tr("当前使用")) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(activeCoreColor)
                                .frame(width: 7, height: 7)
                            Text(activeCoreTitle)
                                .foregroundStyle(.primary)
                        }
                        if let detail = activeCoreDetail {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .lineLimit(2)
                                .truncationMode(.middle)
                        }
                    }
                }

                if manager.source == .downloaded {
                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent(tr("手动路径")) {
                            HStack(spacing: 8) {
                                TextField("", text: $settings.corePath)
                                    .textFieldStyle(.roundedBorder)
                                    .lineLimit(1)
                                    .frame(minWidth: 260)
                                    .onSubmit { controller.redetect() }
                                Button(tr("选择…")) {
                                    chooseFile(message: tr("选择 yamabiko 可执行文件")) { path in
                                        settings.corePath = path
                                        controller.redetect()
                                    }
                                }
                                .fixedSize()
                            }
                        }
                        Text(tr("填写后优先使用该路径；留空则使用 Kodama 已下载的版本。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    LabeledContent(tr("版本管理")) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Button(tr("检查更新")) { runUpdate { try await manager.checkForUpdates() } }
                                Button(tr("下载并安装")) { runUpdate { try await manager.installLatest() } }
                                    .keyboardShortcut(.defaultAction)
                                Button(tr("回退")) { runUpdate { try await manager.rollback() } }
                            }
                            .disabled(manager.isRunning || isUpdating)

                            if case .downloading(let fraction) = manager.updateState {
                                ProgressView(value: fraction) {
                                    Text(updateDescription)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Text(updateDescription)
                                    .font(.caption)
                                    .foregroundStyle(updateIsError ? .red : .secondary)
                            }

                            if manager.isRunning {
                                Text(tr("内核运行中时不可更新或切换，请先停止。"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text(tr("内核"))
            } footer: {
                Text(manager.source == .bundled
                     ? tr("默认使用随 Kodama 打包的内置内核。切换到外部内核时会先停止当前核心。")
                     : tr("外部内核包括 Kodama 下载的版本或你手动指定的可执行文件。切换来源会先停止当前核心。"))
            }

            Section {
                LabeledContent(tr("配置文件")) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        TextField("yamabiko.toml", text: $settings.configPath)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1)
                        Button(tr("选择…")) {
                            chooseFile(message: tr("选择 yamabiko.toml")) { path in
                                settings.configPath = path
                                controller.redetect()
                            }
                        }
                        .fixedSize()
                    }
                }

                LabeledContent(tr("控制端口")) {
                    Text("\(manager.controlPort)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                LabeledContent(tr("启动模式")) {
                    Picker("", selection: Binding(
                        get: { controller.mode },
                        set: { controller.setMode($0) }
                    )) {
                        Text(tr("代理模式")).tag(CoreMode.proxy)
                        Text(tr("网卡模式")).tag(CoreMode.tun)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }

                if controller.hasConfigBackup {
                    HStack {
                        Spacer()
                        Button(tr("从备份恢复配置")) { controller.restoreConfigBackup() }
                    }
                }

                Toggle(tr("详细日志（verbose）"), isOn: $settings.coreVerbose)

                HStack {
                    Spacer()
                    Button(tr("重新检测")) { controller.redetect() }
                }
            } header: {
                Text(tr("配置"))
            } footer: {
                Text(tr("控制端口从配置文件中的 control 地址读取，用于连接本地控制 API。详细日志会在启动核心时追加 -v（下次启动核心生效）。网卡模式：配置里写 tun-addr 且不留 socks-listen，启动时会请求管理员授权。"))
            }

            Section(tr("菜单栏")) {
                Toggle(tr("显示当前出口名称"), isOn: $settings.showExitInMenuBar)
                Toggle(tr("显示实时下行速率"), isOn: $settings.showRateInMenuBar)
                
                Toggle(tr("在 Dock 中显示图标"), isOn: $settings.showDockIcon)
                    .onChange(of: settings.showDockIcon) { _, show in
                        NSApp.setActivationPolicy(show ? .regular : .accessory)
                    }

                Toggle(tr("开机时启动"), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                            loginNote = nil
                        } catch {
                            loginNote = error.localizedDescription
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let loginNote {
                    Text(loginNote)
                        .font(.system(size: 10))
                        .foregroundStyle(.red)
                }
            }

            Section {
                Picker(tr("状态刷新间隔"), selection: $settings.pollInterval) {
                    Text(tr("2 秒")).tag(2.0)
                    Text(tr("3 秒")).tag(3.0)
                    Text(tr("5 秒")).tag(5.0)
                    Text(tr("10 秒")).tag(10.0)
                }
            } header: {
                Text(tr("刷新"))
            } footer: {
                Text(tr("节点健康检查由 yamabiko 自行探测；Kodama 仅在展开菜单时按需刷新节点列表。"))
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 600, minHeight: 520)
        .background(WindowActivation())
    }

    private var activeCoreTitle: String {
        guard let binary = manager.activeBinary else {
            return manager.source == .bundled ? tr("未找到内置内核") : tr("未找到外部内核")
        }
        let label = binary.source == .bundled ? tr("内置内核") : tr("外部内核")
        return "\(label) · \(binary.version) (\(binary.arch))"
    }

    private var activeCoreDetail: String? {
        guard let binary = manager.activeBinary else {
            return manager.source == .bundled
                ? tr("请将 yamabiko-arm64 / yamabiko-x86_64 放入 Resources/Core/。")
                : tr("可点击“检查更新/下载并安装”，或手动指定可执行文件路径。")
        }
        return binary.path
    }

    private var activeCoreColor: Color {
        manager.activeBinary == nil ? .orange : .green
    }

    private var updateDescription: String {
        switch manager.updateState {
        case .idle:
            if let release = manager.availableRelease {
                return "\(tr("发现")) \(release.version)（\(release.arch)）\(tr("，可下载安装。"))"
            }
            return manager.lastCheckAt == nil ? tr("尚未检查更新。") : tr("已是最新，或无可安装版本。")
        case .checking: return tr("正在检查 GitHub Releases…")
        case .downloading(let fraction): return "\(tr("下载中")) \(Int(fraction * 100))%"
        case .verifying: return tr("正在校验 SHA256…")
        case .installing: return tr("正在安装…")
        case .failed(let message): return message
        }
    }

    private var updateIsError: Bool {
        if case .failed = manager.updateState { return true }
        return false
    }

    private var isUpdating: Bool {
        switch manager.updateState {
        case .checking, .downloading, .verifying, .installing: return true
        case .idle, .failed: return false
        }
    }

    private func runUpdate(_ operation: @escaping () async throws -> Void) {
        Task {
            do { try await operation() }
            catch { /* updateState already carries the message */ }
        }
    }

    private func chooseFile(message: String, onSelect: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = message
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            onSelect(url.path)
        }
    }
}

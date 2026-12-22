import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(CoreController.self) private var controller
    @Environment(CoreProcessManager.self) private var manager
    @Environment(Settings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("来源", selection: Binding(
                    get: { manager.source },
                    set: { newValue in Task { await manager.setSource(newValue) } }
                )) {
                    Text("内置内核").tag(CoreSource.bundled)
                    Text("外部内核").tag(CoreSource.downloaded)
                }
                .pickerStyle(.menu)

                LabeledContent("当前使用") {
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
                        LabeledContent("手动路径") {
                            HStack(spacing: 8) {
                                TextField("", text: $settings.corePath)
                                    .textFieldStyle(.roundedBorder)
                                    .lineLimit(1)
                                    .frame(minWidth: 260)
                                    .onSubmit { controller.redetect() }
                                Button("选择…") {
                                    chooseFile(message: "选择 yamabiko 可执行文件") { path in
                                        settings.corePath = path
                                        controller.redetect()
                                    }
                                }
                                .fixedSize()
                            }
                        }
                        Text("填写后优先使用该路径；留空则使用 Kodama 已下载的版本。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    LabeledContent("版本管理") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Button("检查更新") { runUpdate { try await manager.checkForUpdates() } }
                                Button("下载并安装") { runUpdate { try await manager.installLatest() } }
                                    .keyboardShortcut(.defaultAction)
                                Button("回退") { runUpdate { try await manager.rollback() } }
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
                                Text("内核运行中时不可更新或切换，请先停止。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("内核")
            } footer: {
                Text(manager.source == .bundled
                     ? "默认使用随 Kodama 打包的内置内核。切换到外部内核时会先停止当前核心。"
                     : "外部内核包括 Kodama 下载的版本或你手动指定的可执行文件。切换来源会先停止当前核心。")
            }

            Section {
                LabeledContent("配置文件") {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        TextField("yamabiko.toml", text: $settings.configPath)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1)
                        Button("选择…") {
                            chooseFile(message: "选择 yamabiko.toml") { path in
                                settings.configPath = path
                                controller.redetect()
                            }
                        }
                        .fixedSize()
                    }
                }

                LabeledContent("控制端口") {
                    Text("\(manager.controlPort)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                LabeledContent("启动模式") {
                    Picker("", selection: Binding(
                        get: { controller.mode },
                        set: { controller.setMode($0) }
                    )) {
                        Text("代理模式").tag(CoreMode.proxy)
                        Text("网卡模式").tag(CoreMode.tun)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }

                if controller.hasConfigBackup {
                    HStack {
                        Spacer()
                        Button("从备份恢复配置") { controller.restoreConfigBackup() }
                    }
                }

                Toggle("详细日志（verbose）", isOn: $settings.coreVerbose)

                HStack {
                    Spacer()
                    Button("重新检测") { controller.redetect() }
                }
            } header: {
                Text("配置")
            } footer: {
                Text("控制端口从配置文件中的 control 地址读取，用于连接本地控制 API。详细日志会在启动核心时追加 -v（下次启动核心生效）。网卡模式：配置里写 tun-addr 且不留 socks-listen，启动时会请求管理员授权。")
            }

            Section("菜单栏") {
                Toggle("显示当前出口名称", isOn: $settings.showExitInMenuBar)
                Toggle("显示实时下行速率", isOn: $settings.showRateInMenuBar)
                
                Toggle("在 Dock 中显示图标", isOn: $settings.showDockIcon)
                    .onChange(of: settings.showDockIcon) { _, show in
                        NSApp.setActivationPolicy(show ? .regular : .accessory)
                    }
            }

            Section {
                Picker("状态刷新间隔", selection: $settings.pollInterval) {
                    Text("2 秒").tag(2.0)
                    Text("3 秒").tag(3.0)
                    Text("5 秒").tag(5.0)
                    Text("10 秒").tag(10.0)
                }
            } header: {
                Text("刷新")
            } footer: {
                Text("节点健康检查由 yamabiko 自行探测；Kodama 仅在展开菜单时按需刷新节点列表。")
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 600, minHeight: 520)
        .background(WindowActivation())
    }

    private var activeCoreTitle: String {
        guard let binary = manager.activeBinary else {
            return manager.source == .bundled ? "未找到内置内核" : "未找到外部内核"
        }
        let label = binary.source == .bundled ? "内置内核" : "外部内核"
        return "\(label) · \(binary.version) (\(binary.arch))"
    }

    private var activeCoreDetail: String? {
        guard let binary = manager.activeBinary else {
            return manager.source == .bundled
                ? "请将 yamabiko-arm64 / yamabiko-x86_64 放入 Resources/Core/。"
                : "可点击“检查更新/下载并安装”，或手动指定可执行文件路径。"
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
                return "发现 \(release.version)（\(release.arch)），可下载安装。"
            }
            return manager.lastCheckAt == nil ? "尚未检查更新。" : "已是最新，或无可安装版本。"
        case .checking: return "正在检查 GitHub Releases…"
        case .downloading(let fraction): return "下载中 \(Int(fraction * 100))%"
        case .verifying: return "正在校验 SHA256…"
        case .installing: return "正在安装…"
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

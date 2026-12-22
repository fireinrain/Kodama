import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(CoreController.self) private var controller
    @Environment(CoreProcessManager.self) private var manager
    @Environment(Settings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("内核来源") {
                Picker("来源", selection: Binding(
                    get: { manager.source },
                    set: { newValue in Task { await manager.setSource(newValue) } }
                )) {
                    Text("内置内核（默认）").tag(CoreSource.bundled)
                    Text("外部内核（下载 / 手动）").tag(CoreSource.downloaded)
                }
                .pickerStyle(.segmented)

                Text(activeCoreDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                if manager.source == .downloaded {
                    LabeledContent("手动路径") {
                        HStack {
                            TextField("留空则使用 Kodama 下载的版本", text: $settings.corePath)
                                .onSubmit { controller.redetect() }
                            Button("选择…") {
                                chooseFile(message: "选择 yamabiko 可执行文件") { path in
                                    settings.corePath = path
                                    controller.redetect()
                                }
                            }
                        }
                    }
                    Text("手动路径优先于 Kodama 下载的版本；留空时使用已下载版本。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack {
                        Button("检查更新") { runUpdate { try await manager.checkForUpdates() } }
                        Button("下载并安装") { runUpdate { try await manager.installLatest() } }
                        Button("回退版本") { runUpdate { try await manager.rollback() } }
                    }
                    .disabled(manager.isRunning || isUpdating)

                    if case .downloading(let fraction) = manager.updateState {
                        ProgressView(value: fraction)
                    }

                    Text(updateDescription)
                        .font(.caption)
                        .foregroundStyle(updateIsError ? .red : .secondary)
                }
            }

            Section("配置") {
                LabeledContent("配置文件") {
                    HStack {
                        TextField("yamabiko.toml", text: $settings.configPath)
                        Button("选择…") {
                            chooseFile(message: "选择 yamabiko.toml") { path in
                                settings.configPath = path
                                controller.redetect()
                            }
                        }
                    }
                }
                Button("重新检测核心与配置") { controller.redetect() }
            }

            Section("状态栏") {
                Toggle("显示当前出口名", isOn: $settings.showExitInMenuBar)
                Toggle("显示下行速率", isOn: $settings.showRateInMenuBar)
            }

            Section("刷新") {
                Picker("状态刷新间隔", selection: $settings.pollInterval) {
                    Text("2 秒").tag(2.0)
                    Text("3 秒").tag(3.0)
                    Text("5 秒").tag(5.0)
                    Text("10 秒").tag(10.0)
                }
                Text("节点健康检查由 yamabiko 探测，仅在展开菜单时按需刷新。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(16)
        .frame(minWidth: 560, minHeight: 430)
        .background(WindowActivation())
    }

    private var activeCoreDescription: String {
        guard let binary = manager.activeBinary else {
            return manager.source == .bundled
                ? "未找到内置内核：请把 yamabiko 放进 Resources/Core/。"
                : "外部内核不可用：请下载，或在下方指定手动路径。"
        }
        let label = binary.source == .bundled ? "内置" : "外部"
        return "\(label) · \(binary.version) · \(binary.arch) · \(binary.path)"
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

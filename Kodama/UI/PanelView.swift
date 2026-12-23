import AppKit
import SwiftUI

/// The station board: a window drawn the way a railway draws things for its
/// passengers. The exit in use is a station sign; every exit is a service on
/// the board (ring = running, triangle = slow, cross = no answer); lanes are
/// listed under the sign and paths are drawn as tracks.
///
/// A SwiftUI port of yamabiko's Flutter panel (`gui/lib/rail.dart` and the
/// dashboard in `gui/lib/main.dart`), fed by the same local control API.
struct PanelView: View {
    @Environment(CoreController.self) private var controller
    @Environment(Settings.self) private var settings

    @State private var tab = 0
    @State private var toml = ""
    @State private var dirty = false
    @State private var saveNote: String?

    @State private var connections: [Connection] = []
    @State private var names: NamesInfo?
    @State private var socks: SocksKeys?
    @State private var qrImages: [String: NSImage] = [:]
    @State private var newKeyName = ""
    @State private var newLaneName = ""
    @State private var nameQuery = ""
    @State private var nameTry: NameTry?
    @State private var panelError: String?

    @State private var formSection = 0
    @State private var configPane = 0
    @State private var clashText = ""
    @State private var clashResult: ClashImportResult?
    @State private var clashNote: String?
    @State private var clashSourceDir: String?
    @AppStorage("lastSubscriptionURL") private var importURL = ""
    @State private var importFormat: RuleSourceFormat = .auto
    @State private var importingRules = false
    @State private var fields: [String: ConfigValue] = [:]
    @State private var fieldEdits: [String: ConfigValue] = [:]
    @State private var numberEdits: [String: String] = [:]
    @State private var listAdditions: [String: String] = [:]
    @State private var fieldsNote: String?
    @State private var rules: [NameRule] = []
    @State private var ruleFilter = ""
    @State private var durationEdits: [String: String] = [:]
    @State private var subURL = ""
    @State private var subInfo: SubscriptionInfo?
    @State private var pendingRevoke: String?
    @State private var panelLogs: [LogEntry] = []
    @State private var logAfter: UInt64 = 0
    @State private var logFollow = true
    @State private var logSearch = ""
    @State private var nodeLinkInput = ""
    @State private var history: [(down: Double, up: Double)] = []
    @State private var trainX: CGFloat = 0
    @AppStorage("panelLine") private var lineChoice = 0
    @AppStorage("panelNight") private var nightMode = false
    @AppStorage("panelLang") private var langRaw = PanelLang.zh.rawValue

    private var lang: PanelLang { PanelLang(rawValue: langRaw) ?? .zh }

    /// The panel speaks English, Chinese and Japanese, as yamabiko's does.
    /// Strings without an entry stay in the source language (Chinese).
    func tr(_ zh: String) -> String { PanelStrings.tr(zh, language: lang) }



    private var api: ControlAPIClient { controller.manager.apiClient }

    private var status: CoreStatus? { controller.status }
    private var exits: [String] { status?.exits ?? [] }
    private var lanes: [Lane] { status?.lanes ?? [] }
    private var paths: [PathStat] { status?.paths ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            stationSign
            Picker("", selection: $tab) {
                Text(tr("看板")).tag(0)
                Text(tr("应用")).tag(1)
                Text(tr("域名")).tag(2)
                Text(tr("连接")).tag(3)
                Text(tr("设备")).tag(4)
                Text(tr("设置")).tag(5)
                Text(tr("日志")).tag(6)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            switch tab {
            case 1: appsView
            case 2: namesView
            case 3: connectionsView
            case 4: devicesView
            case 5: configPage
            case 6: logsView
            default: board
            }
        }
        .frame(minWidth: 620, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        // A menu-bar app is not activated when a SwiftUI window opens; this
        // brings the panel forward instead of leaving it behind other apps.
        // Normal level, so Mission Control still shows it.
        .background(WindowActivation(floating: false))
        .onAppear {
            // Safety net: if a menu tracking notification was missed, opening
            // the panel must not leave the figures frozen.
            controller.resumeStatusPolling()
            loadConfig()
            Task {
                await controller.refreshNodesIfStale()
                await controller.refreshLogs()
            }
        }
        .onChange(of: tab) { _, newTab in
            Task {
                switch newTab {
                case 1, 5: await loadFields()
                case 2: await loadNames()
                case 3: await loadConnections()
                case 4: await loadSocks()
                default: break
                }
            }
        }
        .onChange(of: controller.mode) { _, _ in
            // Switching proxy/adapter rewrites the configuration: keep the raw
            // editor in step unless it has unsaved edits.
            if !dirty { loadConfig() }
        }
        .onChange(of: controller.bytesDownPerSec) { _, newValue in
            history.append((Double(newValue), Double(controller.bytesUpPerSec)))
            if history.count > 24 {
                history.removeFirst(history.count - 24)
            }
        }
        .preferredColorScheme(nightMode ? .dark : nil)
    }

    // MARK: - Board

    private var board: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let error = controller.lastError {
                    messageRow(error, tint: .red)
                } else if let notice = controller.notice {
                    messageRow(notice, tint: .secondary)
                }
                serviceBoard
                lineSection
                routeSection
                if !lanes.isEmpty { lanesBoard }
            }
            .padding(20)
        }
    }

    // MARK: - Config page (form or raw TOML)

    @ViewBuilder
    private var configPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("", selection: $configPane) {
                Text(tr("表单")).tag(0)
                Text(tr("原始 TOML")).tag(1)
                Text(tr("迁移")).tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
            switch configPane {
            case 0: fieldsForm
            case 2: migrateView
            default: configEditor
            }
        }
    }

    // MARK: - Migrating Clash / Mihomo rules

    private var migrateView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(tr("从 Clash / Mihomo / sing-box 导入规则"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Picker("", selection: $importFormat) {
                    ForEach(RuleSourceFormat.allCases, id: \.self) { Text($0.title) }
                }
                .labelsHidden()
                .frame(width: 130)
                Button(tr("选择文件…")) { openClashFile() }
                Button(tr("解析并预览")) { convertClash() }
                    .disabled(clashText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 8) {
                TextField("https://…/subscribe", text: $importURL)
                    .textFieldStyle(.roundedBorder)
                Button(tr("导入订阅")) { Task { await importSubscriptionRules() } }
                    .disabled(importURL.trimmingCharacters(in: .whitespaces).isEmpty || importingRules)
                if importingRules { ProgressView().controlSize(.small) }
            }

            TextEditor(text: $clashText)
                .font(.system(size: 11, design: .monospaced))
                .frame(height: 90)
                .padding(6)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))

            if let clashNote {
                Text(clashNote)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if let result = clashResult {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(tr("规则")) \(result.rules.count) · \(tr("直连网段")) \(result.directCIDRs.count) · Lane \(result.lanes.count) · \(tr("不支持")) \(result.unsupported.count)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        Text(result.toml)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))

                        if !result.unsupported.isEmpty {
                            Text(tr("不支持、需要手动处理："))
                                .font(.system(size: 11, weight: .semibold))
                            ForEach(result.unsupported, id: \.self) { line in
                                Text("• \(line)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.orange)
                            }
                        }
                        ForEach(result.notes, id: \.self) { line in
                            Text("· \(line)")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 8) {
                            Button(tr("应用到表单")) { applyClash(result) }
                                .disabled(!controller.isRunning)
                            Button(tr("复制 TOML")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(result.toml, forType: .string)
                            }
                        }
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(20)
        // Without this the VStack has no flexible child before a preview
        // exists, so SwiftUI centres it and leaves a blank band above the sign.
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func openClashFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            clashText = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            clashNote = url.lastPathComponent
            clashSourceDir = url.deletingLastPathComponent().path
            clashResult = nil
        }
    }

    private func convertClash() {
        let text = SubscriptionFetcher.decodeBase64IfAny(clashText)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"),
           let config = SingBoxImporter.parse(text) {
            clashResult = SingBoxImporter.convert(config)
            clashNote = tr("已按 sing-box 解析，请检查下面的预览。")
        } else if trimmed.contains("rules:") || trimmed.contains("proxies:") || trimmed.contains("proxy-groups:") {
            let config = ClashImporter.parse(text)
            clashResult = ClashImporter.convert(config, baseDir: clashSourceDir)
            clashNote = tr("已按 Clash / Mihomo 解析，请检查下面的预览。")
        } else if !text.isEmpty && text != clashText {
            clashText = text
            convertClash()
            return
        } else {
            clashResult = nil
            clashNote = tr("无法识别内容：需要 Clash YAML 或 sing-box JSON。")
        }
    }

    private func importSubscriptionRules() async {
        importingRules = true
        defer { importingRules = false }
        do {
            let text = try await SubscriptionFetcher.fetch(importURL, format: importFormat)
            clashText = text
            clashNote = tr("订阅已下载，请检查后解析。")
            clashResult = nil
            convertClash()
        } catch {
            clashNote = error.localizedDescription
        }
    }

    /// Fills the form's pending edits with the migrated rules; the core
    /// validates them when the form is saved.
    private func applyClash(_ result: ClashImportResult) {
        guard controller.isRunning else { return }

        var rules = fieldEdits["route_rules"]?.stringList ?? fields["route_rules"]?.stringList ?? []
        for rule in result.rules where !rules.contains(rule) { rules.append(rule) }
        fieldEdits["route_rules"] = .array(rules.map { ConfigValue.string($0) })

        if !result.directCIDRs.isEmpty {
            var direct = fieldEdits["direct"]?.stringList ?? fields["direct"]?.stringList ?? []
            for cidr in result.directCIDRs where !direct.contains(cidr) { direct.append(cidr) }
            fieldEdits["direct"] = .array(direct.map { ConfigValue.string($0) })
        }
        if let domestic = result.domestic {
            fieldEdits["domestic"] = .string(domestic)
        }
        if !result.lanes.isEmpty {
            var lanes = (fieldEdits["lanes"] ?? fields["lanes"] ?? ConfigValue.object([:])).objectValue ?? [:]
            for lane in result.lanes where lanes[lane] == nil {
                lanes[lane] = .string(nodeChoices.first ?? "")
            }
            fieldEdits["lanes"] = .object(lanes)
        }

        configPane = 0
        formSection = fieldGroups.firstIndex { $0.0 == "路由与 DNS" } ?? formSection
        fieldsNote = tr("已填入迁移结果，请检查后点「保存」。")
    }

    // MARK: - Config editor

    private var configEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(settings.configPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                Button(tr("重新载入")) { loadConfig() }
                if ConfigModeEditor.hasBackup(for: settings.configPath) {
                    Button(tr("从备份恢复")) { restoreBackup() }
                }
                Button(tr("保存")) { saveConfig() }
                    .keyboardShortcut("s")
                    .disabled(controller.isRunning || controller.isBusy || !dirty)
            }

            Group {
                if controller.isRunning || controller.isBusy {
                    // Read-only, but still scrollable and selectable: a
                    // disabled TextEditor would not scroll at all.
                    ScrollView {
                        Text(toml)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                    }
                } else {
                    TextEditor(text: $toml)
                        .font(.system(size: 12, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .onChange(of: toml) { _, _ in dirty = true }
                }
            }
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))

            HStack {
                if controller.isRunning || controller.isBusy {
                    Text(tr("核心运行中，配置只读；请先停止核心。"))
                        .foregroundStyle(.orange)
                } else if let saveNote {
                    Text(saveNote).foregroundStyle(.secondary)
                } else if dirty {
                    Text(tr("有未保存的修改。")).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .font(.system(size: 11))
        }
        .padding([.horizontal, .bottom], 20)
    }

    private func loadConfig() {
        toml = (try? String(contentsOfFile: settings.configPath, encoding: .utf8)) ?? ""
        dirty = false
        saveNote = nil
    }

    private func saveConfig() {
        let path = settings.configPath
        let backup = ConfigModeEditor.backupURL(for: path)
        if !FileManager.default.fileExists(atPath: backup.path),
           let original = try? String(contentsOfFile: path, encoding: .utf8) {
            try? original.write(to: backup, atomically: true, encoding: .utf8)
        }
        do {
            try toml.write(toFile: path, atomically: true, encoding: .utf8)
            dirty = false
            saveNote = tr("已保存；重启核心后生效。")
            controller.redetect()
        } catch {
            saveNote = "\(tr("保存失败："))\(error.localizedDescription)"
        }
    }

    private func restoreBackup() {
        do {
            if try ConfigModeEditor.restoreBackup(for: settings.configPath) {
                loadConfig()
                saveNote = tr("已从备份恢复。")
                controller.redetect()
            }
        } catch {
            saveNote = "\(tr("恢复失败："))\(error.localizedDescription)"
        }
    }

    // MARK: - Station sign (port of rail.dart StationSign)

    private static let lineColors: [Color] = [
        Color(red: 0.05, green: 0.45, blue: 0.30),
        Color(red: 0.15, green: 0.35, blue: 0.65),
        Color(red: 0.65, green: 0.15, blue: 0.20),
        Color(red: 0.55, green: 0.35, blue: 0.10),
        Color(red: 0.35, green: 0.25, blue: 0.55),
        Color(red: 0.82, green: 0.12, blue: 0.37),
    ]
    private static let lineNames = ["常磐线（绿）", "蓝色", "红色", "橙色", "紫色", "粉色"]

    private var lineColor: Color {
        Self.lineColors[min(max(lineChoice, 0), Self.lineColors.count - 1)]
    }

    private var stationSign: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                numbering
                VStack(spacing: 2) {
                    Text(activeName)
                        .font(.system(size: 32, weight: .heavy, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if controller.phase == .switching {
                        Text(tr("切换中…"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(lineColor)
                    } else if !activeAddress.isEmpty {
                        Text(activeAddress)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let finishing = status?.finishing, !finishing.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(finishing) { old in
                                Text("\(exitParts(old.name).name) · \(old.connections)")
                                    .font(.system(size: 10))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .trailing, spacing: 6) {
                    Button {
                        Task { await controller.toggle() }
                    } label: {
                        Label(controller.isRunning ? tr("停止核心") : tr("启动核心"),
                              systemImage: controller.isRunning ? "stop.circle" : "play.circle")
                    }
                    .buttonStyle(.bordered)
                    .disabled(controller.isBusy)
                    if status?.stats?.secured == true {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 18))
                            .foregroundStyle(lineColor)
                            .help(tr("本次会话使用后量子密钥（ML-KEM-768）"))
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)

            band
            neighbours

            HStack(spacing: 18) {
                // Kept on the left: a menu opened at the right edge would spill
                // past the panel's boundary.
                paletteMenu
                languageMenu
                figure(tr("运行"), controller.uptimeText ?? statusWord)
                figure(tr("下行"), CoreController.formatRate(controller.bytesDownPerSec))
                figure(tr("上行"), CoreController.formatRate(controller.bytesUpPerSec))
                Spacer()
                figure(tr("版本"), status?.version ?? "—")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            if history.count > 1 {
                Canvas { context, size in
                    drawHistory(context: context, size: size)
                }
                .frame(height: 26)
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
            }
        }
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var numbering: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("YB")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(lineColor)
            Text(String(format: "%02d", stationNumber))
                .font(.system(size: 24, weight: .heavy, design: .rounded))
                .monospacedDigit()
        }
    }

    private var band: some View {
        ZStack {
            lineColor.frame(height: 24)
            if controller.phase == .switching { runningTrain }
            Rectangle()
                .fill(Color(nsColor: .textBackgroundColor))
                .frame(width: 24, height: 24)
            Rectangle()
                .fill(lineColor)
                .frame(width: 13, height: 13)
        }
    }

    /// A light running along the band while a move is under way.
    private var runningTrain: some View {
        GeometryReader { geo in
            Capsule()
                .fill(.white.opacity(0.9))
                .frame(width: 26, height: 7)
                .offset(x: trainX * max(geo.size.width - 26, 0),
                        y: (geo.size.height - 7) / 2)
                .animation(.linear(duration: 1.1).repeatForever(autoreverses: false), value: trainX)
        }
        .frame(height: 24)
        .onAppear { trainX = 1 }
        .onDisappear { trainX = 0 }
    }

    private var languageMenu: some View {
        Menu {
            ForEach(PanelLang.allCases, id: \.self) { language in
                Button {
                    langRaw = language.rawValue
                } label: {
                    if language == lang {
                        Label(language.name, systemImage: "checkmark")
                    } else {
                        Text(language.name)
                    }
                }
            }
        } label: {
            Image(systemName: "globe")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var paletteMenu: some View {
        Menu {
            ForEach(0..<Self.lineColors.count, id: \.self) { index in
                Button {
                    lineChoice = index
                } label: {
                    if index == lineChoice {
                        Label(tr(Self.lineNames[index]), systemImage: "checkmark")
                    } else {
                        Text(tr(Self.lineNames[index]))
                    }
                }
            }
            Divider()
            Toggle(tr("夜间模式"), isOn: $nightMode)
        } label: {
            Image(systemName: "paintpalette")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func drawHistory(context: GraphicsContext, size: CGSize) {
        let peak = history.map { max($0.down, $0.up) }.max() ?? 1
        let scale = max(peak, 1)

        func path(_ value: (Int) -> Double) -> Path {
            var p = Path()
            let count = history.count
            guard count > 1 else { return p }
            for i in 0..<count {
                let x = size.width * CGFloat(i) / CGFloat(count - 1)
                let y = size.height - size.height * CGFloat(min(1, value(i) / scale))
                if i == 0 {
                    p.move(to: CGPoint(x: x, y: y))
                } else {
                    p.addLine(to: CGPoint(x: x, y: y))
                }
            }
            return p
        }

        context.stroke(path { history[$0].down }, with: .color(.green), lineWidth: 1.5)
        context.stroke(path { history[$0].up }, with: .color(.orange), lineWidth: 1)
    }

    private var neighbours: some View {
        HStack {
            if let prev = neighbourExits.0 {
                Button { Task { await controller.switchExit(prev) } } label: {
                    Label(exitParts(prev).name, systemImage: "arrow.left")
                }
                .buttonStyle(.plain)
                .disabled(!controller.isRunning)
            }
            Spacer()
            if let next = neighbourExits.1 {
                Button { Task { await controller.switchExit(next) } } label: {
                    Label(exitParts(next).name, systemImage: "arrow.right")
                }
                .buttonStyle(.plain)
                .disabled(!controller.isRunning)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
        }
    }

    private var statusWord: String {
        switch controller.phase {
        case .running: return tr("运行中")
        case .degraded: return tr("降级")
        case .stopped: return tr("未运行")
        case .starting: return tr("启动中")
        case .stopping: return tr("停止中")
        case .switching: return tr("切换中")
        case .error: return tr("异常")
        }
    }

    /// "name=address" is how exits with their own address are listed.
    private func exitParts(_ exit: String) -> (name: String, address: String) {
        let parts = exit.split(separator: "=", maxSplits: 1).map(String.init)
        if parts.count == 2 { return (parts[0], parts[1]) }
        return (exit, "")
    }

    private var activeName: String {
        exitParts(controller.currentExit.isEmpty ? "—" : controller.currentExit).name
    }

    private var activeAddress: String { exitParts(controller.currentExit).address }

    /// With two exits the other is the next station; more make it a loop line.
    private var neighbourExits: (String?, String?) {
        let list = exits
        guard let at = list.firstIndex(of: controller.currentExit) else { return (nil, nil) }
        if list.count == 2 { return (nil, list[1 - at]) }
        if list.count > 2 {
            return (list[(at - 1 + list.count) % list.count], list[(at + 1) % list.count])
        }
        return (nil, nil)
    }

    private var stationNumber: Int {
        guard let at = exits.firstIndex(of: controller.currentExit) else { return 0 }
        return at + 1
    }

    // MARK: - Service board (exits)

    private var serviceBoard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader(tr("運転標"), detail: tr("点击切换出口"))
            if exits.isEmpty {
                emptyRow(controller.isRunning ? tr("配置中没有 exits / nodes") : tr("启动后可用"))
            }
            ForEach(Array(exits.enumerated()), id: \.offset) { _, name in
                Button {
                    Task { await controller.switchExit(name) }
                } label: {
                    HStack(spacing: 10) {
                        Text(mark(for: name))
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(markColor(for: name))
                            .frame(width: 24)
                        Text(name)
                            .font(.system(size: 14, weight: name == controller.currentExit ? .bold : .regular))
                        Spacer()
                        if let node = node(for: name) {
                            Text("\(node.transport) · \(node.rttMs) ms")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        if name == controller.currentExit {
                            Text(tr("在勤"))
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!controller.isRunning)
                Divider().padding(.leading, 46)
            }
        }
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
    }

    /// Railway marks: ◎ in service, ○ in service elsewhere, △ slow, ✕ suspended.
    private func mark(for name: String) -> String {
        if name == controller.currentExit { return "◎" }
        guard let node = node(for: name) else { return "○" }
        if !node.ok { return "✕" }
        return node.rttMs >= 400 ? "△" : "○"
    }

    private func markColor(for name: String) -> Color {
        if name == controller.currentExit { return .green }
        guard let node = node(for: name) else { return .secondary }
        if !node.ok { return .red }
        return node.rttMs >= 400 ? .orange : .secondary
    }

    private func node(for name: String) -> Node? {
        controller.nodes.first { $0.displayName == name || $0.name == name }
    }

    // MARK: - Lanes

    private var lanesBoard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader(tr("Lane 线路"), detail: tr("可为每条 lane 选择出口"))
            ForEach(lanes) { lane in
                HStack(spacing: 10) {
                    Circle()
                        .fill(laneColor(lane))
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(lane.name)
                            .font(.system(size: 13, weight: .semibold))
                        Text(laneState(lane))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let loss = lane.loss {
                        Text(String(format: "loss %.1f%%", loss))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Menu {
                        ForEach(exits, id: \.self) { name in
                            Button(name) {
                                Task { await controller.switchExit(name, lane: lane.name) }
                            }
                            .disabled(name == lane.exit)
                        }
                    } label: {
                        Text(lane.exit.isEmpty ? tr("选择") : lane.exit)
                            .font(.system(size: 11))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(!controller.isRunning)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                Divider().padding(.leading, 30)
            }
        }
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
    }

    private func laneState(_ lane: Lane) -> String {
        if lane.starting == true { return "\(tr("入换中：等待")) \(lane.exit)" }
        if lane.closed { return tr("停运：节点无应答") }
        if let problem = lane.problem { return "\(tr("故障："))\(problem)" }
        if let on = lane.on, !on.isEmpty { return "\(tr("运行于")) \(on)" }
        return tr("运行中")
    }

    private func laneColor(_ lane: Lane) -> Color {
        if lane.closed || lane.problem != nil { return .red }
        if lane.starting == true { return .orange }
        return .green
    }

    // MARK: - Line (traffic and figures, port of the Service page)

    private var stats: TrafficStats? { status?.stats }

    private var lineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Line")
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(tr("流量")) · \(tr("到")) \(axisText)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 10) {
                        legendDot(lineColor, tr("下行"))
                        legendDot(.orange, tr("上行"))
                        Text(tr("最近 2 分钟"))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                Canvas { context, size in
                    drawTraffic(context: context, size: size)
                }
                .frame(height: 110)
            }
            .padding(12)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                figureCard(tr("下行"), bpsText(controller.bytesDownPerSec),
                           detail: "\(tr("累计")) \(byteTotal(stats?.bytesDown))")
                figureCard(tr("上行"), bpsText(controller.bytesUpPerSec),
                           detail: "\(tr("累计")) \(byteTotal(stats?.bytesUp))")
                figureCard(tr("往返"), rttText, detail: "\(tr("最短")) \(minRttText)")
                figureCard(tr("容量"), mbpsText(stats?.btlbwMbps), detail: nil)
                figureCard(tr("入站丢包"), String(format: "%.2f %%", stats?.lossPct ?? 0), detail: nil)
                figureCard(tr("修复"), "\(stats?.recovered ?? 0) / \(stats?.delivered ?? 0)", detail: nil)
                figureCard(tr("丢弃尺寸"), droppedSizes, detail: nil)
                figureCard(tr("最大报文"), "\(stats?.maxWire ?? 0) B", detail: nil)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(lineColor)
                .frame(width: 4, height: 14)
            Text(text)
                .font(.system(size: 14, weight: .bold))
        }
        .padding(.top, 4)
    }

    private func legendDot(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func figureCard(_ title: String, _ value: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let detail {
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
    }

    private func bpsText(_ bytesPerSec: UInt64) -> String {
        let bits = Double(bytesPerSec) * 8
        if bits >= 1_000_000 { return String(format: "%.1f Mbit/s", bits / 1_000_000) }
        if bits >= 1_000 { return String(format: "%.0f kbit/s", bits / 1_000) }
        return String(format: "%.0f bit/s", bits)
    }

    private func mbpsText(_ mbps: Double?) -> String {
        String(format: "%.1f Mbit/s", mbps ?? 0)
    }

    private func byteTotal(_ bytes: UInt64?) -> String {
        let value = Double(bytes ?? 0)
        if value >= 1_000_000_000 { return String(format: "%.1f GB", value / 1_000_000_000) }
        if value >= 1_000_000 { return String(format: "%.1f MB", value / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1f KB", value / 1_000) }
        return "\(Int(value)) B"
    }

    private var rttText: String { String(format: "%.1f ms", stats?.rttMs ?? 0) }
    private var minRttText: String { String(format: "%.1f ms", stats?.minRttMs ?? 0) }

    private var droppedSizes: String {
        guard let stats else { return tr("无") }
        let lo = stats.windowLo ?? 0
        let hi = stats.windowHi ?? 0
        guard lo != 0 || hi != 0 else { return tr("无") }
        return "\(lo)–\(hi) B"
    }

    /// The chart's top, in Mbit/s: the next round step above the peak.
    private var axisMbps: Double {
        let peakBits = (history.map { max($0.down, $0.up) }.max() ?? 0) * 8
        let mbps = peakBits / 1_000_000
        let steps: [Double] = [0.1, 0.25, 0.5, 1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]
        return steps.first { $0 >= mbps } ?? (mbps * 1.2)
    }

    private var axisText: String { String(format: "%.1f Mbit/s", axisMbps) }

    private func drawTraffic(context: GraphicsContext, size: CGSize) {
        let full = axisMbps * 1_000_000 / 8 // bytes per second at full height
        for fraction in [0.25, 0.5, 0.75] {
            var grid = Path()
            let y = size.height * fraction
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(grid, with: .color(.secondary.opacity(0.15)), lineWidth: 0.5)
        }
        func path(_ value: (Int) -> Double) -> Path {
            var p = Path()
            let count = history.count
            guard count > 1 else { return p }
            for i in 0..<count {
                let x = size.width * CGFloat(i) / CGFloat(count - 1)
                let fraction = min(1, value(i) / full)
                let y = size.height - size.height * CGFloat(fraction)
                if i == 0 {
                    p.move(to: CGPoint(x: x, y: y))
                } else {
                    p.addLine(to: CGPoint(x: x, y: y))
                }
            }
            return p
        }
        context.stroke(path { history[$0].down }, with: .color(lineColor), lineWidth: 1.5)
        context.stroke(path { history[$0].up }, with: .color(.orange), lineWidth: 1)
    }

    // MARK: - Route (hop line map)

    private var routeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Route")
            VStack(alignment: .leading, spacing: 14) {
                ZStack {
                    Rectangle()
                        .fill(lineColor)
                        .frame(height: 3)
                    HStack(spacing: 0) {
                        routeDot
                        Spacer()
                        routeDot
                    }
                }
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("这里")).font(.system(size: 12, weight: .semibold))
                        Text(controller.modeText)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("hop \(paths.first?.pathID ?? 0)")
                            .font(.system(size: 12, weight: .semibold))
                        Text("\(rttText) · \(String(format: "%.1f", stats?.lossPct ?? 0)) % \(tr("丢失"))")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
        }
    }

    private var routeDot: some View {
        Circle()
            .fill(Color(nsColor: .windowBackgroundColor))
            .overlay(Circle().stroke(lineColor, lineWidth: 3))
            .frame(width: 13, height: 13)
    }

    // MARK: - Logs (paging and follow, port of logs.dart)

    private var filteredPanelLogs: [LogEntry] {
        let needle = logSearch.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return panelLogs }
        return panelLogs.filter { $0.text.lowercased().contains(needle) }
    }

    private var logsView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField(tr("搜索日志"), text: $logSearch)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                Toggle(tr("跟随"), isOn: $logFollow)
                Spacer()
                Button(tr("读取到末尾")) { Task { await readLogs(reset: true) } }
                Button(tr("刷新")) { Task { await readLogs() } }
                Button(tr("清屏")) { panelLogs = [] }
            }
            .padding(10)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filteredPanelLogs) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\(entry.n)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text(entry.text)
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                            .id(entry.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .onChange(of: panelLogs.count) { _, _ in
                    guard logFollow, let last = filteredPanelLogs.last else { return }
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
        .task { await readLogs(reset: true) }
        .task(id: logFollow) {
            guard logFollow else { return }
            while !Task.isCancelled && logFollow {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await readLogs()
            }
        }
    }

    /// Reads every line after the cursor; `reset` jumps to the newest first.
    private func readLogs(reset: Bool = false) async {
        guard controller.isRunning else { return }
        if reset {
            logAfter = 0
            panelLogs = []
        }
        do {
            let page = try await api.logs(after: logAfter)
            logAfter = page.last
            panelLogs.append(contentsOf: page.lines.map {
                LogEntry(n: $0.n, text: $0.text, source: .core)
            })
            if panelLogs.count > 2000 {
                panelLogs.removeFirst(panelLogs.count - 2000)
            }
        } catch {
            // The log is best-effort; the core may be stopping.
        }
    }

    // MARK: - Devices (proxy keys)

    private var devicesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let panelError { messageRow(panelError, tint: .red) }

                HStack(spacing: 8) {
                    Text(socks?.listen ?? tr("socks-listen 未设置"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    if let listen = socks?.listen, SocksLink.isLoopback(listen) {
                        Text(tr("仅本机"))
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                    Spacer()
                    TextField(tr("新设备名"), text: $newKeyName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)
                    Button(tr("添加")) { Task { await addKey() } }
                        .disabled(!controller.isRunning || newKeyName.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button(tr("刷新")) { Task { await loadSocks() } }
                }

                if !controller.isRunning {
                    emptyRow(tr("启动核心后可管理设备密钥。"))
                } else if let socks, socks.keys.isEmpty {
                    emptyRow(tr("还没有设备密钥。"))
                }

                ForEach(socks?.keys ?? []) { key in
                    keyCard(key)
                }
            }
            .padding(20)
        }
        .confirmationDialog(
            tr("吊销设备密钥？"),
            isPresented: Binding(
                get: { pendingRevoke != nil },
                set: { if !$0 { pendingRevoke = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("\(tr("吊销")) \(pendingRevoke ?? "")", role: .destructive) {
                if let name = pendingRevoke {
                    Task { await removeKey(name) }
                }
                pendingRevoke = nil
            }
            Button(tr("取消"), role: .cancel) { pendingRevoke = nil }
        } message: {
            Text(tr("该设备的分享链接会立即失效。"))
        }
    }

    private func keyCard(_ key: SocksKey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(key.name)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(role: .destructive) {
                    pendingRevoke = key.name
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
            ForEach(Array(key.links.enumerated()), id: \.offset) { index, link in
                let parts = SocksLink.parse(link)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        if let parts {
                            Text(parts.protocolName)
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.quaternary, in: Capsule())
                        }
                        Text(parts?.covered ?? link)
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer()
                        Button { copy(link) } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        Button { Task { await loadQR(for: key, index: index) } } label: {
                            Image(systemName: "qrcode")
                        }
                        .buttonStyle(.borderless)
                    }
                    if let image = qrImages["\(key.name)#\(index)"] {
                        Image(nsImage: image)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 150, height: 150)
                            .padding(6)
                            .background(.white, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
    }

    // MARK: - Connections

    private var connectionsView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(connections.count) \(tr("条连接"))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(tr("刷新")) { Task { await loadConnections() } }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)

            if let panelError {
                messageRow(panelError, tint: .red)
                    .padding(.horizontal, 20)
            }

            if connections.isEmpty {
                emptyRow(controller.isRunning ? tr("没有可见的连接。") : tr("启动核心后可用。"))
                if controller.isRunning {
                    // yamabiko's process matcher has no macOS backend
                    // (internal/procmatch: stub on !windows && !linux), so the
                    // core's /connections is always empty here.
                    Text(tr("说明：macOS 上核心没有进程匹配后端，/connections 始终为空；流量请在看板或日志中查看。"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                        .padding(.top, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            } else {
                List(connections) { conn in
                    HStack(spacing: 8) {
                        Text(conn.app.isEmpty ? "pid \(conn.pid)" : conn.app)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 150, alignment: .leading)
                        Text(conn.proto)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .leading)
                        Text(conn.local)
                            .font(.system(size: 11, design: .monospaced))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                        Text(conn.remote.isEmpty ? "—" : conn.remote)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
            }
        }
        // Poll while the tab is visible; the task is cancelled when it is not.
        .task {
            while !Task.isCancelled {
                await loadConnections()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    // MARK: - Names

    private var namesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let panelError { messageRow(panelError, tint: .red) }

                // The rule editor is always here: it edits route.rules of the
                // configuration, whether or not the names desk is running.
                namesRulesEditor

                if controller.mode == .proxy {
                    Text(tr("代理模式下核心不应用分流规则；保存的规则会在网卡模式下生效。"))
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }

                if let names, names.enabled {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                        ForEach(counterRows(names.stats ?? [:]), id: \.0) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.0)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                Text("\(item.1)")
                                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("example.com", text: $nameQuery)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { Task { await runNameTry() } }
                        Button(tr("解析")) { Task { await runNameTry() } }
                            .disabled(!controller.isRunning || nameQuery.trimmingCharacters(in: .whitespaces).isEmpty)
                        if let nameTry {
                            Text("\(nameTry.verdict) · \(nameTry.by)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let recent = names.recent, !recent.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            sectionHeader(tr("最近的解析"), detail: "name → verdict")
                            ForEach(recent.prefix(30)) { decision in
                                decisionRow(decision)
                                Divider().padding(.leading, 12)
                            }
                        }
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
                    }
                } else {
                    emptyRow(controller.isRunning
                             ? tr("核心当前没有启用 names（域名分流）；规则仍可在上面编辑。")
                             : tr("启动核心后可用。"))
                }
            }
            .padding(20)
        }
    }

    private var namesRulesEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Toggle(tr("启用域名分流"), isOn: boolBinding("names_enabled", fallback: fields["names_enabled"]?.boolValue ?? false))
                Toggle(tr("自动探测"), isOn: boolBinding("names_auto", fallback: fields["names_auto"]?.boolValue ?? false))
                Toggle(tr("记住结果"), isOn: boolBinding("names_remember", fallback: fields["names_remember"]?.boolValue ?? false))
            }
            .toggleStyle(.switch)
            .font(.system(size: 12))

            HStack(spacing: 8) {
                Text("\(tr("分流规则")) · \(rules.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                TextField(tr("筛选"), text: $ruleFilter)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                Button(tr("添加规则")) {
                    rules.append(NameRule(kind: "suffix", value: "", verdict: "proxy"))
                }
                Button(tr("保存规则")) { Task { await saveRules() } }
                    .disabled(!controller.isRunning)
            }

            ForEach($rules) { $rule in
                if ruleFilter.trimmingCharacters(in: .whitespaces).isEmpty
                    || rule.value.localizedCaseInsensitiveContains(ruleFilter)
                    || rule.verdict.localizedCaseInsensitiveContains(ruleFilter)
                    || rule.kind.localizedCaseInsensitiveContains(ruleFilter) {
                    HStack(spacing: 8) {
                        Picker("", selection: $rule.kind) {
                            ForEach(NameRule.editorKinds, id: \.self) { Text($0) }
                        }
                        .labelsHidden()
                        .frame(width: 92)
                        TextField(rule.kind == "cidr" ? "203.0.113.0/24" : (rule.kind == "list" ? "cn.txt · https://…" : "example.com"),
                                  text: $rule.value)
                            .textFieldStyle(.roundedBorder)
                        Picker("", selection: $rule.verdict) {
                            ForEach(verdictChoices, id: \.self) { Text($0) }
                        }
                        .labelsHidden()
                        .frame(width: 100)
                        Button {
                            rules.removeAll { $0.id == rule.id }
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
    }

    private var verdictChoices: [String] {
        var out = NameRule.verdicts
        if case .object(let lanes)? = fields["lanes"] {
            out += lanes.keys.sorted()
        }
        return Array(Set(out)).sorted()
    }

    private func loadRulesFromFields() {
        rules = (fields["route_rules"]?.stringList ?? []).compactMap(NameRule.parse)
    }

    private func saveRules() async {
        var out = fields
        let existing = fields["route_rules"]?.stringList ?? []
        out["route_rules"] = .array(NameRule.merge(existing, rules).map { ConfigValue.string($0) })
        for (key, value) in fieldEdits { out[key] = value }
        do {
            let note = try await api.saveConfigFields(out)
            fields = out
            fieldEdits = [:]
            fieldsNote = note.isEmpty ? tr("已保存。") : note
            loadRulesFromFields()
            controller.redetect()
            if !dirty { loadConfig() }
            await loadNames()
        } catch {
            fieldsNote = error.localizedDescription
        }
    }

    private func decisionRow(_ decision: NameDecision) -> some View {
        HStack(spacing: 8) {
            Text(decision.name)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if let lane = decision.lane, !lane.isEmpty {
                Text(lane)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            if let by = decision.by, !by.isEmpty {
                Text(by)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            Text(decision.verdict ?? "—")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(verdictColor(decision.verdict))
                .frame(width: 52, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private func verdictColor(_ verdict: String?) -> Color {
        switch verdict {
        case "proxy": return .blue
        case "direct": return .green
        case "block": return .red
        case "domestic": return .teal
        case "foreign": return .purple
        default: return .secondary
        }
    }

    private func counterRows(_ stats: [String: UInt64]) -> [(String, UInt64)] {
        let labels: [(String, String)] = [
            ("questions", tr("查询")), ("direct", tr("直连")), ("proxy", tr("代理")),
            ("blocked", tr("拦截")), ("domestic", tr("国内")), ("foreign", tr("国外")),
            ("cached", tr("缓存")), ("probes", tr("探测")), ("failed", tr("失败")),
        ]
        return labels.compactMap { key, label in
            guard let value = stats[key] else { return nil }
            return (label, value)
        }
    }

    // MARK: - Settings form (/config/fields)

    private var fieldsForm: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let fieldsNote {
                    Text(fieldsNote)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button(tr("重新读取")) { Task { await loadFields(discardEdits: true) } }
                    .disabled(!controller.isRunning)
                Button(tr("保存")) { Task { await saveFields() } }
                    .keyboardShortcut("s")
                    .disabled(!controller.isRunning || fieldEdits.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)

            if !controller.isRunning {
                emptyRow(tr("启动核心后可编辑配置表单。"))
                Spacer()
            } else if fields.isEmpty {
                ProgressView().padding(20)
                Spacer()
            } else {
                HStack(spacing: 0) {
                    sectionSidebar
                    Divider()
                    sectionDetail
                }
            }
        }
    }

    private var sectionSidebar: some View {
        let groups = fieldGroups
        return VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                Button {
                    formSection = index
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: icon(for: group.0))
                            .frame(width: 16)
                        Text(tr(group.0))
                            .font(.system(size: 12))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(formSection == index ? Color.accentColor.opacity(0.16) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(8)
        .frame(width: 160, alignment: .topLeading)
        .background(.background.secondary)
    }

    private var sectionDetail: some View {
        let groups = fieldGroups
        let index = min(max(formSection, 0), max(groups.count - 1, 0))
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if groups.indices.contains(index) {
                    ForEach(groups[index].1, id: \.self) { key in
                        fieldRow(key)
                        Divider().padding(.leading, 14)
                    }
                    if groups[index].0 == "服务器与出口" {
                        // node_specs and lanes are omitted by the core when
                        // empty: still offer the editors so they can be set.
                        if !groups[index].1.contains("node_specs") {
                            nodeEditorSection(fieldEdits["node_specs"] ?? .array([]))
                            Divider().padding(.leading, 14)
                        }
                        if !groups[index].1.contains("lanes") {
                            laneEditor(fieldEdits["lanes"] ?? .object([:]))
                            Divider().padding(.leading, 14)
                        }
                        subscriptionEditor
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func icon(for section: String) -> String {
        switch section {
        case "服务器与出口": return "server.rack"
        case "路由与 DNS": return "arrow.triangle.branch"
        case "域名分流": return "globe"
        case "网卡 / 代理": return "network"
        case "传输": return "antenna.radiowaves.left.and.right"
        case "丢包修复": return "bandage"
        case "应用分流": return "square.grid.2x2"
        default: return "wrench.and.screwdriver"
        }
    }

    @ViewBuilder
    private func fieldRow(_ key: String) -> some View {
        let value = fieldEdits[key] ?? fields[key] ?? .null
        if key == "node_specs" {
            nodeEditorSection(value)
        } else if key == "route_rules" {
            addressRuleEditor(value)
        } else if key == "lanes" {
            laneEditor(value)
        } else if key == "dns" {
            dnsEditor(value)
        } else {
            fieldRowBody(key, value: value)
        }
    }

    @ViewBuilder
    private func fieldRowBody(_ key: String, value: ConfigValue) -> some View {
        let info = FieldCatalog.info[key]
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.map { $0.label.text(for: lang) } ?? key)
                        .font(.system(size: 12, weight: .semibold))
                    if let help = info.map({ $0.help.text(for: lang) }), !help.isEmpty {
                        Text(help)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if value.isSimpleList {
                    Text("\(value.stringList.count) \(tr("项"))")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    inlineControl(key, value: value)
                }
            }
            if value.isSimpleList {
                listEditor(key, fallback: value.stringList)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    @ViewBuilder
    private func inlineControl(_ key: String, value: ConfigValue) -> some View {
        switch value {
        case .bool(let fallback):
            Toggle("", isOn: boolBinding(key, fallback: fallback))
                .labelsHidden()
                .toggleStyle(.switch)
        case .string(let fallback):
            if key.contains("password") {
                SecureField(tr("留空则保持不变"), text: stringBinding(key, fallback: fallback))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            } else if Self.durationKeys.contains(key) {
                durationControl(key, fallback: fallback)
            } else {
                TextField("", text: stringBinding(key, fallback: fallback))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
            }
        case .int(let fallback):
            TextField("", text: numberBinding(key, fallback: String(fallback), isDouble: false))
                .textFieldStyle(.roundedBorder)
                .frame(width: 100)
        case .double(let fallback):
            TextField("", text: numberBinding(key, fallback: String(fallback), isDouble: true))
                .textFieldStyle(.roundedBorder)
                .frame(width: 100)
        default:
            Text(value.summary)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private func listEditor(_ key: String, fallback: [String]) -> some View {
        let items = fieldEdits[key]?.stringList ?? fallback
        return VStack(alignment: .leading, spacing: 4) {
            Text(key)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 6) {
                    Text(item)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button {
                        var next = items
                        next.remove(at: index)
                        fieldEdits[key] = .array(next.map { ConfigValue.string($0) })
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                }
            }
            HStack(spacing: 6) {
                TextField(tr("添加条目…"), text: Binding(
                    get: { listAdditions[key] ?? "" },
                    set: { listAdditions[key] = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
                Button(tr("添加")) {
                    var next = items
                    next.append((listAdditions[key] ?? "").trimmingCharacters(in: .whitespaces))
                    fieldEdits[key] = .array(next.map { ConfigValue.string($0) })
                    listAdditions[key] = ""
                }
                .disabled((listAdditions[key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    /// The flat form grouped the way the yamabiko panel groups it.
    private static let groupOrder: [(String, String)] = [
        ("服务器与出口", "exits,nodes,node_specs,active,password,has_password,lanes,sub_"),
        ("路由与 DNS", "route_,direct,domestic,policy,dns,gateway_"),
        ("域名分流", "names_"),
        ("网卡 / 代理", "tun,socks,mtu,max_rate,conn_window"),
        ("传输", "transport,obfs,look,tcp_,paths,window,keepalive,hop,pmtu,calibrate,autotune,metrics,control,report"),
        ("丢包修复", "fec_,reorder,cc_"),
        ("应用分流", "apps_"),
        ("维护", ""),
    ]

    private var fieldGroups: [(String, [String])] {
        var groups: [(String, [String])] = Self.groupOrder.map { ($0.0, []) }
        for key in fields.keys.sorted() {
            var placed = false
            for (index, group) in Self.groupOrder.enumerated() {
                let tokens = group.1.split(separator: ",").map(String.init)
                if tokens.contains(where: { !$0.isEmpty && (key == $0 || key.hasPrefix($0)) }) {
                    groups[index].1.append(key)
                    placed = true
                    break
                }
            }
            if !placed {
                groups[groups.count - 1].1.append(key)
            }
        }
        return groups.filter { !$0.1.isEmpty }
    }

    // MARK: - Apps (per-application routing)

    private var appsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let fieldsNote {
                    messageRow(fieldsNote, tint: .secondary)
                }
                Toggle(tr("启用按应用分流"), isOn: boolBinding("apps_enabled", fallback: fields["apps_enabled"]?.boolValue ?? false))
                    .toggleStyle(.switch)
                LabeledContent(tr("海外 DNS")) {
                    TextField("1.1.1.1", text: stringBinding("apps_smart_dns", fallback: fields["apps_smart_dns"]?.stringValue ?? "1.1.1.1"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                }
                appBucket("直连（绕过隧道）", key: "apps_direct")
                appBucket("智能（海外 DNS + 隧道）", key: "apps_smart")
                appBucket("代理（全部走隧道）", key: "apps_proxy")

                HStack {
                    if !controller.isRunning {
                        Text(tr("启动核心后可编辑。"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(tr("保存应用分流")) { Task { await saveFields() } }
                        .disabled(!controller.isRunning || fieldEdits.isEmpty)
                }
            }
            .padding(20)
        }
    }

    private func appBucket(_ title: String, key: String) -> some View {
        let items = fieldEdits[key]?.stringList ?? fields[key]?.stringList ?? []
        return VStack(alignment: .leading, spacing: 6) {
            Text(tr(title))
                .font(.system(size: 12, weight: .semibold))
            if items.isEmpty {
                Text(tr("把应用拖到这里"))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 90), spacing: 6, alignment: .leading)],
                alignment: .leading,
                spacing: 6
            ) {
                ForEach(items, id: \.self) { app in
                    Text(app)
                        .font(.system(size: 10, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                        .draggable(app)
                }
            }
            HStack(spacing: 6) {
                TextField(tr("添加…"), text: Binding(
                    get: { listAdditions[key] ?? "" },
                    set: { listAdditions[key] = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)
                Button(tr("添加")) {
                    let app = (listAdditions[key] ?? "").trimmingCharacters(in: .whitespaces)
                    guard !app.isEmpty else { return }
                    moveApp(app, to: key)
                    listAdditions[key] = ""
                }
                .disabled((listAdditions[key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
        .dropDestination(for: String.self) { dropped, _ in
            for app in dropped { moveApp(app, to: key) }
            return !dropped.isEmpty
        }
    }

    /// Moves an app between the three buckets (each app is in at most one).
    private func moveApp(_ app: String, to key: String) {
        let buckets = ["apps_direct", "apps_smart", "apps_proxy"]
        for bucket in buckets {
            var list = fieldEdits[bucket]?.stringList ?? fields[bucket]?.stringList ?? []
            list.removeAll { $0 == app }
            fieldEdits[bucket] = .array(list.map { ConfigValue.string($0) })
        }
        var target = fieldEdits[key]?.stringList ?? fields[key]?.stringList ?? []
        if !target.contains(app) { target.append(app) }
        fieldEdits[key] = .array(target.map { ConfigValue.string($0) })
    }

    // MARK: - Node editor (node_specs, by field)

    private func nodeEditorSection(_ value: ConfigValue) -> some View {
        let nodes = value.arrayObjects
        return VStack(alignment: .leading, spacing: 8) {
            Text(tr("节点（node_specs）"))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
            ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
                nodeCard(index: index, node: node, nodes: nodes)
            }
            HStack(spacing: 8) {
                Button(tr("添加节点")) {
                    var next = nodes
                    next.append(["name": .string(""), "server": .string("")])
                    fieldEdits["node_specs"] = .array(next.map { ConfigValue.object($0) })
                }
                TextField(tr("粘贴 tsubasa:// 链接"), text: $nodeLinkInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
                Button(tr("粘贴解析")) {
                    guard let parsed = Self.parseNodeLink(nodeLinkInput) else { return }
                    var next = nodes
                    next.append(parsed)
                    fieldEdits["node_specs"] = .array(next.map { ConfigValue.object($0) })
                    nodeLinkInput = ""
                }
                .disabled(nodeLinkInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func nodeCard(index: Int, node: [String: ConfigValue], nodes: [[String: ConfigValue]]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField(tr("名称"), text: nodeBinding(index: index, key: "name", nodes: nodes))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                TextField("host:port", text: nodeBinding(index: index, key: "server", nodes: nodes))
                    .textFieldStyle(.roundedBorder)
                Button {
                    var next = fieldEdits["node_specs"]?.arrayObjects ?? nodes
                    guard next.indices.contains(index) else { return }
                    next.remove(at: index)
                    fieldEdits["node_specs"] = .array(next.map { ConfigValue.object($0) })
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
            }
            HStack(spacing: 8) {
                SecureField(tr("节点密码"), text: nodeBinding(index: index, key: "password", nodes: nodes))
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: nodeBinding(index: index, key: "transport", nodes: nodes)) {
                    ForEach(["udp", "tcp", "faketcp", "faketcp-auto"], id: \.self) { Text($0) }
                }
                .labelsHidden()
                .frame(width: 130)
                Toggle("obfs", isOn: nodeBoolBinding(index: index, key: "obfs", nodes: nodes))
                Picker("", selection: nodeBinding(index: index, key: "obfs_prefix", nodes: nodes)) {
                    ForEach(["none", "tls"], id: \.self) { Text($0) }
                }
                .labelsHidden()
                .frame(width: 80)
            }
            HStack(spacing: 8) {
                TextField("sni", text: nodeBinding(index: index, key: "sni", nodes: nodes))
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: nodeBinding(index: index, key: "look", nodes: nodes)) {
                    Text(tr("look: 无")).tag("")
                    Text("quic").tag("quic")
                    Text("tls").tag("tls")
                }
                .labelsHidden()
                .frame(width: 110)
                TextField(tr("via（中继密码）"), text: nodeBinding(index: index, key: "via", nodes: nodes))
                    .textFieldStyle(.roundedBorder)
            }
        }
        .padding(8)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
    }

    private func nodeBinding(index: Int, key: String, nodes: [[String: ConfigValue]]) -> Binding<String> {
        Binding(
            get: {
                let current = fieldEdits["node_specs"]?.arrayObjects ?? nodes
                guard current.indices.contains(index) else { return "" }
                return current[index][key]?.stringValue ?? ""
            },
            set: { text in
                var current = fieldEdits["node_specs"]?.arrayObjects ?? nodes
                guard current.indices.contains(index) else { return }
                current[index][key] = .string(text)
                fieldEdits["node_specs"] = .array(current.map { ConfigValue.object($0) })
            }
        )
    }

    private func nodeBoolBinding(index: Int, key: String, nodes: [[String: ConfigValue]]) -> Binding<Bool> {
        Binding(
            get: {
                let current = fieldEdits["node_specs"]?.arrayObjects ?? nodes
                guard current.indices.contains(index) else { return false }
                return current[index][key]?.boolValue ?? false
            },
            set: { flag in
                var current = fieldEdits["node_specs"]?.arrayObjects ?? nodes
                guard current.indices.contains(index) else { return }
                current[index][key] = .bool(flag)
                fieldEdits["node_specs"] = .array(current.map { ConfigValue.object($0) })
            }
        )
    }

    /// tsubasa://PASSWORD@HOST:PORT?transport=…&obfs=…&sni=…#Name
    private static func parseNodeLink(_ link: String) -> [String: ConfigValue]? {
        guard let components = URLComponents(string: link.trimmingCharacters(in: .whitespaces)),
              components.scheme == "tsubasa",
              let host = components.host,
              let port = components.port else { return nil }
        var node: [String: ConfigValue] = [
            "name": .string(components.fragment ?? ""),
            "server": .string("\(host):\(port)"),
            "password": .string(components.user ?? ""),
        ]
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value { query[item.name] = value }
        }
        if let transport = query["transport"], !transport.isEmpty { node["transport"] = .string(transport) }
        if let obfs = query["obfs"], !obfs.isEmpty {
            node["obfs"] = .bool(true)
            node["obfs_prefix"] = .string(obfs)
        }
        if let sni = query["sni"] { node["sni"] = .string(sni) }
        if let look = query["look"] { node["look"] = .string(look) }
        if let via = query["via"] { node["via"] = .string(via) }
        return node
    }

    // MARK: - Routing: address rules, lanes, resolvers

    private var nodeChoices: [String] {
        let exits = fields["exits"]?.stringList ?? []
        let nodes = fields["nodes"]?.stringList ?? []
        let lanes = fields["lanes"]?.objectValue?.keys.sorted() ?? []
        let nodeNames = nodes.map { link -> String in
            let name = link.split(separator: "#").last.map(String.init) ?? link
            return name
        }
        return Array(Set(exits + nodeNames + lanes)).sorted()
    }

    /// route.rules split the way the panel shows them: address rules here,
    /// name rules on the Names page (each editor keeps the other's lines).
    private func addressRuleEditor(_ value: ConfigValue) -> some View {
        let lines = fieldEdits["route_rules"]?.stringList ?? value.stringList
        let partsOf: (String) -> [String] = {
            $0.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let addressRules = lines.filter { partsOf($0).count == 2 }
        let others = lines.filter { partsOf($0).count != 2 }
        func store(_ rules: [String]) {
            fieldEdits["route_rules"] = .array((others + rules).map { ConfigValue.string($0) })
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(tr("地址规则"))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(tr("名字规则在「域名」页"))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            ForEach(Array(addressRules.enumerated()), id: \.offset) { index, rule in
                let parts = partsOf(rule)
                HStack(spacing: 6) {
                    TextField("203.0.113.0/24", text: Binding(
                        get: { parts.first ?? "" },
                        set: { newValue in
                            var rules = addressRules
                            rules[index] = newValue + "," + (parts.count > 1 ? parts[1] : "direct")
                            store(rules)
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Picker("", selection: Binding(
                        get: { parts.count > 1 ? parts[1] : "direct" },
                        set: { verdict in
                            var rules = addressRules
                            rules[index] = (parts.first ?? "") + "," + verdict
                            store(rules)
                        }
                    )) {
                        ForEach(verdictChoices, id: \.self) { Text($0) }
                    }
                    .labelsHidden()
                    .frame(width: 110)
                    Button {
                        var rules = addressRules
                        rules.remove(at: index)
                        store(rules)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                }
            }
            Button(tr("添加规则")) {
                store(addressRules + ["203.0.113.0/24,direct"])
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func laneEditor(_ value: ConfigValue) -> some View {
        let lanes = (fieldEdits["lanes"] ?? value).objectValue ?? [:]
        let names = lanes.keys.sorted()
        return VStack(alignment: .leading, spacing: 6) {
            Text(tr("Lane（名字 → 节点）"))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
            ForEach(names, id: \.self) { name in
                HStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 110, alignment: .leading)
                    Picker("", selection: Binding(
                        get: { lanes[name]?.stringValue ?? "" },
                        set: { newValue in
                            var next = lanes
                            next[name] = .string(newValue)
                            fieldEdits["lanes"] = .object(next)
                        }
                    )) {
                        ForEach(nodeChoices, id: \.self) { Text($0) }
                    }
                    .labelsHidden()
                    Button {
                        var next = lanes
                        next.removeValue(forKey: name)
                        fieldEdits["lanes"] = .object(next)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                }
            }
            HStack(spacing: 6) {
                TextField(tr("新 lane 名"), text: $newLaneName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                Button(tr("添加 lane")) {
                    let name = newLaneName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    var next = lanes
                    next[name] = .string(nodeChoices.first ?? "")
                    fieldEdits["lanes"] = .object(next)
                    newLaneName = ""
                }
                .disabled(newLaneName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func dnsEditor(_ value: ConfigValue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            listEditor("dns", fallback: value.stringList)
            HStack(spacing: 8) {
                Button(tr("使用常用解析器")) {
                    fieldEdits["dns"] = .array(["1.1.1.1", "8.8.8.8"].map { ConfigValue.string($0) })
                }
                Button(tr("清空（保留系统 DNS）")) {
                    fieldEdits["dns"] = .array([])
                }
            }
            .font(.system(size: 11))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - Durations ("40ms", "1h")

    private static let durationKeys: Set<String> = [
        "route_refresh", "names_serve_stale", "hop", "keepalive", "reorder_hold", "autotune", "report",
    ]

    private static func splitDuration(_ text: String) -> (String, String)? {
        for unit in ["ms", "s", "m", "h", "d"] where text.hasSuffix(unit) {
            let number = String(text.dropLast(unit.count)).trimmingCharacters(in: .whitespaces)
            if Double(number) != nil { return (number, unit) }
        }
        if Double(text) != nil { return (text, "s") }
        return nil
    }

    private func durationBinding(_ key: String, fallback: String, number: Bool) -> Binding<String> {
        Binding(
            get: {
                let pair = Self.splitDuration(durationEdits[key] ?? fallback) ?? (fallback, "ms")
                return number ? pair.0 : pair.1
            },
            set: { text in
                var pair = Self.splitDuration(durationEdits[key] ?? fallback) ?? (fallback, "ms")
                if number { pair.0 = text } else { pair.1 = text }
                let combined = pair.0 + pair.1
                durationEdits[key] = combined
                fieldEdits[key] = .string(combined)
            }
        )
    }

    private func durationControl(_ key: String, fallback: String) -> some View {
        HStack(spacing: 6) {
            TextField("", text: durationBinding(key, fallback: fallback, number: true))
                .textFieldStyle(.roundedBorder)
                .frame(width: 80)
            Picker("", selection: durationBinding(key, fallback: fallback, number: false)) {
                ForEach(["ms", "s", "m", "h"], id: \.self) { Text($0) }
            }
            .labelsHidden()
            .frame(width: 64)
        }
    }

    // MARK: - Subscription

    private var subscriptionEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("订阅"))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                TextField("https://…/subscribe", text: $subURL)
                    .textFieldStyle(.roundedBorder)
                Button(tr("导入")) { Task { await importSubscription() } }
                    .disabled(!controller.isRunning || subURL.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let subInfo {
                Text("\(tr("已订阅")) \(subInfo.nodes) \(tr("个节点")) · \(subInfo.updated.isEmpty ? tr("从未更新") : subInfo.updated)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func loadSubscription() async {
        guard controller.isRunning else { return }
        if let info = try? await api.subscription() {
            subInfo = info
            if subURL.isEmpty { subURL = info.url }
        }
    }

    private func importSubscription() async {
        let url = subURL.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty else { return }
        do {
            let note = try await api.importSubscription(url)
            fieldsNote = note.isEmpty ? tr("订阅已导入。") : note
            await loadFields()
            await loadSubscription()
        } catch {
            fieldsNote = error.localizedDescription
        }
    }

    // MARK: - Form bindings

    private func boolBinding(_ key: String, fallback: Bool) -> Binding<Bool> {
        Binding(
            get: {
                if let value = fieldEdits[key], let b = value.boolValue { return b }
                return fallback
            },
            set: { fieldEdits[key] = .bool($0) }
        )
    }

    private func stringBinding(_ key: String, fallback: String) -> Binding<String> {
        Binding(
            get: {
                if let value = fieldEdits[key], let s = value.stringValue { return s }
                return fallback
            },
            set: { fieldEdits[key] = .string($0) }
        )
    }

    private func numberBinding(_ key: String, fallback: String, isDouble: Bool) -> Binding<String> {
        Binding(
            get: { numberEdits[key] ?? fallback },
            set: { text in
                numberEdits[key] = text
                if let d = Double(text) {
                    fieldEdits[key] = isDouble ? .double(d) : .int(Int(d))
                }
            }
        )
    }

    /// Reads the form from the core. Unsaved edits are kept unless
    /// `discardEdits` is set (the explicit Reload button), so switching tabs
    /// or re-opening the panel does not lose them.
    private func loadFields(discardEdits: Bool = false) async {
        guard controller.isRunning else { return }
        do {
            fields = try await api.configFields()
            if discardEdits {
                fieldEdits = [:]
                numberEdits = [:]
                durationEdits = [:]
                fieldsNote = nil
            } else if !fieldEdits.isEmpty {
                fieldsNote = tr("有未保存的修改，已保留；点「重新读取」可放弃。")
            } else {
                fieldsNote = nil
            }
            await loadSubscription()
        } catch {
            fieldsNote = error.localizedDescription
        }
    }

    private func saveFields() async {
        var out = fields
        for (key, value) in fieldEdits { out[key] = value }
        do {
            let note = try await api.saveConfigFields(out)
            fields = out
            fieldEdits = [:]
            numberEdits = [:]
            fieldsNote = note.isEmpty ? tr("已保存。") : note
            controller.redetect()
            if !dirty { loadConfig() }
        } catch {
            fieldsNote = error.localizedDescription
        }
    }

    // MARK: - Panel loading

    private func loadSocks() async {
        guard controller.isRunning else { return }
        do {
            socks = try await api.socksKeys()
            panelError = nil
        } catch {
            panelError = error.localizedDescription
        }
    }

    private func addKey() async {
        let name = newKeyName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        do {
            socks = try await api.updateSocksKey(name: name, add: true)
            newKeyName = ""
            panelError = nil
        } catch {
            panelError = error.localizedDescription
        }
    }

    private func removeKey(_ name: String) async {
        do {
            socks = try await api.updateSocksKey(name: name, add: false)
            qrImages = qrImages.filter { !$0.key.hasPrefix(name + "#") }
            panelError = nil
        } catch {
            panelError = error.localizedDescription
        }
    }

    private func loadQR(for key: SocksKey, index: Int) async {
        do {
            let data = try await api.socksQR(name: key.name, index: index)
            if let image = NSImage(data: data) {
                qrImages["\(key.name)#\(index)"] = image
            }
        } catch {
            panelError = error.localizedDescription
        }
    }

    private func loadConnections() async {
        guard controller.isRunning else { return }
        do {
            connections = try await api.connections()
            panelError = nil
        } catch {
            panelError = error.localizedDescription
        }
    }

    private func loadNames() async {
        guard controller.isRunning else { return }
        do {
            names = try await api.namesInfo()
            if fields.isEmpty { await loadFields() }
            loadRulesFromFields()
            panelError = nil
        } catch {
            panelError = error.localizedDescription
        }
    }

    private func runNameTry() async {
        let query = nameQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        do {
            nameTry = try await api.tryName(query)
            panelError = nil
        } catch {
            panelError = error.localizedDescription
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: - Bits

    private func sectionHeader(_ title: String, detail: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .tracking(1)
                .foregroundStyle(.secondary)
            Spacer()
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
    }

    private func messageRow(_ text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .foregroundStyle(tint)
    }
}

/// A route.rules line as an editable rule: name rules (suffix/domain/keyword/
/// list,verdict) and address rules (cidr,verdict).
struct NameRule: Identifiable, Equatable {
    let id = UUID()
    var kind: String   // suffix, domain, keyword, list, cidr
    var value: String
    var verdict: String // direct, proxy, block, or a lane's name

    static let editorKinds = ["suffix", "domain", "keyword", "list", "cidr"]
    static let verdicts = ["direct", "proxy", "block"]
    private static let aliases = [
        "domain-suffix": "suffix", "full": "domain",
        "domain-keyword": "keyword", "reject": "block",
    ]

    static func parse(_ line: String) -> NameRule? {
        let parts = line.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2 {
            return NameRule(kind: "cidr", value: parts[0], verdict: parts[1])
        }
        guard parts.count >= 3 else { return nil }
        var kind = parts[0].lowercased()
        kind = aliases[kind] ?? kind
        guard editorKinds.contains(kind), kind != "cidr" else { return nil }
        var verdict = parts[2].lowercased()
        verdict = aliases[verdict] ?? verdict
        return NameRule(kind: kind, value: parts[1], verdict: verdict)
    }

    var line: String {
        kind == "cidr"
            ? "\(value.trimmingCharacters(in: .whitespaces)),\(verdict)"
            : "\(kind),\(value.trimmingCharacters(in: .whitespaces)),\(verdict)"
    }

    /// The edited rules replace the old ones; lines that are not rules (and
    /// rules of other kinds) keep their place, first.
    static func merge(_ existing: [String], _ rules: [NameRule]) -> [String] {
        let kept = existing.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && parse(line) == nil
        }
        return kept + rules.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }.map(\.line)
    }
}

/// A share link taken apart: socks5://NAME:KEY@HOST:PORT (port of devicespage.dart).
struct SocksLink {
    let scheme: String
    let user: String
    let key: String
    let host: String
    let port: Int

    static func parse(_ link: String) -> SocksLink? {
        guard let components = URLComponents(string: link),
              let scheme = components.scheme,
              let host = components.host, !host.isEmpty,
              let port = components.port else { return nil }
        let parts = (components.user ?? "").split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return SocksLink(scheme: scheme, user: parts[0], key: parts[1], host: host, port: port)
    }

    /// The protocol as a client's settings name it.
    var protocolName: String { scheme == "socks5" ? "SOCKS5" : scheme.uppercased() }

    /// The link with the key covered, but for the few characters that tell one key from another.
    var covered: String {
        let h = host.contains(":") ? "[\(host)]" : host
        return "\(scheme)://\(user):\(Self.cover(key))@\(h):\(port)"
    }

    static func cover(_ key: String) -> String {
        key.count <= 7 ? String(repeating: "•", count: key.count) : "\(key.prefix(7))••••••••"
    }

    /// Whether a listen address serves this machine alone.
    static func isLoopback(_ listen: String) -> Bool {
        guard let colon = listen.lastIndex(of: ":") else { return false }
        var host = String(listen[..<colon])
        host = host.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        if host.lowercased() == "localhost" { return true }
        return host == "127.0.0.1" || host == "::1"
    }
}

import AppKit
import SwiftUI

struct LogWindowView: View {
    @Environment(CoreController.self) private var controller

    @AppStorage("panelLang") private var langRaw = PanelLang.zh.rawValue
    private var lang: PanelLang { PanelLang(rawValue: langRaw) ?? .zh }
    private func tr(_ zh: String) -> String { PanelStrings.tr(zh, language: lang) }
    @State private var search = ""
    @State private var autoScroll = true

    private var filtered: [LogEntry] {
        guard !search.trimmingCharacters(in: .whitespaces).isEmpty else { return controller.logs }
        let needle = search.lowercased()
        return controller.logs.filter { $0.text.lowercased().contains(needle) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField(tr("搜索日志"), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                Toggle(tr("自动滚动"), isOn: $autoScroll)
                Spacer()
                Button(tr("刷新")) { Task { await controller.refreshLogs() } }
                Button(tr("导出…")) { exportLogs() }
            }
            .padding(10)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filtered) { entry in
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
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: filtered.count) { _, _ in
                    if autoScroll, let last = filtered.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
        .onAppear { Task { await controller.refreshLogs() } }
        .background(WindowActivation())
    }

    private func exportLogs() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "kodama-yamabiko.log"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            let text = controller.logs
                .map { "[\($0.source.rawValue)] \($0.text)" }
                .joined(separator: "\n")
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

import SwiftUI

struct StatusBarLabel: View {
    @Environment(CoreController.self) private var controller
    @Environment(Settings.self) private var settings

    @AppStorage("panelLang") private var langRaw = PanelLang.zh.rawValue
    private var lang: PanelLang { PanelLang(rawValue: langRaw) ?? .zh }
    private func tr(_ zh: String) -> String { PanelStrings.tr(zh, language: lang) }

    var body: some View {
        HStack(spacing: 4) {
            Image("KodamaStatus")
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 18, height: 18)
                .foregroundStyle(tint)
                .accessibilityLabel("Kodama")
            if settings.showExitInMenuBar {
                // The exit name is not shown beside the icon; three dots only.
                Text("···")
                    .lineLimit(1)
            }
            if settings.showRateInMenuBar && controller.isRunning {
                Text(CoreController.formatRate(controller.bytesDownPerSec))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .help(helpText)
    }

    private var tint: Color {
        switch controller.phase {
        case .stopped: return .secondary
        case .starting, .switching, .stopping: return .orange
        case .running: return .green
        case .degraded: return .orange
        case .error: return .red
        }
    }

    private var helpText: String {
        switch controller.phase {
        case .stopped: return tr("Kodama · yamabiko 未运行")
        case .starting: return tr("Kodama · 正在启动")
        case .switching: return tr("Kodama · 正在切换出口")
        case .stopping: return tr("Kodama · 正在停止")
        case .running: return "Kodama · \(tr(controller.modeText)) · \(tr("出口")) \(controller.currentExit)"
        case .degraded(let message): return "\(tr("Kodama · 连接降级："))\(message)"
        case .error(let message): return "Kodama · \(message)"
        }
    }
}

import SwiftUI

struct StatusBarLabel: View {
    @Environment(CoreController.self) private var controller
    @Environment(Settings.self) private var settings

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbolName)
                .foregroundStyle(tint)
            if settings.showExitInMenuBar, !controller.currentExit.isEmpty {
                Text(controller.currentExit)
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

    private var symbolName: String {
        switch controller.phase {
        case .stopped: return "tram"
        case .error: return "exclamationmark.triangle.fill"
        case .degraded: return "tram.fill"
        case .starting, .switching, .stopping, .running: return "tram.fill"
        }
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
        case .stopped: return "Kodama · yamabiko 未运行"
        case .starting: return "Kodama · 正在启动"
        case .switching: return "Kodama · 正在切换出口"
        case .stopping: return "Kodama · 正在停止"
        case .running: return "Kodama · \(controller.modeText) · 出口 \(controller.currentExit)"
        case .degraded(let message): return "Kodama · 连接降级：\(message)"
        case .error(let message): return "Kodama · \(message)"
        }
    }
}

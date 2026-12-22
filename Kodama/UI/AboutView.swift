import AppKit
import SwiftUI

/// LSUIElement apps are not activated automatically when a SwiftUI WindowGroup
/// opens. This grabs the hosting NSWindow and brings it forward explicitly.
struct WindowActivation: NSViewRepresentable {
    /// Floating windows stay above other apps, but Mission Control and
    /// Exposé leave them out (they seem to vanish on a four-finger swipe).
    /// The main panel keeps the normal level; small panels keep floating.
    var floating: Bool = true

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            // `makeKeyAndOrderFront` is a no-op here: an LSUIElement app cannot
            // become frontmost. `orderFrontRegardless` lifts the window above
            // other apps' windows without forcing activation.
            window.level = floating ? .floating : .normal
            window.orderFrontRegardless()
            window.makeKey()
            NSApp.activate(ignoringOtherApps: true)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct AboutView: View {

    @AppStorage("panelLang") private var langRaw = PanelLang.zh.rawValue
    private var lang: PanelLang { PanelLang(rawValue: langRaw) ?? .zh }
    private func tr(_ zh: String) -> String { PanelStrings.tr(zh, language: lang) }
    private let version: String
    private let build: String
    private let copyright: String
    private let buildTime: String

    init() {
        let bundle = Bundle.main
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知"
        copyright = bundle.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? ""
        buildTime = Self.executableBuildTime()
    }

    var body: some View {
        VStack(spacing: 14) {
            Image("KodamaColor")
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(spacing: 3) {
                Text("Kodama")
                    .font(.largeTitle.bold())
                Text(tr("yamabiko 的 macOS 状态栏控制器"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                LabeledContent(tr("版本"), value: "\(tr(version)) (build \(build))")
                LabeledContent(tr("构建时间"), value: tr(buildTime))
            }
            .frame(width: 260)

            Text(copyright)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(width: 360)
        .background(WindowActivation())
    }

    /// The executable's write time is the closest thing to a build date without
    /// adding a generated source phase to the project.
    private static func executableBuildTime() -> String {
        guard let path = Bundle.main.executablePath,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attributes[.creationDate] as? Date else { return "未知" }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}

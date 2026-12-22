import SwiftUI

@main
struct KodamaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environment(appDelegate.controller)
                .environment(appDelegate.manager)
                .environment(appDelegate.settings)
        } label: {
            StatusBarLabel()
                .environment(appDelegate.controller)
                .environment(appDelegate.settings)
        }
        .menuBarExtraStyle(.menu)

        // `Window`, not `WindowGroup`: the panel is one window, reopened.
        Window(L("Kodama 面板"), id: "panel") {
            PanelView()
                .environment(appDelegate.controller)
                .environment(appDelegate.settings)
        }
        .defaultSize(width: 720, height: 620)

        WindowGroup(L("yamabiko 日志"), id: "logs") {
            LogWindowView()
                .environment(appDelegate.controller)
        }
        .defaultSize(width: 880, height: 560)

        WindowGroup(L("Kodama 设置"), id: "settings") {
            SettingsView()
                .environment(appDelegate.controller)
                .environment(appDelegate.manager)
                .environment(appDelegate.settings)
        }
        .defaultSize(width: 560, height: 420)

        WindowGroup(L("关于"), id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
    }
}

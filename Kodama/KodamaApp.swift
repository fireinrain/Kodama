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

        WindowGroup("yamabiko 日志", id: "logs") {
            LogWindowView()
                .environment(appDelegate.controller)
        }
        .defaultSize(width: 880, height: 560)

        WindowGroup("Kodama 设置", id: "settings") {
            SettingsView()
                .environment(appDelegate.controller)
                .environment(appDelegate.manager)
                .environment(appDelegate.settings)
        }
        .defaultSize(width: 560, height: 420)

        WindowGroup("关于", id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
    }
}

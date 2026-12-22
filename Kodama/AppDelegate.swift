import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = Settings()
    lazy var manager: CoreProcessManager = CoreProcessManager(settings: settings)
    lazy var controller: CoreController = CoreController(settings: settings, manager: manager)

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.startPolling()
        Task { await controller.attachIfRunning() }
    }

    /// A menu bar app has no Dock icon; closing a window must not quit it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stopPolling()
        // Deliberately leave the core running: Kodama is a controller, and
        // yamabiko cleans up its own routes/DNS through POST /quit when asked.
    }
}

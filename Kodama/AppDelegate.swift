import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = Settings()
    lazy var manager: CoreProcessManager = CoreProcessManager(settings: settings)
    lazy var controller: CoreController = CoreController(settings: settings, manager: manager)

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyDockIconPolicy(settings.showDockIcon)
        observeMenuTracking()
        let configURL = settings.ensureDefaultConfigExists()
        if settings.configPath.isEmpty {
            settings.configPath = configURL.path
        }
        controller.startPolling()
        Task { await controller.attachIfRunning() }
    }

    /// The status menu is an NSMenu: while it is being tracked, the manager
    /// holds back the churny status updates so SwiftUI does not rebuild the
    /// menu under the pointer. Tracking notifications are reliable, unlike
    /// the menu view's onAppear/onDisappear.
    private func observeMenuTracking() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.manager.setMenuOpen(true) }
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.manager.setMenuOpen(false) }
        }
    }

    /// `.regular` shows a Dock icon; `.accessory` hides it (menu-bar only).
    func applyDockIconPolicy(_ show: Bool) {
        NSApp.setActivationPolicy(show ? .regular : .accessory)
    }

    /// A menu bar app has no Dock icon; closing a window must not quit it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        // When Kodama exits, ask core to quit gracefully (POST /quit) so
        // yamabiko restores routes/DNS itself. Never SIGKILL.
        controller.stopPolling()
        manager.stopSynchronouslyOnTerminate()
    }
}

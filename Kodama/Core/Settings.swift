import Foundation
import Observation

/// Small user preferences. Values are stored as real properties so `@Observable`
/// can drive the SwiftUI views; `didSet` mirrors them into UserDefaults.
@Observable
final class Settings {
    static let defaultConfigPath = NSHomeDirectory() + "/.config/kodama/yamabiko.toml"

    static var defaultConfigTemplate: String {
        """
    # \(L("Kodama 默认配置模板"))
    # \(L("请先修改 password / exits 为你自己的 tsubasa 服务信息，然后再启动。"))

    password = "CHANGE_ME_TO_YOUR_SHARED_SECRET"
    exits = ["home=server.example.com:15300"]

    # \(L("也可以用 nodes 配置多个 tsubasa:// 节点（会优先于 exits）；取消注释后按需修改。"))
    # nodes = [
    #   "tsubasa://pw1@main.example:443?transport=tcp&obfs=tls&sni=www.example.com#Main-TCP",
    #   "tsubasa://pw2@backup.example:15300#Backup-UDP"
    # ]
    # active = "Main-TCP"   # \(L("按节点名选择启动节点"))

    # \(L("本地 SOCKS5 代理监听地址"))
    socks-listen = "127.0.0.1:1080"

    # \(L("Kodama 通过本地控制地址读取状态（必须是 loopback）"))
    control = "127.0.0.1:9301"

    [fec]
    enabled = true

    [obfs]
    enabled = true
    """
    }

    var coreSource: CoreSource { didSet { persist() } }
    var corePath: String { didSet { persist() } }
    var configPath: String { didSet { persist() } }
    var controlPort: Int { didSet { persist() } }
    var showExitInMenuBar: Bool { didSet { persist() } }
    var showRateInMenuBar: Bool { didSet { persist() } }
    var pollInterval: Double { didSet { persist() } }
    var coreVerbose: Bool { didSet { persist() } }
    var showDockIcon: Bool { didSet { persist() } }
    var runMode: CoreMode { didSet { persist() } }

    private enum Key {
        static let coreSource = "coreSource"
        static let corePath = "corePath"
        static let configPath = "configPath"
        static let controlPort = "controlPort"
        static let showExitInMenuBar = "showExitInMenuBar"
        static let showRateInMenuBar = "showRateInMenuBar"
        static let pollInterval = "pollInterval"
        static let coreVerbose = "coreVerbose"
        static let showDockIcon = "showDockIcon"
        static let runMode = "runMode"
    }

    init() {
        let d = UserDefaults.standard
        coreSource = CoreSource(rawValue: d.string(forKey: Key.coreSource) ?? "") ?? .bundled
        corePath = d.string(forKey: Key.corePath) ?? ""
        let storedConfig = d.string(forKey: Key.configPath) ?? ""
        let oldDefault = NSHomeDirectory() + "/Library/Application Support/Kodama/yamabiko.toml"
        if storedConfig.isEmpty || storedConfig == oldDefault {
            configPath = Self.defaultConfigPath
        } else {
            configPath = storedConfig
        }
        let storedPort = d.integer(forKey: Key.controlPort)
        controlPort = storedPort == 0 ? 9301 : storedPort
        showExitInMenuBar = d.object(forKey: Key.showExitInMenuBar) as? Bool ?? true
        showRateInMenuBar = d.object(forKey: Key.showRateInMenuBar) as? Bool ?? false
        // Default refresh moved from 3 s to 5 s; migrate the old default once.
        let storedInterval = d.double(forKey: Key.pollInterval)
        let interval: Double
        if !d.bool(forKey: "pollIntervalMigratedTo5") {
            interval = (storedInterval == 0 || storedInterval == 3) ? 5 : storedInterval
            d.set(true, forKey: "pollIntervalMigratedTo5")
            d.set(interval, forKey: Key.pollInterval)
        } else {
            interval = storedInterval > 0 ? storedInterval : 5
        }
        pollInterval = interval
        coreVerbose = d.object(forKey: Key.coreVerbose) as? Bool ?? false
        showDockIcon = d.object(forKey: Key.showDockIcon) as? Bool ?? true
        runMode = CoreMode(rawValue: d.string(forKey: Key.runMode) ?? "") ?? .proxy
    }

    @discardableResult
    func ensureDefaultConfigExists() -> URL {
        let url = URL(fileURLWithPath: configPath.isEmpty ? Self.defaultConfigPath : configPath)
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: url.path) {
            var template = Self.defaultConfigTemplate
            if runMode == .tun {
                template = ConfigModeEditor.tunVariant(of: template)
            }
            try? template.write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }

    private func persist() {
        let d = UserDefaults.standard
        d.set(coreSource.rawValue, forKey: Key.coreSource)
        d.set(corePath, forKey: Key.corePath)
        d.set(configPath, forKey: Key.configPath)
        d.set(controlPort, forKey: Key.controlPort)
        d.set(showExitInMenuBar, forKey: Key.showExitInMenuBar)
        d.set(showRateInMenuBar, forKey: Key.showRateInMenuBar)
        d.set(pollInterval, forKey: Key.pollInterval)
        d.set(coreVerbose, forKey: Key.coreVerbose)
        d.set(showDockIcon, forKey: Key.showDockIcon)
        d.set(runMode.rawValue, forKey: Key.runMode)
    }
}

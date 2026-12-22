import Foundation
import Observation

/// Small user preferences. Values are stored as real properties so `@Observable`
/// can drive the SwiftUI views; `didSet` mirrors them into UserDefaults.
@Observable
final class Settings {
    var coreSource: CoreSource { didSet { persist() } }
    var corePath: String { didSet { persist() } }
    var configPath: String { didSet { persist() } }
    var controlPort: Int { didSet { persist() } }
    var showExitInMenuBar: Bool { didSet { persist() } }
    var showRateInMenuBar: Bool { didSet { persist() } }
    var pollInterval: Double { didSet { persist() } }

    private enum Key {
        static let coreSource = "coreSource"
        static let corePath = "corePath"
        static let configPath = "configPath"
        static let controlPort = "controlPort"
        static let showExitInMenuBar = "showExitInMenuBar"
        static let showRateInMenuBar = "showRateInMenuBar"
        static let pollInterval = "pollInterval"
    }

    init() {
        let d = UserDefaults.standard
        coreSource = CoreSource(rawValue: d.string(forKey: Key.coreSource) ?? "") ?? .bundled
        corePath = d.string(forKey: Key.corePath) ?? ""
        configPath = d.string(forKey: Key.configPath) ?? (NSHomeDirectory() + "/Library/Application Support/Kodama/yamabiko.toml")
        let storedPort = d.integer(forKey: Key.controlPort)
        controlPort = storedPort == 0 ? 9301 : storedPort
        showExitInMenuBar = d.object(forKey: Key.showExitInMenuBar) as? Bool ?? true
        showRateInMenuBar = d.object(forKey: Key.showRateInMenuBar) as? Bool ?? false
        let storedInterval = d.double(forKey: Key.pollInterval)
        pollInterval = storedInterval > 0 ? storedInterval : 3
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
    }
}

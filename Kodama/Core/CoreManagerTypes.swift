import Foundation

/// Where the executable comes from. `.downloaded` includes a user-supplied
/// manual path: both are "external" cores, as opposed to the bundled one.
enum CoreSource: String, Codable {
    case bundled
    case downloaded
}

/// One resolved, executable yamabiko binary.
struct CoreBinary: Equatable {
    let path: String
    let version: String
    let arch: String
    let source: CoreSource
}

/// A release candidate discovered on GitHub Releases.
struct CoreRelease: Equatable {
    let version: String
    let tagName: String
    let archiveURL: URL
    let checksumURL: URL
    let expectedSHA256: String?
    let arch: String
    let archiveName: String
}

/// Process lifecycle. `running` / `degraded` are derived from the Control API,
/// not from `Process.isRunning` alone.
enum CoreProcessState: Equatable {
    case stopped
    case starting
    case running
    case degraded(String)   // control API unhealthy / reconnecting, process may still be alive
    case failed(String)
    case stopping
}

/// Binary acquisition is independent of process state: an update can be
/// downloaded while the core is running.
enum CoreUpdateState: Equatable {
    case idle
    case checking
    case downloading(Double)
    case verifying
    case installing
    case failed(String)
}

/// Persisted bookkeeping for Kodama-managed downloads.
struct CoreManifest: Codable {
    var activeVersion: String?
    var previousVersion: String?
    var sourceURL: String?
    var installedAt: Date?

    static let empty = CoreManifest()
}

enum CoreManagerError: LocalizedError {
    case binaryUnavailable(String)
    case invalidConfig(String)
    case downloadFailed(String)
    case checksumMismatch
    case installFailed(String)

    var errorDescription: String? {
        switch self {
        case .binaryUnavailable(let detail): return L("内核不可用：") + detail
        case .invalidConfig(let detail): return L("配置不合规：") + detail
        case .downloadFailed(let detail): return L("下载失败：") + detail
        case .checksumMismatch: return L("校验失败：SHA256 与发布页不一致")
        case .installFailed(let detail): return L("安装失败：") + detail
        }
    }
}

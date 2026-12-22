import Foundation

/// Rewrites the two keys that decide yamabiko's run mode, reversibly.
///
/// Proxy mode needs `socks-listen`; adapter (TUN) mode needs `tun-addr` and no
/// `socks-listen`. Switching to TUN comments the original line out with a
/// marker, so switching back restores it exactly. A one-time full backup is
/// kept at `<config>.kodama.bak` before the first edit.
enum ConfigModeEditor {
    static let marker = "# [Kodama 网卡模式] "
    static let defaultSocks = "127.0.0.1:1080"
    static let defaultTunAddr = "10.9.0.2/24"

    static func backupURL(for path: String) -> URL {
        URL(fileURLWithPath: path + ".kodama.bak")
    }

    /// Applies the mode to the config file. Returns true when the file changed.
    @discardableResult
    static func apply(_ mode: CoreMode, to path: String) throws -> Bool {
        guard !path.isEmpty else {
            throw CoreManagerError.invalidConfig(L("未设置配置文件路径"))
        }
        let url = URL(fileURLWithPath: path)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw CoreManagerError.invalidConfig(L("无法读取配置文件：") + path)
        }

        let backup = backupURL(for: path)
        if !FileManager.default.fileExists(atPath: backup.path) {
            try text.write(to: backup, atomically: true, encoding: .utf8)
        }

        let updated = mode == .tun ? tunVariant(of: text) : proxyVariant(of: text)
        guard updated != text else { return false }
        try updated.write(to: url, atomically: true, encoding: .utf8)
        return true
    }

    /// Restores the one-time backup, if any.
    @discardableResult
    static func restoreBackup(for path: String) throws -> Bool {
        let backup = backupURL(for: path)
        guard let text = try? String(contentsOf: backup, encoding: .utf8) else { return false }
        try text.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
        return true
    }

    static func hasBackup(for path: String) -> Bool {
        FileManager.default.fileExists(atPath: backupURL(for: path).path)
    }

    /// Comments out `socks-listen` and makes sure `tun-addr` exists.
    static func tunVariant(of text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        var hasTunAddr = false
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("socks-listen") {
                lines[index] = marker + trimmed
            } else if trimmed.hasPrefix("tun-addr") {
                hasTunAddr = true
                // An empty tun-addr is as good as none: put the default in.
                if trimmed.range(of: #"tun-addr\s*=\s*\"\s*\""#, options: .regularExpression) != nil {
                    lines[index] = "tun-addr = \"\(defaultTunAddr)\""
                }
            }
        }
        if !hasTunAddr {
            insertTopLevel("tun-addr = \"\(defaultTunAddr)\" # [Kodama 网卡模式]", into: &lines)
        }
        return lines.joined(separator: "\n")
    }

    /// Restores the marked `socks-listen` line, or adds one if there is none.
    static func proxyVariant(of text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        var restored = false
        lines.removeAll { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("tun-addr") && trimmed.hasSuffix("[Kodama 网卡模式]")
        }
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(marker) else { continue }
            let original = String(trimmed.dropFirst(marker.count))
            if original.hasPrefix("socks-listen"), !restored {
                lines[index] = original
                restored = true
            }
        }
        if !restored {
            insertTopLevel("socks-listen = \"\(defaultSocks)\"", into: &lines)
        }
        return lines.joined(separator: "\n")
    }

    /// Top-level keys must come before the first `[section]`.
    private static func insertTopLevel(_ line: String, into lines: inout [String]) {
        if let index = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("[")
        }) {
            lines.insert(line, at: index)
        } else {
            lines.append(line)
        }
    }
}

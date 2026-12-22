import Foundation

/// Resolves and installs yamabiko executables. No network here: downloading and
/// archive extraction live in `CoreReleaseFetcher`.
final class CoreBinaryStore {
    let appSupportURL: URL
    let coresRoot: URL
    let versionsRoot: URL
    let cacheRoot: URL
    let manifestURL: URL

    init(appSupportURL: URL? = nil) {
        let base = appSupportURL
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support/Kodama")
        self.appSupportURL = base
        self.coresRoot = base.appendingPathComponent("Cores")
        self.versionsRoot = coresRoot.appendingPathComponent("versions")
        self.cacheRoot = coresRoot.appendingPathComponent("cache")
        self.manifestURL = coresRoot.appendingPathComponent("manifest.json")
    }

    // MARK: - Resolution

    /// The binary shipped inside the app bundle. Returns nil until a core is
    /// actually added to Resources/Core/.
    func bundledBinary() -> CoreBinary? {
        guard let coreDir = Bundle.main.resourceURL?.appendingPathComponent("Core") else { return nil }
        #if arch(arm64)
        let names = ["yamabiko-arm64", "yamabiko"]
        let arch = "arm64"
        #else
        let names = ["yamabiko-x86_64", "yamabiko"]
        let arch = "x86_64"
        #endif
        for name in names {
            let url = coreDir.appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path),
               let parsed = Self.readVersion(url.path) {
                return CoreBinary(path: url.path, version: parsed.version,
                                  arch: parsed.arch.isEmpty ? arch : parsed.arch,
                                  source: .bundled)
            }
        }
        return nil
    }

    /// External binary: an explicit manual path wins; otherwise the active
    /// version managed by Kodama is used.
    func downloadedBinary(manualPath: String) -> CoreBinary? {
        let fm = FileManager.default
        if !manualPath.isEmpty, fm.isExecutableFile(atPath: manualPath),
           let parsed = Self.readVersion(manualPath) {
            return CoreBinary(path: manualPath, version: parsed.version,
                              arch: parsed.arch, source: .downloaded)
        }
        guard let version = readManifest().activeVersion else { return nil }
        let url = versionsRoot.appendingPathComponent(version).appendingPathComponent("yamabiko")
        guard fm.isExecutableFile(atPath: url.path), let parsed = Self.readVersion(url.path) else { return nil }
        return CoreBinary(path: url.path, version: parsed.version,
                          arch: parsed.arch, source: .downloaded)
    }

    func activeBinary(for source: CoreSource, manualPath: String) -> CoreBinary? {
        switch source {
        case .bundled: return bundledBinary()
        case .downloaded: return downloadedBinary(manualPath: manualPath)
        }
    }

    // MARK: - Manifest

    func readManifest() -> CoreManifest {
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(CoreManifest.self, from: data) else {
            return .empty
        }
        return manifest
    }

    private func writeManifest(_ manifest: CoreManifest) throws {
        try FileManager.default.createDirectory(at: coresRoot, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(manifest)
        try data.write(to: manifestURL, options: .atomic)
    }

    // MARK: - Install / rollback

    /// `binaryURL` must already be an executable file in a temp directory.
    func install(version: String, binaryURL: URL, sourceURL: String?) throws -> CoreBinary {
        let fm = FileManager.default
        try fm.createDirectory(at: versionsRoot, withIntermediateDirectories: true)

        let targetDir = versionsRoot.appendingPathComponent(version)
        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let target = targetDir.appendingPathComponent("yamabiko")
        try fm.copyItem(at: binaryURL, to: target)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        Self.removeQuarantine(target.path)

        guard let parsed = Self.readVersion(target.path) else {
            try? fm.removeItem(at: targetDir)
            throw CoreManagerError.installFailed(L("安装后的二进制无法执行 `yamabiko -version`"))
        }

        var manifest = readManifest()
        let previous = manifest.activeVersion
        manifest.previousVersion = (previous == version) ? manifest.previousVersion : previous
        manifest.activeVersion = version
        manifest.sourceURL = sourceURL
        manifest.installedAt = Date()
        try writeManifest(manifest)

        return CoreBinary(path: target.path, version: parsed.version,
                          arch: parsed.arch, source: .downloaded)
    }

    func rollback() throws -> CoreBinary? {
        var manifest = readManifest()
        guard let previous = manifest.previousVersion else { return nil }
        let url = versionsRoot.appendingPathComponent(previous).appendingPathComponent("yamabiko")
        guard FileManager.default.isExecutableFile(atPath: url.path),
              let parsed = Self.readVersion(url.path) else {
            throw CoreManagerError.installFailed(L("旧版本已损坏，无法回滚：") + previous)
        }
        manifest.activeVersion = previous
        manifest.previousVersion = nil
        manifest.installedAt = Date()
        try writeManifest(manifest)
        return CoreBinary(path: url.path, version: parsed.version,
                          arch: parsed.arch, source: .downloaded)
    }

    // MARK: - Helpers

    /// Parses `yamabiko <version> (wire protocol ...; go... darwin/arm64; fec ...)`.
    static func readVersion(_ path: String) -> (version: String, arch: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["-version"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let text = String(data: data, encoding: .utf8) else { return nil }
        return parseVersion(text)
    }

    static func parseVersion(_ text: String) -> (version: String, arch: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("yamabiko ") else { return nil }
        let rest = trimmed.dropFirst("yamabiko ".count)
        let version = rest.split(whereSeparator: { $0 == " " || $0 == "(" }).first.map(String.init) ?? ""
        guard !version.isEmpty else { return nil }

        let arch: String
        if trimmed.contains("darwin/arm64") { arch = "arm64" }
        else if trimmed.contains("darwin/amd64") { arch = "x86_64" }
        else if trimmed.contains("linux/amd64") { arch = "x86_64" }
        else { arch = "" }
        return (version, arch)
    }

    /// Go uses `amd64` where Apple uses `x86_64`.
    static func goArch(_ arch: String) -> String {
        arch == "x86_64" ? "amd64" : arch
    }

    private static func removeQuarantine(_ path: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = ["-d", "com.apple.quarantine", path]
        try? process.run()
        process.waitUntilExit()
    }
}

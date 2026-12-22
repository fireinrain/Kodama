import CryptoKit
import Foundation

/// Reads yamabiko's GitHub releases and fetches an archive for one architecture.
/// Kept separate from the installer so it can be unit-tested with a stubbed URL.
struct CoreReleaseFetcher {
    static let repository = "AFK-in-RL/yamabiko"

    private let session: URLSession
    private let baseURL: URL

    init(session: URLSession = .shared, baseURL: URL? = nil) {
        self.session = session
        self.baseURL = baseURL ?? URL(string: "https://api.github.com/repos/\(Self.repository)/releases")!
    }

    func latest(arch: String) async throws -> CoreRelease {
        let url = baseURL.appendingPathComponent("latest")
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw CoreManagerError.downloadFailed("GitHub Releases HTTP \(status)")
        }

        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        let version = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "v"))
        guard !version.isEmpty else {
            throw CoreManagerError.downloadFailed(L("发布版本号为空"))
        }

        let goArch = CoreBinaryStore.goArch(arch)
        let archiveName = "yamabiko-\(version)-darwin-\(goArch).tar.gz"
        let checksumName = "SHA256SUMS-\(version)"
        guard let archive = release.assets.first(where: { $0.name == archiveName }) else {
            throw CoreManagerError.downloadFailed(L("发布") + " \(version) " + L("没有对应架构的官方包：") + archiveName)
        }
        guard let checksums = release.assets.first(where: { $0.name == checksumName }) else {
            throw CoreManagerError.downloadFailed(L("发布缺少校验文件：") + "\(version) / \(checksumName)")
        }

        let (checksumData, checksumResponse) = try await session.data(from: checksums.url)
        guard (checksumResponse as? HTTPURLResponse)?.statusCode == 200,
              let checksumText = String(data: checksumData, encoding: .utf8) else {
            throw CoreManagerError.downloadFailed(L("无法读取校验文件：") + checksumName)
        }
        let expected = Self.sha256(for: archiveName, in: checksumText)

        return CoreRelease(
            version: version,
            tagName: release.tagName,
            archiveURL: archive.url,
            checksumURL: checksums.url,
            expectedSHA256: expected,
            arch: arch,
            archiveName: archiveName
        )
    }

    /// Streams the archive into a temp file and reports 0...1 progress.
    func download(_ release: CoreRelease, progress: @escaping (Double) -> Void) async throws -> URL {
        let tempURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("kodama-\(release.version)-\(release.archiveName)-\(UUID().uuidString)")

        let (bytes, response) = try await session.bytes(from: release.archiveURL)
        let expectedLength = (response as? HTTPURLResponse)?.expectedContentLength ?? -1
        guard let output = try? FileHandle(forWritingTo: createEmptyFile(at: tempURL)) else {
            throw CoreManagerError.downloadFailed(L("无法创建临时文件"))
        }
        defer { try? output.close() }

        var written: Int64 = 0
        var buffer = Data()
        do {
            // `URLSession.bytes` yields UInt8 elements, so buffer them before
            // writing to avoid one syscall per byte.
            for try await byte in bytes {
                buffer.append(byte)
                written += 1
                if buffer.count >= 64 * 1024 {
                    output.write(buffer)
                    buffer.removeAll(keepingCapacity: true)
                }
                if expectedLength > 0 {
                    progress(min(1, Double(written) / Double(expectedLength)))
                }
            }
            if !buffer.isEmpty { output.write(buffer) }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw CoreManagerError.downloadFailed(error.localizedDescription)
        }
        return tempURL
    }

    func verify(_ fileURL: URL, against release: CoreRelease) throws {
        guard let expected = release.expectedSHA256 else {
            throw CoreManagerError.downloadFailed(L("发布页没有给出 SHA256：") + release.archiveName)
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw CoreManagerError.downloadFailed(L("读取下载文件失败：") + error.localizedDescription)
        }
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
            throw CoreManagerError.checksumMismatch
        }
    }

    /// Extracts only the executable from `yamabiko-<version>-darwin-<arch>/yamabiko`.
    func extractBinary(from archive: URL, release: CoreRelease) throws -> URL {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("kodama-extract-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let goArch = CoreBinaryStore.goArch(release.arch)
        let member = "yamabiko-\(release.version)-darwin-\(goArch)/yamabiko"
        guard !member.contains("..") else {
            throw CoreManagerError.installFailed(L("归档成员名非法"))
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = ["-xzf", archive.path, "-C", tempDir.path, member]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        do {
            try process.run()
        } catch {
            throw CoreManagerError.installFailed(error.localizedDescription)
        }
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8) ?? ""
            throw CoreManagerError.installFailed(L("解包失败：") + message.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let binary = tempDir.appendingPathComponent(member)
        guard FileManager.default.isExecutableFile(atPath: binary.path) ||
                FileManager.default.fileExists(atPath: binary.path) else {
            throw CoreManagerError.installFailed(L("归档内没有：") + member)
        }
        return binary
    }

    // MARK: - Internals

    private func createEmptyFile(at url: URL) throws -> URL {
        try Data().write(to: url)
        return url
    }

    private static func sha256(for archiveName: String, in text: String) -> String? {
        for line in text.split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count >= 2 else { continue }
            if fields.contains(where: { $0 == Substring(archiveName) }) {
                return String(fields[0])
            }
        }
        return nil
    }
}

private struct GitHubRelease: Decodable {
    let tagName: String
    let assets: [GitHubAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case assets
    }
}

private struct GitHubAsset: Decodable {
    let name: String
    let url: URL

    enum CodingKeys: String, CodingKey {
        case name
        case url = "browser_download_url"
    }
}

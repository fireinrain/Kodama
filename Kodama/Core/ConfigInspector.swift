import Foundation

struct ConfigInfo {
    let raw: String
    let controlAddress: String?
    let socksListen: String?
    let tunAddr: String?

    var isProxyMode: Bool { socksListen?.isEmpty == false }
    /// Adapter mode: no socks-listen, but a tun-addr (needs administrator rights).
    var isTunMode: Bool { socksListen?.isEmpty != false && tunAddr?.isEmpty == false }
    var hasControl: Bool { controlAddress?.isEmpty == false }
}

/// A deliberately small TOML reader: it only extracts the few keys Kodama needs
/// to decide how to start the core and where its control plane listens. Editing
/// and validating the full config belongs to the P1 config form.
enum ConfigInspector {
    static func load(at path: String) -> ConfigInfo? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return parse(text)
    }

    static func parse(_ text: String) -> ConfigInfo {
        ConfigInfo(
            raw: text,
            controlAddress: stringValue(for: "control", in: text),
            socksListen: stringValue(for: "socks-listen", in: text),
            tunAddr: stringValue(for: "tun-addr", in: text)
        )
    }

    static func controlPort(from address: String?, fallback: Int) -> Int {
        guard let address else { return fallback }
        let parts = address.split(separator: ":")
        if let last = parts.last, let port = Int(last), port > 0 { return port }
        return fallback
    }

    /// Matches a top-level `key = "value"` line. Comments after the value are
    /// tolerated; inline tables and multi-line strings are out of scope here.
    private static func stringValue(for key: String, in text: String) -> String? {
        let pattern = #"(?m)^[ \t]*"# + NSRegularExpression.escapedPattern(for: key)
            + #"[ \t]*=[ \t]*"([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

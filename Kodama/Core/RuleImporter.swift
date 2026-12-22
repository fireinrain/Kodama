import Foundation

/// How a subscription or file is read: a Clash/mihomo YAML, a sing-box JSON,
/// or the proxy-link list many subscriptions return by default.
enum RuleSourceFormat: String, CaseIterable {
    case auto
    case clash
    case singBox = "singbox"

    /// Providers hand out different payloads by User-Agent.
    var userAgent: String {
        switch self {
        case .clash: return "clash.meta"
        case .singBox: return "sing-box"
        case .auto: return "clash.meta"
        }
    }

    var title: String {
        switch self {
        case .auto: return L("自动")
        case .clash: return "Clash / Mihomo"
        case .singBox: return "sing-box"
        }
    }
}

/// Fetches a subscription and normalizes the payload: no BOM, and base64
/// decoded when the body is one (providers commonly base64 the payload).
enum SubscriptionFetcher {
    static func fetch(_ urlString: String, format: RuleSourceFormat) async throws -> String {
        let trimmed = urlString.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw CoreManagerError.downloadFailed(L("订阅地址无效：") + urlString)
        }
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue(format.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/yaml, application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CoreManagerError.downloadFailed("HTTP \(http.statusCode) " + L("订阅下载失败"))
        }
        guard let text = decodeText(data) else {
            throw CoreManagerError.downloadFailed(L("订阅内容无法解码"))
        }
        return text
    }

    /// UTF-8 (with or without BOM) first, then GB18030 for older Chinese feeds.
    static func decodeText(_ data: Data) -> String? {
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        if let text = String(data: bytes, encoding: .utf8) { return text }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        return String(data: bytes, encoding: gb)
    }

    /// Decodes base64 (standard or URL-safe, padding optional) when the whole
    /// text looks like it; returns the input unchanged otherwise.
    static func decodeBase64IfAny(_ text: String) -> String {
        let compact = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !compact.isEmpty, !compact.contains("\n") || compact.filter({ !$0.isWhitespace }).count > 32 else {
            return text
        }
        var candidate = compact.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard candidate.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "/" || $0 == "=" }) else {
            return text
        }
        while candidate.count % 4 != 0 { candidate += "=" }
        guard let data = Data(base64Encoded: candidate), let decoded = decodeText(data) else { return text }
        // Real payloads are text (YAML, JSON, proxy links), not binary.
        let printable = decoded.unicodeScalars.filter { $0.isASCII || $0.value > 0x80 }.count
        guard printable == decoded.unicodeScalars.count, decoded.contains(" ") || decoded.contains("\n") || decoded.contains("://") else {
            return text
        }
        return decoded
    }
}

// MARK: - sing-box

struct SingBoxConfig {
    var rules: [[String: Any]] = []
    /// tag -> (url or path, format)
    var ruleSets: [String: (target: String, format: String)] = [:]
    var final: String?
}

enum SingBoxImporter {
    static func parse(_ text: String) -> SingBoxConfig? {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var config = SingBoxConfig()
        let route = root["route"] as? [String: Any] ?? [:]
        config.final = route["final"] as? String
        config.rules = route["rules"] as? [[String: Any]] ?? []
        for entry in route["rule_set"] as? [[String: Any]] ?? [] {
            guard let tag = entry["tag"] as? String else { continue }
            let url = entry["url"] as? String
            let path = entry["path"] as? String
            let format = entry["format"] as? String ?? "source"
            if let target = url ?? path {
                config.ruleSets[tag] = (target, format)
            }
        }
        return config
    }

    static func convert(_ config: SingBoxConfig) -> ClashImportResult {
        var result = ClashImportResult()

        func way(_ outbound: String?) -> String {
            let tag = outbound ?? ""
            switch tag.lowercased() {
            case "": return "proxy"
            case "direct": return "direct"
            case "block", "reject", "reject-drop": return "block"
            default:
                if !result.lanes.contains(tag) {
                    result.lanes.append(tag)
                    result.notes.append(L("出站") + " \(tag) → lane \(tag)（" + L("请为 lane 选择节点") + "）")
                }
                return tag
            }
        }

        for rule in config.rules {
            let outbound = rule["outbound"] as? String
            let action = rule["action"] as? String
            let target = action == "reject" ? "block" : way(outbound)

            for value in rule["domain_suffix"] as? [String] ?? [] {
                result.rules.append("suffix,\(value),\(target)")
            }
            for value in rule["domain"] as? [String] ?? [] {
                result.rules.append("domain,\(value),\(target)")
            }
            for value in rule["domain_keyword"] as? [String] ?? [] {
                result.rules.append("keyword,\(value),\(target)")
            }
            if let cidrs = rule["ip_cidr"] as? [String], !cidrs.isEmpty {
                if target == "direct" {
                    result.directCIDRs.append(contentsOf: cidrs)
                } else {
                    for cidr in cidrs {
                        result.unsupported.append("ip_cidr \(cidr) → \(target)（" + L("地址规则仅 Windows/Linux 支持") + "）")
                    }
                }
            }
            for value in rule["geoip"] as? [String] ?? [] {
                if value.lowercased() == "cn", target == "direct" {
                    result.domestic = "cn"
                } else {
                    result.unsupported.append("geoip:\(value) → \(target)")
                }
            }
            for value in rule["geosite"] as? [String] ?? [] {
                result.unsupported.append("geosite:\(value)（" + L("需要先展开为文本规则集") + "）")
            }
            for value in rule["process_name"] as? [String] ?? [] {
                result.unsupported.append("process_name:\(value)（" + L("按应用分流在 macOS 不可用") + "）")
            }
            for tag in rule["rule_set"] as? [String] ?? [] {
                guard let set = config.ruleSets[tag] else {
                    result.unsupported.append("rule_set:\(tag)（" + L("找不到对应的 rule_set 定义") + "）")
                    continue
                }
                if set.format == "binary" {
                    result.unsupported.append("rule_set:\(tag)（.srs 二进制格式不支持）")
                } else {
                    result.rules.append("list,\(set.target),\(target)")
                }
            }
            let known: Set<String> = ["domain_suffix", "domain", "domain_keyword", "ip_cidr", "geoip",
                                      "geosite", "rule_set", "process_name", "outbound", "action",
                                      "invert", "clash_mode", "network", "port", "protocol", "final"]
            for key in rule.keys where !known.contains(key) {
                result.unsupported.append("\(key)（" + L("暂不支持") + "）")
            }
        }

        if let final = config.final {
            result.notes.append("final,\(final)：" + L("无需转换，未匹配的流量默认走隧道"))
        }
        return result
    }
}

import Foundation

/// Imports routing rules from a Clash / Mihomo configuration.
///
/// yamabiko's `docs/routing.md` ("Rules you already have") maps most of a
/// Clash rule set onto `[route]` rules, `route.direct`, `domestic` and
/// `[lanes]`. This reads the subset of YAML a mihomo config uses (a small
/// line-based reader, not a general YAML parser) and produces a preview plus
/// a report of what cannot be carried over.
struct ClashConfig {
    var rules: [String] = []
    var providers: [String: ClashProvider] = [:]
    /// Group name -> the proxies it lists.
    var groups: [String: [String]] = [:]
    var proxyNames: [String] = []
}

struct ClashProvider {
    var type: String?
    var behavior: String?
    var format: String?
    var url: String?
    var path: String?
}

struct ClashImportResult {
    var domestic: String?
    var directCIDRs: [String] = []
    var rules: [String] = []
    /// Group name -> lane; the lane's node is chosen later by the user.
    var lanes: [String] = []
    var unsupported: [String] = []
    var notes: [String] = []

    /// The TOML snippet to paste into yamabiko.toml.
    var toml: String {
        var out = "[route]\n"
        if let domestic { out += "domestic = \"\(domestic)\"\n" }
        if !directCIDRs.isEmpty {
            out += "direct = [\(directCIDRs.map { "\"\($0)\"" }.joined(separator: ", "))]\n"
        }
        if !rules.isEmpty {
            out += "rules = [\n"
            for rule in rules { out += "    \"\(rule)\",\n" }
            out += "]\n"
        }
        if !lanes.isEmpty {
            out += "\n[lanes]\n"
            for lane in lanes { out += "\(lane) = \"\"   # 选择一个节点\n" }
        }
        return out
    }
}

enum ClashImporter {
    // MARK: - Reading a mihomo config

    static func parse(_ text: String) -> ClashConfig {
        var config = ClashConfig()
        var section = ""
        var currentGroup: String?
        var currentProvider: String?
        var providerIndent: Int?
        var inGroupProxies = false

        for raw in text.components(separatedBy: "\n") {
            let line = stripComment(raw)
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let indent = line.prefix { $0 == " " }.count
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if indent == 0 {
                section = trimmed.hasSuffix(":") ? String(trimmed.dropLast()) : ""
                currentGroup = nil
                currentProvider = nil
                providerIndent = nil
                inGroupProxies = false
                continue
            }

            switch section {
            case "rules":
                if trimmed.hasPrefix("- ") { config.rules.append(unquote(String(trimmed.dropFirst(2)))) }
            case "proxies":
                if trimmed.hasPrefix("- name:") {
                    config.proxyNames.append(unquote(trimmed.replacingOccurrences(of: "- name:", with: "")))
                }
            case "proxy-groups":
                if trimmed.hasPrefix("- name:") {
                    let name = unquote(trimmed.replacingOccurrences(of: "- name:", with: ""))
                    currentGroup = name
                    config.groups[name] = []
                    inGroupProxies = false
                } else if let name = currentGroup {
                    if trimmed == "proxies:" {
                        inGroupProxies = true
                    } else if inGroupProxies, trimmed.hasPrefix("- ") {
                        config.groups[name, default: []].append(unquote(String(trimmed.dropFirst(2))))
                    } else if !trimmed.hasPrefix("- ") {
                        inGroupProxies = false
                    }
                }
            case "rule-providers":
                // Indentation is relative, and mihomo files write providers
                // either as a block or as an inline map:
                //   name:
                //     url: ...
                //   name: { type: http, behavior: domain, url: '...' }
                if providerIndent == nil { providerIndent = indent }
                if indent == providerIndent {
                    if trimmed.hasSuffix(":") {
                        let name = String(trimmed.dropLast())
                        currentProvider = name
                        config.providers[name] = ClashProvider()
                    } else if let brace = trimmed.firstIndex(of: "{"),
                              let colon = trimmed.firstIndex(of: ":"),
                              colon < brace {
                        let name = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
                        let close = trimmed.lastIndex(of: "}") ?? trimmed.endIndex
                        let body = trimmed[trimmed.index(after: brace)..<close]
                        let map = parseInlineMap(String(body))
                        var provider = ClashProvider()
                        provider.type = map["type"]
                        provider.behavior = map["behavior"]
                        provider.format = map["format"]
                        provider.url = map["url"]
                        provider.path = map["path"]
                        config.providers[name] = provider
                    }
                } else if indent > providerIndent!, let name = currentProvider {
                    let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
                    guard parts.count == 2 else { continue }
                    let key = parts[0].trimmingCharacters(in: .whitespaces)
                    let value = unquote(parts[1].trimmingCharacters(in: .whitespaces))
                    switch key {
                    case "type": config.providers[name]?.type = value
                    case "behavior": config.providers[name]?.behavior = value
                    case "url": config.providers[name]?.url = value
                    case "path": config.providers[name]?.path = value
                    default: break
                    }
                }
            default:
                break
            }
        }
        return config
    }


    /// `type: http, behavior: domain, url: 'https://…'` -> pairs; quoted
    /// values may hold commas and colons.
    private static func parseInlineMap(_ body: String) -> [String: String] {
        var parts: [String] = []
        var current = ""
        var inSingle = false, inDouble = false
        for ch in body {
            switch ch {
            case "'" where !inDouble: inSingle.toggle(); current.append(ch)
            case "\"" where !inSingle: inDouble.toggle(); current.append(ch)
            case "," where !inSingle && !inDouble: parts.append(current); current = ""
            default: current.append(ch)
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(current) }
        var out: [String: String] = [:]
        for part in parts {
            let kv = part.split(separator: ":", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            out[kv[0].trimmingCharacters(in: .whitespaces)] = unquote(kv[1].trimmingCharacters(in: .whitespaces))
        }
        return out
    }

    private static func stripComment(_ line: String) -> String {
        var inSingle = false, inDouble = false
        var out = ""
        for ch in line {
            switch ch {
            case "'" where !inDouble: inSingle.toggle()
            case "\"" where !inSingle: inDouble.toggle()
            case "#" where !inSingle && !inDouble:
                return out
            default: break
            }
            out.append(ch)
        }
        return out
    }

    private static func unquote(_ value: String) -> String {
        var v = value.trimmingCharacters(in: .whitespaces)
        if v.count >= 2, (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) {
            v = String(v.dropFirst().dropLast())
        }
        return v
    }

    // MARK: - Converting

    /// - Parameter baseDir: the directory of the source file, used to make a
    ///   file provider's relative path absolute (yamabiko resolves list paths
    ///   against its own configuration's directory).
    static func convert(_ config: ClashConfig, baseDir: String? = nil) -> ClashImportResult {
        var result = ClashImportResult()

        for raw in config.rules {
            let parts = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let kind = parts.first?.uppercased() else { continue }
            let value = parts.count > 1 ? parts[1] : ""
            let policy = parts.count > 2 ? parts[2] : ""

            switch kind {
            case "DOMAIN-SUFFIX", "DOMAIN", "DOMAIN-KEYWORD":
                let mapped = mapPolicy(policy, config: config, result: &result)
                let ykind = kind == "DOMAIN-SUFFIX" ? "suffix" : (kind == "DOMAIN" ? "domain" : "keyword")
                result.rules.append("\(ykind),\(value),\(mapped)")

            case "IP-CIDR":
                if policy.uppercased() == "DIRECT" {
                    result.directCIDRs.append(value)
                } else {
                    result.unsupported.append("IP-CIDR,\(value),\(policy)" + L("（地址规则仅 Windows/Linux 支持）"))
                }

            case "GEOIP":
                let country = value.uppercased()
                if country == "CN" && policy.uppercased() == "DIRECT" {
                    result.domestic = "cn"
                } else if (country == "LAN" || country == "PRIVATE"), policy.uppercased() == "DIRECT" {
                    result.directCIDRs.append(contentsOf: ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"])
                    result.notes.append(L("GEOIP,LAN → 私有网段加入 route.direct"))
                } else {
                    result.unsupported.append("GEOIP,\(value),\(policy)")
                }

            case "RULE-SET":
                guard let provider = config.providers[value] else {
                    result.unsupported.append("RULE-SET,\(value)" + L("（找不到 rule-provider）"))
                    continue
                }
                var target = provider.url ?? provider.path ?? ""
                if provider.url == nil, let dir = baseDir, !target.hasPrefix("/") {
                    target = ((dir as NSString).appendingPathComponent(target) as NSString).standardizingPath
                }
                guard !target.isEmpty else {
                    result.unsupported.append("RULE-SET,\(value)" + L("（provider 没有 url/path）"))
                    continue
                }
                let binary = provider.format == "mrs" || provider.format == "srs"
                    || target.hasSuffix(".mrs") || target.hasSuffix(".srs")
                if binary {
                    result.unsupported.append("RULE-SET,\(value)" + L("（二进制规则集不支持，请用文本/YAML 规则集）"))
                    continue
                }
                let mapped = mapPolicy(policy, config: config, result: &result)
                result.rules.append("list,\(target),\(mapped)")

            case "GEOSITE":
                result.unsupported.append("GEOSITE,\(value),\(policy)" + L("（需要先展开为文本规则集）"))

            case "PROCESS-NAME":
                result.unsupported.append("PROCESS-NAME,\(value),\(policy)" + L("（按应用分流在 macOS 不可用）"))

            case "MATCH", "FINAL":
                let target = value.isEmpty ? policy : value
                result.notes.append("MATCH,\(target)" + L("：无需转换，未匹配的流量默认走隧道"))

            case "DOMAIN-REGEX", "DOMAIN-WILDCARD", "DST-PORT", "SRC-PORT", "NETWORK", "IP-CIDR6", "IP-SUFFIX", "SCRIPT":
                result.unsupported.append("\(kind),\(value),\(policy)")

            default:
                result.unsupported.append(raw)
            }
        }
        return result
    }

    private static func mapPolicy(_ policy: String, config: ClashConfig, result: inout ClashImportResult) -> String {
        switch policy.uppercased() {
        case "DIRECT": return "direct"
        case "REJECT", "REJECT-DROP": return "block"
        default:
            if config.groups[policy] != nil {
                if !result.lanes.contains(policy) {
                    result.lanes.append(policy)
                    result.notes.append(L("策略组") + " \(policy) → lane \(policy)" + L("（请为 lane 选择节点）"))
                }
                return policy
            }
            return "proxy"
        }
    }
}

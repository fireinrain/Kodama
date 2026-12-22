import Foundation

// MARK: - GET /status

/// The shape yamabiko serves at `/status`. Unknown keys are ignored so a newer
/// core with more fields still works.
/// An exit (or node) connections are still draining on after a move.
struct FinishingExit: Decodable, Identifiable {
    let name: String
    let connections: Int
    var id: String { name }
}

struct CoreStatus: Decodable {
    let active: String?
    let version: String?
    let exits: [String]?
    let stats: TrafficStats?
    let lanes: [Lane]?
    let paths: [PathStat]?
    /// Exits whose old connections are finishing, and how many each carries.
    let finishing: [FinishingExit]
    let isFinishing: Bool

    var activeExit: String { active ?? "" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = try c.decodeIfPresent(String.self, forKey: .active)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        exits = try c.decodeIfPresent([String].self, forKey: .exits)
        stats = try c.decodeIfPresent(TrafficStats.self, forKey: .stats)
        lanes = try c.decodeIfPresent([Lane].self, forKey: .lanes)
        paths = try c.decodeIfPresent([PathStat].self, forKey: .paths)
        // New cores send a list, older ones a flag: accept both.
        if let list = try? c.decodeIfPresent([FinishingExit].self, forKey: .finishing) {
            finishing = list
            isFinishing = !list.isEmpty
        } else if let flag = try? c.decodeIfPresent(Bool.self, forKey: .finishing) {
            finishing = []
            isFinishing = flag
        } else {
            finishing = []
            isFinishing = false
        }
    }

    private enum CodingKeys: String, CodingKey {
        case active, version, exits, stats, lanes, paths, finishing
    }
}

/// `stats` is tsubasa's metrics snapshot: cumulative byte counters that Kodama
/// turns into a per-second rate by sampling twice.
struct TrafficStats: Decodable {
    let rttMs: Double?
    let minRttMs: Double?
    let btlbwMbps: Double?
    let lossPct: Double?
    let bytesUp: UInt64?
    let bytesDown: UInt64?
    let delivered: UInt64?
    let recovered: UInt64?
    let secured: Bool?
    let maxWire: Int?
    let windowLo: Int?
    let windowHi: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rttMs = try c.decodeIfPresent(Double.self, forKey: .rttMs)
        minRttMs = try c.decodeIfPresent(Double.self, forKey: .minRttMs)
        btlbwMbps = try c.decodeIfPresent(Double.self, forKey: .btlbwMbps)
        lossPct = try c.decodeIfPresent(Double.self, forKey: .lossPct)
        bytesUp = try c.decodeIfPresent(UInt64.self, forKey: .bytesUp)
        bytesDown = try c.decodeIfPresent(UInt64.self, forKey: .bytesDown)
        delivered = try c.decodeIfPresent(UInt64.self, forKey: .delivered)
        recovered = try c.decodeIfPresent(UInt64.self, forKey: .recovered)
        maxWire = try c.decodeIfPresent(Int.self, forKey: .maxWire)
        windowLo = try c.decodeIfPresent(Int.self, forKey: .windowLo)
        windowHi = try c.decodeIfPresent(Int.self, forKey: .windowHi)
        if let b = try? c.decodeIfPresent(Bool.self, forKey: .secured) {
            secured = b
        } else if let n = try? c.decodeIfPresent(Int.self, forKey: .secured) {
            secured = n != 0
        } else {
            secured = nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case rttMs = "rtt_ms"
        case minRttMs = "min_rtt_ms"
        case btlbwMbps = "btlbw_mbps"
        case lossPct = "loss_pct"
        case bytesUp = "bytes_up"
        case bytesDown = "bytes_down"
        case maxWire = "max_wire"
        case windowLo = "window_lo"
        case windowHi = "window_hi"
        case delivered, recovered, secured
    }
}

struct Lane: Decodable, Identifiable {
    let name: String
    let exit: String
    let on: String?
    let closed: Bool
    let rttMs: Int64?
    let loss: Double?
    let connections: Int?
    let refused: UInt64?
    let problem: String?
    let starting: Bool?

    var id: String { name }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        exit = try c.decodeIfPresent(String.self, forKey: .exit) ?? ""
        on = try c.decodeIfPresent(String.self, forKey: .on)
        closed = try c.decodeIfPresent(Bool.self, forKey: .closed) ?? false
        rttMs = try c.decodeIfPresent(Int64.self, forKey: .rttMs)
        loss = try c.decodeIfPresent(Double.self, forKey: .loss)
        connections = try c.decodeIfPresent(Int.self, forKey: .connections)
        refused = try c.decodeIfPresent(UInt64.self, forKey: .refused)
        problem = try c.decodeIfPresent(String.self, forKey: .problem)
        starting = try c.decodeIfPresent(Bool.self, forKey: .starting)
    }

    private enum CodingKeys: String, CodingKey {
        case name, exit, on, closed, loss, connections, refused, problem, starting
        case rttMs = "rtt_ms"
    }
}

struct PathStat: Decodable, Identifiable {
    let pathID: Int
    let active: Bool
    let dead: Bool
    let rttMs: Int64?
    let sent: UInt64?
    let received: UInt64?
    let loss: Double?

    var id: Int { pathID }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pathID = try c.decodeIfPresent(Int.self, forKey: .pathID) ?? 0
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
        dead = try c.decodeIfPresent(Bool.self, forKey: .dead) ?? false
        rttMs = try c.decodeIfPresent(Int64.self, forKey: .rttMs)
        sent = try c.decodeIfPresent(UInt64.self, forKey: .sent)
        received = try c.decodeIfPresent(UInt64.self, forKey: .received)
        loss = try c.decodeIfPresent(Double.self, forKey: .loss)
    }

    private enum CodingKeys: String, CodingKey {
        case pathID = "id", active, dead, sent, received, loss
        case rttMs = "rtt_ms"
    }
}

// MARK: - GET /nodes

/// `GET /nodes` probes each configured node and reports its health.
struct Node: Decodable, Identifiable, Hashable {
    let name: String
    let server: String
    let transport: String
    let rttMs: Int64
    let ok: Bool

    var id: String { name.isEmpty ? server : name }
    var displayName: String { name.isEmpty ? server : name }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        server = try c.decodeIfPresent(String.self, forKey: .server) ?? ""
        transport = try c.decodeIfPresent(String.self, forKey: .transport) ?? ""
        rttMs = try c.decodeIfPresent(Int64.self, forKey: .rttMs) ?? 0
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case name, server, transport, ok
        case rttMs = "rtt_ms"
    }
}

// MARK: - GET /logs?after=N

struct LogResponse: Decodable {
    let last: UInt64
    let lines: [CoreLogLine]
}

struct CoreLogLine: Decodable {
    let n: UInt64
    let text: String
}

struct LogEntry: Identifiable, Hashable {
    enum Source: String {
        case core
        case local
    }

    let n: UInt64
    let text: String
    let source: Source

    var id: String { "\(source.rawValue)-\(n)" }
}

// MARK: - GET/POST /config/fields

/// One value of the flat configuration form the core serves: a bool, a number,
/// a string, a list of strings, or something richer kept read-only.
enum ConfigValue: Decodable, Encodable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([ConfigValue])
    case object([String: ConfigValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? c.decode(Int.self) {
            self = .int(i)
        } else if let d = try? c.decode(Double.self) {
            self = .double(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([ConfigValue].self) {
            self = .array(a)
        } else if let o = try? c.decode([String: ConfigValue].self) {
            self = .object(o)
        } else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "unsupported config value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        case .null: try c.encodeNil()
        }
    }

    var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
    var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    var isSimpleList: Bool {
        guard case .array(let items) = self else { return false }
        return items.allSatisfy { if case .string = $0 { return true }; return false }
    }
    var stringList: [String] {
        guard case .array(let items) = self else { return [] }
        return items.compactMap(\.stringValue)
    }
    var objectValue: [String: ConfigValue]? {
        if case .object(let o) = self { return o }
        return nil
    }
    var arrayObjects: [[String: ConfigValue]] {
        guard case .array(let items) = self else { return [] }
        return items.compactMap(\.objectValue)
    }
    var numberText: String? {
        switch self {
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        default: return nil
        }
    }
    var summary: String {
        switch self {
        case .object(let o): return "{ \(o.count) 项 }"
        case .array(let a): return "[ \(a.count) 项 ]"
        case .null: return "—"
        case .bool(let b): return b ? "true" : "false"
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .string(let s): return s
        }
    }
}

// MARK: - GET /connections

/// One flow the core's process matcher sees: which app owns it and where it goes.
struct Connection: Decodable, Identifiable {
    let proto: String
    let local: String
    let remote: String
    let pid: UInt32
    let app: String

    var id: String { "\(proto)-\(local)-\(remote)-\(pid)" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        proto = try c.decodeIfPresent(String.self, forKey: .proto) ?? ""
        local = try c.decodeIfPresent(String.self, forKey: .local) ?? ""
        remote = try c.decodeIfPresent(String.self, forKey: .remote) ?? ""
        pid = try c.decodeIfPresent(UInt32.self, forKey: .pid) ?? 0
        app = try c.decodeIfPresent(String.self, forKey: .app) ?? ""
    }

    private enum CodingKeys: String, CodingKey { case proto, local, remote, pid, app }
}

// MARK: - GET /names

/// The names desk: counters and what became of the names seen lately.
struct NamesInfo: Decodable {
    let enabled: Bool
    let stats: [String: UInt64]?
    let recent: [NameDecision]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        stats = try c.decodeIfPresent([String: UInt64].self, forKey: .stats)
        recent = try c.decodeIfPresent([NameDecision].self, forKey: .recent)
    }

    private enum CodingKeys: String, CodingKey { case enabled, stats, recent }
}

struct NameDecision: Decodable, Identifiable {
    let at: String?
    let name: String
    let type: String?
    let verdict: String?
    let lane: String?
    let by: String?
    let asked: String?
    let routed: String?
    let note: String?
    let count: Int?

    var id: String { "\(name)-\(at ?? "")-\(count ?? 0)-\(by ?? "")" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.decodeIfPresent(String.self, forKey: .at)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        type = try c.decodeIfPresent(String.self, forKey: .type)
        verdict = try c.decodeIfPresent(String.self, forKey: .verdict)
        lane = try c.decodeIfPresent(String.self, forKey: .lane)
        by = try c.decodeIfPresent(String.self, forKey: .by)
        asked = try c.decodeIfPresent(String.self, forKey: .asked)
        routed = try c.decodeIfPresent(String.self, forKey: .routed)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        count = try c.decodeIfPresent(Int.self, forKey: .count)
    }

    private enum CodingKeys: String, CodingKey {
        case at, name, type, verdict, lane, by, asked, routed, note, count
    }
}

/// GET /names/try?name=…: which way a name would be sorted right now.
struct NameTry: Decodable {
    let name: String
    let verdict: String
    let by: String
}

// MARK: - GET /socks/keys

/// The proxy keys ("devices") of the configuration.
struct SocksKeys: Decodable {
    let listen: String
    let keys: [SocksKey]
}

struct SocksKey: Decodable, Identifiable {
    let name: String
    let links: [String]
    var id: String { name }
}

// MARK: - GET /subscription

/// The subscription the nodes were last fetched from.
struct SubscriptionInfo: Decodable {
    let url: String
    let updated: String
    let nodes: Int
}

// MARK: - POST /switch

enum SwitchResult {
    /// The core answered with the new status (a live move, or a plain exit switch).
    case switched(CoreStatus)
    /// HTTP 202: the node is recorded in the config and needs a restart.
    case restartPending(String)
}

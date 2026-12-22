import Foundation

// MARK: - GET /status

/// The shape yamabiko serves at `/status`. Unknown keys are ignored so a newer
/// core with more fields still works.
struct CoreStatus: Decodable {
    let active: String?
    let version: String?
    let exits: [String]?
    let stats: TrafficStats?
    let lanes: [Lane]?
    let paths: [PathStat]?
    let finishing: Bool?

    var activeExit: String { active ?? "" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = try c.decodeIfPresent(String.self, forKey: .active)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        exits = try c.decodeIfPresent([String].self, forKey: .exits)
        stats = try c.decodeIfPresent(TrafficStats.self, forKey: .stats)
        lanes = try c.decodeIfPresent([Lane].self, forKey: .lanes)
        paths = try c.decodeIfPresent([PathStat].self, forKey: .paths)
        finishing = try c.decodeIfPresent(Bool.self, forKey: .finishing)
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

// MARK: - POST /switch

enum SwitchResult {
    /// The core answered with the new status (a live move, or a plain exit switch).
    case switched(CoreStatus)
    /// HTTP 202: the node is recorded in the config and needs a restart.
    case restartPending(String)
}

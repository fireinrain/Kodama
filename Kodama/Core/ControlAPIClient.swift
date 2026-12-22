import Foundation

enum ControlError: LocalizedError {
    case unreachable(String)
    case http(status: Int, message: String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .unreachable(let detail): return "无法连接控制地址：\(detail)"
        case .http(let status, let message): return "HTTP \(status)：\(message)"
        case .invalidResponse: return "控制地址返回了无法识别的响应"
        }
    }
}

/// A thin async client for yamabiko's loopback-only control plane.
///
/// The core rejects requests whose peer is not loopback or whose Host is not a
/// loopback address. Requests made by URLSession to `http://127.0.0.1:PORT`
/// satisfy both, so no Host override (and no Origin header) is needed.
struct ControlAPIClient {
    let baseURL: URL
    let port: Int

    init(host: String = "127.0.0.1", port: Int = 9301) {
        self.port = port
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        baseURL = components.url ?? URL(string: "http://127.0.0.1:9301")!
    }

    // MARK: - Endpoints

    func healthz() async -> Bool {
        let request = makeRequest("/healthz", timeout: 2)
        guard let (data, response) = try? await send(request),
              response.statusCode == 200,
              let text = String(data: data, encoding: .utf8) else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines) == "ok"
    }

    func status() async throws -> CoreStatus {
        let (data, response) = try await send(makeRequest("/status"))
        guard response.statusCode == 200 else { throw Self.httpError(response, data) }
        return try decode(CoreStatus.self, from: data)
    }

    /// Probing all nodes takes up to six seconds inside the core, hence the
    /// longer timeout. Call this on demand, not on every poll.
    func nodes() async throws -> [Node] {
        let (data, response) = try await send(makeRequest("/nodes", timeout: 12))
        guard response.statusCode == 200 else { throw Self.httpError(response, data) }
        return try decode([Node].self, from: data)
    }

    func switchExit(_ name: String, lane: String? = nil) async throws -> SwitchResult {
        var components = URLComponents(url: baseURL.appendingPathComponent("/switch"), resolvingAgainstBaseURL: false)!
        var items = [URLQueryItem(name: "exit", value: name)]
        if let lane, !lane.isEmpty {
            items.append(URLQueryItem(name: "lane", value: lane))
        }
        components.queryItems = items

        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 45 // a live move waits for the new session
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        let (data, response) = try await send(request)
        if response.statusCode == 202 {
            return .restartPending(Self.text(from: data))
        }
        guard response.statusCode == 200 else { throw Self.httpError(response, data) }
        return .switched(try decode(CoreStatus.self, from: data))
    }

    func quit() async throws {
        let (data, response) = try await send(makeRequest("/quit", method: "POST", timeout: 6))
        // 501 means this yamabiko was started without a way to stop it; treat it
        // as already stopped from Kodama's point of view.
        guard response.statusCode == 200 || response.statusCode == 501 else {
            throw Self.httpError(response, data)
        }
    }

    func logs(after n: UInt64) async throws -> LogResponse {
        var request = makeRequest("/logs")
        if n > 0 {
            request.url = baseURL.appendingPathComponent("/logs").appendingQueryItems(["after": String(n)])
        }
        let (data, response) = try await send(request)
        guard response.statusCode == 200 else { throw Self.httpError(response, data) }
        return try decode(LogResponse.self, from: data)
    }

    // MARK: - Internals

    private func makeRequest(_ path: String, method: String = "GET", timeout: TimeInterval = 6) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ControlError.invalidResponse }
            return (data, http)
        } catch let error as ControlError {
            throw error
        } catch {
            throw ControlError.unreachable(error.localizedDescription)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw ControlError.invalidResponse
        }
    }

    private static func httpError(_ response: HTTPURLResponse, _ data: Data) -> ControlError {
        .http(status: response.statusCode, message: text(from: data))
    }

    private static func text(from data: Data) -> String {
        let raw = String(data: data, encoding: .utf8) ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "(空响应)" : String(trimmed.prefix(300))
    }
}

private extension URL {
    func appendingQueryItems(_ items: [String: String]) -> URL {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        components.queryItems = (components.queryItems ?? []) + items.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components.url ?? self
    }
}

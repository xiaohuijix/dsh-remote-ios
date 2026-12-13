import Foundation

/// Agents Anywhere v2 服务端客户端。
/// 协议来源：AA Web 客户端（/api/v2/*），已验证登录、列表、快照、WebSocket、发消息。
actor AAService {
    static let shared = AAService()

    private let base = URL(string: "https://web.agents-anywhere.com")!
    private var token: String?

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()

    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    // MARK: - 认证

    func setToken(_ value: String?) {
        token = value
    }

    func login(email: String, password: String) async throws -> AALoginResult {
        struct Body: Encodable { let email: String; let password: String }
        let result: AALoginResult = try await post(
            "/api/v2/auth/login",
            body: Body(email: email, password: password),
            authorized: false
        )
        token = result.accessToken
        return result
    }

    // MARK: - 设备与会话

    func connectors() async throws -> [AAConnector] {
        struct Envelope: Decodable { let connectors: [AAConnector] }
        let envelope: Envelope = try await get("/api/v2/connectors")
        return envelope.connectors
    }

    func sessions(limit: Int = 50) async throws -> [AASession] {
        struct Envelope: Decodable { let sessions: [AASession] }
        let envelope: Envelope = try await get("/api/v2/sessions?limit=\(limit)")
        return envelope.sessions
    }

    func snapshot(sessionId: String) async throws -> AASnapshot {
        try await get("/api/v2/sessions/\(escape(sessionId))/snapshot")
    }

    func events(sessionId: String, after cursor: String?) async throws -> AAEventPage {
        var path = "/api/v2/sessions/\(escape(sessionId))/events"
        if let cursor, !cursor.isEmpty {
            path += "?after=\(escape(cursor))"
        }
        return try await get(path)
    }

    // MARK: - 运行时操作

    func sendMessage(sessionId: String, content: String, clientMessageId: String,
                     attachments: [JSONValue]) async throws -> AAMessageAck {
        struct Body: Encodable {
            let content: String
            let clientMessageId: String
            let attachments: [JSONValue]?
        }
        let body = Body(content: content, clientMessageId: clientMessageId,
                        attachments: attachments.isEmpty ? nil : attachments)
        var request = URLRequest(url: url("/api/v2/sessions/\(escape(sessionId))/runtime/messages"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        let data = try await sendRaw(request, authorized: true)
        if data.isEmpty {
            return AAMessageAck(accepted: true, messageId: nil, clientMessageId: clientMessageId)
        }
        return try decoder.decode(AAMessageAck.self, from: data)
    }

    func upload(sessionId: String, files: [AAUpload]) async throws -> [JSONValue] {
        guard !files.isEmpty else { return [] }
        let boundary = "DSH-\(UUID().uuidString)"
        var body = Data()
        for file in files {
            let safe = file.name.components(separatedBy: CharacterSet(charactersIn: "\"\\/\r\n")).joined(separator: "_")
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"files\"; filename=\"\(safe)\"\r\nContent-Type: \(file.mime)\r\n\r\n".utf8))
            body.append(file.data)
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: url("/api/v2/sessions/\(escape(sessionId))/attachments"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let result: JSONValue = try await perform(request)
        guard let refs = result["attachments"]?.arrayValue, refs.count == files.count else {
            throw AAServiceError.invalidResponse
        }
        return refs
    }

    func select(sessionId: String, model: String) async throws -> AASessionState? {
        var request = URLRequest(url: url("/api/v2/sessions/\(escape(sessionId))/runtime/selections"))
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(["selections": ["model": model]])
        let data = try await sendRaw(request, authorized: true)
        let json = try? decoder.decode(JSONValue.self, from: data)
        return try json?["state"]?.decode(AASessionState.self)
    }

    func interrupt(sessionId: String) async throws {
        try await postVoid("/api/v2/sessions/\(escape(sessionId))/runtime/interrupt", body: EmptyBody())
    }

    func enableTakeover(sessionId: String) async throws {
        try await postVoid("/api/v2/sessions/\(escape(sessionId))/takeover", body: EmptyBody())
    }

    func disableTakeover(sessionId: String) async throws {
        try await send("/api/v2/sessions/\(escape(sessionId))/takeover", method: "DELETE")
    }

    // MARK: - WebSocket

    func ticket(sessionId: String, clientId: String) async throws -> String {
        struct Scope: Encodable { let sessionId: String }
        struct Body: Encodable { let clientId: String; let scope: Scope }
        struct Result: Decodable { let ticket: String }
        let result: Result = try await post(
            "/api/v2/ws-ticket",
            body: Body(clientId: clientId, scope: Scope(sessionId: sessionId))
        )
        return result.ticket
    }

    func dashboardTicket(clientId: String) async throws -> String {
        struct Scope: Encodable { let dashboard: Bool }
        struct Body: Encodable { let clientId: String; let scope: Scope }
        struct Result: Decodable { let ticket: String }
        let result: Result = try await post(
            "/api/v2/ws-ticket",
            body: Body(clientId: clientId, scope: Scope(dashboard: true))
        )
        return result.ticket
    }

    func sessionWebSocketURL(sessionId: String, ticket: String) -> URL {
        var components = URLComponents()
        components.scheme = "wss"
        components.host = base.host
        components.path = "/api/v2/sessions/\(escape(sessionId))/ws"
        components.queryItems = [URLQueryItem(name: "ticket", value: ticket)]
        return components.url!
    }

    func dashboardWebSocketURL(ticket: String) -> URL {
        var components = URLComponents()
        components.scheme = "wss"
        components.host = base.host
        components.path = "/api/v2/dashboard/ws"
        components.queryItems = [URLQueryItem(name: "ticket", value: ticket)]
        return components.url!
    }

    // MARK: - 底层请求

    private func escape(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    private struct EmptyBody: Encodable {}

    /// 直接拼在 origin 后面，保留查询串（appendingPathComponent 会把 ? 编码掉）。
    private func url(_ path: String) -> URL {
        URL(string: base.absoluteString + path) ?? base
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        var request = URLRequest(url: url(path))
        request.httpMethod = "GET"
        return try await perform(request)
    }

    private func post<T: Decodable, B: Encodable>(_ path: String, body: B, authorized: Bool = true) async throws -> T {
        var request = URLRequest(url: url(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        return try await perform(request, authorized: authorized)
    }

    private func postVoid<B: Encodable>(_ path: String, body: B) async throws {
        var request = URLRequest(url: url(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        _ = try await sendRaw(request, authorized: true)
    }

    private func send(_ path: String, method: String) async throws {
        var request = URLRequest(url: url(path))
        request.httpMethod = method
        _ = try await sendRaw(request, authorized: true)
    }

    private func perform<T: Decodable>(_ request: URLRequest, authorized: Bool = true) async throws -> T {
        let data = try await sendRaw(request, authorized: authorized)
        if data.isEmpty, let empty = EmptyResponse() as? T {
            return empty
        }
        return try decoder.decode(T.self, from: data)
    }

    private struct EmptyResponse: Decodable {}

    private func sendRaw(_ request: URLRequest, authorized: Bool) async throws -> Data {
        var request = request
        if authorized, let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AAServiceError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AAServiceError.http(http.statusCode, body)
        }
        return data
    }
}

enum AAServiceError: LocalizedError {
    case invalidResponse
    case http(Int, String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "服务器响应无效"
        case let .http(code, body):
            return "HTTP \(code)：\(body.prefix(200))"
        case let .decoding(message):
            return "解析失败：\(message)"
        }
    }
}

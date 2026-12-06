import Foundation

/// 连接配置：主机地址、DSH 端口、配对服务端口与固定口令。
public struct ConnectionConfig: Codable, Equatable, Sendable {
    public var host: String
    public var port: Int
    public var pairPort: Int
    public var code: String
    public var cookie: String?
    public var cookieExpiresAt: Double?

    public init(host: String = "", port: Int = 3080, pairPort: Int = 0, code: String = "", cookie: String? = nil, cookieExpiresAt: Double? = nil) {
        self.host = host
        self.port = port
        self.pairPort = pairPort
        self.code = code
        self.cookie = cookie
        self.cookieExpiresAt = cookieExpiresAt
    }

    public var isConfigured: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty && port > 0
    }

    /// 目标是否是纯 IPv4 字面量（局域网 / Tailscale 地址）。
    public var looksLikeIPAddress: Bool {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let value = Int(part), (0...255).contains(value) else { return false }
            return String(value) == part || part == "0"
        }
    }

    /// 传输协议：IP 与 localhost 走明文 http，域名走 https（Cloudflare 隧道等）。
    public var scheme: String {
        let trimmed = host.trimmingCharacters(in: .whitespaces).lowercased()
        if trimmed.isEmpty || trimmed == "localhost" || trimmed == "127.0.0.1" { return "http" }
        return looksLikeIPAddress ? "http" : "https"
    }

    /// 实际使用的配对端口：未单独指定时与 DSH 端口相同（桥接模式）。
    public var effectivePairPort: Int {
        pairPort > 0 ? pairPort : port
    }

    /// URL 里的 authority。https（隧道）走默认 443 端口，不带端口号。
    public var authority: String {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        let hostPart: String
        if trimmed.contains(":") && !trimmed.hasPrefix("[") {
            hostPart = "[\(trimmed)]"
        } else {
            hostPart = trimmed
        }
        return scheme == "https" ? hostPart : "\(hostPart):\(port)"
    }

    public var baseURL: URL? {
        URL(string: "\(scheme)://\(authority)")
    }

    public var isValidCookie: Bool {
        guard let cookie, !cookie.isEmpty else { return false }
        guard let cookieExpiresAt else { return true }
        return cookieExpiresAt / 1000 > Date().timeIntervalSince1970 + 3600
    }
}

// MARK: - 错误

public struct RemoteError: Error, LocalizedError, Sendable {
    public var code: String
    public var message: String

    public var errorDescription: String? { "\(code): \(message)" }
}

public struct NeedsPairingError: Error, LocalizedError, Sendable {
    public var errorDescription: String? { "需要重新配对（认证已过期）" }
}

public struct PairingFailure: Error, LocalizedError, Sendable {
    public var errorDescription: String?
}

// MARK: - 客户端

/// DSH Web 协议客户端：HTTP 一元 RPC + `/api/remote.mux` WebSocket 流。
public actor DSHClient {
    public private(set) var config: ConnectionConfig

    private let urlSession: URLSession
    private let decoder = JSONDecoder()

    public init(config: ConnectionConfig) {
        self.config = config
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = [:]
        self.urlSession = URLSession(configuration: configuration)
    }

    public func update(config: ConnectionConfig) {
        self.config = config
    }

    // MARK: 配对

    /// 用固定口令向 PC 上的配对服务换取会话 cookie。
    @discardableResult
    public func pair() async throws -> ConnectionConfig {
        guard config.isConfigured else {
            throw PairingFailure(errorDescription: "还没有填写主机地址")
        }
        guard let url = URL(string: "\(config.scheme)://\(config.authority)/pair") else {
            throw PairingFailure(errorDescription: "主机地址不合法")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "code": config.code,
            "authority": config.authority,
            "device": "ios",
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PairingFailure(errorDescription: "配对服务没有响应")
        }
        guard http.statusCode == 200 else {
            let text = String(data: data, encoding: .utf8) ?? ""
            if http.statusCode == 403 {
                throw PairingFailure(errorDescription: "口令不正确")
            }
            throw PairingFailure(errorDescription: "配对失败（HTTP \(http.statusCode)）\(text.prefix(120))")
        }
        struct PairResponse: Decodable {
            var cookie: String
            var expiresAt: Double?
        }
        let parsed = try decoder.decode(PairResponse.self, from: data)
        config.cookie = parsed.cookie
        config.cookieExpiresAt = parsed.expiresAt
        return config
    }

    // MARK: 一元调用

    /// 调用一个 Remote 端点，返回 `value` 字段。
    public func rpc(_ endpoint: String, args: [String: JSONValue] = [:], retryOnAuth: Bool = true) async throws -> JSONValue {
        guard config.isConfigured, let baseURL = config.baseURL else {
            throw RemoteError(code: "client/config", message: "还没有配置主机")
        }
        if config.cookie == nil || !config.isValidCookie {
            try await pair()
        }

        let rpcId = UUID().uuidString
        let envelope: [String: Any] = [
            "type": "client-request",
            "rpcId": rpcId,
            "method": endpoint,
            "payload": ["args": dictionary(from: .object(args))],
        ]
        guard let apiURL = URL(string: baseURL.absoluteString + "/api/" + endpoint) else {
            throw RemoteError(code: "client/config", message: "端点地址不合法")
        }
        var request = URLRequest(url: apiURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let cookie = config.cookie {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: envelope)

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RemoteError(code: "client/transport", message: "没有收到响应")
        }
        if http.statusCode == 401 {
            if retryOnAuth {
                try await pair()
                return try await rpc(endpoint, args: args, retryOnAuth: false)
            }
            throw NeedsPairingError()
        }
        guard http.statusCode == 200 else {
            throw RemoteError(code: "client/http", message: "HTTP \(http.statusCode)")
        }

        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let result = object?["result"] as? [String: Any] else {
            throw RemoteError(code: "client/protocol", message: "响应缺少 result")
        }
        if let ok = result["ok"] as? Bool, ok == false {
            let error = result["error"] as? [String: Any]
            throw RemoteError(
                code: error?["code"] as? String ?? "remote/error",
                message: error?["message"] as? String ?? "调用失败"
            )
        }
        let value = result["value"] ?? [:]
        let valueData: Data
        if JSONSerialization.isValidJSONObject(value) {
            valueData = try JSONSerialization.data(withJSONObject: value)
        } else {
            valueData = Data("null".utf8)
        }
        return try decoder.decode(JSONValue.self, from: valueData)
    }

    // MARK: 会话

    public func listSessions() async throws -> [SessionSummary] {
        let value = try await rpc("session/list", args: ["_request": .object([:])])
        let list = try value.decode(SessionListValue.self)
        return list.items
    }

    public func fetchPage(sessionId: String, maxMessages: Int = 60, beforeSeq: Int? = nil) async throws -> PageValue {
        var request: [String: JSONValue] = [
            "address": .object(["kind": .string("session"), "sessionId": .string(sessionId)]),
            "maxMessages": .number(Double(maxMessages)),
        ]
        if let beforeSeq {
            request["beforeSeq"] = .number(Double(beforeSeq))
        }
        let value = try await rpc("session/page", args: ["request": .object(request)])
        return try value.decode(PageValue.self)
    }

    public func sendPrompt(sessionId: String, text: String, mode: String = "queue") async throws {
        let request: [String: JSONValue] = [
            "requestId": .string(UUID().uuidString),
            "sessionId": .string(sessionId),
            "mode": .string(mode),
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "clientTimeZone": .string(TimeZone.current.identifier),
        ]
        _ = try await rpc("session/prompt", args: ["request": .object(request)])
    }

    public func cancel(sessionId: String) async throws {
        let request: [String: JSONValue] = ["sessionId": .string(sessionId)]
        _ = try await rpc("session/cancel", args: ["request": .object(request)])
    }

    public func createSession(cwd: String? = nil) async throws -> String {
        var request: [String: JSONValue] = [:]
        if let cwd { request["cwd"] = .string(cwd) }
        let value = try await rpc("session/create", args: ["request": .object(request)])
        return value["sessionId"]?.stringValue ?? ""
    }

    // MARK: 流

    /// 订阅一个会话的历史快照与后续增量事件。
    public nonisolated func follow(sessionId: String, maxMessages: Int = 80) -> AsyncThrowingStream<FollowFrame, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let socket = try await self.openSocket()
                    let streamId = "follow-" + UUID().uuidString
                    var request: [String: JSONValue] = [
                        "address": .object(["kind": .string("session"), "sessionId": .string(sessionId)]),
                        "assistantStream": .bool(true),
                        "maxMessages": .number(Double(maxMessages)),
                    ]
                    request["activate"] = .bool(true)
                    let openMessage: [String: Any] = [
                        "type": "open",
                        "streamId": streamId,
                        "endpoint": "session/follow",
                        "payload": ["args": ["request": dictionary(from: .object(request))]],
                    ]
                    let data = try JSONSerialization.data(withJSONObject: openMessage)
                    try await socket.send(.string(String(decoding: data, as: UTF8.self)))

                    for try await text in socket.messages() {
                        guard let frame = Self.parseFollowFrame(text: text, streamId: streamId) else { continue }
                        continuation.yield(frame)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func openSocket() async throws -> URLSessionWebSocketTask {
        guard config.isConfigured, let baseURL = config.baseURL else {
            throw RemoteError(code: "client/config", message: "还没有配置主机")
        }
        if config.cookie == nil {
            try await pair()
        }
        var components = URLComponents()
        components.scheme = config.scheme == "https" ? "wss" : "ws"
        components.host = config.host
        components.port = config.port
        components.path = "/api/remote.mux"
        guard let url = components.url else {
            throw RemoteError(code: "client/config", message: "WebSocket 地址不合法")
        }
        var request = URLRequest(url: url)
        if let cookie = config.cookie {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        let socket = urlSession.webSocketTask(with: request)
        socket.resume()
        return socket
    }

    private nonisolated static func parseFollowFrame(text: String, streamId: String) -> FollowFrame? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return nil }

        switch type {
        case "item":
            guard let value = object["value"] as? [String: Any],
                  let frameType = value["type"] as? String else { return nil }
            return parseFrameValue(value, frameType: frameType)
        case "error":
            return nil
        case "end":
            return nil
        default:
            return nil
        }
    }

    private nonisolated static func parseFrameValue(_ value: [String: Any], frameType: String) -> FollowFrame? {
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        let decoder = JSONDecoder()
        switch frameType {
        case "snapshot":
            struct Snapshot: Decodable {
                var cursor: Int
                var records: [HistoryRecord]
                var hasMore: Bool?
            }
            guard let snapshot = try? decoder.decode(Snapshot.self, from: data) else { return nil }
            return .snapshot(cursor: snapshot.cursor, records: snapshot.records.map(\.event), hasMore: snapshot.hasMore ?? false)
        case "event":
            if let event = try? decoder.decode(SessionEvent.self, from: data) {
                return .event(event)
            }
            return nil
        case "assistant-stream":
            guard let frame = try? decoder.decode(AssistantStreamFrame.self, from: data) else { return nil }
            return .assistantStream(frame)
        default:
            return .unknown(frameType)
        }
    }
}

// MARK: - 工具

private func authorityHost(_ host: String) -> String {
    let trimmed = host.trimmingCharacters(in: .whitespaces)
    if trimmed.contains(":") && !trimmed.hasPrefix("[") {
        return "[\(trimmed)]"
    }
    return trimmed
}

private func dictionary(from value: JSONValue) -> [String: Any] {
    guard let data = try? JSONEncoder().encode(value),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        return [:]
    }
    return object
}

extension URLSessionWebSocketTask {
    /// 把 WebSocket 消息暴露成异步序列。
    func messages() -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            func receiveNext() {
                self.receive { result in
                    switch result {
                    case .success(let message):
                        switch message {
                        case .string(let text):
                            continuation.yield(text)
                        case .data(let data):
                            continuation.yield(String(decoding: data, as: UTF8.self))
                        @unknown default:
                            break
                        }
                        receiveNext()
                    case .failure(let error):
                        if (error as NSError).code == NSURLErrorCancelled {
                            continuation.finish()
                        } else {
                            continuation.finish(throwing: error)
                        }
                    }
                }
            }
            receiveNext()
            continuation.onTermination = { _ in
                self.cancel(with: .goingAway, reason: nil)
            }
        }
    }
}

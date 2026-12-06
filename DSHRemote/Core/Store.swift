import Foundation
import Combine
import Security

/// 用 Keychain 保存配对信息，避免口令与 cookie 落在 UserDefaults 里。
enum SecureStore {
    private static let service = "dev.dsh.remote"

    static func save(_ data: Data, key: String) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load(key: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - 全局状态

@MainActor
final class AppModel: ObservableObject {
    @Published var config: ConnectionConfig
    @Published var sessions: [SessionSummary] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var statusText: String = "未连接"

    private var client: DSHClient?
    private static let configKey = "connection"

    init() {
        if let data = SecureStore.load(key: Self.configKey),
           let saved = try? JSONDecoder().decode(ConnectionConfig.self, from: data) {
            config = saved
        } else {
            config = ConnectionConfig()
        }
    }

    var isConfigured: Bool { config.isConfigured }

    var hasSession: Bool {
        !config.cookie.isNilOrEmpty
    }

    func makeClient() -> DSHClient {
        if let client { return client }
        let created = DSHClient(config: config)
        client = created
        return created
    }

    func saveConfig(_ next: ConnectionConfig) {
        config = next
        if let data = try? JSONEncoder().encode(next) {
            SecureStore.save(data, key: Self.configKey)
        }
        client = nil
    }

    /// 用固定口令完成配对并立即验证。
    func connect(host: String, port: Int, pairPort: Int, code: String) async -> Bool {
        var next = config
        next.host = host.trimmingCharacters(in: .whitespaces)
        next.port = port
        next.pairPort = pairPort
        next.code = code
        next.cookie = nil
        next.cookieExpiresAt = nil
        isLoading = true
        errorMessage = nil
        statusText = "配对中…"
        defer { isLoading = false }

        let candidate = DSHClient(config: next)
        do {
            let paired = try await candidate.pair()
            let sessions = try await candidate.listSessions()
            saveConfig(paired)
            client = candidate
            self.sessions = sessions
            statusText = "已连接"
            return true
        } catch {
            errorMessage = error.localizedDescription
            statusText = "连接失败"
            return false
        }
    }

    func refreshSessions() async {
        guard config.isConfigured else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let client = makeClient()
            sessions = try await client.listSessions()
            statusText = "已连接"
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            statusText = "刷新失败"
        }
    }

    func createSession() async -> String? {
        do {
            let client = makeClient()
            let id = try await client.createSession(cwd: nil)
            await refreshSessions()
            return id.isEmpty ? nil : id
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func disconnect() {
        saveConfig(ConnectionConfig())
        sessions = []
        statusText = "未连接"
    }
}

// MARK: - 会话详情模型

@MainActor
final class ChatModel: ObservableObject {
    @Published var items: [TimelineItem] = []
    @Published var live = LiveAssistant()
    @Published var isRunning = false
    @Published var isConnected = false
    @Published var errorMessage: String?
    @Published var session: SessionSummary

    private let appModel: AppModel
    private var reducer = TimelineReducer()
    private var streamTask: Task<Void, Never>?
    private var retryCount = 0

    init(session: SessionSummary, appModel: AppModel) {
        self.session = session
        self.appModel = appModel
        self.isRunning = session.isRunning
    }

    func start() {
        guard streamTask == nil else { return }
        streamTask = Task { [weak self] in
            guard let self else { return }
            await self.runLoop()
            self.streamTask = nil
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        isConnected = false
    }

    private func runLoop() async {
        while !Task.isCancelled {
            do {
                let client = appModel.makeClient()
                var sawSnapshot = false
                for try await frame in client.follow(sessionId: session.sessionId, maxMessages: 80) {
                    if Task.isCancelled { return }
                    switch frame {
                    case .snapshot(let cursor, let records, _):
                        sawSnapshot = true
                        retryCount = 0
                        isConnected = true
                        _ = cursor
                        reducer.reset()
                        items.removeAll()
                        for record in records {
                            reducer.apply(record)
                        }
                        items = reducer.items
                    case .event(let event):
                        reducer.apply(event)
                        items = reducer.items
                        handleRunningState(event)
                        if event.type == "assistant/message" {
                            live.reset()
                        }
                    case .assistantStream(let frame):
                        live.apply(frame: frame)
                    case .unknown:
                        break
                    }
                }
                if !sawSnapshot { isConnected = false }
            } catch {
                isConnected = false
                if Task.isCancelled { return }
                if let remote = error as? NeedsPairingError {
                    errorMessage = remote.localizedDescription
                    return
                }
                errorMessage = error.localizedDescription
            }

            if Task.isCancelled { return }
            retryCount += 1
            let delay = min(pow(2.0, Double(retryCount)), 15.0)
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }

    private func handleRunningState(_ event: SessionEvent) {
        switch event.type {
        case "turn/start":
            isRunning = true
        case "turn/end":
            isRunning = false
            live.reset()
        case "api-session/status":
            if let running = event.data?["running"]?.boolValue {
                isRunning = running
            }
        default:
            break
        }
    }

    func send(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        errorMessage = nil
        do {
            let client = appModel.makeClient()
            try await client.sendPrompt(sessionId: session.sessionId, text: trimmed)
            isRunning = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func cancelTurn() async {
        do {
            let client = appModel.makeClient()
            try await client.cancel(sessionId: session.sessionId)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

extension Optional where Wrapped == String {
    var isNilOrEmpty: Bool {
        guard let self else { return true }
        return self.isEmpty
    }
}

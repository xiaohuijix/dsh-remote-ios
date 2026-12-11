import Foundation

/// AA 会话列表与登录状态。
@MainActor
final class AAAppModel: ObservableObject {
    @Published var loggedIn = false
    @Published var email = ""
    @Published var connectors: [AAConnector] = []
    @Published var sessions: [AASession] = []
    @Published var loading = false
    @Published var errorMessage: String?

    private let service = AAService.shared
    private let tokenKey = "aa.accessToken"
    private let emailKey = "aa.email"

    init() {
        if let saved = TokenStore.read(tokenKey), !saved.isEmpty {
            loggedIn = true
            email = UserDefaults.standard.string(forKey: emailKey) ?? ""
            Task {
                await service.setToken(saved)
                await refresh()
            }
        }
    }

    func login(email input: String, password: String) async {
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            let result = try await service.login(email: input, password: password)
            TokenStore.save(result.accessToken, key: tokenKey)
            UserDefaults.standard.set(input, forKey: emailKey)
            email = input
            loggedIn = true
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func logout() async {
        TokenStore.delete(tokenKey)
        await service.setToken(nil)
        loggedIn = false
        sessions = []
        connectors = []
    }

    func refresh() async {
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            async let fetchedConnectors = service.connectors()
            async let fetchedSessions = service.sessions()
            connectors = try await fetchedConnectors
            sessions = try await fetchedSessions
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// 单个会话：快照 + WebSocket 事件流 + 发消息。
@MainActor
final class AAChatModel: ObservableObject {
    @Published var session: AASession
    @Published var items: [AATimelineItem] = []
    @Published var loading = false
    @Published var errorMessage: String?
    @Published var sending = false
    @Published var takeover: Bool

    private let service = AAService.shared
    private let clientId = "dsh-remote-ios"
    private var socket: URLSessionWebSocketTask?
    private var cursor: String?
    private var receiveTask: Task<Void, Never>?

    init(session: AASession) {
        self.session = session
        self.takeover = session.takeover
    }

    func start() async {
        await loadSnapshot()
        connect()
    }

    func stop() {
        receiveTask?.cancel()
        receiveTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    func loadSnapshot() async {
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            let snapshot = try await service.snapshot(sessionId: session.id)
            session = snapshot.session
            takeover = snapshot.session.takeover
            items = snapshot.timeline?.items ?? []
            cursor = snapshot.eventCursor
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func enableTakeover() async {
        do {
            try await service.enableTakeover(sessionId: session.id)
            takeover = true
            session = AASession(
                id: session.id, title: session.title, status: session.status,
                takeover: true, connectorId: session.connectorId, runtime: session.runtime,
                lastActivityAt: session.lastActivityAt, updatedSeq: session.updatedSeq,
                unread: session.unread
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func send(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        sending = true
        errorMessage = nil

        // 乐观更新：先本地显示，动画立即开始，不等服务端返回
        let pending = AATimelineItem.localUserMessage(text: trimmed)
        items.append(pending)

        defer { sending = false }
        do {
            _ = try await service.sendMessage(sessionId: session.id, content: trimmed)
        } catch let AAServiceError.http(code, body) {
            items.removeAll { $0.id == pending.id }
            if code == 409 {
                errorMessage = "会话正在运行，等这一轮结束或先点「打断」再发"
            } else {
                errorMessage = "发送失败（HTTP \(code)）：\(body.prefix(160))"
            }
        } catch {
            items.removeAll { $0.id == pending.id }
            errorMessage = error.localizedDescription
        }
    }

    func interrupt() async {
        do {
            try await service.interrupt(sessionId: session.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - WebSocket

    private func connect() {
        stop()
        receiveTask = Task { [weak self] in
            guard let self else { return }
            do {
                let ticket = try await self.service.ticket(sessionId: self.session.id, clientId: self.clientId)
                let url = await self.service.sessionWebSocketURL(sessionId: self.session.id, ticket: ticket)
                await self.openSocket(url)
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    private func openSocket(_ url: URL) async {
        let task = URLSession.shared.webSocketTask(with: url)
        socket = task
        task.resume()
        await listen(on: task)
    }

    private func listen(on task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                switch message {
                case .string(let text):
                    handle(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        handle(text)
                    }
                @unknown default:
                    break
                }
            } catch {
                if Task.isCancelled { return }
                // 断线后 3 秒重连
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if !Task.isCancelled {
                    connect()
                }
                return
            }
        }
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        guard let event = try? JSONDecoder().decode(AAEvent.self, from: data) else { return }
        Task { @MainActor in
            apply(event)
        }
    }

    private func apply(_ event: AAEvent) {
        switch event.type {
        case "session.subscribed":
            if let cursor = event.payload?.string("eventCursor") {
                self.cursor = cursor
            }
        case "timeline.item_created", "timeline.item_updated":
            if let value = event.payload?["item"],
               let item = try? value.decode(AATimelineItem.self) {
                upsert(item)
            }
        case "timeline.snapshot":
            if let values = event.payload?["items"]?.arrayValue {
                items = values.compactMap { try? $0.decode(AATimelineItem.self) }
            }
        case "session.meta.updated":
            if let value = event.payload?["session"],
               let updated = try? value.decode(AASession.self) {
                session = updated
                takeover = updated.takeover
            }
        case "runtime.state.updated":
            if let value = event.payload?["state"],
               let state = try? value.decode(AASessionState.self) {
                let running = state.status == "running"
                session = AASession(
                    id: session.id, title: session.title,
                    status: state.status ?? session.status,
                    takeover: session.takeover, connectorId: session.connectorId,
                    runtime: session.runtime, lastActivityAt: session.lastActivityAt,
                    updatedSeq: session.updatedSeq, unread: session.unread
                )
                _ = running
            }
        case "runtime.refetch_required", "session.refetch_required":
            Task { await loadSnapshot() }
        default:
            break
        }
    }

    private func upsert(_ item: AATimelineItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.append(item)
            items.sort { ($0.orderSeq ?? 0) < ($1.orderSeq ?? 0) }
        }
    }
}

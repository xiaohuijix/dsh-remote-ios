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
    @Published private(set) var timeline = AAConversation()
    @Published private(set) var runtime = AARuntime()
    @Published private(set) var changingModel = false
    @Published private(set) var ready = false
    @Published private(set) var lastSendID: String?
    private var snapshotVersion = 0
    private var latestEvent = -1
    private var lastStatusSeq = -1
    private var refreshTask: Task<Void, Never>?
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
        if !Task.isCancelled { connect() }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    func loadSnapshot() async {
        snapshotVersion += 1
        let version = snapshotVersion
        let atStart = latestEvent
        loading = true
        errorMessage = nil
        defer { if version == snapshotVersion { loading = false } }
        do {
            let snapshot = try await service.snapshot(sessionId: session.id)
            guard version == snapshotVersion, !Task.isCancelled else { return }
            let seq = snapshot.eventCursor.flatMap { Int($0.dropFirst(4)) }
            if latestEvent > atStart && (seq ?? -1) < latestEvent {
                scheduleRefresh()
                return
            }
            applyStatus(snapshot)
            if let state = snapshot.state { runtime.apply(state) }
            runtime.catalog(snapshot.catalogs?["model"])
            if let config = snapshot.effectiveCapabilities?["capabilities"]?.arrayValue?.first(where: {
                $0.string("capabilityId") == "runtime.config"
            }) {
                runtime.canConfigure = ["supported", "available", "allowed"].allSatisfy { config[$0]?.boolValue != false }
            }
            if let items = snapshot.timeline?.items {
                runtime.observeUsage(items)
                timeline.replace(items)
            }
            cursor = snapshot.eventCursor
            latestEvent = max(latestEvent, seq ?? -1)
            ready = true
        } catch {
            if version == snapshotVersion && !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }

    private func applyStatus(_ snapshot: AASnapshot) {
        let item = snapshot.session
        let state = snapshot.state
        let sessionSeq = item.updatedSeq ?? -1
        let runtimeSeq = state?.updatedSeq ?? -1
        let useState = runtimeSeq >= sessionSeq && state?.status != nil
        let latest = useState ? runtimeSeq : sessionSeq
        if sessionSeq >= (session.updatedSeq ?? -1) { takeover = item.takeover }
        guard latest >= lastStatusSeq else { return }
        lastStatusSeq = latest
        session = AASession(id: item.id, title: item.title, status: useState ? (state?.status ?? item.status) : item.status,
                            takeover: item.takeover, connectorId: item.connectorId, runtime: item.runtime,
                            lastActivityAt: item.lastActivityAt, updatedSeq: item.updatedSeq, unread: item.unread)
    }

    func recheckSendStatus() async {
        let version = snapshotVersion
        let originalTakeover = takeover
        guard let snapshot = try? await service.snapshot(sessionId: session.id),
              !Task.isCancelled, version == snapshotVersion, snapshot.session.id == session.id,
              originalTakeover == takeover else { return }
        applyStatus(snapshot)
    }

    /// Refresh both sources of usage without replacing the open
    /// timeline or its pending local echoes while the user is inspecting usage.
    func refreshUsage() async -> Bool {
        do {
            let snapshot = try await service.snapshot(sessionId: session.id)
            guard !Task.isCancelled, snapshot.session.id == session.id else { return false }
            if let state = snapshot.state { runtime.apply(state) }
            if let items = snapshot.timeline?.items { runtime.observeUsage(items) }
            return snapshot.state != nil || snapshot.timeline != nil
        } catch { return false }
    }

    private func scheduleRefresh() {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.refreshTask = nil
            await self?.loadSnapshot()
        }
    }

    func choose(_ selection: String) async -> Bool {
        guard takeover, runtime.canConfigure, !changingModel, !session.isRunning, !sending else { return false }
        changingModel = true
        errorMessage = nil
        defer { changingModel = false }
        do {
            let state = try await service.select(sessionId: session.id, model: selection)
            if let state { runtime.apply(state) }
            if state?.selections?.string("model") == nil { await loadSnapshot() }
            guard runtime.selected == selection else {
                errorMessage = "未收到模型切换确认，请刷新会话"
                return false
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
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

    var canSend: Bool { ready && takeover && !sending && !changingModel && !session.isRunning }

    // Insert synchronously on the tap. The HTTP upload, ACK and WS echo can arrive in any order.
    func send(_ text: String, files: [AAUpload], failed: @escaping () -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend, !trimmed.isEmpty || !files.isEmpty else { return }
        sending = true
        errorMessage = nil
        let id = UUID().uuidString
        lastSendID = "local_" + id
        timeline.begin(trimmed, files: files.map(\.name), id: id)
        Task {
            defer { sending = false }
            do {
                let refs = try await service.upload(sessionId: session.id, files: files)
                let ack = try await service.sendMessage(sessionId: session.id, content: trimmed,
                                                        clientMessageId: id, attachments: refs)
                guard ack.accepted != false else { throw AAServiceError.invalidResponse }
                timeline.confirm(id, serverID: ack.messageId)
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(4))
                    if self?.timeline.rows.contains(where: { $0.id == "local_" + id && $0.item.isLocal }) == true {
                        await self?.loadSnapshot()
                    }
                }
            } catch {
                guard timeline.fail(id) else { return }
                if case AAServiceError.http(409, _) = error {
                    errorMessage = "会话正在运行，请等这一轮结束或先打断"
                } else {
                    errorMessage = error.localizedDescription
                }
                failed()
            }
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
        apply(event)
    }

    private func apply(_ event: AAEvent) {
        if let seq = event.sequence { latestEvent = max(seq, latestEvent) }
        switch event.type {
        case "session.subscribed":
            if let cursor = event.payload?.string("eventCursor") {
                if self.cursor != cursor { scheduleRefresh() }
                self.cursor = cursor
            }
        case "timeline.item_created", "timeline.item_updated":
            if let value = event.payload?["item"],
               let item = try? value.decode(AATimelineItem.self) {
                if item.content?["dshUsage"] != nil { runtime.observeUsage([item]) }
                timeline.upsert(item)
            }
        case "timeline.snapshot":
            if let values = event.payload?["items"]?.arrayValue {
                let items = values.compactMap { try? $0.decode(AATimelineItem.self) }
                runtime.observeUsage(items)
                timeline.replace(items)
            }
        case "session.meta.updated":
            if let value = event.payload?["session"],
               let updated = try? value.decode(AASession.self), updated.id == session.id,
               (updated.updatedSeq ?? event.sequence ?? -1) >= (session.updatedSeq ?? -1) {
                takeover = updated.takeover
                guard (updated.updatedSeq ?? event.sequence ?? -1) >= lastStatusSeq else { return }
                lastStatusSeq = updated.updatedSeq ?? event.sequence ?? lastStatusSeq
                session = updated
            }
        case "runtime.state.updated", "session.state.updated":
            if let state = event.runtimeState, state.sessionId == nil || state.sessionId == session.id {
                runtime.apply(state)
                guard state.status != nil, (state.updatedSeq ?? event.sequence ?? -1) >= lastStatusSeq else { return }
                lastStatusSeq = state.updatedSeq ?? event.sequence ?? lastStatusSeq
                session = AASession(
                    id: session.id, title: session.title,
                    status: state.status ?? session.status,
                    takeover: takeover, connectorId: session.connectorId,
                    runtime: session.runtime, lastActivityAt: session.lastActivityAt,
                    updatedSeq: session.updatedSeq, unread: session.unread
                )
            }
        case "runtime.refetch_required", "session.refetch_required":
            scheduleRefresh()
        case "runtime.catalog.updated":
            if event.payload?.string("catalogType") == "model" {
                runtime.catalog(event.payload?["catalog"])
            }
        default:
            break
        }
    }
}

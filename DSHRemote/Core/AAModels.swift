import Foundation

struct AALoginResult: Decodable {
    let userId: String
    let email: String
    let displayName: String
    let accessToken: String
    let tokenType: String
}

struct AAConnector: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let status: String
    let deviceOs: String?
    let connectorKind: String?

    var isOnline: Bool { status == "online" }
}

struct AASession: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let status: String
    let takeover: Bool
    let connectorId: String
    let runtime: String
    let lastActivityAt: String?
    let updatedSeq: Int?
    let unread: Bool?

    var isRunning: Bool { status == "running" }

    var activityDate: Date? {
        guard let lastActivityAt else { return nil }
        return ISO8601DateFormatter().date(from: lastActivityAt)
    }
}

struct AASessionState: Decodable {
    let sessionId: String?
    let selections: JSONValue?
    let metadata: JSONValue?
    let updatedSeq: Int?
    let status: String?
    let error: JSONValue?
}

struct AASnapshot: Decodable {
    let session: AASession
    let state: AASessionState?
    let catalogs: JSONValue?
    let effectiveCapabilities: JSONValue?
    let timeline: AATimeline?
    let eventCursor: String?
}

struct AATimeline: Decodable {
    let items: [AATimelineItem]
    let nextSeq: Int?
    let hasMore: Bool?
}

struct AATimelineItem: Decodable, Identifiable, Hashable {
    let id: String
    let type: String           // message | tool | system
    let role: String?          // user | assistant
    let status: String?
    let content: JSONValue?
    let createdAt: String?
    let updatedAt: String?
    let orderSeq: Int?
    let source: JSONValue?
    let updatedSeq: Int?
    let clientMessageId: String?

    var clientID: String? {
        clientMessageId ?? source?.string("clientMessageId") ?? content?.string("clientMessageId")
    }

    var isThinking: Bool {
        ["reasoning", "thinking"].contains(content?.string("kind") ?? type)
    }

    var active: Bool {
        ["running", "streaming", "pending", "in_progress"].contains(status ?? "")
    }

    var isUser: Bool { role == "user" }

    // Prune records are structural timeline items. Match their metadata,
    // leaving user messages and tool output that discuss compaction intact.
    var isContextCompaction: Bool {
        guard !isUser, type != "tool" else { return false }
        return type == "compact" || type == "compaction/prune"
            || content?.string("eventType") == "compaction/prune"
            || source?.string("eventType") == "compaction/prune"
            || (type == "system" && content?.string("kind") == "compact")
    }

    /// 提取可显示的正文（message 取 text，tool 取标题+输出，system 取 text）。
    var displayText: String {
        if isContextCompaction { return "上下文已压缩" }
        guard let content else { return "" }
        switch type {
        case "message":
            return content.string("text")
                ?? content.string("content")
                ?? content.fallbackText
        case "tool":
            let title = content.string("title") ?? content.string("toolName") ?? "工具"
            let output = content.string("output") ?? ""
            return output.isEmpty ? title : "\(title)\n\(output)"
        default:
            return content.string("text") ?? content.fallbackText
        }
    }

    var isCommandTool: Bool {
        guard type == "tool" else { return false }
        if content?.string("kind") == "command" { return true }
        let name = (content?.string("toolName") ?? "").lowercased()
        return ["bash", "pwsh", "powershell", "shell", "terminal", "exec", "exec_command", "shell_command"].contains(name)
    }

    var toolSummary: String {
        guard type == "tool", let content else { return "" }
        let rawInput = content["input"]
        // The bridge normally sends an object. Older records can carry JSON text.
        let input = rawInput?.stringValue.flatMap {
            try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8))
        } ?? rawInput
        for value in [input?.string("description"), content.string("description")].compactMap({ $0 }) {
            let description = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !description.isEmpty { return description }
        }
        if isCommandTool { return "执行命令" }
        return input?.string("path") ?? input?.string("query") ?? ""
    }

    var toolTitle: String? {
        guard type == "tool" else { return nil }
        return content?.string("title") ?? content?.string("toolName")
    }
}

struct AAEventPage: Decodable {
    let events: [AAEvent]
    let eventCursor: String?
}

struct AAEvent: Decodable {
    let type: String
    let sequence: Int?
    let cursor: String?
    let payload: JSONValue?
    let emittedAt: String?

    /// The bridge publishes a direct session state. The v2 event stream
    /// normally wraps that state in payload.state.
    var runtimeState: AASessionState? {
        guard type == "runtime.state.updated" || type == "session.state.updated",
              let value = payload?["state"] ?? payload else { return nil }
        return try? value.decode(AASessionState.self)
    }
}

struct AAMessageAck: Decodable {
    let accepted: Bool?
    let messageId: String?
    let clientMessageId: String?
}

extension JSONValue {
    /// 取对象里的字符串字段。
    func string(_ key: String) -> String? {
        self[key]?.stringValue
    }

    /// 无法解析成结构化文本时的兜底展示。
    var fallbackText: String {
        displayText
    }
}

extension AATimelineItem {
    /// 本地乐观消息：发出去先显示，WS 回来后由真实条目替换。
    static func localUserMessage(text: String, clientID: String, filenames: [String]) -> AATimelineItem {
        AATimelineItem(
            id: "local_\(clientID)",
            type: "message",
            role: "user",
            status: "done",
            content: .object(["text": .string(text), "attachments": .array(filenames.map {
                .object(["name": .string($0)])
            })]),
            createdAt: ISO8601DateFormatter().string(from: Date()),
            updatedAt: nil,
            orderSeq: Int.max, source: nil, updatedSeq: nil, clientMessageId: clientID
        )
    }

    /// 是否本地乐观消息（还没被服务端确认）。
    var isLocal: Bool {
        id.hasPrefix("local_")
    }
}

struct AAUpload: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let mime: String
    let data: Data
}

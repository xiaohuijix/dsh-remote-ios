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

    /// 提取可显示的正文（message 取 text，tool 取标题+输出，system 取 text）。
    var displayText: String {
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

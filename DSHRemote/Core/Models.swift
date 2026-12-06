import Foundation

// MARK: - 会话摘要

public struct ModelRef: Codable, Hashable, Sendable {
    public var provider: String?
    public var model: String?
    public var reasoningEffort: String?

    public var displayName: String {
        let name = model ?? "未知模型"
        if let effort = reasoningEffort, !effort.isEmpty {
            return "\(name)·\(effort)"
        }
        return name
    }
}

public struct ProjectionValues: Codable, Sendable {
    public var title: String?
    public var workingDirectory: String?
    public var modelSelection: ModelSelection?
}

public struct ModelSelection: Codable, Sendable {
    public var lastUsed: ModelRef?
    public var next: ModelRef?
}

public struct SessionProjections: Codable, Sendable {
    public var kind: String?
    public var asOfSeq: Int?
    public var values: ProjectionValues?
}

public struct SessionSummary: Codable, Identifiable, Sendable {
    public var sessionId: String
    public var updatedAt: Double?
    public var running: Bool?
    public var blank: Bool?
    public var cwd: String?
    public var agentAvailable: Bool?
    public var projections: SessionProjections?

    public var id: String { sessionId }

    public var title: String {
        if let title = projections?.values?.title, !title.isEmpty { return title }
        if let cwd, !cwd.isEmpty {
            return URL(fileURLWithPath: cwd).lastPathComponent
        }
        return "未命名会话"
    }

    public var workdir: String {
        projections?.values?.workingDirectory ?? cwd ?? ""
    }

    public var model: ModelRef? {
        projections?.values?.modelSelection?.next ?? projections?.values?.modelSelection?.lastUsed
    }

    public var isRunning: Bool { running ?? false }

    public var updatedDate: Date? {
        guard let updatedAt else { return nil }
        return Date(timeIntervalSince1970: updatedAt / 1000)
    }
}

public struct SessionListValue: Codable, Sendable {
    public var items: [SessionSummary]
    public var cursor: String?
}

// MARK: - 事件

public struct SessionEvent: Codable, Identifiable, Sendable {
    public var type: String
    public var seq: Int
    public var time: Double?
    public var data: JSONValue?
    public var surfaceOp: JSONValue?

    public var id: Int { seq }
}

public struct HistoryRecord: Codable, Sendable {
    public var type: String
    public var event: SessionEvent
}

public struct PageValue: Codable, Sendable {
    public var cursor: Int?
    public var records: [HistoryRecord]
    public var hasMore: Bool?
}

// MARK: - 内容块

public struct ContentBlock: Codable, Sendable {
    public var type: String
    public var text: String?
    public var id: String?
    public var name: String?
    public var arguments: String?
}

public struct WireMessage: Codable, Sendable {
    public var role: String?
    public var content: [ContentBlock]?
    public var id: String?
    public var toolCallId: String?
    public var isError: Bool?
}

// MARK: - follow 帧

public struct AssistantStreamFrame: Codable, Sendable {
    public var type: String
    public var attemptId: String?
    public var revision: Int?
    public var index: Int?
    public var time: Double?
    public var chunk: JSONValue?
}

public enum FollowFrame: Sendable {
    case snapshot(cursor: Int, records: [SessionEvent], hasMore: Bool)
    case event(SessionEvent)
    case assistantStream(AssistantStreamFrame)
    case unknown(String)
}

// MARK: - 流式块

public struct StreamChunk: Sendable {
    public var type: String
    public var index: Int?
    public var text: String?
    public var blockType: String?
    public var argumentsDelta: String?
    public var name: String?
    public var id: String?

    public init(json: JSONValue) {
        type = json["type"]?.stringValue ?? ""
        index = json["index"]?.intValue
        text = json["text"]?.stringValue
        blockType = json["blockType"]?.stringValue
        argumentsDelta = json["argumentsDelta"]?.stringValue
        name = json["name"]?.stringValue
        id = json["id"]?.stringValue
    }
}

// MARK: - 待办

public struct TodoEntry: Codable, Identifiable, Sendable, Equatable {
    public var content: String
    public var status: String

    public var id: String { content }

    public var isDone: Bool { status == "completed" }
    public var isActive: Bool { status == "in_progress" }
}

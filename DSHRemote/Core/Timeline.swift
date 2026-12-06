import Foundation

// MARK: - 工具调用

public struct ToolCallBlock: Identifiable, Sendable, Equatable {
    public var callId: String
    public var name: String
    public var arguments: String
    public var result: String?
    public var isError: Bool
    public var isRunning: Bool

    public var id: String { callId }

    /// 从参数 JSON 里挑一个最适合当标题的字段。
    public var summary: String {
        guard let data = arguments.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ""
        }
        for key in ["description", "command", "path", "file_path", "query", "pattern", "url"] {
            if let value = object[key] as? String {
                return value.replacingOccurrences(of: "\n", with: " ").prefix(160).description
            }
        }
        return ""
    }

    /// 参数格式化后用于展示。
    public var prettyArguments: String {
        guard let data = arguments.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else {
            return arguments
        }
        guard let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: pretty, encoding: .utf8) else {
            return arguments
        }
        return text
    }
}

// MARK: - 时间线条目

public enum AssistantBlockKind: Sendable, Equatable {
    case reasoning(String)
    case text(String)
}

public struct AssistantBlock: Identifiable, Sendable, Equatable {
    public let index: Int
    public var kind: AssistantBlockKind

    public var id: Int { index }
}

public struct TimelineItem: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case user(text: String)
        case assistant(turn: Int, step: Int, blocks: [AssistantBlock])
        case tool(ToolCallBlock)
        case todo(items: [TodoEntry])
        case notice(text: String)
    }

    public let id: String
    public var kind: Kind
}

// MARK: - 归约器

/// 把 DSH 的 Session 事件折叠成可直接渲染的时间线。
public struct TimelineReducer: Sendable {
    public private(set) var items: [TimelineItem] = []
    private var toolIndex: [String: Int] = [:]
    private var todoIndex: Int?

    public init() {}

    public mutating func reset() {
        items.removeAll()
        toolIndex.removeAll()
        todoIndex = nil
    }

    /// 应用一条事件，返回时间线是否有变化。
    @discardableResult
    public mutating func apply(_ event: SessionEvent) -> Bool {
        switch event.type {
        case "user/message":
            guard let data = event.data,
                  let message = try? data.decode(WireMessage.self) else { return false }
            let text = (message.content ?? []).compactMap { block -> String? in
                guard block.type == "text" else { return nil }
                return block.text
            }.joined()
            guard !text.isEmpty else { return false }
            items.append(TimelineItem(id: "u-\(event.seq)", kind: .user(text: text)))
            return true

        case "assistant/message":
            guard let data = event.data,
                  let message = try? data.decode(AssistantMessageData.self) else { return false }
            var blocks: [AssistantBlock] = []
            var blockIndex = 0
            for content in message.message?.content ?? [] {
                guard let text = content.text, !text.isEmpty else { continue }
                switch content.type {
                case "reasoning":
                    blocks.append(AssistantBlock(index: blockIndex, kind: .reasoning(text)))
                    blockIndex += 1
                case "text":
                    blocks.append(AssistantBlock(index: blockIndex, kind: .text(text)))
                    blockIndex += 1
                default:
                    break
                }
            }
            guard !blocks.isEmpty else { return false }
            items.append(TimelineItem(
                id: "a-\(event.seq)",
                kind: .assistant(turn: message.turn ?? 0, step: message.step ?? 0, blocks: blocks)
            ))
            return true

        case "tool/call":
            guard let data = event.data,
                  let callId = data["callId"]?.stringValue,
                  let name = data["name"]?.stringValue else { return false }
            let block = ToolCallBlock(
                callId: callId,
                name: name,
                arguments: data["arguments"]?.stringValue ?? "",
                result: nil,
                isError: false,
                isRunning: true
            )
            toolIndex[callId] = items.count
            items.append(TimelineItem(id: "t-\(callId)", kind: .tool(block)))
            return true

        case "tool/result":
            guard let data = event.data,
                  let payload = try? data.decode(ToolResultData.self),
                  let callId = payload.message?.toolCallId,
                  let index = toolIndex[callId],
                  case .tool(var block) = items[index].kind else { return false }
            let text = (payload.message?.content ?? []).compactMap { $0.type == "text" ? $0.text : nil }.joined()
            block.result = text
            block.isError = payload.message?.isError ?? false
            block.isRunning = false
            items[index].kind = .tool(block)
            return true

        case "todo/write":
            guard let data = event.data,
                  let todosValue = data["todos"],
                  let todos = try? todosValue.decode([TodoEntry].self) else { return false }
            let item = TimelineItem(id: "todo-\(event.seq)", kind: .todo(items: todos))
            if let todoIndex, todoIndex < items.count, case .todo = items[todoIndex].kind {
                items[todoIndex] = item
            } else {
                todoIndex = items.count
                items.append(item)
            }
            return true

        default:
            return false
        }
    }
}

// MARK: - 内部解码结构

struct AssistantMessageData: Decodable {
    var turn: Int?
    var step: Int?
    var message: WireMessage?
}

struct ToolResultData: Decodable {
    var message: WireMessage?
}

// MARK: - 实时流

/// 正在生成中的助手输出（来自 assistant-stream 帧）。
public struct LiveAssistant: Sendable, Equatable {
    public var reasoning: String = ""
    public var text: String = ""
    public var isActive: Bool = false
    public var attemptId: String?
    public var revision: Int?

    public var isEmpty: Bool { reasoning.isEmpty && text.isEmpty }

    public init() {}

    public mutating func reset() {
        reasoning = ""
        text = ""
        isActive = false
        attemptId = nil
        revision = nil
    }

    public mutating func apply(frame: AssistantStreamFrame) {
        switch frame.type {
        case "start":
            reasoning = ""
            text = ""
            isActive = true
            attemptId = frame.attemptId
            revision = frame.revision
        case "end":
            isActive = false
        case "chunk":
            attemptId = frame.attemptId
            revision = frame.revision
            guard let chunkJSON = frame.chunk else { return }
            let chunk = StreamChunk(json: chunkJSON)
            switch chunk.type {
            case "reasoning-delta":
                reasoning += chunk.text ?? ""
                isActive = true
            case "text-delta":
                text += chunk.text ?? ""
                isActive = true
            case "block-start":
                isActive = true
            case "finish":
                isActive = false
            default:
                break
            }
        default:
            break
        }
    }
}

import Foundation

@main
enum ConversationChecks {
    static func main() throws {
        let decoder = JSONDecoder()
        func user(_ id: String, _ seq: Int, _ client: String? = nil) throws -> AATimelineItem {
            let data: [String: Any] = ["id": id, "role": "user", "type": "message",
                                       "content": ["text": "你好"], "orderSeq": seq,
                                       "source": client.map { ["clientMessageId": $0] } ?? [:]]
            return try decoder.decode(AATimelineItem.self, from: JSONSerialization.data(withJSONObject: data))
        }
        var t = AAConversation()
        let old = try user("history", 1)
        let msg = try user("new", 2, "a")
        t.replace([old])
        t.begin("你好", files: [], id: "a")
        t.replace([old])
        precondition(t.rows.count == 2 && t.rows.last?.item.isLocal == true)
        t.upsert(msg)
        t.confirm("a", serverID: "new")
        t.upsert(msg)
        precondition(t.rows.map(\.id) == ["history", "local_a"])
        precondition(!t.fail("a"))
        t.begin("你好", files: [], id: "b")
        t.confirm("b", serverID: "another")
        let legacy = try user("another", 3)
        t.replace([old, msg, legacy])
        t.upsert(legacy)
        precondition(t.rows.map(\.id) == ["history", "local_a", "local_b"])
        t.begin("你好", files: [], id: "c")
        t.upsert(try user("remote", 4, "different"))
        precondition(t.rows.count == 5 && t.fail("c") && t.rows.count == 4)
        t.begin("你好", files: [], id: "d")
        t.upsert(try user("legacy", 5))
        precondition(t.rows.last?.id == "local_d" && t.rows.count == 5)
        var runtime = AARuntime()
        let catalog = #"{"models":[{"displayName":"Demo","id":"one","reasoningItems":[{"id":"max","selectionId":"two","displayName":"Max"}]}]}"#
        runtime.catalog(try decoder.decode(JSONValue.self, from: Data(catalog.utf8)))
        let state = #"{"selections":{"model":"two"},"metadata":{"contextPressure":{"projectedTokens":700,"contextWindow":1000},"tokenUsage":{"uncachedInputTokens":100,"outputTokens":20,"cacheReadTokens":50,"cacheWriteTokens":2,"reasoningTokens":4}}}"#
        runtime.apply(try decoder.decode(AASessionState.self, from: Data(state.utf8)))
        precondition(runtime.title == "Demo" && runtime.effort == "Max")
        precondition(runtime.total == 172 && runtime.fraction == 0.7)
        print("Conversation and runtime checks passed")
    }
}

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
        let nested = #"{"type":"runtime.state.updated","payload":{"state":{"updatedSeq":9,"metadata":{"contextPressure":{"pressureTokens":600},"tokenUsage":{"outputTokens":22}}}}}"#
        let direct = #"{"type":"session.state.updated","payload":{"updatedSeq":10,"metadata":{"contextPressure":{"projectedTokens":625},"tokenUsage":{"outputTokens":38}}}}"#
        for message in [nested, direct, nested] {
            let event = try decoder.decode(AAEvent.self, from: Data(message.utf8))
            runtime.apply(event.runtimeState!)
            precondition(runtime.total == (runtime.context == 600 ? 174 : 190))
        }
        precondition(runtime.total == 190 && runtime.fraction == 0.625)
        let suite = "DSHRemote.MotionTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var profile = AAMotionProfile(defaults: defaults)
        precondition(profile.speed == 0.75 && profile[.lineGap] == 10)
        profile[.speed] = 50
        profile[.paragraphGap] = 185
        profile[.lineGap] = 17
        profile[.firstFlight] = 872
        precondition(profile.webTimes["paragraphGap"] == 370)
        precondition(profile.webTimes["lineGap"] == 34)
        precondition(profile.webTimes["firstFlight"] == 1744)
        precondition(profile.seconds(.open) == 0.76)
        profile.save(to: defaults)
        let loaded = AAMotionProfile(defaults: defaults)
        precondition(profile == loaded && loaded.parameterText.contains("0.50×"))
        for field in AAMotionField.allCases {
            precondition(loaded.parameterText.contains(field.spec.title))
        }
        profile.reset(.reply)
        precondition(profile[.lineGap] == 10 && profile[.firstFlight] == 872)
        profile[.speed] = 0
        profile[.lineGap] = -2
        profile[.close] = Int.max
        precondition(profile.speed == 0.25 && profile[.lineGap] == 0 && profile[.close] == 1500)
        print("Conversation, runtime and motion profile checks passed")
    }
}

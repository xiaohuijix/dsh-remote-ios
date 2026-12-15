import Foundation

@main
enum ConversationChecks {
    @MainActor static func main() throws {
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
        // A usage report travels alongside the text. Plausible-looking text
        // itself, user messages and other runtimes are never parsed as telemetry.
        let messageReport = #"{"id":"answer","type":"message","status":"done","role":"assistant","source":{"runtime":"dsh"},"content":{"text":"原文 ✨","dshUsage":{"v":1,"seq":40,"used":65,"size":1000,"total":210}}}"#
        func readMessage(_ raw: String) throws -> AATimelineItem {
            try decoder.decode(AATimelineItem.self, from: Data(raw.utf8))
        }
        let prune = #"{"id":"prune","type":"system","content":{"kind":"compact","eventType":"compaction/prune","details":{"shadowedTokenCount":2966}}}"#
        let notice = try readMessage(prune)
        precondition(notice.isContextCompaction && notice.displayText == "上下文已压缩")
        let userJSON = try readMessage(#"{"id":"code","type":"message","role":"user","content":{"text":"compaction/prune"}}"#)
        let toolJSON = try readMessage(prune.replacingOccurrences(of: "\"system\"", with: "\"tool\""))
        precondition(!userJSON.isContextCompaction && userJSON.displayText == "compaction/prune")
        precondition(!toolJSON.isContextCompaction)
        let command = try readMessage(#"{"id":"cmd","type":"tool","content":{"kind":"command","toolName":"pwsh","input":{"command":"git status -sb","path":"src","description":"检查工作区\n是否有未提交的改动"}}}"#)
        precondition(command.isCommandTool && command.toolSummary == "检查工作区 是否有未提交的改动")
        let oldCommand = try readMessage(#"{"id":"old-cmd","type":"tool","content":{"toolName":"bash","input":"{\"description\":\"核对版本\",\"command\":\"git --version\"}"}}"#)
        precondition(oldCommand.isCommandTool && oldCommand.toolSummary == "核对版本")
        let noPurpose = try readMessage(#"{"id":"no-purpose","type":"tool","content":{"toolName":"pwsh","input":{"command":"git status -sb","path":"src","description":" "}}}"#)
        precondition(noPurpose.toolSummary == "执行命令")
        let fileTool = try readMessage(#"{"id":"file","type":"tool","content":{"toolName":"read_file","input":{"path":"src/main.swift"}}}"#)
        precondition(!fileTool.isCommandTool && fileTool.toolSummary == "src/main.swift")
        let reported = try readMessage(messageReport)
        precondition(reported.displayText == "原文 ✨")
        var meter = AARuntime()
        for (from,to) in [("assistant","user"), ("done","running"), ("dsh\"","other\""),
                          ("\"used\":65","\"used\":-1"), ("\"v\":1","\"v\":3")] {
            let invalid = try readMessage(messageReport.replacingOccurrences(of: from, with: to))
            meter.observeUsage([invalid])
        }
        precondition(meter.total == nil && meter.context == nil)
        let older = try readMessage(messageReport.replacingOccurrences(of: "40,", with: "18,")
            .replacingOccurrences(of: "210", with: "110"))
        meter.observeUsage([reported, older, reported])
        precondition(meter.total == 210 && meter.fraction == 0.065 && meter.usesMeasuredContext)
        let compacted = #"{"metadata":{"configurationSeq":41,"contextPressure":{"projectedTokens":42,"contextWindow":1000}}}"#
        meter.apply(try decoder.decode(AASessionState.self, from: Data(compacted.utf8)))
        precondition(meter.total == 210 && meter.context == 42 && !meter.usesMeasuredContext)
        let newer = try readMessage(messageReport.replacingOccurrences(of: "40,", with: "43,")
            .replacingOccurrences(of: "\"size\":1000,", with: ""))
        meter.observeUsage([newer])
        precondition(meter.context == 65 && meter.fraction == nil && meter.total == 210)
        let suite = "DSHRemote.MotionTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var profile = AAMotionProfile(defaults: defaults)
        precondition(profile.speed == 0.90 && profile.speedText == "0.90×")
        precondition(AAMotionGroup.allCases.flatMap { $0.fields }.map { profile[$0] } ==
            [380, 400, 160, 281, 218, 244, 263, 370, 283, 277, 7, 60, 390, 360, 1500, 220, 360])
        precondition(abs((profile.webTimes["replyScroll"] ?? 0) - 390 / 0.90) < 0.001)
        defaults.set(["followReturn": 414, "paragraphGap": 0], forKey: "chat.motion.v2")
        let sparse = AAMotionProfile(defaults: defaults)
        precondition(sparse[.followReturn] == 414 && sparse[.paragraphGap] == 0 && sparse[.speed] == 75)
        precondition(sparse[.lineRise] == 162 && sparse[.close] == 320)
        profile.save(to: defaults)
        precondition(AAMotionProfile(defaults: defaults) == profile)
        profile[.speed] = 50
        profile[.paragraphGap] = 185
        profile[.lineGap] = 17
        profile[.firstRise] = 872
        precondition(profile.webTimes["paragraphGap"] == 370)
        precondition(profile.webTimes["lineGap"] == 34)
        precondition(profile.webTimes["firstRise"] == 1744)
        precondition(profile.seconds(.open) == 0.76)
        profile.save(to: defaults)
        let loaded = AAMotionProfile(defaults: defaults)
        precondition(profile == loaded && loaded.parameterText.contains("0.50×"))
        for field in AAMotionField.allCases {
            precondition(loaded.parameterText.contains(field.spec.title))
        }
        profile.reset(.reply)
        precondition(profile[.lineGap] == 7 && profile[.firstRise] == 872)
        profile[.speed] = 0
        profile[.lineGap] = -2
        profile[.close] = Int.max
        precondition(profile.speed == 0.25 && profile[.lineGap] == 0 && profile[.close] == 1500)
        // Verify the send button independently of glass and semantic colors.
        func key(_ text: String, files: Bool = false, pending: Bool = false,
                 ready: Bool = true, readOnly: Bool = false) -> AASendState {
            AASendState(text: text, hasFiles: files, loadingFiles: pending, canSend: ready, readOnly: readOnly)
        }
        precondition(key("") == .empty && key(" \n　") == .empty)
        precondition(key("好") == .ready && key("", files: true) == .ready)
        precondition(key("Hi", pending: true) == .waiting && key("Hi", ready: false) == .waiting)
        precondition(key("Hi", ready: false, readOnly: true) == .readOnly)
        defaults.removePersistentDomain(forName: suite)
        defaults.set(["speed": 55, "lineDuration": 450, "firstFlight": 836,
                      "followFlight": 946, "lineGap": 23, "paragraphGap": 0], forKey: "chat.motion.v1")
        let location = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: location) }
        let file = location.appendingPathComponent("animation.json")
        let editor = AAMotionPreferences(defaults: defaults, backup: file)
        precondition(editor.profile[.lineRise] + editor.profile[.lineReturn] == 450)
        precondition(editor.profile[.firstRise] + editor.profile[.firstReturn] == 836)
        precondition(editor.profile[.followRise] + editor.profile[.followReturn] == 946)
        precondition(editor.profile.speed == 0.55 && editor.profile[.paragraphGap] == 0)
        let up = editor.profile[.firstRise]
        editor.profile[.firstReturn] = 777
        editor.profile[.lineReturn] = 401
        editor.profile[.replyScroll] = 600
        precondition(editor.profile[.firstRise] == up)
        precondition(AAMotionProfile(defaults: defaults) == editor.profile)
        defaults.removePersistentDomain(forName: suite)
        let reopened = AAMotionPreferences(defaults: defaults, backup: file)
        precondition(reopened.profile == editor.profile)
        reopened.profile.reset(.reply)
        precondition(AAMotionProfile(defaults: defaults, backup: file)[.lineReturn] == 277)
        precondition(reopened.profile[.firstReturn] == 777)
        print("Conversation, send state, motion migration, persistence and reload passed")
    }
}

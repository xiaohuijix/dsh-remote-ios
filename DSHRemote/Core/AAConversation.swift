import Foundation

/// The local key stays with the bubble even if the connector assigns a new item ID.
struct AAChatRow: Identifiable, Equatable {
    let id: String
    var item: AATimelineItem
}

struct AAConversation {
    private struct Pending {
        let row: AAChatRow
        let after: Int
        let existing: Set<String>
        var ack: String?
    }
    private(set) var rows: [AAChatRow] = []
    private var pending: [Pending] = []
    private var aliases: [String: String] = [:]

    mutating func begin(_ text: String, files: [String], id: String) {
        let local = AATimelineItem.localUserMessage(text: text, clientID: id, filenames: files)
        let row = AAChatRow(id: local.id, item: local)
        let confirmed = rows.filter { !$0.item.isLocal }
        pending.append(Pending(row: row, after: confirmed.compactMap(\.item.orderSeq).max() ?? -1,
                               existing: Set(confirmed.map(\.item.id))))
        rows.append(row)
    }

    mutating func confirm(_ id: String, serverID: String?) {
        guard let i = pending.firstIndex(where: { $0.row.item.clientID == id }),
              let serverID, !serverID.isEmpty else { return }
        pending[i].ack = serverID
        if let remote = rows.first(where: { $0.item.id == serverID })?.item {
            upsert(remote)
        }
    }

    @discardableResult
    mutating func fail(_ id: String) -> Bool {
        guard let index = pending.firstIndex(where: { $0.row.item.clientID == id }) else { return false }
        let key = pending.remove(at: index).row.id
        rows.removeAll { $0.id == key && $0.item.isLocal }
        return true
    }

    mutating func replace(_ items: [AATimelineItem]) {
        rows = pending.map(\.row)
        for item in items.sorted(by: { ($0.orderSeq ?? 0) < ($1.orderSeq ?? 0) }) {
            upsert(item, sort: false)
        }
        order()
        let keys = Set(rows.map(\.id))
        aliases = aliases.filter { keys.contains($0.value) }
    }

    mutating func upsert(_ item: AATimelineItem, sort: Bool = true) {
        if let old = rows.first(where: { $0.item.id == item.id }),
           let a = old.item.updatedSeq, let b = item.updatedSeq, a > b { return }
        var key = aliases[item.id] ?? item.id
        if item.isUser {
            let client = item.clientID.flatMap { $0.isEmpty ? nil : $0 }
            let match = pending.firstIndex { candidate in
                if let client { return client == candidate.row.item.clientID }
                if let ack = candidate.ack, ack == item.id || ack == item.source?.string("itemId") { return true }
                // Legacy DSH echoes may omit clientMessageId. Never consume old equal text.
                guard !candidate.existing.contains(item.id), aliases[item.id] == nil,
                      let seq = item.orderSeq, seq > candidate.after else { return false }
                return item.displayText.trimmingCharacters(in: .whitespacesAndNewlines) == candidate.row.item.displayText
            }
            if let match {
                key = pending.remove(at: match).row.id
            } else if let client {
                key = "local_" + client
            }
            aliases[item.id] = key
        }
        let row = AAChatRow(id: key, item: item)
        if let index = rows.firstIndex(where: { $0.id == key }) {
            rows[index] = row
            rows.removeAll { $0.id != key && $0.item.id == item.id }
        } else {
            rows.append(row)
        }
        if sort { order() }
    }

    private mutating func order() {
        rows.sort { ($0.item.orderSeq ?? 0) < ($1.item.orderSeq ?? 0) }
    }
}

struct AAChoice: Identifiable, Equatable {
    let id: String
    let label: String
    let selection: String
    let enabled: Bool

    init?(_ value: JSONValue) {
        guard let id = value.string("id"), let selection = value.string("selectionId") else { return nil }
        self.id = id
        self.selection = selection
        label = value.string("displayName") ?? id.capitalized
        enabled = value["metadata"]?["enabled"]?.boolValue != false
    }
}

struct AAModelOption: Identifiable, Equatable {
    let id: String
    let name: String
    let provider: String?
    let providerID: String?
    let modelID: String?
    let enabled: Bool
    let efforts: [AAChoice]

    init?(_ value: JSONValue) {
        guard let id = value.string("selectionId") ?? value.string("id"),
              let name = value.string("displayName") else { return nil }
        self.id = id
        self.name = name
        provider = value["metadata"]?.string("providerName")
        providerID = value["metadata"]?.string("provider")
        modelID = value["metadata"]?.string("model")
        enabled = value["metadata"]?["enabled"]?.boolValue != false
        efforts = value["reasoningItems"]?.arrayValue?.compactMap(AAChoice.init) ?? []
    }

    func matches(_ selection: String) -> Bool {
        id == selection || efforts.contains { $0.selection == selection }
    }
}

struct AARuntime {
    var options: [AAModelOption] = []
    var selected: String?
    var metadata: JSONValue?
    var canConfigure = true
    private var sequence: Int?

    mutating func catalog(_ model: JSONValue?) {
        guard let values = model?["models"]?.arrayValue else { return }
        options = values.compactMap(AAModelOption.init)
    }

    mutating func apply(_ state: AASessionState) {
        if let seq = state.updatedSeq, let sequence, seq < sequence { return }
        sequence = state.updatedSeq ?? sequence
        selected = state.selections?.string("model") ?? selected
        if let next = state.metadata?.objectValue {
            var merged = metadata?.objectValue ?? [:]
            for (key, value) in next {
                // A partial state update may contain a new numerator alone.
                if ["contextPressure", "tokenUsage", "usage"].contains(key),
                   let fields = value.objectValue, let prior = merged[key]?.objectValue {
                    var updated = prior.merging(fields) { _, new in new }
                    if key == "contextPressure", fields["pressureTokens"] != nil, fields["projectedTokens"] == nil {
                        updated.removeValue(forKey: "projectedTokens")
                    }
                    if fields["totalTokens"] == nil, fields.keys.contains(where: {
                        ["uncachedInputTokens", "inputTokens", "outputTokens", "cacheReadTokens", "cacheWriteTokens"].contains($0)
                    }) { updated.removeValue(forKey: "totalTokens") }
                    merged[key] = .object(updated)
                } else {
                    merged[key] = value
                }
            }
            metadata = .object(merged)
        }
    }

    private var info: JSONValue? { metadata?["modelSelection"] ?? metadata?["lastUsedModel"] }

    var current: AAModelOption? {
        if let selected, let match = options.first(where: { $0.matches(selected) }) { return match }
        guard let m = info?.string("model") else { return nil }
        return options.first { $0.modelID == m && $0.providerID == info?.string("provider") }
    }

    var title: String { current?.name ?? info?.string("model") ?? "选择模型" }

    var effort: String? {
        if let e = current?.efforts.first(where: { $0.selection == selected }) { return e.label }
        if current?.id == selected, selected != nil { return "默认" }
        return info?.string("reasoningEffort")?.capitalized
    }

    var total: Int? {
        let usage = metadata?["tokenUsage"] ?? metadata?["usage"]
        if let total = usage?["totalTokens"]?.intValue, total >= 0 { return total }
        guard let input = usage?["uncachedInputTokens"]?.intValue ?? usage?["inputTokens"]?.intValue,
              let output = usage?["outputTokens"]?.intValue else { return nil }
        let counts = [input, output, usage?["cacheReadTokens"]?.intValue ?? 0, usage?["cacheWriteTokens"]?.intValue ?? 0]
        guard counts.allSatisfy({ $0 >= 0 && $0 < Int.max / 4 }) else { return nil }
        return counts.reduce(0, +)
    }

    var context: Int? {
        metadata?["contextPressure"]?["projectedTokens"]?.intValue
            ?? metadata?["contextPressure"]?["pressureTokens"]?.intValue
            ?? metadata?["usage"]?["contextTokens"]?.intValue
    }

    var capacity: Int? {
        metadata?["contextPressure"]?["contextWindow"]?.intValue
            ?? metadata?["usage"]?["contextWindow"]?.intValue
    }

    var fraction: Double? {
        guard let context, let capacity, capacity > 0 else { return nil }
        return Double(context) / Double(capacity)
    }
}

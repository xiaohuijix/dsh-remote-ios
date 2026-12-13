import Foundation

enum AAMotionGroup: String, CaseIterable, Identifiable {
    case composer = "输入框", send = "发送", reply = "回复", thinking = "思考"
    var id: String { rawValue }
    var fields: [AAMotionField] {
        switch self {
        case .composer: return [.open, .close, .sendButton]
        case .send: return [.firstFlight, .followFlight, .history]
        case .reply: return [.lineDuration, .lineGap, .paragraphGap, .tableDuration]
        case .thinking: return [.shimmer, .disclosure, .status]
        }
    }
}

/// Base times use integer milliseconds. The multiplier is applied once, both
/// for the SwiftUI controls and for the WebKit animation timeline.
enum AAMotionField: String, CaseIterable, Identifiable {
    case speed, open, close, sendButton, firstFlight, followFlight, history
    case lineDuration, lineGap, paragraphGap, tableDuration, shimmer, disclosure, status
    var id: String { rawValue }

    var spec: (title: String, baseline: Int, range: ClosedRange<Int>, step: Int) {
        switch self {
        case .speed: return ("整体速度", 75, 25...200, 5)
        case .open: return ("展开", 380, 120...1500, 10)
        case .close: return ("收起", 320, 120...1500, 10)
        case .sendButton: return ("发送键变色", 160, 50...900, 10)
        case .firstFlight: return ("首条气泡上滑与回弹", 502, 150...2000, 2)
        case .followFlight: return ("追问气泡上滑与回弹", 558, 150...2000, 2)
        case .history: return ("历史消息上移", 360, 100...1800, 10)
        case .lineDuration: return ("单行淡入与回弹", 320, 80...1600, 10)
        case .lineGap: return ("行间错开", 10, 0...300, 1)
        case .paragraphGap: return ("段落停顿", 50, 0...1500, 5)
        case .tableDuration: return ("表格淡入", 265, 60...1600, 5)
        case .shimmer: return ("扫光一轮", 2100, 500...6000, 50)
        case .disclosure: return ("思考与工具行淡入", 245, 50...1500, 5)
        case .status: return ("鲸尾状态栏淡入", 220, 50...1500, 10)
        }
    }

    var preview: String {
        switch self {
        case .open, .close, .sendButton: return "composer"
        case .firstFlight: return "first"
        case .followFlight, .history: return "follow"
        case .lineDuration, .lineGap: return "reply"
        case .paragraphGap: return "paragraph"
        case .tableDuration: return "table"
        case .shimmer, .disclosure, .status: return "thinking"
        case .speed: return "reply"
        }
    }
}

struct AAMotionProfile: Equatable {
    private static let key = "chat.motion.v1"
    private var values: [String:Int] = [:]

    init() {}

    init(defaults: UserDefaults) {
        guard let stored = defaults.dictionary(forKey: Self.key) else { return }
        for field in AAMotionField.allCases {
            if let value = stored[field.rawValue] as? Int { self[field] = value }
        }
    }

    subscript(_ field: AAMotionField) -> Int {
        get { values[field.rawValue] ?? field.spec.baseline }
        set {
            let spec = field.spec
            let value = min(spec.range.upperBound, max(spec.range.lowerBound, newValue))
            let snapped = spec.range.lowerBound + Int((Double(value - spec.range.lowerBound) / Double(spec.step)).rounded()) * spec.step
            values[field.rawValue] = snapped == spec.baseline ? nil : snapped
        }
    }

    mutating func reset(_ group: AAMotionGroup) {
        for field in group.fields { self[field] = field.spec.baseline }
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(values, forKey: Self.key)
    }

    var speed: Double { Double(self[.speed]) / 100 }
    var speedText: String { String(format: "%.2f×", locale: Locale(identifier: "en_US_POSIX"), speed) }
    func milliseconds(_ field: AAMotionField) -> Double { Double(self[field]) / speed }
    func seconds(_ field: AAMotionField) -> Double { milliseconds(field) / 1000 }

    var webTimes: [String:Double] {
        var result: [String:Double] = [:]
        for field in AAMotionField.allCases where field != .speed {
            result[field.rawValue] = milliseconds(field)
        }
        return result
    }

    /// A reproducible preset, never including the current session or its content.
    var parameterText: String {
        var lines = ["DSH Remote 0.8.3 · 动效参数", "整体速度 \(speedText)", "基础时长（毫秒，未除以整体速度）"]
        for group in AAMotionGroup.allCases {
            let entries = group.fields.map { "\($0.spec.title) \(self[$0])" }
            lines.append("【\(group.rawValue)】" + entries.joined(separator: "，"))
        }
        return lines.joined(separator: "\n")
    }
}

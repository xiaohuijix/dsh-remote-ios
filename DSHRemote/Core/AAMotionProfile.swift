import Foundation
import Combine

enum AAMotionGroup: String, CaseIterable, Identifiable {
    case composer = "输入框", send = "发送", reply = "回复", thinking = "思考"
    var id: String { rawValue }
    var fields: [AAMotionField] {
        switch self {
        case .composer: return [.open, .close, .sendButton]
        case .send: return [.firstRise, .firstReturn, .followRise, .followReturn, .history]
        case .reply: return [.lineRise, .lineReturn, .lineGap, .paragraphGap, .replyScroll, .tableDuration]
        case .thinking: return [.shimmer, .disclosure, .status]
        }
    }
}

/// Base times use integer milliseconds. The multiplier is applied once, both
/// for the SwiftUI controls and for the WebKit animation timeline.
enum AAMotionField: String, CaseIterable, Identifiable {
    case speed, open, close, sendButton, firstRise, firstReturn, followRise, followReturn, history
    case lineRise, lineReturn, lineGap, paragraphGap, replyScroll, tableDuration, shimmer, disclosure, status
    var id: String { rawValue }

    var spec: (title: String, baseline: Int, range: ClosedRange<Int>, step: Int) {
        switch self {
        case .speed: return ("整体速度", 90, 25...200, 5)
        case .open: return ("展开", 380, 120...1500, 10)
        case .close: return ("收起", 400, 120...1500, 10)
        case .sendButton: return ("发送键变色", 160, 50...900, 10)
        case .firstRise: return ("首条气泡上滑", 281, 60...1800, 1)
        case .firstReturn: return ("首条气泡回弹", 218, 30...1500, 1)
        case .followRise: return ("追问气泡上滑", 244, 60...1800, 1)
        case .followReturn: return ("追问气泡回弹", 263, 30...1500, 1)
        case .history: return ("历史消息上移", 370, 100...1800, 10)
        case .lineRise: return ("单行淡入与上移", 283, 40...1500, 1)
        case .lineReturn: return ("文字回弹", 277, 30...1500, 1)
        case .replyScroll: return ("回复跟随滚动", 390, 100...1500, 10)
        case .lineGap: return ("行间错开", 7, 0...300, 1)
        case .paragraphGap: return ("段落停顿", 60, 0...1500, 5)
        case .tableDuration: return ("表格淡入", 360, 60...1600, 5)
        case .shimmer: return ("扫光一轮", 1500, 500...6000, 50)
        case .disclosure: return ("思考与工具行淡入", 220, 50...1500, 5)
        case .status: return ("鲸尾状态栏淡入", 360, 50...1500, 10)
        }
    }

    var preview: String {
        switch self {
        case .open, .close, .sendButton: return "composer"
        case .firstRise, .firstReturn: return "first"
        case .followRise, .followReturn, .history: return "follow"
        case .lineRise, .lineReturn, .lineGap: return "reply"
        case .replyScroll: return "scroll"
        case .paragraphGap: return "paragraph"
        case .tableDuration: return "table"
        case .shimmer, .disclosure, .status: return "thinking"
        case .speed: return "reply"
        }
    }
}

struct AAMotionProfile: Equatable {
    private static let key = "chat.motion.v2"
    private var values: [String:Int] = [:]

    init() {}

    // Previous versions persisted only deviations from their preset. Rebuild
    // all phases for a customized install before applying those overrides.
    static var previous: Self {
        var profile = Self()
        let old: [AAMotionField: Int] = [
            .speed: 75, .open: 380, .close: 320, .sendButton: 160,
            .firstRise: 276, .firstReturn: 226, .followRise: 307, .followReturn: 251, .history: 360,
            .lineRise: 162, .lineReturn: 158, .lineGap: 10, .paragraphGap: 50,
            .replyScroll: 390, .tableDuration: 265, .shimmer: 2100, .disclosure: 245, .status: 220
        ]
        for (field, value) in old { profile[field] = value }
        return profile
    }

    init(defaults: UserDefaults, backup: URL? = nil) {
        // LiveContainer and re-signed apps can have different preference domains.
        // Keep a second copy within this app's own data container.
        if let backup, let data = try? Data(contentsOf: backup),
           let saved = try? JSONDecoder().decode([String: Int].self, from: data) {
            load(saved)
        } else if let saved = defaults.dictionary(forKey: Self.key) as? [String: Int] {
            load(saved)
        } else if let legacy = defaults.dictionary(forKey: "chat.motion.v1") as? [String: Int] {
            load(legacy)
            // Preserve each old total and split it at the original turning point.
            let phases: [(String, AAMotionField, AAMotionField, Double)] = [
                ("firstFlight", .firstRise, .firstReturn, 1.0/1.82),
                ("followFlight", .followRise, .followReturn, 1.0/1.82),
                ("lineDuration", .lineRise, .lineReturn, 0.505)
            ]
            for (name, up, back, split) in phases {
                guard let total = legacy[name], (1...2000).contains(total) else { continue }
                self[up] = Int((Double(total) * split).rounded())
                self[back] = total - self[up]
            }
        }
    }

    private mutating func load(_ stored: [String: Int]) {
        if !stored.isEmpty && stored.count < AAMotionField.allCases.count { self = .previous }
        for field in AAMotionField.allCases {
            if let value = stored[field.rawValue] { self[field] = value }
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

    func save(to defaults: UserDefaults = .standard, backup: URL? = nil) {
        // Save the full profile so a future preset change keeps every slider.
        let snapshot = Dictionary(uniqueKeysWithValues: AAMotionField.allCases.map { ($0.rawValue, self[$0]) })
        defaults.set(snapshot, forKey: Self.key)
        guard let backup else { return }
        do {
            try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: backup, options: .atomic)
        } catch {
            // Prefer the newly persisted defaults over an obsolete mirror.
            try? FileManager.default.removeItem(at: backup)
        }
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
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let heading = version.map { "DSH Remote \($0) · 动效参数" } ?? "DSH Remote · 动效参数"
        var lines = [heading, "整体速度 \(speedText)", "基础时长（毫秒，未除以整体速度）"]
        for group in AAMotionGroup.allCases {
            let entries = group.fields.map { "\($0.spec.title) \(self[$0])" }
            lines.append("【\(group.rawValue)】" + entries.joined(separator: "，"))
        }
        return lines.joined(separator: "\n")
    }
}

/// One writer for the chat and device sheets. Changes persist before a
/// preview starts, even when the sheet is swiped away during a slider drag.
@MainActor
final class AAMotionPreferences: ObservableObject {
    static let shared = AAMotionPreferences(defaults: .standard,
        backup: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("DSHRemote/animation-v2.json"))

    private let defaults: UserDefaults
    private let backup: URL?
    @Published var profile: AAMotionProfile {
        didSet {
            if profile != oldValue { profile.save(to: defaults, backup: backup) }
        }
    }

    init(defaults: UserDefaults, backup: URL?) {
        self.defaults = defaults
        self.backup = backup
        let initial = AAMotionProfile(defaults: defaults, backup: backup)
        profile = initial
        if let backup, !FileManager.default.fileExists(atPath: backup.path) {
            initial.save(to: defaults, backup: backup)
        }
    }
}

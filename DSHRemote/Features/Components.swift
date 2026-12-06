import SwiftUI

// MARK: - Markdown 渲染

/// 轻量 Markdown：行内语法交给 AttributedString，围栏代码块单独渲染。
struct RichText: View {
    let text: String
    var font: Font = .body

    private var segments: [Segment] {
        var result: [Segment] = []
        let parts = text.components(separatedBy: "```")
        for (index, part) in parts.enumerated() {
            if index % 2 == 1 {
                result.append(.code(part))
            } else if !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(.text(part))
            }
        }
        return result
    }

    enum Segment {
        case text(String)
        case code(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .text(let value):
                    Text(attributed(value))
                        .font(font)
                        .textSelection(.enabled)
                case .code(let value):
                    CodeBlock(source: value)
                }
            }
        }
    }

    private func attributed(_ value: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        if let attributed = try? AttributedString(markdown: value, options: options) {
            return attributed
        }
        return AttributedString(value)
    }
}

struct CodeBlock: View {
    let source: String

    private var body_: String {
        var lines = source.components(separatedBy: "\n")
        if let first = lines.first, first.count < 24,
           !first.contains(" "), !first.contains("{"), !first.contains("(") {
            lines.removeFirst()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    private var language: String {
        guard let first = source.components(separatedBy: "\n").first, first.count < 24,
              !first.contains(" "), !first.contains("{"), !first.contains("(") else { return "" }
        return first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !language.isEmpty {
                Text(language)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(body_)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - 时间线行

struct TimelineRow: View {
    let item: TimelineItem

    var body: some View {
        switch item.kind {
        case .user(let text):
            UserBubble(text: text)
        case .assistant(_, _, let blocks):
            VStack(alignment: .leading, spacing: 10) {
                ForEach(blocks) { block in
                    switch block.kind {
                    case .reasoning(let text):
                        ReasoningView(text: text)
                    case .text(let text):
                        RichText(text: text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        case .tool(let block):
            ToolCardView(block: block)
        case .todo(let items):
            TodoCardView(items: items)
        case .notice(let text):
            Label(text, systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct UserBubble: View {
    let text: String

    var body: some View {
        HStack {
            Spacer(minLength: 40)
            RichText(text: text)
                .padding(12)
                .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

/// 思考过程：默认折叠，点开看全文。
struct ReasoningView: View {
    let text: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain")
                    Text("思考")
                    Text("\(text.count) 字")
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if expanded {
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            } else if let preview = firstLine(text) {
                Text(preview)
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground).opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }

    private func firstLine(_ text: String) -> String? {
        text.split(separator: "\n").first.map(String.init)
    }
}

struct ToolCardView: View {
    let block: ToolCallBlock
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: iconName)
                    .foregroundStyle(block.isError ? .red : .secondary)
                Text(block.name)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                Spacer()
                if block.isRunning {
                    ProgressView().scaleEffect(0.7)
                } else if block.isError {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }

            if !block.summary.isEmpty {
                Text(block.summary)
                    .font(.callout)
                    .lineLimit(expanded ? nil : 2)
                    .foregroundStyle(.primary.opacity(0.85))
            }

            if let result = block.result, !result.isEmpty {
                Text(result)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(expanded ? nil : 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Button(expanded ? "收起" : "详情") {
                    withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
                }
                .font(.caption2)
                .buttonStyle(.plain)
                .foregroundStyle(.blue)
                Spacer()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(block.isError ? Color.red.opacity(0.6) : Color.gray.opacity(0.35))
                .frame(width: 3)
                .clipShape(RoundedRectangle(cornerRadius: 2))
        }
    }

    private var iconName: String {
        switch block.name {
        case "ops_bash", "pwsh": return "terminal"
        case "read", "write", "edit": return "doc.text"
        case "web_search": return "magnifyingglass"
        case "todo_write": return "checklist"
        default: return "wrench.and.screwdriver"
        }
    }
}

struct TodoCardView: View {
    let items: [TodoEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("计划", systemImage: "checklist")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: item.isDone ? "checkmark.circle.fill" : (item.isActive ? "circle.dotted" : "circle"))
                        .foregroundStyle(item.isDone ? .green : (item.isActive ? .blue : .secondary))
                        .font(.caption)
                    Text(item.content)
                        .font(.callout)
                        .strikethrough(item.isDone)
                        .foregroundStyle(item.isDone ? .secondary : .primary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// 正在生成的输出。
struct LiveRow: View {
    let live: LiveAssistant

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !live.reasoning.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("思考中", systemImage: "brain")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(live.reasoning)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground).opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
            }

            if !live.text.isEmpty {
                RichText(text: live.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if live.reasoning.isEmpty && live.text.isEmpty && live.isActive {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text("正在准备…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

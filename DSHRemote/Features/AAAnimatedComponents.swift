import SwiftUI
import MarkdownUI

// MARK: - 段落出现动画

/// 一段文字：从下方淡入、上移、轻微过冲后回弹到正确位置。
struct RevealParagraph: View {
    let text: String
    var delay: Double = 0
    var font: Font = .callout
    var color: Color = .primary

    @State private var visible = false

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 14)
            .onAppear {
                withAnimation(
                    .spring(response: 0.52, dampingFraction: 0.62)
                    .delay(delay)
                ) {
                    visible = true
                }
            }
    }
}

/// 已完成的整条助手消息：按插件注入的分段标记切开，逐段入场。
/// MarkdownUI 处理表格、代码块、列表、引用、链接。
struct RevealMessageBody: View {
    let text: String

    private static let marker = "<!-- ¶ -->"

    /// 优先按分段标记切；没有标记时退回整块。
    private var segments: [String] {
        let parts = text
            .components(separatedBy: Self.marker)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? [text] : parts
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                Markdown(segment)
                    .markdownTheme(.gitHub)
                    .markdownTextStyle {
                        FontFamily(.custom("Anthropic Serif Web Text"))
                        FontSize(15)
                    }
                    .textSelection(.enabled)
                    .modifier(SegmentRevealModifier(delay: Double(index) * 0.1))
            }
        }
    }
}

/// 单段入场：下方 14pt → 淡入 → spring 回弹。
private struct SegmentRevealModifier: ViewModifier {
    let delay: Double
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 14)
            .onAppear {
                withAnimation(
                    .spring(response: 0.52, dampingFraction: 0.62)
                    .delay(delay)
                ) {
                    visible = true
                }
            }
    }
}

/// 从左往右逐字淡入（用于短文本、标题、工具摘要）。
struct CharRevealText: View {
    let text: String
    var font: Font = .callout
    var color: Color = .primary
    var charDelay: Double = 0.018
    var startDelay: Double = 0

    @State private var visibleCount = 0

    var body: some View {
        let chars = Array(text)
        let shown = String(chars.prefix(visibleCount))

        Text(shown)
            .font(font)
            .foregroundStyle(color)
            .onAppear {
                visibleCount = 0
                for index in chars.indices {
                    DispatchQueue.main.asyncAfter(deadline: .now() + startDelay + Double(index) * charDelay) {
                        withAnimation(.easeOut(duration: 0.12)) {
                            visibleCount = index + 1
                        }
                    }
                }
            }
    }
}

// MARK: - 表格

/// 极简 Markdown 表格渲染：输出完成后整体淡入。
struct TableView: View {
    let markdown: String
    @State private var appeared = false

    private var rows: [[String]] {
        markdown
            .split(separator: "\n")
            .map { line in
                line
                    .trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                    .components(separatedBy: "|")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            }
            .filter { !$0.allSatisfy { $0.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " } } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        Text(cell)
                            .font(.caption)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 8)
                    }
                }
                if rowIndex == 0 {
                    Divider()
                }
                if rowIndex < rows.count - 1 {
                    Divider().opacity(0.4)
                }
            }
        }
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(.easeIn(duration: 0.4)) {
                appeared = true
            }
        }
    }
}

// MARK: - 思考折叠

struct ReasoningDisclosure: View {
    let text: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.snappy(duration: 0.24)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain")
                        .font(.caption2)
                    Text("思考")
                        .font(.caption.weight(.medium))
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                    Spacer()
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if expanded {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 18)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

// MARK: - 工具调用

struct ToolCallRow: View {
    let title: String
    let detail: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.caption2)
                    Text(title)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    Spacer()
                    if !detail.isEmpty {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                    }
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if expanded && !detail.isEmpty {
                Text(detail)
                    .font(.caption2)
                    .monospaced()
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 18)
                    .lineLimit(12)
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 玻璃容器

extension View {
    /// 液态玻璃观感：毛玻璃底 + 渐变高光描边 + 柔和投影。
    /// 用自绘实现，兼容 CI 上较旧的 Xcode SDK。
    @ViewBuilder
    func liquidGlassCard(cornerRadius: CGFloat = 20) -> some View {
        self
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.45), .white.opacity(0.06), .white.opacity(0.18)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.12), .clear, .white.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
    }
}

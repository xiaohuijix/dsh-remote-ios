import SwiftUI

/// 单个会话的对话界面。
struct AAChatView: View {
    @StateObject private var model: AAChatModel
    @State private var draft = ""
    @State private var attachments: [AAChatAttachment] = []

    init(session: AASession) {
        _model = StateObject(wrappedValue: AAChatModel(session: session))
    }

    var body: some View {
        VStack(spacing: 0) {
            messages
            composerArea
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .navigationTitle(model.session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color(.systemBackground), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if model.session.isRunning {
                    Button {
                        Task { await model.interrupt() }
                    } label: {
                        Label("打断", systemImage: "stop.circle")
                    }
                }
            }
        }
        .task { await model.start() }
        .onDisappear { model.stop() }
    }

    // MARK: - 消息列表

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(model.items) { item in
                        row(for: item)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.items.count) { _, _ in
                if let last = model.items.last {
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            .overlay {
                if model.loading && model.items.isEmpty {
                    ProgressView("加载对话…")
                }
            }
        }
    }

    // MARK: - 输入区

    private var composerArea: some View {
        VStack(spacing: 0) {
            if !model.takeover {
                takeoverBanner
            }
            if let error = model.errorMessage {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 6)
            }

            AAChatComposer(
                draft: $draft,
                attachments: $attachments,
                contextUsage: contextUsage,
                isSending: model.sending,
                canSend: model.takeover && !model.sending,
                onSend: send
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .background(alignment: .bottom) {
            Rectangle()
                .fill(.clear)
                .frame(height: 1)
        }
    }

    private var takeoverBanner: some View {
        HStack {
            Image(systemName: "eye")
            Text("只读模式")
            Spacer()
            Button("开启接管") {
                Task { await model.enableTakeover() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    /// 上下文占用：用会话序号粗略估计（AA Web 同款思路）。
    private var contextUsage: AAChatContextUsage? {
        guard let seq = model.session.updatedSeq, seq > 0 else { return nil }
        // DSH 单轮平均约 4k 量级；按 200k 窗口估算占比
        let estimatedTokens = Double(seq) * 8
        let ratio = min(estimatedTokens / 200_000, 1)
        let label = String(format: "%.0f%% · %.0fk", ratio * 100, estimatedTokens / 1000)
        return AAChatContextUsage(ratio: ratio, label: label)
    }

    // MARK: - 发送

    private func send() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft = ""
        attachments = []
        Task { await model.send(text) }
    }

    // MARK: - 行渲染

    @ViewBuilder
    private func row(for item: AATimelineItem) -> some View {
        switch item.type {
        case "tool":
            ToolCallRow(
                title: item.toolTitle ?? "工具调用",
                detail: item.displayText
            )

        case "system":
            let text = item.displayText
            if text.isEmpty {
                EmptyView()
            } else if item.content?.string("kind") == "reasoning" || text.count > 24 {
                ReasoningDisclosure(text: text)
            } else {
                CharRevealText(text: text, font: .caption, color: .secondary)
            }

        default:
            if item.isUser {
                userBubble(item)
            } else {
                assistantBubble(item)
            }
        }
    }

    private func userBubble(_ item: AATimelineItem) -> some View {
        HStack {
            Spacer(minLength: 44)
            Text(item.displayText)
                .font(.callout)
                .padding(.horizontal, 15)
                .padding(.vertical, 11)
                .background(
                    Color.accentColor.opacity(0.9),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .foregroundStyle(.white)
                .modifier(SentFlightModifier(animated: item.isLocal))
        }
    }

    private func assistantBubble(_ item: AATimelineItem) -> some View {
        RevealMessageBody(text: item.displayText)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 发送后气泡的入场：从输入区方向沿弧线飞入，轻微过冲。
private struct SentFlightModifier: ViewModifier {
    let animated: Bool
    @State private var landed = false

    func body(content: Content) -> some View {
        content
            .opacity(landed ? 1 : 0)
            .offset(x: landed ? 0 : 46, y: landed ? 0 : 96)
            .scaleEffect(landed ? 1 : 0.88, anchor: .bottomTrailing)
            .onAppear {
                if animated {
                    withAnimation(.spring(response: 0.46, dampingFraction: 0.7)) {
                        landed = true
                    }
                } else {
                    landed = true
                }
            }
    }
}

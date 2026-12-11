import SwiftUI

/// 单个会话的对话界面。
struct AAChatView: View {
    @StateObject private var model: AAChatModel
    @State private var draft = ""

    init(session: AASession) {
        _model = StateObject(wrappedValue: AAChatModel(session: session))
    }

    var body: some View {
        VStack(spacing: 0) {
            messages
            composer
        }
        .navigationTitle(model.session.title)
        .navigationBarTitleDisplayMode(.inline)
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
                    in: RoundedRectangle(cornerRadius: 18)
                )
                .foregroundStyle(.white)
        }
    }

    private func assistantBubble(_ item: AATimelineItem) -> some View {
        HStack {
            RevealMessageBody(text: item.displayText)
                .padding(.horizontal, 15)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 18)
            Spacer(minLength: 24)
        }
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if !model.takeover {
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
                .padding(.horizontal, 16)
            }

            if let error = model.errorMessage {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
            }

            HStack(spacing: 10) {
                TextField(model.takeover ? "发消息…" : "开启接管后可发送消息", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                    .disabled(!model.takeover)

                Button {
                    let text = draft
                    draft = ""
                    Task { await model.send(text) }
                } label: {
                    Image(systemName: model.sending ? "hourglass" : "arrow.up.circle.fill")
                        .font(.system(size: 30))
                }
                .disabled(!model.takeover || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.sending)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(.bar)
    }
}

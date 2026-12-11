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
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(model.items) { item in
                        row(for: item)
                            .id(item.id)
                    }
                }
                .padding(16)
            }
            .onChange(of: model.items.count) { _, _ in
                if let last = model.items.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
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
            toolRow(item)
        case "system":
            if !item.displayText.isEmpty {
                Text(item.displayText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            }
        default:
            bubble(item)
        }
    }

    private func bubble(_ item: AATimelineItem) -> some View {
        HStack {
            if item.isUser { Spacer(minLength: 40) }
            Text(item.displayText)
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    item.isUser ? Color.accentColor : Color(.secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .foregroundStyle(item.isUser ? .white : .primary)
            if !item.isUser { Spacer(minLength: 40) }
        }
        .frame(maxWidth: .infinity, alignment: item.isUser ? .trailing : .leading)
    }

    private func toolRow(_ item: AATimelineItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "wrench.and.screwdriver")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(item.toolTitle ?? "工具")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.vertical, 2)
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

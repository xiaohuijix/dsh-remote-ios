import SwiftUI

struct ChatView: View {
    let session: SessionSummary
    @ObservedObject private var appModel: AppModel
    @StateObject private var model: ChatModel

    @State private var input: String = ""
    @FocusState private var inputFocused: Bool
    @State private var showError = false

    init(session: SessionSummary, appModel: AppModel) {
        self.session = session
        _appModel = ObservedObject(wrappedValue: appModel)
        _model = StateObject(wrappedValue: ChatModel(session: session, appModel: appModel))
    }

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            messages
            Divider()
            inputBar
        }
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of: model.errorMessage) { _, newValue in
            showError = newValue != nil
        }
        .alert("出错了", isPresented: $showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    // MARK: 顶部状态

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.isConnected ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Text(model.isConnected ? (model.isRunning ? "运行中" : "已连接") : "连接中…")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if model.isRunning {
                Button {
                    Task { await model.cancelTurn() }
                } label: {
                    Label("停止", systemImage: "stop.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.systemBackground))
    }

    // MARK: 消息列表

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if model.items.isEmpty && model.live.isEmpty {
                        ContentUnavailableView {
                            Label("还没有消息", systemImage: "bubble.left")
                        } description: {
                            Text("在下面输入框里发第一条消息")
                        }
                        .padding(.top, 60)
                    }

                    ForEach(model.items) { item in
                        TimelineRow(item: item)
                    }

                    if !model.live.isEmpty || model.live.isActive {
                        LiveRow(live: model.live)
                    }

                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.items.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: model.live) { _, _ in scrollToBottom(proxy) }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }

    // MARK: 输入栏

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("发消息…", text: $input, axis: .vertical)
                .focused($inputFocused)
                .lineLimit(1...6)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))

            Button {
                send()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
            }
            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func send() {
        let text = input
        input = ""
        Task { await model.send(text) }
    }
}

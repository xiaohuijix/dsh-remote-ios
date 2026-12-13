import SwiftUI

struct AAChatView: View {
    @StateObject private var model: AAChatModel
    @State private var draft = ""
    @State private var motion = AAMotionProfile(defaults: .standard)
    @State private var sendOrigin = CGPoint.zero
    @State private var attachments: [AAUpload] = []
    @FocusState private var focused: Bool
    @State private var sheet: ChatSheet?
    @State private var restoreFocus = false
    @Environment(\.colorScheme) private var scheme

    private enum ChatSheet: Identifiable {
        case models, usage, motion, detail(String)
        var id: String {
            switch self {
            case .models: return "models"
            case .usage: return "usage"
            case .motion: return "motion"
            case .detail(let key): return "detail-" + key
            }
        }
    }

    init(session: AASession) {
        _model = StateObject(wrappedValue: AAChatModel(session: session))
    }

    var body: some View {
        VStack(spacing: 0) {
            AAChatDocument(rows: model.timeline.rows, loaded: model.ready, running: model.session.isRunning || model.sending,
                           sent: model.lastSendID, origin: sendOrigin, motion: motion, onOpen: { id in
                focused = false
                sheet = .detail(id)
            }, onDismissKeyboard: { focused = false })
            .overlay {
                if !model.ready && model.loading {
                    ProgressView()
                } else if !model.ready {
                    Button("重新加载") { Task { await model.start() } }
                } else if model.timeline.rows.isEmpty && !model.session.isRunning {
                    Text("想先聊点什么？")
                        .font(.custom("AnthropicSerifWebVariable-TextRegular", size: 24, relativeTo: .title2))
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
            }

            if !model.takeover {
                HStack(spacing: 7) {
                    Image(systemName: "eye")
                    Text("只读模式")
                    Spacer()
                    Button("开启接管") { Task { await model.enableTakeover() } }
                        .buttonStyle(.bordered).controlSize(.small)
                }
                .foregroundStyle(.secondary)
                .font(.footnote)
                .padding(.horizontal, 20).padding(.bottom, 6)
            }
            if let error = model.errorMessage {
                HStack {
                    Text(error).lineLimit(3)
                    Spacer()
                    Button { model.errorMessage = nil } label: { Image(systemName: "xmark.circle.fill") }
                }
                .font(.footnote).foregroundStyle(.red).padding(.horizontal, 18).padding(.bottom, 8)
            }
            AAChatComposer(draft: $draft, files: $attachments, focused: $focused,
                           runtime: model.runtime, motion: motion, canSend: model.canSend, onSend: send,
                           showModels: { present(.models) }, showUsage: { present(.usage) })
        }
        .coordinateSpace(name: "AAChatSurface")
        .background((scheme == .dark ? Color(white: 0.08) : Color.white).ignoresSafeArea())
        .navigationTitle(model.session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { present(.motion) } label: {
                    Label("动效调节", systemImage: "slider.horizontal.3")
                }
            }
            if model.session.isRunning {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await model.interrupt() } } label: { Label("打断", systemImage: "stop.circle") }
                }
            }
        }
        .task { await model.start() }
        .onDisappear { model.stop() }
        .sheet(item: $sheet, onDismiss: {
            motion = AAMotionProfile(defaults: .standard)
            if restoreFocus { focused = true; restoreFocus = false }
        }) { page in
            switch page {
            case .motion:
                AAMotionSettings()
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            case .models:
                AAModelPicker(model: model)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            case .usage:
                AAUsageSheet(runtime: model.runtime)
                    .presentationDetents([.height(270), .medium])
                    .presentationDragIndicator(.visible)
            case .detail(let id):
                let row = model.timeline.rows.first { $0.id == id }
                NavigationStack {
                    Group {
                        if let row {
                            AAChatDocument(rows: [row], detail: true)
                        } else {
                            Text("该条记录已更新").foregroundStyle(.secondary)
                        }
                    }
                    .navigationTitle(row?.item.toolTitle ?? "思考")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { sheet = nil } label: { Image(systemName: "xmark") }
                                .accessibilityLabel("关闭")
                        }
                        if let row {
                            ToolbarItem(placement: .primaryAction) {
                                Button {
                                    UIPasteboard.general.string = row.item.type == "tool"
                                        ? row.item.content?.displayText : row.item.displayText
                                } label: { Label("复制", systemImage: "doc.on.doc") }
                            }
                        }
                    }
                }
                .presentationDetents([.fraction(0.55), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(30)
            }
        }
    }

    private func present(_ page: ChatSheet) {
        restoreFocus = focused
        focused = false
        sheet = page
    }

    private func send(from point: CGPoint) {
        let text = draft
        let files = attachments
        guard model.canSend, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty else { return }
        sendOrigin = point
        model.send(text, files: files) {
            draft = draft.isEmpty ? text : text + "\n" + draft
            attachments.insert(contentsOf: files, at: 0)
        }
        draft = ""
        attachments = []
        focused = false
    }
}

private struct AAModelPicker: View {
    @ObservedObject var model: AAChatModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var effort: String?

    private var active: AAModelOption? {
        model.runtime.options.first { $0.id == selected } ?? model.runtime.current
    }

    private var choice: String? {
        guard let active else { return nil }
        if let effort { return effort }
        if let current = model.runtime.selected, active.matches(current) { return current }
        return active.id
    }

    private var writable: Bool {
        model.takeover && !model.session.isRunning && !model.sending && model.runtime.canConfigure
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.runtime.options) { option in
                        Button {
                            selected = option.id
                            effort = option.efforts.first { $0.enabled && $0.label == model.runtime.effort }?.selection
                                ?? option.id
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(option.name).font(.body.weight(.medium))
                                    if let provider = option.provider {
                                        Text(provider).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if active?.id == option.id {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!option.enabled || !writable || model.changingModel)
                    }
                    if model.runtime.options.isEmpty {
                        Text("DSH 尚未返回可选模型").foregroundStyle(.secondary)
                        Button("重新加载") { Task { await model.loadSnapshot() } }
                    }
                } footer: {
                    if !writable {
                        Text(!model.takeover ? "开启接管后可以切换模型" :
                                model.session.isRunning ? "本轮结束后可以切换模型" : "当前会话暂不支持切换")
                    }
                }
                if let active, !active.efforts.isEmpty {
                    Section {
                        Picker("思考强度", selection: Binding(
                            get: { choice ?? active.id }, set: { effort = $0 }
                        )) {
                            Text("默认").tag(active.id)
                            ForEach(active.efforts) { option in
                                Text(option.label).tag(option.selection).disabled(!option.enabled)
                            }
                        }
                        .pickerStyle(.navigationLink)
                        .disabled(!writable || model.changingModel)
                    }
                }
                if let error = model.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
            .navigationTitle("模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("取消")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.changingModel { ProgressView() }
                    else {
                        Button("完成") {
                            guard let choice else { return }
                            if choice == model.runtime.selected { dismiss(); return }
                            Task { if await model.choose(choice) { dismiss() } }
                        }
                        .disabled(!writable || choice == nil || active?.enabled != true)
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.changingModel)
    }
}

private struct AAUsageSheet: View {
    let runtime: AARuntime
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("会话用量").font(.headline)
            LabeledContent("上下文占用", value: (runtime.context?.formatted() ?? "—") + " / " + (runtime.capacity?.formatted() ?? "—"))
            if let fraction = runtime.fraction { ProgressView(value: min(1, max(0, fraction))) }
            LabeledContent("累计消耗", value: (runtime.total?.formatted() ?? "—") + " tokens")
            Text(runtime.total == nil || runtime.fraction == nil
                 ? "— 表示电脑端尚未同步该项用量。"
                 : "上下文按 DSH 当前窗口计算。累计消耗包含输入、输出以及缓存读写。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .padding(24)
    }
}

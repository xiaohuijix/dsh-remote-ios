import SwiftUI

struct AAChatView: View {
    @StateObject private var model: AAChatModel
    @State private var draft = ""
    @State private var motion = AAMotionPreferences.shared.profile
    @State private var sendOrigin = CGPoint.zero
    @State private var attachments: [AAUpload] = []
    @FocusState private var focused: Bool
    @State private var keyboardVisible = false
    @State private var sheet: ChatSheet?
    @State private var restoreFocus = false
    @State private var composerHeight: CGFloat = 67
    @State private var jumpRequest = 0
    @State private var showsJump = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        GeometryReader { viewport in
            // Extend only the document under the bars. Keep the keyboard's
            // safe area and the composer's own touch coordinates intact.
            let top = viewport.safeAreaInsets.top
            let home = viewport.safeAreaInsets.bottom
            let bottom = home > 64 ? CGFloat.zero : home
            timeline(top: top, bottom: bottom + composerHeight)
                .padding(.top, -top)
                .padding(.bottom, -bottom)
                .frame(width: viewport.size.width, height: viewport.size.height)
                .overlay(alignment: .bottom) {
                    floatingControls(width: viewport.size.width)
                        .padding(.horizontal, 16)
                        .padding(.bottom, composerHeight + 12)
                }
                .overlay(alignment: .bottom) {
                    inputArea
                        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                            if $0 != composerHeight { composerHeight = $0 }
                        }
                }
        }
        .coordinateSpace(name: "AAChatSurface")
        .background((scheme == .dark ? Color(white: 0.08) : Color.white).ignoresSafeArea())
        .toolbarBackground(.hidden, for: .navigationBar)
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
        .task {
            motion = AAMotionPreferences.shared.profile
            await model.start()
        }
        .task(id: needsSendRefresh) {
            // Reconcile a missed completion or takeover event once per blocked draft.
            guard needsSendRefresh else { return }
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            if needsSendRefresh { await model.recheckSendStatus() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .onDisappear { model.stop() }
        .sheet(item: $sheet, onDismiss: {
            motion = AAMotionPreferences.shared.profile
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
                AAUsageSheet(model: model)
                    .presentationDetents([.height(330), .medium])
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

    private func timeline(top: CGFloat, bottom: CGFloat) -> some View {
        AAChatDocument(rows: model.timeline.rows, loaded: model.ready, running: model.session.isRunning || model.sending,
                       sent: model.lastSendID, origin: CGPoint(x: sendOrigin.x, y: sendOrigin.y + top),
                       motion: motion, topInset: top, bottomInset: bottom,
                       jumpRequest: jumpRequest, onOpen: { id in
            focused = false
            sheet = .detail(id)
        }, onDismissKeyboard: { focused = false }, onJumpVisibility: { visible in
            if showsJump != visible { showsJump = visible }
        })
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
    }

    private func floatingControls(width: CGFloat) -> some View {
        let keyboard = focused && keyboardVisible
        return ZStack(alignment: .trailing) {
            if model.ready && showsJump {
                floatingButton("arrow.down", "回到最新消息", diameter: keyboard ? 34 : 40) {
                    jumpRequest += 1
                }
                .offset(x: keyboard ? 38 - width / 2 : 0)
                .transition(.opacity)
            }
            if keyboard {
                floatingButton("keyboard.chevron.compact.down", "收起键盘", diameter: 40) {
                    focused = false
                }
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.27), value: keyboard)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: showsJump)
    }

    private func floatingButton(_ systemName: String, _ label: String, diameter: CGFloat,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: diameter * 0.4, weight: .semibold))
                .frame(width: diameter, height: diameter)
                .modifier(FloatingGlassCapsule())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var inputArea: some View {
        VStack(spacing: 0) {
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
                           runtime: model.runtime, motion: motion, canSend: model.canSend, readOnly: !model.takeover, onSend: send,
                           showModels: { present(.models) }, showUsage: { present(.usage) })
        }
    }

    private var needsSendRefresh: Bool {
        model.ready && !model.sending && !model.changingModel &&
            (model.session.isRunning || !model.takeover) && (!draft.isEmpty || !attachments.isEmpty)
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
    @ObservedObject var model: AAChatModel
    private var runtime: AARuntime { model.runtime }
    @State private var refreshing = false
    @State private var failed = false
    private var usageExplanation: String {
        if runtime.total == nil || runtime.context == nil {
            return "尚未收到完整用量。请确认电脑端 AA 插件已启用用量转发，重启 DSH，完成一次模型请求后刷新。"
        }
        let context = runtime.usesMeasuredContext
            ? "取自最近一条回复，显示该次请求实际使用的输入上下文。"
            : "上下文按 DSH 当前窗口计算。"
        let missing = runtime.capacity == nil ? "模型尚未报告窗口容量。" : ""
        return context + missing + "累计消耗包含未缓存输入、输出和缓存读写。"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("会话用量").font(.headline)
                    Spacer()
                    Button {
                        Task {
                            refreshing = true
                            failed = !(await model.refreshUsage())
                            refreshing = false
                        }
                    } label: {
                        if refreshing { ProgressView() }
                        else { Label("刷新", systemImage: "arrow.clockwise") }
                    }
                    .disabled(refreshing)
                    .font(.subheadline)
                }
                LabeledContent("上下文占用", value: (runtime.context?.formatted() ?? "—") + " / " + (runtime.capacity?.formatted() ?? "—"))
                if let fraction = runtime.fraction {
                    ProgressView(value: min(1, max(0, fraction)))
                        .accessibilityLabel("上下文占比")
                }
                LabeledContent("累计消耗", value: (runtime.total?.formatted() ?? "—") + " tokens")
                if failed {
                    Text("刷新失败，请检查 AA 连接后重试。").font(.footnote).foregroundStyle(.red)
                }
                Text(usageExplanation)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .padding(24)
        }
    }
}


/// iOS 26 原生液态玻璃；低版本退回带高光的毛玻璃圆。
private struct FloatingGlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            content
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        }
    }
}

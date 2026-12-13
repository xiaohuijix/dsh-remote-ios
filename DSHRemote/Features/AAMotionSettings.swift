import SwiftUI

/// The preview uses a private sample draft and a separate offline document.
/// No model or service is connected to this sheet.
struct AAMotionSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.verticalSizeClass) private var verticalSize
    @ObservedObject private var preferences = AAMotionPreferences.shared
    private var profile: AAMotionProfile {
        get { preferences.profile }
        nonmutating set { preferences.profile = newValue }
    }
    @State private var group = AAMotionGroup.reply
    @State private var field = AAMotionField.lineRise
    @State private var playing = PreviewRequest(profile: AAMotionPreferences.shared.profile,
                                                field: .lineRise, replay: 0)
    @State private var replay = 0
    @State private var revision = 0
    @State private var copied = false
    @State private var sample = ""
    @State private var expanded = false
    @FocusState private var previewFocus: Bool

    private struct PreviewRequest: Equatable {
        let profile: AAMotionProfile
        let field: AAMotionField
        let replay: Int
    }

    private var request: PreviewRequest {
        PreviewRequest(profile: profile, field: field, replay: replay)
    }

    var body: some View {
        NavigationStack {
            Group {
                if verticalSize == .compact {
                    HStack(spacing: 0) {
                        preview.padding(.horizontal, 12)
                        controls
                    }
                } else {
                    VStack(spacing: 0) {
                        preview.padding(.horizontal, 16).padding(.bottom, 12)
                        controls
                    }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("动效调节")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { resetMenu }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    UIPasteboard.general.string = profile.parameterText
                    copied = true
                } label: {
                    Label(copied ? "已复制全部参数" : "复制全部参数",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(scheme == .dark ? Color.white : Color.black)
                .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                .padding(.horizontal, 18).padding(.vertical, 8)
                .background(.bar)
            }
        }
        .onChange(of: group) { _, choice in field = choice.fields[0] }
        .onChange(of: profile) { _, _ in copied = false }
        .task(id: request) {
            guard request != playing else { return }
            do {
                // Coalesce slider ticks. Resume from the chosen scene on release.
                try await Task.sleep(for: .milliseconds(110))
                playing = request
                revision += 1
                if field.preview == "composer" {
                    try await previewInput()
                }
            } catch { /* Superseded by a more recent adjustment. */ }
        }
    }

    private var preview: some View {
        VStack(spacing: 0) {
            HStack {
                Text("预览 · " + field.spec.title)
                    .font(.footnote.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button { replay += 1 } label: {
                    Label("重播", systemImage: "arrow.clockwise")
                        .font(.footnote.weight(.medium)).frame(minHeight: 38)
                }
            }
            .padding(.horizontal, 14)
            Group {
                if group == .composer {
                    AAChatComposer(draft: $sample, files: .constant([]), focused: $previewFocus,
                                   runtime: AARuntime(), motion: playing.profile, previewExpanded: expanded,
                                   canSend: true, onSend: { _ in }, showModels: {}, showUsage: {})
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 8)
                } else {
                    AAChatDocument(rows: [], motion: playing.profile, preview: playing.field.preview, replay: revision)
                }
            }
            .frame(height: verticalSize == .compact ? 145 : 182)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var controls: some View {
        VStack(spacing: 0) {
            Picker("动效类别", selection: $group) {
                ForEach(AAMotionGroup.allCases) { item in Text(item.rawValue).tag(item) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if reduceMotion {
                        Label("系统已开启「减弱动态效果」，部分动画会跳过。", systemImage: "figure.walk.motion")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if group == .send || group == .reply {
                        Text(group == .reply
                             ? "文字回弹只调落回原位的速度。段落停顿设为 0 ms 时，按行间隔连续出现。"
                             : "上滑和回弹可以分开调。回弹毫秒数越大，落回原位越慢。")
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    slider(.speed)
                        .padding(15)
                        .background(.background, in: RoundedRectangle(cornerRadius: 19))
                    VStack(spacing: 10) {
                        ForEach(group.fields) { item in
                            if item != group.fields.first { Divider() }
                            slider(item)
                        }
                    }
                    .padding(15)
                    .background(.background, in: RoundedRectangle(cornerRadius: 19))
                    Text("各项为基础毫秒数，向右调会更慢。整体速度同时作用于所有项目。设置自动保存，预览不会发送消息。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .id(group)
        }
    }

    private func slider(_ item: AAMotionField) -> some View {
        let spec = item.spec
        let amount = Binding<Double>(
            get: { Double(profile[item]) },
            set: { value in
                if item != .speed { field = item }
                profile[item] = Int(value.rounded())
            }
        )
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    if item != .speed { field = item }
                    replay += 1
                } label: {
                    Text(spec.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(item == field ? Color.accentColor : .primary)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                if item == .speed {
                    Text(profile.speedText).font(.subheadline.weight(.semibold)).monospacedDigit()
                } else {
                    Text("\(profile[item]) ms").font(.subheadline.weight(.semibold)).monospacedDigit()
                }
            }
            HStack(spacing: 10) {
                adjustButton(item, -1)
                Slider(value: amount, in: Double(spec.range.lowerBound)...Double(spec.range.upperBound),
                       step: Double(spec.step))
                    .accessibilityLabel(spec.title)
                    .accessibilityValue(item == .speed ? profile.speedText : "\(profile[item]) 毫秒")
                adjustButton(item, 1)
            }
            if item == .speed {
                HStack {
                    Text("慢  0.25×")
                    Spacer()
                    Button("原速 1×") { profile[.speed] = 100 }
                    Spacer()
                    Text("快  2×")
                }.font(.caption).foregroundStyle(.secondary)
            } else {
                Text("实际约 \(Int(profile.milliseconds(item).rounded())) ms")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func adjustButton(_ item: AAMotionField, _ direction: Int) -> some View {
        let spec = item.spec
        return Button {
            if item != .speed { field = item }
            profile[item] += direction * spec.step
        } label: {
            Image(systemName: direction < 0 ? "minus" : "plus")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 34, height: 34)
                .background(.quaternary, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(profile[item] == (direction < 0 ? spec.range.lowerBound : spec.range.upperBound))
        .accessibilityLabel((direction < 0 ? "减少" : "增加") + spec.title)
    }

    private var resetMenu: some View {
        Menu {
            Button("重置当前分组") { profile.reset(group) }
            Button("恢复推荐参数（0.90×）") { profile = AAMotionProfile() }
            Button("恢复 0.8.4 默认参数（0.75×）") { profile = .previous }
            Button("恢复 0.8.1 时长参数") {
                var original = AAMotionProfile.previous
                original[.speed] = 100
                profile = original
            }
        } label: { Text("重置") }
    }

    @MainActor private func previewInput() async throws {
        let closing = field == .close
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            expanded = closing || field == .sendButton
            sample = field == .sendButton ? "" : "嗨，今天有什么计划？"
        }
        try await Task.sleep(for: .milliseconds(230))
        if field == .sendButton { sample = "嗨，今天有什么计划？" }
        else { expanded = !closing }
    }
}

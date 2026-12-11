import SwiftUI
import PhotosUI
import UIKit

/// Claude 风格的输入区：大圆角卡片、左侧附件、模型胶囊、右上发送按钮。
/// 展开时卡片变高，发送按钮保持在右上角不动；底部显示上下文占用。
struct AAChatComposer: View {
    @Binding var draft: String
    @Binding var attachments: [AAChatAttachment]
    var contextUsage: AAChatContextUsage?
    var isSending: Bool
    var canSend: Bool
    var onSend: () -> Void

    @State private var expanded = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @FocusState private var focused: Bool

    private var hasText: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 附件预览
            if !attachments.isEmpty {
                attachmentStrip
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            }

            // 输入行
            HStack(alignment: .top, spacing: 10) {
                TextField("向 DSH 提问", text: $draft, axis: .vertical)
                    .focused($focused)
                    .lineLimit(expanded ? 3...10 : 1...3)
                    .font(.body)
                    .padding(.top, 1)

                sendButton
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            // 工具栏：附件 + 模型 + 上下文占用
            HStack(spacing: 10) {
                PhotosPicker(
                    selection: $pickerItems,
                    maxSelectionCount: 4,
                    matching: .any(of: [.images, .videos])
                ) {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 34, height: 34)
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)

                modelChip

                Spacer(minLength: 0)

                if let contextUsage {
                    contextBadge(contextUsage)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(.ultraThinMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        .onChange(of: focused) { _, isFocused in
            withAnimation(.snappy(duration: 0.22)) {
                expanded = isFocused
            }
        }
        .onChange(of: pickerItems) { _, items in
            Task { await loadPicked(items) }
        }
    }

    // MARK: - 发送按钮

    private var sendButton: some View {
        Button(action: onSend) {
            ZStack {
                if isSending {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(hasText ? Color.white : Color(.systemGray3))
                }
            }
            .frame(width: 34, height: 34)
            .background(
                Circle().fill(hasText ? Color.black : Color(.systemGray6))
            )
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .animation(.snappy(duration: 0.16), value: hasText)
    }

    // MARK: - 模型胶囊

    private var modelChip: some View {
        HStack(spacing: 5) {
            Text("DSH")
                .font(.subheadline.weight(.medium))
            Text("完全权限")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.5), in: Capsule())
    }

    // MARK: - 上下文占用

    private func contextBadge(_ usage: AAChatContextUsage) -> some View {
        let ratio = min(max(usage.ratio, 0), 1)
        return HStack(spacing: 5) {
            ZStack {
                Circle()
                    .stroke(.quaternary, lineWidth: 2.4)
                Circle()
                    .trim(from: 0, to: ratio)
                    .stroke(
                        ratio > 0.8 ? Color.red : Color.accentColor,
                        style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 13, height: 13)

            Text(usage.label)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 附件条

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    attachmentTile(attachment)
                }
            }
        }
    }

    private func attachmentTile(_ attachment: AAChatAttachment) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image = attachment.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "doc")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.quaternary.opacity(0.4))
                }
            }
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                attachments.removeAll { $0.id == attachment.id }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(.black.opacity(0.7), in: Circle())
            }
            .buttonStyle(.plain)
            .offset(x: 5, y: -5)
        }
        .padding(.top, 4)
        .padding(.trailing, 4)
    }

    // MARK: - 载入相册选择

    private func loadPicked(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                let attachment = AAChatAttachment(image: image)
                await MainActor.run {
                    attachments.append(attachment)
                }
            }
        }
        await MainActor.run {
            pickerItems = []
        }
    }
}

// MARK: - 数据类型

struct AAChatAttachment: Identifiable, Equatable {
    let id = UUID()
    let image: UIImage?
    let filename: String?

    init(image: UIImage) {
        self.image = image
        self.filename = nil
    }

    static func == (lhs: AAChatAttachment, rhs: AAChatAttachment) -> Bool {
        lhs.id == rhs.id
    }
}

struct AAChatContextUsage: Equatable {
    /// 0...1
    let ratio: Double
    /// 例如 "72% · 128k"
    let label: String
}

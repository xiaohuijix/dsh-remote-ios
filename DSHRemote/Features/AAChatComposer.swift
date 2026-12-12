import SwiftUI
import PhotosUI
import UIKit

/// Claude 风格输入区。
/// 折叠：单行 + 发送按钮；聚焦展开：多行 + 附件/模型/上下文。
struct AAChatComposer: View {
    @Binding var draft: String
    @Binding var attachments: [AAChatAttachment]
    var modelLabel: String
    var effortLabel: String
    var permissionLabel: String
    var tokenCount: Int?
    var isSending: Bool
    var canSend: Bool
    var onSend: () -> Void
    var onPickPhoto: () -> Void

    @State private var expanded = false
    @State private var showPlusMenu = false
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false
    @State private var showCamera = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @FocusState private var focused: Bool

    private var hasText: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !attachments.isEmpty {
                attachmentStrip
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }

            // 输入行：发送按钮始终在右上
            HStack(alignment: .top, spacing: 10) {
                TextField("向 DSH 提问", text: $draft, axis: .vertical)
                    .focused($focused)
                    .lineLimit(expanded ? 2...8 : 1...1)
                    .font(.body)
                    .padding(.top, 1)

                sendButton
            }
            .padding(.horizontal, 16)
            .padding(.top, 13)
            .padding(.bottom, expanded ? 10 : 13)

            // 展开时才出现的工具栏
            if expanded {
                HStack(spacing: 10) {
                    plusButton
                    modelChip
                    Spacer(minLength: 0)
                    if let tokenCount {
                        tokenBadge(tokenCount)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 11)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(.regularMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
        .onChange(of: focused) { _, isFocused in
            withAnimation(.snappy(duration: 0.26, extraBounce: 0.04)) {
                expanded = isFocused
            }
        }
        .onChange(of: pickerItems) { _, items in
            Task { await loadPicked(items) }
        }
        .confirmationDialog("添加内容", isPresented: $showPlusMenu, titleVisibility: .hidden) {
            Button("拍照") { showCamera = true }
            Button("照片") { showPhotoPicker = true }
            Button("文件") { showFilePicker = true }
            Button("取消", role: .cancel) {}
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $pickerItems, maxSelectionCount: 4)
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case let .success(urls) = result {
                for url in urls {
                    if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                        attachments.append(AAChatAttachment(image: image))
                    }
                }
            }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { image in
                attachments.append(AAChatAttachment(image: image))
            }
        }
    }

    // MARK: - 发送按钮

    private var sendButton: some View {
        Button(action: onSend) {
            ZStack {
                if isSending {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(hasText ? Color.white : Color(.systemGray3))
                }
            }
            .frame(width: 34, height: 34)
            .background(Circle().fill(hasText ? Color.black : Color(.systemGray5)))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .animation(.snappy(duration: 0.16), value: hasText)
    }

    // MARK: - 加号

    private var plusButton: some View {
        Button {
            showPlusMenu = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 34, height: 34)
                .background(.quaternary.opacity(0.4), in: Circle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 模型胶囊

    private var modelChip: some View {
        HStack(spacing: 5) {
            Text(modelLabel)
                .font(.subheadline.weight(.medium))
            Text("·")
                .foregroundStyle(.tertiary)
            Text(effortLabel)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("·")
                .foregroundStyle(.tertiary)
            Text(permissionLabel)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.45), in: Capsule())
    }

    // MARK: - token 数

    private func tokenBadge(_ count: Int) -> some View {
        Text(formatTokens(count))
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.quaternary.opacity(0.3), in: Capsule())
    }

    private func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM tok", Double(count) / 1_000_000)
        }
        if count >= 1_000 {
            return String(format: "%.1fk tok", Double(count) / 1_000)
        }
        return "\(count) tok"
    }

    // MARK: - 附件

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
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
                        .frame(width: 52, height: 52)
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
            }
        }
    }

    private func loadPicked(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                await MainActor.run { attachments.append(AAChatAttachment(image: image)) }
            }
        }
        await MainActor.run { pickerItems = [] }
    }
}

// MARK: - 相机

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onImage: onImage, dismiss: { dismiss() })
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage) -> Void
        let dismiss: () -> Void

        init(onImage: @escaping (UIImage) -> Void, dismiss: @escaping () -> Void) {
            self.onImage = onImage
            self.dismiss = dismiss
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                onImage(image)
            }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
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

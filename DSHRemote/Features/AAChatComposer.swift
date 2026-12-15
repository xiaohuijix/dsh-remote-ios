import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct AAChatComposer: View {
    @Binding var draft: String
    @Binding var files: [AAUpload]
    let focused: FocusState<Bool>.Binding
    let runtime: AARuntime
    let motion: AAMotionProfile
    var previewExpanded: Bool? = nil
    let canSend: Bool
    var readOnly = false
    let onSend: (CGPoint) -> Void
    @State private var origin = DraftOrigin()
    let showModels: () -> Void
    let showUsage: () -> Void

    @State private var showPhotoPicker = false
    @State private var showFilePicker = false
    @State private var showCamera = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var fileError: String?
    @State private var loadingFiles = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var expanded: Bool { previewExpanded ?? (focused.wrappedValue || !files.isEmpty) }
    private var sendState: AASendState {
        AASendState(text: draft, hasFiles: !files.isEmpty, loadingFiles: loadingFiles,
                    canSend: canSend, readOnly: readOnly)
    }
    private var capsule: RoundedRectangle {
        RoundedRectangle(cornerRadius: expanded ? 25 : 29, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !files.isEmpty { attachmentStrip }
            HStack(alignment: .top, spacing: 6) {
                TextField("向 DSH 提问", text: $draft, axis: .vertical)
                    .font(.body)
                    .focused(focused)
                    .textFieldStyle(.plain)
                    .lineLimit(expanded ? 1...7 : 1...1)
                    .onGeometryChange(for: CGRect.self) { geometry in
                        geometry.frame(in: .named("AAChatSurface"))
                    } action: { rect in
                        // Updating this reference must not invalidate the timeline on each keyboard frame.
                        origin.point = CGPoint(x: rect.minX, y: rect.midY)
                    }
                    .padding(.vertical, 10)
                    .padding(.leading, expanded ? 9 : 46)
                    .frame(minHeight: 44, alignment: .leading)
                sendButton
            }
            // Always mounted, with both painting and input gated by expansion.
            HStack(spacing: 6) {
                modelButton.layoutPriority(0)
                Spacer(minLength: 0)
                usageButton.layoutPriority(1)
            }
            .frame(minHeight: 44)
            .padding(.leading, 46)
            .padding(.trailing, 6)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(ToolbarReveal(progress: expanded ? 1 : 0))
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)
        }
        .overlay(alignment: .bottomLeading) { plus }
        .padding(.vertical, expanded ? 6 : 7)
        .padding(.horizontal, 7)
        .background {
            // Fill the gaps around the field without taking taps from the controls.
            Color.clear.contentShape(capsule).onTapGesture { focused.wrappedValue = true }
        }
        .modifier(ComposerSurface(shape: capsule))
        .contentShape(capsule)
        .padding(.horizontal, expanded ? 8 : 15)
        .padding(.bottom, expanded ? 5 : 9)
        .animation(reduceMotion ? nil : .spring(duration: motion.seconds(expanded ? .open : .close),
                                              bounce: expanded ? 0.17 : 0.12, blendDuration: 0.1 / motion.speed), value: expanded)
        .photosPicker(isPresented: $showPhotoPicker, selection: $pickerItems, maxSelectionCount: 4, matching: .images)
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            loadingFiles = true
            Task {
                defer { pickerItems = []; loadingFiles = false }
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        addPhoto(image)
                    } else { fileError = "无法读取照片" }
                }
            }
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case let .success(urls) = result else { return }
            loadingFiles = true
            Task {
                defer { loadingFiles = false }
                for url in urls {
                    do {
                        let file = try await Self.readFile(url)
                        files.append(file)
                    } catch { fileError = error.localizedDescription }
                }
            }
        }
        .sheet(isPresented: $showCamera) { CameraPicker(onImage: addPhoto) }
        .alert("附件", isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
            Button("好") {}
        } message: { Text(fileError ?? "") }
    }

    private var sendButton: some View {
        let state = sendState
        let light = scheme == .light
        // Draw an explicit foreground and fill. A semantic primary color
        // inside glass can inherit vibrancy from the surrounding material.
        let fill = state == .empty ? Color(uiColor: .systemGray3) : (light ? Color.black : Color.white)
        let ink = state == .empty || light ? Color.white : Color.black
        return Button {
            guard sendState == .ready else { return }
            onSend(origin.point)
        } label: {
            ZStack {
                Capsule().fill(fill).frame(width: 44, height: 36)
                Image(systemName: state.icon)
                    .font(.system(size: state == .waiting || state == .readOnly ? 15 : 20, weight: .semibold))
                    .foregroundStyle(ink)
            }
            .frame(width: 46, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ComposerSendStyle())
        .disabled(state != .ready)
        .allowsHitTesting(state == .ready)
        .accessibilityLabel(state.label)
        .animation(reduceMotion ? nil : .easeOut(duration: motion.seconds(.sendButton)), value: state)
    }

    private var plus: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("拍照", systemImage: "camera") { showCamera = true }
            }
            Button("照片", systemImage: "photo") { showPhotoPicker = true }
            Button("文件", systemImage: "folder") { showFilePicker = true }
        } label: {
            ZStack {
                Circle().fill(Color.primary.opacity(expanded ? 0.052 : 0)).frame(width: 36, height: 36)
                if loadingFiles { ProgressView() }
                else { Image(systemName: "plus").font(.system(size: 20, weight: .regular)) }
            }
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .accessibilityLabel("添加附件")
        .disabled(loadingFiles)
    }

    private var modelButton: some View {
        Button(action: showModels) {
            HStack(spacing: 5) {
                Text(runtime.title).fontWeight(.medium).truncationMode(.middle)
                if let effort = runtime.effort {
                    Text(effort).foregroundStyle(.secondary).layoutPriority(1)
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .lineLimit(1)
            .minimumScaleFactor(0.78)
            .padding(.horizontal, 12).frame(minHeight: 36)
            .background(Color.primary.opacity(0.052), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint("选择模型和思考强度")
    }

    private var usageButton: some View {
        Button(action: showUsage) {
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 4) {
                    ZStack {
                        Circle().stroke(Color.secondary.opacity(0.23), lineWidth: 1.6)
                        Circle().trim(from: 0, to: CGFloat(max(0, min(1, runtime.fraction ?? 0))))
                            .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }.frame(width: 10, height: 10)
                    Text(runtime.fraction?.formatted(.percent.precision(.fractionLength(0)))
                         ?? runtime.context?.formatted(.number.notation(.compactName)) ?? "—")
                }
                Text("共 " + (runtime.total.map { $0.formatted(.number.notation(.compactName).precision(.fractionLength(0...1))) } ?? "—") + " tok")
            }
            .font(.caption2.monospacedDigit()).lineLimit(1)
            .foregroundStyle(.secondary).frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("上下文占用与总用量")
        .accessibilityHint("查看用量明细")
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(files) { file in
                    HStack(spacing: 6) {
                        if file.mime.hasPrefix("image/"), let image = UIImage(data: file.data) {
                            Image(uiImage: image).resizable().scaledToFill().frame(width: 46, height: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        } else {
                            Label(file.name, systemImage: "doc").font(.caption).lineLimit(1).frame(maxWidth: 130)
                        }
                        Button { files.removeAll { $0.id == file.id } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.accessibilityLabel("移除附件")
                    }
                    .padding(5).background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                }
            }.padding(6)
        }
    }

    private func addPhoto(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.88) else { fileError = "无法处理照片"; return }
        files.append(AAUpload(name: "照片-\(files.count + 1).jpg", mime: "image/jpeg", data: data))
    }

    private static func readFile(_ url: URL) async throws -> AAUpload {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
        return AAUpload(name: url.lastPathComponent, mime: type ?? "application/octet-stream",
                        data: try Data(contentsOf: url, options: .mappedIfSafe))
    }
}

private final class DraftOrigin {
    var point = CGPoint.zero
}

/// Let the input row move first. The footer only becomes visible inside the
/// space already opened for it, including when focus reverses mid-transition.
private struct ToolbarReveal: AnimatableModifier {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = min(1, max(0, progress))
        let fade = max(0, (p - 0.34) / 0.66)
        content
            .offset(y: (1 - p) * 9)
            .opacity(Double(fade * fade * (3 - 2 * fade)))
            .frame(height: 44 * p, alignment: .bottom)
            .clipped()
    }
}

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

/// One continuous glass surface for the input, both toolbar states and attachments.
private struct ComposerSurface: ViewModifier {
    let shape: RoundedRectangle
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(uiColor: .secondarySystemBackground), in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.75) }
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.thinMaterial, in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75) }
                .shadow(color: .black.opacity(0.06), radius: 9, y: 3)
        }
    }
}

private struct ComposerSendStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.76 : 1)
    }
}

import SwiftUI

/// 首次进入时的配对页：填写主机、端口与固定口令。
struct PairingView: View {
    @EnvironmentObject private var appModel: AppModel

    @State private var host: String = ""
    @State private var port: String = "3080"
    @State private var pairPort: String = ""
    @State private var code: String = ""
    @State private var showAdvanced = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header

                    VStack(spacing: 14) {
                        field(title: "主机地址", prompt: "192.168.1.20 或 Tailscale IP", text: $host)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        field(title: "固定口令", prompt: "在电脑上运行配对工具时设置", text: $code, secure: true)

                        DisclosureGroup("高级", isExpanded: $showAdvanced) {
                            VStack(spacing: 14) {
                                field(title: "DSH 端口", prompt: "3080", text: $port)
                                    .keyboardType(.numberPad)
                                field(title: "配对服务端口", prompt: "留空则与 DSH 端口相同", text: $pairPort)
                                    .keyboardType(.numberPad)
                            }
                            .padding(.top, 12)
                        }
                        .tint(.secondary)
                    }

                    if let error = appModel.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    Button {
                        Task { await connect() }
                    } label: {
                        HStack {
                            if appModel.isLoading { ProgressView().tint(.white) }
                            Text(appModel.isLoading ? "连接中…" : "连接")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(appModel.isLoading || host.isEmpty)

                    usageNotes
                }
                .padding(20)
            }
            .navigationTitle("DSH Remote")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("连接你的 DeepSeek Harness")
                .font(.title2.bold())
            Text("在电脑上运行 `dsh-bridge`，用固定口令换一个长期有效的会话。之后发消息、看思考过程和命令输出都在手机上完成。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var usageNotes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("电脑端准备")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            codeLine("node Tools/dsh-bridge.mjs --code 你的口令")
            Text("它会自动找到本机 DSH 并在 3080 端口监听；局域网或 Tailscale 内可达即可。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func codeLine(_ text: String) -> some View {
        Text(text)
            .font(.system(.caption, design: .monospaced))
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func field(title: String, prompt: String, text: Binding<String>, secure: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Group {
                if secure {
                    SecureField(prompt, text: text)
                } else {
                    TextField(prompt, text: text)
                }
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func connect() async {
        guard let portValue = Int(port) else {
            appModel.errorMessage = "端口必须是数字"
            return
        }
        let pairPortValue = Int(pairPort) ?? 0
        _ = await appModel.connect(host: host, port: portValue, pairPort: pairPortValue, code: code)
    }
}

import SwiftUI

struct SessionListView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var showSettings = false
    @State private var creating = false

    var body: some View {
        NavigationStack {
            List {
                if appModel.sessions.isEmpty && !appModel.isLoading {
                    ContentUnavailableView {
                        Label("没有会话", systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text("点右上角 + 新建一个会话")
                    }
                }

                ForEach(appModel.sessions) { session in
                    NavigationLink {
                        ChatView(session: session, appModel: appModel)
                    } label: {
                        SessionRow(session: session)
                    }
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .refreshable { await appModel.refreshSessions() }
            .navigationTitle("会话")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await createSession() }
                    } label: {
                        if creating {
                            ProgressView()
                        } else {
                            Image(systemName: "plus")
                        }
                    }
                    .disabled(creating)
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .overlay { if appModel.isLoading { ProgressView() } }
            .task {
                if appModel.sessions.isEmpty {
                    await appModel.refreshSessions()
                }
            }
        }
    }

    private func createSession() async {
        creating = true
        defer { creating = false }
        _ = await appModel.createSession()
        await appModel.refreshSessions()
    }
}

private struct SessionRow: View {
    let session: SessionSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(session.title)
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 8)
                if session.isRunning {
                    HStack(spacing: 4) {
                        ProgressView().scaleEffect(0.7)
                        Text("进行中")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    }
                }
            }

            if !session.workdir.isEmpty {
                Text(shortPath(session.workdir))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                if let model = session.model {
                    Label(model.displayName, systemImage: "cpu")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let date = session.updatedDate {
                    Label(relativeTime(date), systemImage: "clock")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .padding(.vertical, 4)
    }

    private func shortPath(_ path: String) -> String {
        let parts = path.split(separator: "\\").flatMap { $0.split(separator: "/") }
        if parts.count <= 2 { return path }
        return "…/" + parts.suffix(2).joined(separator: "/")
    }

    private func relativeTime(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

struct SettingsView: View {
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDisconnect = false

    var body: some View {
        NavigationStack {
            List {
                Section("连接") {
                    LabeledContent("主机", value: appModel.config.host)
                    LabeledContent("DSH 端口", value: String(appModel.config.port))
                    LabeledContent("配对端口", value: String(appModel.config.effectivePairPort))
                    if let expires = appModel.config.cookieExpiresAt {
                        LabeledContent("凭据到期", value: relativeDate(expires))
                    }
                }

                Section {
                    Button("重新配对") {
                        Task {
                            _ = await appModel.connect(
                                host: appModel.config.host,
                                port: appModel.config.port,
                                pairPort: appModel.config.pairPort,
                                code: appModel.config.code
                            )
                            dismiss()
                        }
                    }
                    Button("断开并清除凭据", role: .destructive) {
                        confirmDisconnect = true
                    }
                }

                Section("关于") {
                    LabeledContent("版本", value: "0.1.0")
                    Link("项目主页", destination: URL(string: "https://github.com/")!)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .confirmationDialog("确定断开连接？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("断开", role: .destructive) {
                    appModel.disconnect()
                    dismiss()
                }
            }
        }
    }

    private func relativeDate(_ milliseconds: Double) -> String {
        let date = Date(timeIntervalSince1970: milliseconds / 1000)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

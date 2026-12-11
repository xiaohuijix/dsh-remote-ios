import SwiftUI

/// 设备与会话列表。
struct AASessionListView: View {
    @EnvironmentObject private var model: AAAppModel

    var body: some View {
        NavigationStack {
            List {
                sessionsSection
                devicesSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("会话")
            .refreshable { await model.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("刷新") { Task { await model.refresh() } }
                        Button("退出登录", role: .destructive) { Task { await model.logout() } }
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                }
            }
            .overlay {
                if model.loading && model.sessions.isEmpty {
                    ProgressView("加载中…")
                } else if model.sessions.isEmpty && model.errorMessage == nil {
                    ContentUnavailableView("还没有会话", systemImage: "bubble.left.and.bubble.right", description: Text("在电脑上开始一个 DSH 会话，这里会出现。"))
                }
            }
            .navigationDestination(for: AASession.self) { session in
                AAChatView(session: session)
            }
        }
    }

    private var devicesSection: some View {
        Section("设备") {
            if model.connectors.isEmpty {
                Text("没有已配对设备").foregroundStyle(.secondary)
            } else {
                ForEach(model.connectors) { device in
                    HStack {
                        Circle()
                            .fill(device.isOnline ? Color.green : Color.gray)
                            .frame(width: 8, height: 8)
                        Text(device.name)
                        Spacer()
                        Text(device.isOnline ? "在线" : "离线")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var sessionsSection: some View {
        Section("最近的会话") {
            ForEach(model.sessions) { session in
                NavigationLink(value: session) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(session.title)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            if session.isRunning {
                                Text("运行中")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.15), in: Capsule())
                                    .foregroundStyle(.green)
                            }
                        }
                        HStack(spacing: 8) {
                            Text(session.runtime.uppercased())
                            if let date = session.activityDate {
                                Text(date, style: .relative)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

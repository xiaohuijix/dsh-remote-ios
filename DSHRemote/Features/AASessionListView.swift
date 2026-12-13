import SwiftUI

/// 设备列表：点进一台设备看它上面的会话。
struct AADeviceListView: View {
    @EnvironmentObject private var model: AAAppModel

    @State private var showMotion = false

    var body: some View {
        NavigationStack {
            List {
                if model.connectors.isEmpty {
                    Section {
                        if model.loading {
                            HStack { ProgressView(); Text("加载设备…") }
                        } else {
                            ContentUnavailableView(
                                "没有设备",
                                systemImage: "desktopcomputer",
                                description: Text("在电脑上运行 Connector 后，设备会出现在这里。")
                            )
                        }
                    }
                } else {
                    Section("我的设备") {
                        ForEach(model.connectors) { device in
                            NavigationLink(value: device) {
                                deviceRow(device)
                            }
                        }
                    }
                }

                if let error = model.errorMessage {
                    Section {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("设备")
            .refreshable { await model.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("动效调节", systemImage: "slider.horizontal.3") { showMotion = true }
                        Button("刷新") { Task { await model.refresh() } }
                        Button("退出登录", role: .destructive) { Task { await model.logout() } }
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                }
            }
            .sheet(isPresented: $showMotion) { AAMotionSettings() }
            .navigationDestination(for: AAConnector.self) { device in
                AADeviceSessionsView(device: device)
            }
        }
    }

    private func deviceRow(_ device: AAConnector) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(device.isOnline ? Color.green : Color.gray)
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 3) {
                Text(device.name)
                    .font(.body.weight(.medium))
                Text("\(device.deviceOs ?? "unknown") · \(device.connectorKind ?? "connector")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(device.isOnline ? "在线" : "离线")
                .font(.caption)
                .foregroundStyle(device.isOnline ? .green : .secondary)
        }
        .padding(.vertical, 3)
    }
}

/// 某台设备上的会话列表。
struct AADeviceSessionsView: View {
    let device: AAConnector
    @EnvironmentObject private var model: AAAppModel

    private var sessions: [AASession] {
        model.sessions.filter { $0.connectorId == device.id }
    }

    var body: some View {
        List {
            if sessions.isEmpty {
                Section {
                    if model.loading {
                        HStack { ProgressView(); Text("加载会话…") }
                    } else {
                        ContentUnavailableView(
                            "这台设备还没有会话",
                            systemImage: "bubble.left.and.bubble.right",
                            description: Text("在电脑上开始一个 DSH 会话后，这里会出现。")
                        )
                    }
                }
            } else {
                Section("会话") {
                    ForEach(sessions) { session in
                        NavigationLink(value: session) {
                            sessionRow(session)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(device.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refresh() }
        .navigationDestination(for: AASession.self) { session in
            AAChatView(session: session)
        }
    }

    private func sessionRow(_ session: AASession) -> some View {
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

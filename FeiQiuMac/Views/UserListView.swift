import SwiftUI

struct UserListView: View {
    @StateObject private var manager = FeiQManager.shared
    @State private var selectedUser: User?
    @State private var showingError = false
    @State private var searchText = ""

    var filteredUsers: [User] {
        let users = Array(manager.onlineUsers.values)
        if searchText.isEmpty {
            return users.sorted(by: { $0.effectiveName < $1.effectiveName })
        }
        return users.filter { user in
            user.effectiveName.localizedCaseInsensitiveContains(searchText) ||
            user.ipAddress.contains(searchText) ||
            user.hostName.localizedCaseInsensitiveContains(searchText)
        }.sorted(by: { $0.effectiveName < $1.effectiveName })
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                networkStatusBanner

                if manager.onlineUsers.isEmpty {
                    emptyStateView
                } else {
                    userList
                }
            }
            .navigationTitle("飞秋")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    statusIndicator
                }
            }
            .alert("网络错误", isPresented: $showingError) {
                Button("确定", role: .cancel) { }
                Button("重试") {
                    Task {
                        await manager.start()
                    }
                }
            } message: {
                if let error = manager.lastError {
                    Text(error)
                }
            }
        } detail: {
            if let user = selectedUser {
                ChatView(user: user)
            } else {
                placeholderView
            }
        }
        .task {
            if !manager.isListening {
                await manager.start()
            }
        }
        .onChange(of: manager.networkStatus) { _, newStatus in
            if case .error = newStatus {
                showingError = true
            }
        }
    }

    private var networkStatusBanner: some View {
        Group {
            switch manager.networkStatus {
            case .starting:
                HStack {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("正在启动网络...")
                        .font(.caption)
                }
                .padding(8)
                .frame(maxWidth: .infinity)
                .background(Color.blue.opacity(0.1))

            case .error:
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                    Text("网络错误")
                        .font(.caption)
                        .bold()
                    Spacer()
                    Button("重试") {
                        Task {
                            await manager.start()
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                .padding(8)
                .background(Color.red.opacity(0.1))

            default:
                EmptyView()
            }
        }
    }

    private var userList: some View {
        List(filteredUsers, id: \.id, selection: $selectedUser) { user in
            UserRowView(user: user)
                .tag(user)
        }
        .searchable(text: $searchText, placement: .sidebar, prompt: "搜索用户或 IP")
        .listStyle(.sidebar)
    }

    private var emptyStateView: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "person.2.slash")
                .font(.system(size: 64))
                .foregroundColor(.secondary)

            VStack(spacing: 8) {
                Text("暂无在线用户")
                    .font(.title2)
                    .bold()

                Text("确保其他设备连接到同一局域网")
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            if manager.networkStatus == .ready {
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                        Text("网络已就绪")
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)

                    Text("当前用户: \(manager.currentUserName)@\(manager.currentHostName)")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding()
                .background(Color.green.opacity(0.05))
                .cornerRadius(8)
            }

            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var placeholderView: some View {
        VStack(spacing: 16) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 48))
                .foregroundColor(.secondary)

            Text("选择一个用户开始聊天")
                .font(.title3)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.controlBackgroundColor))
    }

    private var statusIndicator: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            Text(statusText)
                .font(.caption)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(statusColor.opacity(0.1))
        .cornerRadius(12)
    }

    private var statusColor: Color {
        switch manager.networkStatus {
        case .idle:
            return .gray
        case .starting:
            return .orange
        case .ready:
            return .green
        case .error:
            return .red
        }
    }

    private var statusText: String {
        switch manager.networkStatus {
        case .idle:
            return "未连接"
        case .starting:
            return "启动中"
        case .ready:
            return "在线"
        case .error:
            return "错误"
        }
    }
}

struct UserRowView: View {
    let user: User

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.blue.opacity(0.1))
                    .frame(width: 40, height: 40)

                Text(user.effectiveName.prefix(1).uppercased())
                    .font(.headline)
                    .foregroundColor(.blue)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(user.effectiveName)
                    .font(.headline)

                HStack(spacing: 6) {
                    Image(systemName: "desktopcomputer")
                        .font(.caption2)

                    Text(user.hostName)
                        .font(.caption)

                    if let groupName = user.groupName, !groupName.isEmpty {
                        Text("•")
                            .font(.caption2)
                        Text(groupName)
                            .font(.caption)
                    }
                }
                .foregroundColor(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(user.ipAddress)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .monospaced()

                if user.isOnline {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("在线")
                            .font(.caption2)
                            .foregroundColor(.green)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }
}

#Preview {
    UserListView()
}

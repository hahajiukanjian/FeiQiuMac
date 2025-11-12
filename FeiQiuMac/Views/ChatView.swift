import SwiftUI
import AppKit

struct ChatView: View {
    let user: User
    @StateObject private var manager = FeiQManager.shared
    @State private var messageText = ""
    @State private var needsReceipt = false

    private var messages: [Message] {
        manager.conversations[user.ipAddress] ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            messageListView
            Divider()
            inputArea
        }
        .navigationTitle(user.effectiveName)
        .navigationSubtitle("\(user.hostName) (\(user.ipAddress))")
    }

    private var messageListView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(messages) { message in
                        MessageBubble(message: message, isFromMe: message.sender.ipAddress == "local")
                            .id(message.id)
                    }
                }
                .padding()
            }
            .onChange(of: messages.count) { _, _ in
                if let lastMessage = messages.last {
                    withAnimation {
                        proxy.scrollTo(lastMessage.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    private var inputArea: some View {
        VStack(spacing: 8) {
            HStack {
                Toggle(isOn: $needsReceipt) {
                    Text("需要回执")
                        .font(.caption)
                }
                .toggleStyle(.checkbox)
                Spacer()
            }
            .padding(.horizontal)
            .padding(.top, 8)

            HStack(spacing: 12) {
                Button(action: {}) {
                    Image(systemName: "paperclip")
                }
                .buttonStyle(.borderless)
                .disabled(true)

                TextField("输入消息...", text: $messageText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...5)
                    .onSubmit {
                        sendMessage()
                    }

                Button(action: sendMessage) {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    private func sendMessage() {
        let trimmedText = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return }

        Task {
            await manager.sendMessage(to: user, content: trimmedText, needsReceipt: needsReceipt)
            messageText = ""
        }
    }
}

struct MessageBubble: View {
    let message: Message
    let isFromMe: Bool

    var body: some View {
        HStack {
            if isFromMe {
                Spacer()
            }

            VStack(alignment: isFromMe ? .trailing : .leading, spacing: 4) {
                if !isFromMe {
                    Text(message.sender.effectiveName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(message.content)
                        .textSelection(.enabled)

                    if let files = message.fileAttachments, !files.isEmpty {
                        ForEach(files) { file in
                            FileAttachmentView(file: file)
                        }
                    }
                }
                .padding(10)
                .background(isFromMe ? Color.blue : Color(NSColor.controlBackgroundColor))
                .foregroundColor(isFromMe ? .white : .primary)
                .cornerRadius(12)

                HStack(spacing: 4) {
                    Text(message.timestamp.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundColor(.secondary)

                    if message.needsReceipt {
                        Image(systemName: message.isRead ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.caption2)
                            .foregroundColor(message.isRead ? .green : .secondary)
                    }
                }
            }
            .frame(maxWidth: 400, alignment: isFromMe ? .trailing : .leading)

            if !isFromMe {
                Spacer()
            }
        }
    }
}

struct FileAttachmentView: View {
    let file: FileInfo

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: file.isDirectory ? "folder.fill" : "doc.fill")
                .foregroundColor(.blue)

            VStack(alignment: .leading, spacing: 2) {
                Text(file.fileName)
                    .font(.caption)
                    .lineLimit(1)

                if !file.isDirectory {
                    Text(formatFileSize(file.fileSize))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Button(action: {}) {
                Image(systemName: "arrow.down.circle")
            }
            .buttonStyle(.borderless)
            .disabled(true)
        }
        .padding(8)
        .background(Color.white.opacity(0.1))
        .cornerRadius(8)
    }

    private func formatFileSize(_ size: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(size))
    }
}

#Preview {
    NavigationStack {
        ChatView(user: User(
            ipAddress: "192.168.1.100",
            userName: "测试用户",
            hostName: "TestPC"
        ))
    }
}

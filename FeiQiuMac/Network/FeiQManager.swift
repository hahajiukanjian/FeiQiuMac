import Foundation
import Network
import Combine

@MainActor
class FeiQManager: ObservableObject {
    static let shared = FeiQManager()

    @Published var onlineUsers: [String: User] = [:]
    @Published var conversations: [String: [Message]] = [:]
    @Published var isListening = false
    @Published var lastError: String?
    @Published var networkStatus: NetworkStatus = .idle

    let currentUserName: String
    let currentHostName: String

    private var udpReceiver: UDPReceiver?
    private var tcpListener: NWListener?
    private let queue = DispatchQueue(label: "com.feiqiu.network", qos: .userInitiated)
    private var activeConnections: [NWConnection] = []
    private var localIPAddresses: Set<String> = []

    enum NetworkStatus: Equatable {
        case idle
        case starting
        case ready
        case error(String)
    }

    private init() {
        self.currentUserName = NSUserName()
        self.currentHostName = ProcessInfo.processInfo.hostName
        Logger.info("FeiQManager 初始化完成 - 用户: \(currentUserName)@\(currentHostName)")
    }

    func start() async {
        guard !isListening else {
            Logger.warning("网络管理器已在运行中")
            return
        }

        networkStatus = .starting
        localIPAddresses = Set(getLocalIPAddresses())

        Logger.info("========== 飞秋启动 ==========")
        Logger.info("本地 IP 地址: \(localIPAddresses.sorted().joined(separator: ", "))")
        Logger.info("当前用户: \(currentUserName)@\(currentHostName)")

        do {
            try await startUDPListener()
            try await startTCPListener()

            isListening = true
            networkStatus = .ready

            Logger.success("✓ 网络监听器启动成功")
            Logger.info("准备发送上线广播...")

            try await Task.sleep(nanoseconds: 500_000_000)

            await broadcastEntry()
            Logger.success("✓ 上线广播已发送")
            Logger.info("========== 启动完成 ==========")

        } catch {
            let errorMsg = "网络启动失败: \(error.localizedDescription)"
            Logger.error(errorMsg)
            lastError = errorMsg
            networkStatus = .error(errorMsg)

            if let nwError = error as? NWError {
                switch nwError {
                case .posix(let code):
                    if code == .EADDRINUSE {
                        Logger.error("端口 2425 已被占用，请关闭其他飞秋实例")
                        Logger.info("提示: 运行 'lsof -i :2425' 查看占用情况")
                    } else if code == .EACCES {
                        Logger.error("权限不足，请检查 App Sandbox 和 Entitlements 配置")
                    }
                default:
                    Logger.error("网络错误: \(nwError)")
                }
            }
        }
    }

    func stop() async {
        guard isListening else { return }

        Logger.info("正在停止网络服务...")

        await broadcastExit()

        udpReceiver?.stop()
        tcpListener?.cancel()
        activeConnections.forEach { $0.cancel() }
        activeConnections.removeAll()

        isListening = false
        networkStatus = .idle
        onlineUsers.removeAll()

        Logger.success("网络服务已停止")
    }

    private func startUDPListener() async throws {
        Logger.network("启动 UDP 监听器（基于 BSD Socket）...")

        let receiver = UDPReceiver(port: IPMSGProtocol.port)
        self.udpReceiver = receiver

        // 设置数据接收回调
        receiver.onReceive = { [weak self] data, sourceIP in
            guard let self = self else { return }
            Task {
                await self.processReceivedData(data, sourceIP: sourceIP)
            }
        }

        // 启动接收器
        try receiver.start()

        Logger.success("UDP 监听器就绪 (端口 \(IPMSGProtocol.port))")
        Logger.info("使用 BSD Socket 接收广播包")
    }

    private func startTCPListener() async throws {
        Logger.network("启动 TCP 监听器...")

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.acceptLocalOnly = false

        let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: IPMSGProtocol.port)!)
        self.tcpListener = listener

        listener.newConnectionHandler = { [weak self] connection in
            guard let self = self else { return }
            Task { await self.handleTCPConnection(connection) }
        }

        listener.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            Task { @MainActor in
                switch state {
                case .ready:
                    Logger.success("TCP 监听器就绪 (端口 2425)")
                case .failed(let error):
                    Logger.error("TCP 监听器失败: \(error)")
                    self.lastError = "TCP 监听失败: \(error.localizedDescription)"
                case .cancelled:
                    Logger.warning("TCP 监听器已取消")
                default:
                    Logger.debug("TCP 监听器状态: \(state)")
                }
            }
        }

        listener.start(queue: queue)
    }

    private func handleTCPConnection(_ connection: NWConnection) async {
        connection.start(queue: queue)
        Logger.network("TCP 连接建立: \(connection.endpoint)")
    }

    private func processReceivedData(_ data: Data, sourceIP: String) async {
        Logger.debug("处理接收数据: 来源IP=\(sourceIP), 大小=\(data.count)字节")

        if localIPAddresses.contains(sourceIP) {
            Logger.debug("忽略来自本机的数据包: \(sourceIP)")
            return
        }

        do {
            let packet = try IPMSGPacket.parse(data: data, sourceIP: sourceIP)

            switch packet.commandType {
            case IPMSGProtocol.Command.broadcastEntry.rawValue:
                await handleUserEntry(packet: packet, shouldReply: true)

            case IPMSGProtocol.Command.answerEntry.rawValue:
                await handleUserEntry(packet: packet, shouldReply: false)

            case IPMSGProtocol.Command.broadcastExit.rawValue:
                await handleUserExit(packet: packet)

            case IPMSGProtocol.Command.sendMessage.rawValue:
                await handleReceiveMessage(packet: packet)

            case IPMSGProtocol.Command.receiveMessage.rawValue:
                Logger.info("收到消息回执: 包ID=\(packet.additional)")

            default:
                Logger.warning("未处理的命令类型: \(packet.commandType)")
            }
        } catch {
            Logger.error("数据包处理失败: \(error)")
        }
    }

    private func handleUserEntry(packet: IPMSGPacket, shouldReply: Bool) async {
        let userInfo = parseUserInfo(from: packet.additional, fallbackName: packet.userName)

        let user = User(
            ipAddress: packet.sourceIP,
            userName: packet.userName,
            hostName: packet.hostName,
            displayName: userInfo.displayName,
            groupName: userInfo.groupName
        )

        onlineUsers[packet.sourceIP] = user

        let effectiveName = user.effectiveName
        Logger.success("发现用户: \(effectiveName)@\(packet.hostName) (\(packet.sourceIP))")
        Logger.info("当前在线用户数: \(onlineUsers.count)")

        if shouldReply {
            Logger.network("回复上线确认: \(packet.sourceIP)")
            await sendAnswerEntry(to: packet.sourceIP)
        }
    }

    private func handleUserExit(packet: IPMSGPacket) async {
        if let user = onlineUsers.removeValue(forKey: packet.sourceIP) {
            Logger.info("用户下线: \(user.userName)@\(user.hostName)")
            Logger.info("当前在线用户数: \(onlineUsers.count)")
        }
    }

    private func handleReceiveMessage(packet: IPMSGPacket) async {
        guard let user = onlineUsers[packet.sourceIP] else {
            Logger.warning("收到未知用户的消息: \(packet.sourceIP)")
            return
        }

        let content: String
        let fileAttachments: [FileInfo]?

        if packet.hasFileAttachment {
            let parts = packet.additional.components(separatedBy: "\0")
            content = parts[0]
            fileAttachments = packet.parseFileAttachments()
            Logger.info("收到消息（含文件）来自 \(user.userName): \(content)")
        } else {
            content = packet.additional
            fileAttachments = nil
            Logger.info("收到消息来自 \(user.userName): \(content)")
        }

        let message = Message(
            packetID: packet.packetID,
            sender: user,
            content: content,
            needsReceipt: packet.needsReceipt,
            fileAttachments: fileAttachments
        )

        if conversations[packet.sourceIP] == nil {
            conversations[packet.sourceIP] = []
        }
        conversations[packet.sourceIP]?.append(message)

        if packet.needsReceipt {
            await sendReceipt(to: packet.sourceIP, packetID: packet.packetID)
        }
    }

    func broadcastEntry() async {
        Logger.network("发送上线广播...")

        let packetID = IPMSGProtocol.generatePacketID()
        let command = IPMSGProtocol.Command.broadcastEntry.rawValue |
                     IPMSGProtocol.Command.capUTF8Option.rawValue

        let packet = IPMSGProtocol.buildPacket(
            packetID: packetID,
            userName: currentUserName,
            hostName: currentHostName,
            command: command,
            additional: currentUserName
        )

        await sendUDP(packet: packet, to: IPMSGProtocol.broadcastAddress)
    }

    private func broadcastExit() async {
        Logger.network("发送下线广播...")

        let packetID = IPMSGProtocol.generatePacketID()
        let packet = IPMSGProtocol.buildPacket(
            packetID: packetID,
            userName: currentUserName,
            hostName: currentHostName,
            command: IPMSGProtocol.Command.broadcastExit.rawValue,
            additional: currentUserName
        )

        await sendUDP(packet: packet, to: IPMSGProtocol.broadcastAddress)
    }

    private func sendAnswerEntry(to ipAddress: String) async {
        let packetID = IPMSGProtocol.generatePacketID()
        let command = IPMSGProtocol.Command.answerEntry.rawValue |
                     IPMSGProtocol.Command.capUTF8Option.rawValue

        let packet = IPMSGProtocol.buildPacket(
            packetID: packetID,
            userName: currentUserName,
            hostName: currentHostName,
            command: command,
            additional: currentUserName
        )

        await sendUDP(packet: packet, to: ipAddress)
    }

    func sendMessage(to user: User, content: String, needsReceipt: Bool = false) async {
        Logger.network("发送消息到 \(user.userName): \(content)")

        let packetID = IPMSGProtocol.generatePacketID()
        var command = IPMSGProtocol.Command.sendMessage.rawValue

        if needsReceipt {
            command |= IPMSGProtocol.Command.sendCheckOption.rawValue
        }

        let packet = IPMSGProtocol.buildPacket(
            packetID: packetID,
            userName: currentUserName,
            hostName: currentHostName,
            command: command,
            additional: content
        )

        await sendUDP(packet: packet, to: user.ipAddress)

        let message = Message(
            packetID: packetID,
            sender: User(
                ipAddress: "local",
                userName: currentUserName,
                hostName: currentHostName
            ),
            content: content,
            needsReceipt: needsReceipt
        )

        if conversations[user.ipAddress] == nil {
            conversations[user.ipAddress] = []
        }
        conversations[user.ipAddress]?.append(message)
    }

    private func sendReceipt(to ipAddress: String, packetID: UInt32) async {
        Logger.debug("发送消息回执: \(ipAddress)")

        let myPacketID = IPMSGProtocol.generatePacketID()
        let packet = IPMSGProtocol.buildPacket(
            packetID: myPacketID,
            userName: currentUserName,
            hostName: currentHostName,
            command: IPMSGProtocol.Command.receiveMessage.rawValue,
            additional: String(packetID)
        )

        await sendUDP(packet: packet, to: ipAddress)
    }

    private func sendUDP(packet: String, to ipAddress: String) async {
        do {
            let data = try packet.dataUsingGBKEncoding()

            // 使用接收器的socket发送（已绑定到2425端口）
            guard let receiver = udpReceiver else {
                Logger.error("UDP 接收器未初始化")
                return
            }

            try receiver.send(data: data, to: ipAddress)

        } catch {
            Logger.error("UDP 发送失败: \(error)")
        }
    }

    private nonisolated static func extractIP(from endpoint: NWEndpoint?) -> String? {
        guard let endpoint = endpoint else { return nil }

        switch endpoint {
        case .hostPort(let host, _):
            switch host {
            case .ipv4(let address):
                return address.debugDescription
            case .ipv6(let address):
                return address.debugDescription
            case .name(let name, _):
                return name
            @unknown default:
                return nil
            }
        default:
            return nil
        }
    }

    private func getLocalIPAddresses() -> [String] {
        var addresses: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?

        if getifaddrs(&ifaddr) == 0 {
            var ptr = ifaddr
            while ptr != nil {
                defer { ptr = ptr?.pointee.ifa_next }

                guard let interface = ptr?.pointee else { continue }
                let addrFamily = interface.ifa_addr.pointee.sa_family

                if addrFamily == UInt8(AF_INET) {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(interface.ifa_addr,
                              socklen_t(interface.ifa_addr.pointee.sa_len),
                              &hostname, socklen_t(hostname.count),
                              nil, socklen_t(0), NI_NUMERICHOST)
                    addresses.append(String(cString: hostname))
                }
            }
            freeifaddrs(ifaddr)
        }

        return addresses
    }

    private func parseUserInfo(from additional: String, fallbackName: String) -> (displayName: String, groupName: String?) {
        let parts = additional.components(separatedBy: "\0")

        let rawDisplayName = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayName = rawDisplayName.isEmpty ? fallbackName : rawDisplayName

        let rawGroupName = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let groupName = (rawGroupName?.isEmpty == true) ? nil : rawGroupName

        return (displayName, groupName)
    }
}

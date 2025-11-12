import Foundation

class UDPReceiver {
    private var socketFD: Int32 = -1
    private var isRunning = false
    private let queue = DispatchQueue(label: "com.feiqiu.udp.receiver", qos: .userInitiated)
    private let port: UInt16

    var onReceive: ((Data, String) -> Void)?

    init(port: UInt16) {
        self.port = port
    }

    /// 通过同一个socket发送数据（使用已绑定的2425端口）
    func send(data: Data, to ipAddress: String) throws {
        guard socketFD >= 0 else {
            throw UDPError.socketNotReady
        }

        var destAddr = sockaddr_in()
        destAddr.sin_family = sa_family_t(AF_INET)
        destAddr.sin_port = port.bigEndian

        // 解析目标IP
        if ipAddress == "255.255.255.255" {
            destAddr.sin_addr.s_addr = INADDR_BROADCAST
        } else {
            inet_pton(AF_INET, ipAddress, &destAddr.sin_addr)
        }

        // 发送数据
        let bytesSent = data.withUnsafeBytes { bufferPtr in
            withUnsafePointer(to: &destAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { addrPtr in
                    sendto(socketFD, bufferPtr.baseAddress, data.count, 0, addrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        if bytesSent < 0 {
            let errorCode = errno
            Logger.error("UDP 发送失败 [\(ipAddress)]: 错误码 \(errorCode)")
            throw UDPError.sendFailed(errorCode)
        } else {
            Logger.debug("UDP 发送成功: \(bytesSent) 字节 → \(ipAddress):\(port)")
        }
    }

    func start() throws {
        guard socketFD == -1 else {
            Logger.warning("UDP 接收器已在运行")
            return
        }

        // 创建 UDP socket
        socketFD = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socketFD >= 0 else {
            throw UDPError.socketCreationFailed
        }

        Logger.network("UDP Socket 创建成功: fd=\(socketFD)")

        // 设置 SO_REUSEADDR
        var reuseAddr: Int32 = 1
        if setsockopt(socketFD, SOL_SOCKET, SO_REUSEADDR, &reuseAddr, socklen_t(MemoryLayout<Int32>.size)) < 0 {
            close(socketFD)
            socketFD = -1
            throw UDPError.socketOptionFailed("SO_REUSEADDR")
        }

        // 设置 SO_BROADCAST
        var broadcast: Int32 = 1
        if setsockopt(socketFD, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size)) < 0 {
            close(socketFD)
            socketFD = -1
            throw UDPError.socketOptionFailed("SO_BROADCAST")
        }

        Logger.debug("Socket 选项设置成功: SO_REUSEADDR, SO_BROADCAST")

        // 绑定到 0.0.0.0:port
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        guard bindResult >= 0 else {
            let errorCode = errno
            close(socketFD)
            socketFD = -1
            Logger.error("绑定失败，错误码: \(errorCode) (\(String(cString: strerror(errorCode))))")
            throw UDPError.bindFailed(errorCode)
        }

        Logger.success("Socket 绑定成功: 0.0.0.0:\(port)")

        // 启动接收循环
        isRunning = true
        queue.async { [weak self] in
            self?.receiveLoop()
        }

        Logger.info("UDP 接收器启动完成")
    }

    func stop() {
        guard socketFD >= 0 else { return }

        isRunning = false
        close(socketFD)
        socketFD = -1

        Logger.info("UDP 接收器已停止")
    }

    private func receiveLoop() {
        Logger.debug("UDP 接收循环开始，socket fd=\(socketFD)")

        var buffer = [UInt8](repeating: 0, count: 8192)
        var senderAddr = sockaddr_in()
        var senderAddrLen = socklen_t(MemoryLayout<sockaddr_in>.size)

        var loopCount = 0

        while isRunning {
            loopCount += 1
            if loopCount % 10 == 1 {
                Logger.debug("接收循环心跳 #\(loopCount)，等待数据包...")
            }

            let bytesRead = withUnsafeMutablePointer(to: &senderAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { addrPtr in
                    recvfrom(socketFD, &buffer, buffer.count, 0, addrPtr, &senderAddrLen)
                }
            }

            Logger.debug("recvfrom 返回: \(bytesRead) 字节")

            if bytesRead < 0 {
                let errorCode = errno
                Logger.error("接收数据失败，错误码: \(errorCode) (\(String(cString: strerror(errorCode))))")
                if errorCode == EBADF {
                    Logger.error("Socket fd 无效，退出循环")
                    break
                }
                if errorCode != EINTR {
                    Thread.sleep(forTimeInterval: 0.1)
                }
                continue
            }

            if bytesRead == 0 {
                Logger.warning("recvfrom 返回 0 字节")
                continue
            }

            // 提取源 IP
            let sourceIP = extractIP(from: senderAddr)

            Logger.debug("📥 收到 UDP 数据包: \(bytesRead) 字节, 来自: \(sourceIP)")

            // 转换为 Data
            let data = Data(buffer[0..<bytesRead])

            // 调用回调
            onReceive?(data, sourceIP)
        }

        Logger.debug("UDP 接收循环结束")
    }

    private func extractIP(from addr: sockaddr_in) -> String {
        var addr = addr
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &addr.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN))
        return String(cString: buffer)
    }

    enum UDPError: Error {
        case socketCreationFailed
        case socketOptionFailed(String)
        case bindFailed(Int32)
        case socketNotReady
        case sendFailed(Int32)
    }
}

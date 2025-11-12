import Foundation

extension Array {
    subscript(safe index: Int) -> Element? {
        return indices.contains(index) ? self[index] : nil
    }
}

struct IPMSGProtocol {
    static let version: UInt32 = 1
    static let port: UInt16 = 2425
    static let broadcastAddress = "255.255.255.255"

    enum Command: UInt32 {
        case noOperation = 0x00000000
        case broadcastEntry = 0x00000001
        case broadcastExit = 0x00000002
        case answerEntry = 0x00000003
        case sendMessage = 0x00000020
        case receiveMessage = 0x00000021
        case getFileData = 0x00000060

        case sendCheckOption = 0x00000100
        case fileAttachOption = 0x00200000
        case capUTF8Option = 0x01000000
        case utf8Option = 0x02000000
    }

    static func generatePacketID() -> UInt32 {
        UInt32(Date().timeIntervalSince1970)
    }

    static func buildPacket(packetID: UInt32, userName: String, hostName: String, command: UInt32, additional: String = "") -> String {
        return "\(version):\(packetID):\(userName):\(hostName):\(command):\(additional)"
    }
}

struct IPMSGPacket {
    let version: UInt32
    let packetID: UInt32
    let userName: String
    let hostName: String
    let command: UInt32
    let additional: String
    let sourceIP: String

    var commandType: UInt32 {
        command & 0x000000FF
    }

    var hasFileAttachment: Bool {
        (command & IPMSGProtocol.Command.fileAttachOption.rawValue) != 0
    }

    var needsReceipt: Bool {
        (command & IPMSGProtocol.Command.sendCheckOption.rawValue) != 0
    }

    var supportsUTF8: Bool {
        (command & IPMSGProtocol.Command.utf8Option.rawValue) != 0 ||
        (command & IPMSGProtocol.Command.capUTF8Option.rawValue) != 0
    }

    static func parse(data: Data, sourceIP: String) throws -> IPMSGPacket {
        Logger.debug("收到数据包: \(sourceIP) (\(data.count) 字节)")

        var packetString: String
        var encoding: String

        // 尝试 GBK 解码（Windows 飞秋默认编码）
        if let gbkString = try? String(gbkData: data) {
            packetString = gbkString
            encoding = "GBK"
        } else if let utf8String = String(data: data, encoding: .utf8) {
            packetString = utf8String
            encoding = "UTF-8"
        } else {
            Logger.error("解码失败，数据: \(data.prefix(30).map { String(format: "%02x", $0) }.joined(separator: " "))")
            throw ParseError.invalidEncoding
        }

        // 检测飞秋扩展格式：1_lbt80_0#128#MAC#0#0#0#4000#9:包ID:用户名:主机名:命令:附加
        // 标准格式：1:包ID:用户名:主机名:命令:附加
        var standardPart = packetString

        if packetString.contains("#") && packetString.contains("_") {
            // 飞秋扩展格式：提取第一个冒号后的标准部分
            if let firstColonIndex = packetString.firstIndex(of: ":"),
               firstColonIndex != packetString.startIndex {
                let headerPart = packetString[..<firstColonIndex]

                // 检查扩展头是否包含 #数字: 模式
                if headerPart.contains("#") {
                    // 跳过扩展头，从第一个冒号后开始
                    standardPart = String(packetString[packetString.index(after: firstColonIndex)...])
                    Logger.debug("检测到飞秋扩展格式，扩展头: \(headerPart)")
                }
            }
        }

        // 解析标准 IPMSG 部分：包ID:用户名:主机名:命令:附加信息
        let components = standardPart.components(separatedBy: ":")
        guard components.count >= 4 else {
            Logger.error("标准部分格式错误: 字段数=\(components.count), 内容=\(standardPart.prefix(100))")
            throw ParseError.invalidFormat
        }

        guard let packetID = UInt32(components[0]),
              let command = UInt32(components[3]) else {
            Logger.error("字段解析失败: 包ID=\(components[0]), 命令=\(components[safe: 3] ?? "nil")")
            throw ParseError.invalidData
        }

        let additional = components.count > 4 ? components[4...].joined(separator: ":") : ""

        // 版本号固定为 1
        let version: UInt32 = 1

        Logger.debug("解析成功 [\(encoding)]: 命令=\(command & 0xFF), 用户=\(components[1])")

        return IPMSGPacket(
            version: version,
            packetID: packetID,
            userName: components[1],
            hostName: components[2],
            command: command,
            additional: additional,
            sourceIP: sourceIP
        )
    }

    func parseFileAttachments() -> [FileInfo]? {
        guard hasFileAttachment else { return nil }

        let parts = additional.components(separatedBy: "\0")
        guard parts.count > 1 else { return nil }

        let fileData = parts[1]
        let fileEntries = fileData.components(separatedBy: ":")

        var files: [FileInfo] = []
        var index = 0

        while index + 4 < fileEntries.count {
            guard let fileID = Int(fileEntries[index]),
                  let fileSize = UInt64(fileEntries[index + 2], radix: 16),
                  let modifiedTime = UInt32(fileEntries[index + 3], radix: 16),
                  let attributes = UInt32(fileEntries[index + 4], radix: 16) else {
                index += 5
                continue
            }

            let fileName = fileEntries[index + 1]
            let fileInfo = FileInfo(
                fileID: fileID,
                fileName: fileName,
                fileSize: fileSize,
                modifiedTime: modifiedTime,
                attributes: attributes
            )
            files.append(fileInfo)
            index += 5
        }

        return files.isEmpty ? nil : files
    }

    enum ParseError: Error {
        case invalidEncoding
        case invalidFormat
        case invalidData
    }
}

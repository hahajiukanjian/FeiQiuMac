import Foundation

struct Message: Identifiable {
    let id: String
    let packetID: UInt32
    let sender: User
    let content: String
    let timestamp: Date
    let needsReceipt: Bool
    var isRead: Bool
    var fileAttachments: [FileInfo]?

    init(packetID: UInt32, sender: User, content: String, needsReceipt: Bool = false, fileAttachments: [FileInfo]? = nil) {
        self.id = "\(sender.ipAddress)_\(packetID)"
        self.packetID = packetID
        self.sender = sender
        self.content = content
        self.timestamp = Date()
        self.needsReceipt = needsReceipt
        self.isRead = false
        self.fileAttachments = fileAttachments
    }
}

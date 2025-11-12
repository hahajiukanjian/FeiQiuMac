import Foundation

struct User: Identifiable, Hashable {
    let id: String
    var ipAddress: String
    var userName: String
    var hostName: String
    var displayName: String?
    var groupName: String?
    var isOnline: Bool
    var lastSeen: Date
    var supportsUTF8: Bool

    init(ipAddress: String, userName: String, hostName: String, displayName: String? = nil, groupName: String? = nil) {
        self.id = ipAddress
        self.ipAddress = ipAddress
        self.userName = userName
        self.hostName = hostName
        self.displayName = displayName
        self.groupName = groupName
        self.isOnline = true
        self.lastSeen = Date()
        self.supportsUTF8 = false
    }

    var effectiveName: String {
        if let displayName = displayName, !displayName.isEmpty {
            return displayName
        }
        return userName
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: User, rhs: User) -> Bool {
        lhs.id == rhs.id
    }
}

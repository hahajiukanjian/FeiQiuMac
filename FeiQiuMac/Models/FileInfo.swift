import Foundation

struct FileInfo: Identifiable {
    let id: String
    let fileID: Int
    let fileName: String
    let fileSize: UInt64
    let modifiedTime: UInt32
    let attributes: UInt32
    var isDirectory: Bool {
        (attributes & 0x01) != 0
    }

    init(fileID: Int, fileName: String, fileSize: UInt64, modifiedTime: UInt32, attributes: UInt32) {
        self.id = "\(fileID)_\(fileName)"
        self.fileID = fileID
        self.fileName = fileName
        self.fileSize = fileSize
        self.modifiedTime = modifiedTime
        self.attributes = attributes
    }
}

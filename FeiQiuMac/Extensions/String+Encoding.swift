import Foundation

extension String {
    enum EncodingError: Error {
        case gbkEncodingFailed
        case gbkDecodingFailed
    }

    func dataUsingGBKEncoding() throws -> Data {
        let cfEncoding = CFStringEncodings.GB_18030_2000
        let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEncoding.rawValue))

        guard let data = self.data(using: String.Encoding(rawValue: encoding)) else {
            throw EncodingError.gbkEncodingFailed
        }
        return data
    }

    init(gbkData data: Data) throws {
        let cfEncoding = CFStringEncodings.GB_18030_2000
        let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEncoding.rawValue))

        guard let string = String(data: data, encoding: String.Encoding(rawValue: encoding)) else {
            throw EncodingError.gbkDecodingFailed
        }
        self = string
    }
}

extension Data {
    func toGBKString() throws -> String {
        try String(gbkData: self)
    }
}

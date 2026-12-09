import DahliaUI
import Foundation

/// All three OTLP ExportServiceResponse messages share partial_success (field 1), whose field 1 is
/// rejected records. Never display the endpoint's free-text error_message.
enum OTLPExportResponse {
    static func hasRejectedRecords(_ data: Data) throws -> Bool {
        var response = Reader(data: data)
        while let field = try response.next() {
            guard field.number == 1, let message = field.message else { continue }
            var partial = Reader(data: message)
            while let value = try partial.next() {
                if value.number == 1, let count = value.integer, count != 0 { return true }
            }
        }
        return false
    }

    private struct Reader {
        let data: Data
        var offset = 0

        mutating func varint() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard offset < data.count else { throw URLError(.cannotParseResponse) }
                let byte = data[data.startIndex + offset]
                offset += 1
                guard shift != 63 || byte <= 1 else { throw URLError(.cannotParseResponse) }
                value |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { return value }
            }
            throw URLError(.cannotParseResponse)
        }

        mutating func next() throws -> (number: UInt64, integer: UInt64?, message: Data?)? {
            guard offset < data.count else { return nil }
            let key = try varint()
            guard key >> 3 != 0 else { throw URLError(.cannotParseResponse) }
            if key & 7 == 0 { return try (key >> 3, varint(), nil) }
            let size: UInt64
            switch key & 7 {
            case 1: size = 8
            case 2: size = try varint()
            case 5: size = 4
            default: throw URLError(.cannotParseResponse)
            }
            guard size <= data.count - offset else { throw URLError(.cannotParseResponse) }
            let start = offset
            offset += Int(size)
            return (key >> 3, nil, key & 7 == 2 ? data.subdata(in: start ..< offset) : nil)
        }
    }
}

import Foundation

/// Only POSIX path and size affect how file contents are read; timestamps and other metadata are ignored.
struct TarExtendedAttributes {
    var path: String?
    var size: Int64?

    init() {}

    init(data: Data) throws {
        var offset = 0
        while offset < data.count {
            guard let space = data[offset...].firstIndex(of: 32),
                  let length = Int(String(decoding: data[offset ..< space], as: UTF8.self)),
                  length > space - offset + 2, length <= data.count - offset,
                  data[offset + length - 1] == 10 else { throw TarGzipArchive.Failure.invalidArchive }
            let record = data[(space + 1) ..< (offset + length - 1)]
            guard let equals = record.firstIndex(of: 61) else { throw TarGzipArchive.Failure.invalidArchive }
            let key = String(decoding: record[..<equals], as: UTF8.self)
            guard !key.hasPrefix("GNU.sparse.") else { throw TarGzipArchive.Failure.invalidArchive }
            switch key {
            case "path":
                guard let value = String(data: record[(equals + 1)...], encoding: .utf8), value.utf8.count < 1024 else {
                    throw TarGzipArchive.Failure.invalidArchive
                }
                path = value
            case "size":
                guard let value = Int64(String(decoding: record[(equals + 1)...], as: UTF8.self)), value >= 0 else {
                    throw TarGzipArchive.Failure.invalidArchive
                }
                size = value
            default: break
            }
            offset += length
        }
    }

    mutating func merge(_ other: Self) {
        path = other.path ?? path
        size = other.size ?? size
    }

    static func record(path: String) -> Data {
        let suffix = " path=\(path)\n"
        var length = suffix.utf8.count + 1
        while length != suffix.utf8.count + String(length).utf8.count {
            length = suffix.utf8.count + String(length).utf8.count
        }
        return Data("\(length)\(suffix)".utf8)
    }
}

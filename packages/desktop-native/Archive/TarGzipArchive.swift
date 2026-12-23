import Darwin
import Foundation
import zlib

/// Streaming tar/gzip I/O. Callers validate package paths and contents before using them.
package final class TarGzipArchive {
    package enum Failure: Error { case invalidArchive }
    package enum Kind: UInt8 { case file = 48, directory = 53, extended = 120, globalExtended = 103, longPath = 76 }
    package struct Entry {
        package let path: String
        package let size: Int64
        package let kind: Kind
    }

    private let maximumReadBytes: Int64
    private let maximumEntries: Int
    private var bytesRead: Int64 = 0
    private var entriesRead = 0
    private var globalAttributes = TarExtendedAttributes()
    private var nextAttributes = TarExtendedAttributes()
    private let file: gzFile
    private let writing: Bool
    private var closed = false
    private var remaining: Int64 = 0
    private var entrySize: Int64 = 0

    package init(url: URL, writing: Bool = false, maximumReadBytes: Int64 = .max, maximumEntries: Int = .max) throws {
        self.maximumReadBytes = maximumReadBytes
        self.maximumEntries = maximumEntries
        if writing {
            let descriptor = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            guard descriptor >= 0 else { throw Failure.invalidArchive }
            guard let stream = gzdopen(descriptor, "wb") else {
                Darwin.close(descriptor)
                throw Failure.invalidArchive
            }
            file = stream
        } else {
            guard let stream = gzopen(url.path, "rb") else { throw Failure.invalidArchive }
            file = stream
        }
        self.writing = writing
    }

    deinit { if !closed { gzclose(file) } }

    package func close() throws {
        guard !closed else { return }
        if writing {
            try finishEntry()
            try write(Data(count: 1024))
        }
        closed = true
        guard gzclose(file) == Z_OK else { throw Failure.invalidArchive }
    }

    package func writeHeader(path: String, size: Int64, kind: Kind = .file) throws {
        guard path.utf8.count < 1024, !path.utf8.contains(0) else { throw Failure.invalidArchive }
        if path.utf8.count >= 100 {
            let extended = TarExtendedAttributes.record(path: path)
            try writeRecord(path: "PaxHeader", size: Int64(extended.count), kind: .extended)
            try writeBlob(extended)
            try writeRecord(path: "file", size: size, kind: kind)
        } else {
            try writeRecord(path: path, size: size, kind: kind)
        }
    }

    private func writeRecord(path: String, size: Int64, kind: Kind) throws {
        try finishEntry()
        guard path.utf8.count < 100, size >= 0 else { throw Failure.invalidArchive }
        var header = Data(count: 512)
        func put(_ value: String, at offset: Int) { header.replaceSubrange(offset ..< offset + value.utf8.count, with: value.utf8) }
        put(path, at: 0)
        put("0000600\0", at: 100)
        put("0000000\0", at: 108)
        put("0000000\0", at: 116)
        if size <= 0o777_7777_7777 {
            put(String(format: "%011llo", size) + "\0", at: 124)
        } else {
            header[124] = 0x80
            for index in 0 ..< 8 {
                header[135 - index] = UInt8(truncatingIfNeeded: size >> (index * 8))
            }
        }
        put("00000000000\0", at: 136)
        put("        ", at: 148)
        header[156] = kind.rawValue
        put("ustar\0" + "00", at: 257)
        put(String(format: "%06o", header.reduce(0) { $0 + Int($1) }) + "\0 ", at: 148)
        try write(header)
        remaining = size
        entrySize = size
    }

    package func writeBlob(_ data: Data) throws {
        guard Int64(data.count) <= remaining else { throw Failure.invalidArchive }
        try write(data)
        remaining -= Int64(data.count)
    }

    /// Strict regular-file headers for formats such as Workspace backups.
    package func readFileHeader() throws -> (String, Int64)? {
        guard let entry = try readRecord() else { return nil }
        guard entry.kind == .file else { throw Failure.invalidArchive }
        return (entry.path, entry.size)
    }

    /// Resolves POSIX extended attributes and GNU long paths without extracting to disk.
    package func readEntry() throws -> Entry? {
        while let entry = try readRecord() {
            switch entry.kind {
            case .extended, .globalExtended:
                guard entry.size <= 262_144 else { throw Failure.invalidArchive }
                let attributes = try TarExtendedAttributes(data: readBlob(count: Int(entry.size)))
                if entry.kind == .globalExtended { globalAttributes.merge(attributes) } else { nextAttributes.merge(attributes) }
            case .longPath:
                guard entry.size < 1024,
                      let path = try String(data: readBlob(count: Int(entry.size)).prefix { $0 != 0 }, encoding: .utf8)
                else { throw Failure.invalidArchive }
                nextAttributes.path = path
            case .file, .directory:
                let path = nextAttributes.path ?? globalAttributes.path ?? entry.path
                let size = nextAttributes.size ?? globalAttributes.size ?? entry.size
                nextAttributes = TarExtendedAttributes()
                remaining = size
                entrySize = size
                return Entry(path: path, size: size, kind: entry.kind)
            }
        }
        guard nextAttributes.path == nil, nextAttributes.size == nil else { throw Failure.invalidArchive }
        return nil
    }

    private func readRecord() throws -> Entry? {
        try finishEntry()
        let header = try read(512)
        if header.allSatisfy({ $0 == 0 }) {
            guard try read(512).allSatisfy({ $0 == 0 }) else { throw Failure.invalidArchive }
            // Consume the gzip footer too, so truncated streams and bad gzip checksums fail verification.
            var buffer = [UInt8](repeating: 0, count: 512)
            while true {
                let count = gzread(file, &buffer, UInt32(buffer.count))
                guard count >= 0 else { throw Failure.invalidArchive }
                if count == 0 {
                    var status: Int32 = 0
                    gzerror(file, &status)
                    guard status == Z_OK || status == Z_STREAM_END else { throw Failure.invalidArchive }
                    break
                }
                try accountForRead(Int(count))
                guard buffer.prefix(Int(count)).allSatisfy({ $0 == 0 }) else { throw Failure.invalidArchive }
            }
            return nil
        }
        entriesRead += 1
        guard entriesRead <= maximumEntries else { throw Failure.invalidArchive }
        func string(_ start: Int, _ length: Int) -> String {
            String(decoding: header[start ..< start + length].prefix { $0 != 0 }, as: UTF8.self)
        }
        let checksum = Int(string(148, 8).trimmingCharacters(in: .whitespaces), radix: 8)
        var checked = header
        checked.replaceSubrange(148 ..< 156, with: repeatElement(UInt8(32), count: 8))
        guard let kind = Kind(rawValue: header[156] == 0 ? 48 : header[156]),
              checksum == checked.reduce(0, { $0 + Int($1) }),
              ["ustar", "ustar "].contains(string(257, 6)),
              header[157 ..< 257].allSatisfy({ $0 == 0 }) else { throw Failure.invalidArchive }
        let size: Int64
        if header[124] == 0x80 {
            guard header[125 ..< 128].allSatisfy({ $0 == 0 }), header[128] < 0x80 else { throw Failure.invalidArchive }
            size = header[128 ..< 136].reduce(Int64(0)) { ($0 << 8) | Int64($1) }
        } else {
            guard let parsed = Int64(string(124, 12).trimmingCharacters(in: .whitespaces), radix: 8), parsed >= 0 else {
                throw Failure.invalidArchive
            }
            size = parsed
        }
        remaining = size
        entrySize = size
        let prefix = string(257, 6) == "ustar" ? string(345, 155) : ""
        let path = prefix.isEmpty ? string(0, 100) : prefix + "/" + string(0, 100)
        return Entry(path: path, size: size, kind: kind)
    }

    package func readBlob(count: Int) throws -> Data {
        guard Int64(count) <= remaining else { throw Failure.invalidArchive }
        let data = try read(count)
        remaining -= Int64(count)
        return data
    }

    private func finishEntry() throws {
        guard remaining == 0 else { throw Failure.invalidArchive }
        let padding = Int((512 - entrySize % 512) % 512)
        if padding > 0 {
            if writing { try write(Data(count: padding)) } else {
                guard try read(padding).allSatisfy({ $0 == 0 }) else { throw Failure.invalidArchive }
            }
        }
        entrySize = 0
    }

    private func write(_ data: Data) throws {
        let count = data.withUnsafeBytes { gzwrite(file, $0.baseAddress, UInt32($0.count)) }
        guard count == data.count else { throw Failure.invalidArchive }
    }

    private func accountForRead(_ count: Int) throws {
        guard Int64(count) <= maximumReadBytes - bytesRead else { throw Failure.invalidArchive }
        bytesRead += Int64(count)
    }

    private func read(_ count: Int) throws -> Data {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let received = data.withUnsafeMutableBytes {
                gzread(file, $0.baseAddress?.advanced(by: offset), UInt32(count - offset))
            }
            guard received > 0 else { throw Failure.invalidArchive }
            try accountForRead(Int(received))
            offset += Int(received)
        }
        return data
    }
}

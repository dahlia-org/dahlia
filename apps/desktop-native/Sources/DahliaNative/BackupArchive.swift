import Darwin
import Foundation

struct BackupArchive {
    let directory: URL
    private let limits: [String: Int64] = ["manifest.json": 65536, "database.sqlite": 2 << 30]
    private let chunk = 1 << 20

    private var archive: URL { directory.appending(path: "backup.tar.gz") }

    func pack() throws {
        let writer = try TarGzipArchive(url: archive, writing: true)
        for name in limits.keys.sorted() {
            let input = try FileHandle(forReadingFrom: directory.appending(path: name))
            defer { try? input.close() }
            let size = try input.seekToEnd()
            guard size > 0, size <= limits[name]! else { throw TarGzipArchive.Failure.invalidArchive }
            try input.seek(toOffset: 0)
            try writer.writeHeader(path: name, size: Int64(size))
            while let data = try input.read(upToCount: chunk), !data.isEmpty { try writer.writeBlob(data) }
        }
        try writer.close()
    }

    func unpack() throws {
        let reader = try TarGzipArchive(url: archive, maximumReadBytes: limits.values.reduce(4096, +), maximumEntries: limits.count)
        var missing = limits
        while let (name, size) = try reader.readFileHeader() {
            guard let limit = missing.removeValue(forKey: name), size > 0, size <= limit else {
                throw TarGzipArchive.Failure.invalidArchive
            }
            let descriptor = Darwin.open(directory.appending(path: name).path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            guard descriptor >= 0 else { throw TarGzipArchive.Failure.invalidArchive }
            let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            for offset in stride(from: 0, to: Int(size), by: chunk) {
                try output.write(contentsOf: reader.readBlob(count: min(chunk, Int(size) - offset)))
            }
            try output.close()
        }
        try reader.close()
        guard missing.isEmpty else { throw TarGzipArchive.Failure.invalidArchive }
    }
}

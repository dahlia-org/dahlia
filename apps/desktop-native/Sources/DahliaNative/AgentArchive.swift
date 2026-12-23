import Foundation

struct AgentArchive {
    let directory: URL
    private var archive: URL { directory.appending(path: "agent.tar.gz") }
    private let invalid = TarGzipArchive.Failure.invalidArchive

    func pack(_ files: [String: Data]) throws {
        guard files.count <= 257, files.values.reduce(0, { $0 + $1.count }) <= 17_039_360 else { throw invalid }
        let writer = try TarGzipArchive(url: archive, writing: true)
        for (path, data) in files.sorted(by: { $0.key < $1.key }) {
            guard valid(path), data.count <= 4_194_304 else { throw invalid }
            try writer.writeHeader(path: path, size: Int64(data.count))
            try writer.writeBlob(data)
        }
        try writer.close()
    }

    func unpack() throws -> [String: Data] {
        let reader = try TarGzipArchive(url: archive, maximumReadBytes: 20_971_520, maximumEntries: 1024)
        var files: [String: Data] = [:]
        var paths: Set<String> = []
        var remaining: Int64 = 17_039_360
        while let entry = try reader.readEntry() {
            var path = entry.path
            while path.hasPrefix("./") { path.removeFirst(2) }
            if entry.kind == .directory {
                guard entry.size == 0 else { throw invalid }
                if path.hasSuffix("/") { path.removeLast() }
                if path.isEmpty || path == "." { continue }
            }
            guard valid(path), paths.insert(path).inserted, entry.size <= min(remaining, 4_194_304) else { throw invalid }
            remaining -= entry.size
            let data = try reader.readBlob(count: Int(entry.size))
            let parts = path.split(separator: "/")
            if entry.kind == .directory || parts.contains("__MACOSX") || parts.last == ".DS_Store" || parts.last?.hasPrefix("._") == true { continue }
            guard files.count < 257 else { throw invalid }
            files[path] = data
        }
        try reader.close()
        return files
    }

    private func valid(_ path: String) -> Bool {
        path.utf8.count < 1024 && !path.contains(":") && !path.contains("\\") && !path.utf8.contains(0)
            && path.components(separatedBy: "/").allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}

import DahliaFoundation
import Foundation

/// Tar entries stay in bounded memory until the complete package has passed validation.
enum AgentPackageArchive {
    static func read(_ url: URL) throws -> AgentPackage {
        let data = try AgentViews.read(url, limit: 25_165_824)
        guard data.starts(with: [0x1F, 0x8B]) else { throw AgentPackage.invalid }
        return try withTemporaryArchive { temporary in
            try data.write(to: temporary, options: .withoutOverwriting)
            let archive = try TarGzipArchive(url: temporary, maximumReadBytes: 20_971_520, maximumEntries: 1024)
            return try readEntries(from: archive)
        }
    }

    private static func readEntries(from archive: TarGzipArchive) throws -> AgentPackage {
        var files: [String: Data] = [:]
        var paths: Set<String> = []
        var totalSize: Int64 = 0
        while let entry = try archive.readEntry() {
            var path = entry.path
            while path.hasPrefix("./") {
                path.removeFirst(2)
            }
            if entry.kind == .directory {
                guard entry.size == 0 else { throw AgentPackage.invalid }
                if path.hasSuffix("/") { path.removeLast() }
                if path.isEmpty || path == "." { continue }
            }
            guard paths.insert(path).inserted,
                  path.utf8.count < 1024, !path.utf8.contains(0), !path.contains("\\"), !path.contains(":"),
                  path.components(separatedBy: "/").allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  entry.size <= 4_194_304 else { throw AgentPackage.invalid }
            totalSize += entry.size
            guard totalSize <= 17_039_360 else { throw AgentPackage.invalid }
            let data = try archive.readBlob(count: Int(entry.size))
            if AgentPackage.isMetadata(path) { continue }
            guard AgentViews.valid(path) else { throw AgentPackage.invalid }
            if entry.kind == .directory { continue }
            guard files.count < 257 else { throw AgentPackage.invalid }
            files[path] = data
        }
        return try package(from: files)
    }

    private static func package(from files: [String: Data]) throws -> AgentPackage {
        let definitionName = "dahlia-agent.json"
        let definitionPath: String
        if files[definitionName] != nil {
            definitionPath = definitionName
        } else {
            let candidates = files.keys.filter { $0.hasSuffix("/" + definitionName) && $0.components(separatedBy: "/").count == 2 }
            guard candidates.count == 1, let candidate = candidates.first else { throw AgentPackage.invalid }
            definitionPath = candidate
        }
        let prefix = String(definitionPath.dropLast(definitionName.count))
        guard let definitionData = files[definitionPath], definitionData.count <= 262_144,
              files.keys.allSatisfy({ $0.hasPrefix(prefix) }) else { throw AgentPackage.invalid }
        let definition = try JSONDecoder().decode(AgentDefinition.self, from: definitionData)
        return AgentPackage(definition: definition, files: Dictionary(uniqueKeysWithValues: files.filter { $0.key != definitionPath }.map {
            (String($0.key.dropFirst(prefix.count)), $0.value)
        }))
    }

    static func write(_ package: AgentPackage, to url: URL, replacingExisting: Bool) throws {
        try withTemporaryArchive { temporary in
            let archive = try TarGzipArchive(url: temporary, writing: true)
            var files = package.files
            files["dahlia-agent.json"] = try package.encodedDefinition()
            for (path, data) in files.sorted(by: { $0.key < $1.key }) {
                try archive.writeHeader(path: path, size: Int64(data.count))
                try archive.writeBlob(data)
            }
            try archive.close()
            try AgentViews.read(temporary, limit: 25_165_824).write(to: url, options: replacingExisting ? .atomic : .withoutOverwriting)
        }
    }

    private static func withTemporaryArchive<T>(_ body: (URL) throws -> T) throws -> T {
        let root = URL(filePath: CanonicalPath.realPath(FileManager.default.temporaryDirectory))
        let folder = root.appending(path: "dahlia-agent-archive-" + UUID.v7().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            return try body(folder.appending(path: "agent.tar.gz"))
        } catch is TarGzipArchive.Failure {
            throw AgentPackage.invalid
        }
    }
}

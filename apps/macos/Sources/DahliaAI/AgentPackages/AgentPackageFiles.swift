import DahliaFoundation
import Foundation

package extension AgentPackage {
    static func bundled() throws -> [Self] {
        guard let root = Bundle.dahliaFoundation.url(forResource: "AgentDefinitions", withExtension: nil) else { throw invalid }
        let entries = try JSONDecoder().decode([String].self, from: AgentViews.read(root.appending(path: "catalog.json"), limit: 262_144))
        guard entries.count <= 64, Set(entries).count == entries.count, entries.allSatisfy(Self.key) else { throw invalid }
        return try entries.map { try read(root.appending(path: $0)) }
    }

    static func read(_ selected: URL) throws -> Self {
        let values = try selected.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true else { throw invalid }
        let url = URL(filePath: CanonicalPath.realPath(selected))
        let result: Self
        if values.isDirectory == true {
            let definition = try JSONDecoder().decode(
                AgentDefinition.self,
                from: AgentViews.read(url.appending(path: "agent.json"), limit: 262_144)
            )
            var files: [String: Data] = [:]
            try collect(url, root: url, into: &files, skills: definition.skills)
            result = Self(definition: definition, files: files)
        } else {
            result = try AgentPackageArchive.read(url)
        }
        try result.validate()
        return result
    }

    static func collect(_ folder: URL, root: URL, into files: inout [String: Data], skills: [String], exporting: Bool = false) throws {
        let rootValues = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else { throw invalid }
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            if exporting, url.lastPathComponent.hasPrefix(".") || url.lastPathComponent == "node_modules" { continue }
            let path = String(url.path.dropFirst(root.path.count + 1))
            if path == "agent.json" { continue }
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true else { throw invalid }
            if isMetadata(path) { continue }
            if values.isDirectory == true {
                guard path == "skills" || path == "views" || allowed(path + "/placeholder", skills: skills),
                      path.components(separatedBy: "/").count <= 16 else { throw invalid }
                try collect(url, root: root, into: &files, skills: skills, exporting: exporting)
            } else {
                if files[path] != nil { continue }
                guard allowed(path, skills: skills), files.count < 256 else { throw invalid }
                files[path] = try AgentViews.read(url, limit: 4_194_304)
                guard files.values.reduce(0, { $0 + $1.count }) <= 16_777_216 else { throw invalid }
            }
        }
    }

    static func collectOwnedViewFiles(_ paths: [String], home: URL, into files: inout [String: Data]) throws {
        for path in paths {
            guard path.hasPrefix("views/"), allowed(path, skills: []) else { throw invalid }
            if files[path] != nil { continue }
            let url = home.appending(path: path)
            var info = stat()
            if lstat(url.path, &info) != 0 {
                if errno == ENOENT { continue }
                throw invalid
            }
            guard files.count < 256 else { throw invalid }
            files[path] = try AgentViews.read(url, limit: 4_194_304)
            guard files.values.reduce(0, { $0 + $1.count }) <= 16_777_216 else { throw invalid }
        }
    }

    @concurrent
    func preview(_ path: String) async -> String {
        if path == "agent.json" {
            return (try? encodedDefinition()).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        return files[path].flatMap { String(data: $0, encoding: .utf8) } ?? L10n.agentPackageBinary
    }

    internal func encodedDefinition() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(definition)
    }

    func write(to url: URL, replacingExisting: Bool = false) throws {
        try validate()
        try AgentPackageArchive.write(self, to: url, replacingExisting: replacingExisting)
    }

    static func isMetadata(_ path: String) -> Bool {
        let components = path.components(separatedBy: "/")
        let name = components.last ?? path
        return components.contains("__MACOSX") || name == ".DS_Store" || name.hasPrefix("._")
    }

    /// Called only for a freshly claimed home, before its database row and introduction are published.
    func install(in home: URL) throws {
        try validate()
        for (path, data) in files where path != "SOUL.md" {
            let url = home.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .withoutOverwriting)
        }
        try AgentConfiguration.update(home) { document in
            guard try AgentViews.decode(document["views"]).isEmpty else { throw Self.invalid }
            document["views"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(definition.views))
        }
    }
}

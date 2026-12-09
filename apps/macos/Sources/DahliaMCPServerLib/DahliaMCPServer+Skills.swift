import CryptoKit
import DahliaDomain
import DahliaFoundation
import Foundation

/// A bundled skill directory served through the MCP Skills extension (SEP-2640), one resource per file.
struct DahliaMCPSkill {
    static let extensionID = "io.modelcontextprotocol/skills"
    /// Skills whose workflow ends in a write tool; read-only servers do not offer them.
    private static let writeOnlyNames: Set = ["meeting-canvas", "slides", "summary-editor"]

    struct File {
        let uri: String
        let path: String
        let data: Data

        var mimeType: String {
            switch (path as NSString).pathExtension {
            case "md": "text/markdown"
            case "yaml", "yml": "application/yaml"
            default: "text/plain"
            }
        }
    }

    let name: String
    let frontmatter: [String: String]
    let files: [File]

    var requiresWrites: Bool { Self.writeOnlyNames.contains(name) }
    var uri: String { Self.uri(name, "SKILL.md") }

    var entry: [String: MCPValue] {
        [
            "uri": MCPValue(uri),
            "frontmatter": MCPValue(frontmatter.mapValues(MCPValue.string)),
            "resources": .array(files.map { file in
                let digest = SHA256.hash(data: file.data).map { String(format: "%02x", $0) }.joined()
                return .object(["uri": MCPValue(file.uri), "digest": MCPValue("sha256:\(digest)"), "size": MCPValue(file.data.count)])
            }),
        ]
    }

    var resources: [[String: MCPValue]] {
        files.map { file in
            file.path == "SKILL.md"
                ? [
                    "uri": MCPValue(file.uri),
                    "name": MCPValue(name),
                    "description": MCPValue(frontmatter["description"] ?? ""),
                    "mimeType": MCPValue(file.mimeType),
                ]
                : ["uri": MCPValue(file.uri), "name": MCPValue("\(name)/\(file.path)"), "mimeType": MCPValue(file.mimeType)]
        }
    }

    static let all: [Self] = {
        guard let root = DahliaBundledSkills.rootURL,
              let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.sorted().compactMap { load(name: $0, directory: root.appending(path: $0)) }
    }()

    private static func uri(_ name: String, _ path: String) -> String { "skill://dahlia/\(name)/\(path)" }

    private static func load(name: String, directory: URL) -> Self? {
        guard let paths = FileManager.default.subpaths(atPath: directory.path) else { return nil }
        let files = paths.sorted().compactMap { path -> File? in
            var isDirectory: ObjCBool = false
            let url = directory.appending(path: path)
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
                  let data = try? Data(contentsOf: url) else { return nil }
            return File(uri: uri(name, path), path: path, data: data)
        }
        guard let skillFile = files.first(where: { $0.path == "SKILL.md" }) else { return nil }
        let frontmatter = parseFrontmatter(String(decoding: skillFile.data, as: UTF8.self))
        guard frontmatter["name"] == name, frontmatter["description"] != nil else { return nil }
        return Self(name: name, frontmatter: frontmatter, files: files)
    }

    /// shortcut: reads only flat `key: value` lines, which is all the bundled skills use; nested YAML needs a parser.
    static func parseFrontmatter(_ content: String) -> [String: String] {
        let lines = content.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return [:] }
        var result: [String: String] = [:]
        for line in lines[1 ..< end] {
            guard let separator = line.range(of: ": ") else { continue }
            result[String(line[..<separator.lowerBound])] = String(line[separator.upperBound...])
        }
        return result
    }
}

extension DahliaMCPServer {
    var skills: [DahliaMCPSkill] {
        DahliaMCPSkill.all.filter {
            (store.allowsWrites || !$0.requiresWrites) && (isAppInternal || $0.name != "slides")
        }
    }

    func skill(_ params: MCPValue?) -> DahliaMCPSkill? {
        let uri = params?.objectValue?["uri"]?.stringValue
        return skills.first { $0.uri == uri }
    }

    func skillFile(_ params: MCPValue?) -> DahliaMCPSkill.File? {
        let uri = params?.objectValue?["uri"]?.stringValue
        return skills.lazy.flatMap(\.files).first { $0.uri == uri }
    }
}

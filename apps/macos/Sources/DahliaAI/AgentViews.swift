import DahliaDomain
import DahliaFoundation
import Foundation

package struct AgentViewDefinition: Identifiable, Codable, Sendable, Equatable {
    package var id: String { path }
    package var name: String
    package var path: String
    package var command: String?
    package var preview: String?

    package init(name: String, path: String = "views/index.html", command: String? = nil, preview: String? = nil) {
        self.name = name
        self.path = path
        self.command = command
        self.preview = preview
    }

    init(_ view: AgentDefinition.View) throws {
        guard Self.validName(view.name.en), view.name.ja.map(Self.validName) ?? true else { throw AgentViews.invalid }
        self.init(name: view.name.localized, path: view.path, command: view.command, preview: view.preview)
    }

    package init(from decoder: Decoder) throws {
        try self.init(AgentDefinition.View(from: decoder))
    }

    private static func validName(_ name: String) -> Bool { name.nilIfBlank != nil && name.count <= 80 }

    package func encode(to encoder: Encoder) throws {
        try AgentDefinition.View(name: .init(en: name), path: path, command: command, preview: preview).encode(to: encoder)
    }

    package var isApp: Bool { command?.nilIfBlank != nil }

    package var valid: Bool {
        guard Self.validName(name) else { return false }
        if !isApp { return AgentLink.validFilePath(path) }
        guard path.hasPrefix("views/"), AgentViews.valid(path), let command, command.utf8.count <= 2048,
              !command.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return false }
        let route = preview ?? "/"
        return route.hasPrefix("/") && !route.hasPrefix("//") && !route.contains("\\") && !route.contains("#")
    }
}

package struct AgentViews: Sendable, Equatable {
    package var definitions: [AgentViewDefinition]
    package var files: [String: String]

    package init(_ definitions: [AgentViewDefinition] = [], files: [String: String] = [:]) {
        self.definitions = definitions
        self.files = files
    }

    static var invalid: AgentInboxService.Failure { .init(message: AgentViewText.invalid) }

    static func valid(_ path: String) -> Bool {
        !path.contains("\\") && !path.contains(":") && path.utf8.count < 1024 &&
            path.components(separatedBy: "/").allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") }
    }

    static func check(_ definitions: [AgentViewDefinition]) throws {
        guard definitions.count <= 32, Set(definitions.map(\.id)).count == definitions.count,
              definitions.allSatisfy(\.valid) else { throw invalid }
    }

    /// Only a newly claimed, still unpublished home receives template files.
    func install(in home: URL) throws {
        for (path, text) in files {
            guard Self.valid(path) else { throw Self.invalid }
            let file = home.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file, options: .withoutOverwriting)
        }
        if !definitions.isEmpty { try Self.save(definitions, home: home, replacing: []) }
    }

    static func read(_ file: URL, limit: Int) throws -> Data {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw invalid }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size <= limit else { throw invalid }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw invalid }
        return data
    }

    static func load(_ home: URL) throws -> [AgentViewDefinition] {
        try decode(AgentConfiguration.load(home)["views"])
    }

    static func decode(_ value: Any?) throws -> [AgentViewDefinition] {
        guard let value else { return [] }
        guard let value = value as? [[String: Any]] else { throw invalid }
        let definitions = try JSONDecoder().decode([AgentViewDefinition].self, from: JSONSerialization.data(withJSONObject: value))
        try check(definitions)
        return definitions
    }

    static func save(
        _ definitions: [AgentViewDefinition], home: URL, replacing original: [AgentViewDefinition]
    ) throws {
        try check(definitions)
        try AgentConfiguration.update(home) { document in
            guard try decode(document["views"]) == original else { throw invalid }
            let stored = document["views"] as? [[String: Any]] ?? []
            document["views"] = try definitions.map { definition in
                var fields = stored.first { $0["path"] as? String == definition.path } ?? [:]
                var name = fields["name"] as? [String: Any] ?? ["en": definition.name]
                let current = try JSONDecoder().decode(AgentDefinition.Text.self, from: JSONSerialization.data(withJSONObject: name))
                if current.localized != definition.name {
                    let language = Locale.current.language.languageCode?.identifier == "ja" && name["ja"] != nil ? "ja" : "en"
                    name[language] = definition.name
                }
                fields["name"] = name
                fields["path"] = definition.path
                fields["command"] = definition.command
                fields["preview"] = definition.preview
                return fields
            }
        }
    }

}

package extension ChatSessionEngine {
    private func viewHome(_ id: String) throws -> URL {
        let home = try botHome(agent(id))
        let parent = URL(fileURLWithPath: CanonicalPath.realPath(home.deletingLastPathComponent()), isDirectory: true)
        let url = parent.appending(path: home.lastPathComponent)
        guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw AgentViews.invalid }
        return url
    }

    func agentViews(_ id: String) throws -> [AgentViewDefinition] {
        try AgentViews.load(viewHome(id))
    }

    func saveAgentViews(_ id: String, definitions: [AgentViewDefinition], replacing original: [AgentViewDefinition]) throws {
        try AgentViews.save(definitions, home: viewHome(id), replacing: original)
    }

    func viewHTML(_ id: String, view: AgentViewDefinition, path: String) throws -> Data {
        guard !view.isApp, AgentLink.validFilePath(path),
              path.components(separatedBy: "/").first == view.path.components(separatedBy: "/").first else { throw AgentViews.invalid }
        return try AgentViews.read(viewHome(id).appending(path: path), limit: 4_194_304)
    }

    func viewProject(_ id: String, view: AgentViewDefinition) throws -> URL {
        guard view.isApp, view.valid, try agentViews(id).contains(view) else { throw AgentViews.invalid }
        let project = try viewHome(id).appending(path: view.path)
        return try PiWorkingDirectory.existingDirectory(project)
    }
}

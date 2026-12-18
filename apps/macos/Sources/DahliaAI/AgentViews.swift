import DahliaDomain
import DahliaFoundation
import Foundation

package struct AgentViewDefinition: Identifiable, Codable, Sendable, Equatable {
    package enum Kind: String, Codable, CaseIterable, Sendable { case html, workspace, app }
    package var id: UUID
    package var name: String
    package var kind: Kind {
        didSet { workspaceRelative = kind == .workspace ? true : nil }
    }

    package var path: String
    package var command: String?
    package var preview: String?
    fileprivate var workspaceRelative: Bool?

    package init(name: String, kind: Kind = .html, path: String = "index.html", command: String? = nil, preview: String? = nil) {
        id = UUID()
        self.name = name
        self.kind = kind
        workspaceRelative = kind == .workspace ? true : nil
        self.path = path
        self.command = command
        self.preview = preview
    }

    package var valid: Bool {
        guard name.nilIfBlank != nil, name.count <= 80 else { return false }
        if kind != .app { return AgentViews.validHTML(path) }
        guard AgentViews.valid(path), let command, command.nilIfBlank != nil, command.utf8.count <= 2048,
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

    package static func validHTML(_ path: String) -> Bool {
        valid(path) && path.lowercased().hasSuffix(".html")
    }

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
        let folder = home.appending(path: "views")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for (path, text) in files {
            guard Self.valid(path) else { throw Self.invalid }
            let file = folder.appending(path: path)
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
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size <= limit,
              let data = try handle.read(upToCount: limit + 1), data.count <= limit else { throw invalid }
        return data
    }

    static func load(_ home: URL, analyzesAccounts: Bool = false) throws -> [AgentViewDefinition] {
        let file = home.appending(path: "views.json")
        var info = stat()
        if lstat(file.path, &info) != 0, errno == ENOENT { return [] }
        var definitions = try JSONDecoder().decode([AgentViewDefinition].self, from: read(file, limit: 262_144))
        // Older workspace views were relative to the worker, which started inside Accounts for analysts.
        for index in definitions.indices where definitions[index].kind == .workspace && definitions[index].workspaceRelative == nil {
            if analyzesAccounts { definitions[index].path = "Accounts/" + definitions[index].path }
            definitions[index].workspaceRelative = true
        }
        try check(definitions)
        return definitions
    }

    static func save(
        _ definitions: [AgentViewDefinition], home: URL, replacing original: [AgentViewDefinition], analyzesAccounts: Bool = false
    ) throws {
        try check(definitions)
        guard try load(home, analyzesAccounts: analyzesAccounts) == original else { throw invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(definitions)
        guard data.count <= 262_144 else { throw invalid }
        try data.write(to: home.appending(path: "views.json"), options: .atomic)
    }
}

package extension ChatSessionEngine {
    private func viewHome(_ id: String) throws -> URL {
        let home = try agentLocator.agentHomeURL(agent(id).directory)
        let parent = URL(fileURLWithPath: CanonicalPath.realPath(home.deletingLastPathComponent()), isDirectory: true)
        let url = parent.appending(path: home.lastPathComponent)
        guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw AgentViews.invalid }
        return url
    }

    func agentViews(_ id: String) throws -> [AgentViewDefinition] {
        try AgentViews.load(viewHome(id), analyzesAccounts: agent(id).settings.workspaceScope?.analyzesAccounts == true)
    }

    func saveAgentViews(_ id: String, definitions: [AgentViewDefinition], replacing original: [AgentViewDefinition]) throws {
        let scope = try agent(id).settings.workspaceScope
        if definitions.contains(where: { $0.kind == .workspace && !original.contains($0) }),
           scope == nil { throw AgentViews.invalid }
        try AgentViews.save(definitions, home: viewHome(id), replacing: original, analyzesAccounts: scope?.analyzesAccounts == true)
    }

    func viewHTML(_ id: String, view: AgentViewDefinition, path: String) throws -> Data {
        guard view.kind != .app, AgentViews.validHTML(path) else { throw AgentViews.invalid }
        let root: URL
        if view.kind == .workspace {
            guard let scope = try agent(id).settings.workspaceScope else { throw AgentViews.invalid }
            root = try PiWorkingDirectory.workerDirectory(root: workingDirectory.url(defaults: preferences), scope: scope)
        } else {
            root = try viewHome(id).appending(path: "views")
        }
        return try AgentViews.read(root.appending(path: path), limit: 4_194_304)
    }

    func viewProject(_ id: String, view: AgentViewDefinition) throws -> URL {
        guard view.kind == .app, view.valid, try agentViews(id).contains(view) else { throw AgentViews.invalid }
        let project = try viewHome(id).appending(path: "views").appending(path: view.path)
        return try PiWorkingDirectory.existingDirectory(project)
    }
}

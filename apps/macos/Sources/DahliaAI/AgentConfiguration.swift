import DahliaFoundation
import Foundation

/// Coordinates the app's identity refreshes and view edits without replacing fields owned by the other writer.
enum AgentConfiguration {
    static func refresh(_ home: URL, agent: AgentRecord) throws {
        let fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(agent.portableDefinition)) as? [String: Any] ?? [:]
        try update(home) { document in
            if let schema = document["schemaVersion"] as? Int, schema != 2 { throw AgentViews.invalid }
            for (key, value) in fields where key != "views" {
                document[key] = merge(value, into: document[key])
            }
            var tools = document["tools"] as? [String: Any] ?? [:]
            tools["allowed"] = agent.portableDefinition.tools.allowed.map { $0 as Any } ?? NSNull()
            document["tools"] = tools
            if let views = document["views"] {
                _ = try AgentViews.decode(views)
            } else {
                document["views"] = [] as [Any]
            }
        }
    }

    private static func merge(_ value: Any, into previous: Any?) -> Any {
        guard let fields = value as? [String: Any], var stored = previous as? [String: Any] else { return value }
        for (key, value) in fields {
            stored[key] = merge(value, into: stored[key])
        }
        return stored
    }

    static func load(_ home: URL) throws -> [String: Any] {
        var document: [String: Any] = [:]
        try update(home) { document = $0 }
        return document
    }

    static func update(_ home: URL, _ change: (inout [String: Any]) throws -> Void) throws {
        let parent = URL(fileURLWithPath: CanonicalPath.realPath(home.deletingLastPathComponent()), isDirectory: true)
        let home = parent.appending(path: home.lastPathComponent, directoryHint: .isDirectory)
        guard try home.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw AgentViews.invalid }
        let file = home.appending(path: "agent.json")
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forMerging, error: &coordinationError) { _ in
            result = Result {
                let original = try contents(file)
                var document: [String: Any]
                if let original {
                    guard let value = try JSONSerialization.jsonObject(with: original) as? [String: Any] else { throw AgentViews.invalid }
                    document = value
                } else { document = [:] }
                let stored = document
                try change(&document)
                let data: Data? = if original == nil || !NSDictionary(dictionary: document).isEqual(to: stored) {
                    try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                } else { nil }
                guard (data?.count ?? 0) <= 262_144, try contents(file) == original else { throw AgentViews.invalid }
                if let data {
                    try data.write(to: file, options: .atomic)
                }

            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw AgentViews.invalid }
        try result.get()
    }

    private static func contents(_ url: URL) throws -> Data? {
        var info = stat()
        if lstat(url.path, &info) != 0, errno == ENOENT { return nil }
        return try AgentViews.read(url, limit: 262_144)
    }

}

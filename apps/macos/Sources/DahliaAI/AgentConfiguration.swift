import DahliaFoundation
import Foundation

/// Coordinates the app's identity refreshes and view edits without replacing fields owned by the other writer.
enum AgentConfiguration {
    static func load(_ home: URL) throws -> [String: Any] {
        var document: [String: Any] = [:]
        try update(home) { document = $0 }
        return document
    }

    static func update(_ home: URL, importingLegacyViews: Bool = true, _ change: (inout [String: Any]) throws -> Void) throws {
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
                let legacy = home.appending(path: "views.json")
                let previous = importingLegacyViews ? try contents(legacy) : nil
                if let previous {
                    let migrated = try migrate(previous)
                    if let current = document["views"], try AgentViews.decode(current) != AgentViews.decode(migrated) { throw AgentViews.invalid }
                    document["views"] = document["views"] ?? migrated
                }
                try change(&document)
                let data: Data? = if original == nil || !NSDictionary(dictionary: document).isEqual(to: stored) {
                    try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                } else { nil }
                guard (data?.count ?? 0) <= 262_144, try contents(file) == original,
                      try !importingLegacyViews || (contents(legacy) == previous) else { throw AgentViews.invalid }
                if let data {
                    try data.write(to: file, options: .atomic)
                }
                if let previous {
                    guard try contents(legacy) == previous else { throw AgentViews.invalid }
                    try FileManager.default.removeItem(at: legacy)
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

    private static func migrate(_ data: Data) throws -> [[String: Any]] {
        guard var views = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw AgentViews.invalid }
        for index in views.indices {
            views[index].removeValue(forKey: "id")
            guard let kind = views[index].removeValue(forKey: "kind") as? String,
                  let path = views[index]["path"] as? String, ["html", "work", "app"].contains(kind) else { throw AgentViews.invalid }
            views[index]["path"] = (kind == "work" ? "work/" : "views/") + path
            if kind != "app" {
                views[index].removeValue(forKey: "command")
                views[index].removeValue(forKey: "preview")
            } else if (views[index]["command"] as? String)?.nilIfBlank == nil { throw AgentViews.invalid }
        }
        _ = try AgentViews.decode(views)
        return views
    }
}

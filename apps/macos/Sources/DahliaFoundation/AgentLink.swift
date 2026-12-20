import Foundation

/// Agent folders stay fixed when display names change. File links are relative to the agent home.
package struct AgentLink: Equatable, Sendable {
    package let directory: String
    package let filePath: String?

    package init?(directory: String, filePath: String? = nil) {
        guard Self.validComponent(directory), filePath.map(Self.validFilePath) ?? true else { return nil }
        self.directory = directory
        self.filePath = filePath
    }

    package init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "dahlia", parts.host?.lowercased() == "agents",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.query == nil else { return nil }
        let encoded = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        let components = encoded.compactMap(\.removingPercentEncoding)
        guard components.count == encoded.count, components.count >= 2, components.allSatisfy(Self.validComponent) else { return nil }
        if components.count == 2, components[1] == "chat" {
            self.init(directory: components[0])
        } else if components.count >= 4, components[1] == "view" {
            self.init(directory: components[0], filePath: components.dropFirst(2).joined(separator: "/"))
        } else { return nil }
    }

    package var url: URL {
        var parts = URLComponents()
        parts.scheme = "dahlia"
        parts.host = "agents"
        parts.path = "/\(directory)/" + (filePath.map { "view/" + $0 } ?? "chat")
        return parts.url!
    }

    package func path(inSameRootAs source: Self) -> String? {
        guard directory == source.directory, let filePath, let sourcePath = source.filePath,
              filePath.components(separatedBy: "/").first == sourcePath.components(separatedBy: "/").first else { return nil }
        return filePath
    }

    package static func validFilePath(_ path: String) -> Bool {
        let parts = path.components(separatedBy: "/")
        return !path.contains("\\") && path.utf8.count < 1024 && parts.count >= 2 && ["work", "views"].contains(parts[0])
            && parts.allSatisfy(validComponent) && ["html", "md", "markdown"].contains((path as NSString).pathExtension.lowercased())
    }

    private static func validComponent(_ value: String) -> Bool {
        !value.isEmpty && !value.hasPrefix(".") && !value.contains(where: { "/:".contains($0) })
            && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}

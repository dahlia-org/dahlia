import Foundation

package struct ChatSlashCommand: Decodable, Identifiable, Equatable, Sendable {
    package let name: String
    package let description: String?
    package let source: String
    package var sourceInfo: SourceInfo?

    package struct SourceInfo: Decodable, Equatable, Sendable {
        package let path: String?
        package init(path: String?) { self.path = path }
    }

    package init(name: String, description: String?, source: String, sourceInfo: SourceInfo? = nil) {
        self.name = name
        self.description = description
        self.source = source
        self.sourceInfo = sourceInfo
    }

    package var id: String { name }

    package var displayName: String {
        source == "skill" && name.hasPrefix("skill:") ? String(name.dropFirst("skill:".count)) : name
    }

    package var skillFileURL: URL? {
        guard source == "skill", let path = sourceInfo?.path, path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path)
    }

}

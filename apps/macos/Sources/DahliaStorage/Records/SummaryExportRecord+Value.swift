import Foundation

package struct SummaryExportRecord: Codable, Equatable, Sendable {
    package var meetingId: UUID
    package var type: SummaryExportType
    /// `workspace` は Workspace 相対 URL、それ以外は完全な URL。
    package var url: String
    package var createdAt: Date
    package var updatedAt: Date

    package var googleDocumentID: String? {
        guard type == .googleDocs,
              let url = URL(string: url)
        else { return nil }
        let components = url.pathComponents
        guard let documentMarkerIndex = components.firstIndex(of: "d"),
              components.indices.contains(components.index(after: documentMarkerIndex))
        else { return nil }
        return components[components.index(after: documentMarkerIndex)].nilIfBlank
    }

    package var workspaceRelativePath: String? {
        guard type == .workspace,
              let components = URLComponents(string: url),
              components.scheme?.lowercased() == SummaryExportType.workspace.rawValue,
              components.host?.nilIfBlank == nil
        else { return nil }
        return String(components.path.drop(while: { $0 == "/" })).nilIfBlank
    }

    package static func workspaceURL(relativePath: String) -> String? {
        guard let relativePath = relativePath.nilIfBlank else { return nil }
        let normalizedPath = String(relativePath.drop(while: { $0 == "/" }))
        guard !normalizedPath.isEmpty else { return nil }

        var components = URLComponents()
        components.scheme = SummaryExportType.workspace.rawValue
        components.host = ""
        components.path = "/" + normalizedPath
        return components.string
    }

    package static func googleDocsURL(fileId: String) -> String? {
        URL(string: "https://docs.google.com/document/d")?
            .appending(path: fileId)
            .appending(path: "edit")
            .absoluteString
    }

    package init(
        meetingId: UUID,
        type: SummaryExportType,
        url: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.meetingId = meetingId
        self.type = type
        self.url = url
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

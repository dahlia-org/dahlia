import DahliaFoundation
import Foundation

/// Shared Workspace summary path validation and atomic file writing for App and MCP.
package enum SummaryExportService {
    package static func resolveSummaryFileURL(
        projectURL: URL?,
        workspaceURL: URL,
        storedSummaryRelativePath: String?,
        meetingId: UUID,
        summaryFileName: String
    ) throws -> URL {
        if let existing = WorkspaceSummaryFileLocator.findSummaryFile(
            storedRelativePath: storedSummaryRelativePath,
            workspaceURL: workspaceURL
        ) {
            try validateSummaryFile(existing, workspaceURL: workspaceURL)
            return existing
        }

        let directoryURL = projectURL ?? workspaceURL
        try prepareOutputDirectory(directoryURL, workspaceURL: workspaceURL)
        let preferredURL = directoryURL.appendingPathComponent(summaryFileName)
        guard FileManager.default.fileExists(atPath: preferredURL.path) else {
            return preferredURL
        }

        let fileExtension = preferredURL.pathExtension
        let stem = preferredURL.deletingPathExtension().lastPathComponent
        let disambiguatedName = fileExtension.isEmpty
            ? "\(stem)-\(meetingId.uuidString)"
            : "\(stem)-\(meetingId.uuidString).\(fileExtension)"
        let disambiguatedURL = directoryURL.appendingPathComponent(disambiguatedName)
        guard !FileManager.default.fileExists(atPath: disambiguatedURL.path) else {
            throw ProjectWorkspaceError.summaryFileAlreadyExists(disambiguatedURL.lastPathComponent)
        }
        return disambiguatedURL
    }

    package static func writeSummaryFile(fileURL: URL, markdown: String) throws -> URL {
        try Data(markdown.utf8).write(to: fileURL, options: .atomic)
        return fileURL
    }

    private static func prepareOutputDirectory(_ directoryURL: URL, workspaceURL: URL) throws {
        let fileManager = FileManager.default
        let root = workspaceURL.standardizedFileURL
        let destination = directoryURL.standardizedFileURL
        let rootComponents = root.pathComponents
        guard destination.pathComponents.starts(with: rootComponents),
              (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            throw ProjectWorkspaceError.invalidSummaryOutputDestination
        }

        var current = root
        for component in destination.pathComponents.dropFirst(rootComponents.count) {
            current.append(path: component, directoryHint: .isDirectory)
            if fileManager.fileExists(atPath: current.path) {
                let values = try current.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true,
                      values.isSymbolicLink != true,
                      isInsideWorkspace(current, workspaceURL: root) else {
                    throw ProjectWorkspaceError.invalidSummaryOutputDestination
                }
            } else {
                try fileManager.createDirectory(at: current, withIntermediateDirectories: false)
            }
        }
    }

    private static func validateSummaryFile(_ fileURL: URL, workspaceURL: URL) throws {
        let root = workspaceURL.standardizedFileURL
        let file = fileURL.standardizedFileURL
        let rootComponents = root.pathComponents
        guard file.pathComponents.starts(with: rootComponents),
              isInsideWorkspace(file, workspaceURL: root) else {
            throw ProjectWorkspaceError.invalidSummaryOutputDestination
        }

        var current = root
        for component in file.pathComponents.dropFirst(rootComponents.count) {
            current.append(path: component)
            let values = try current.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values.isSymbolicLink != true else {
                throw ProjectWorkspaceError.invalidSummaryOutputDestination
            }
        }
    }

    private static func isInsideWorkspace(_ url: URL, workspaceURL: URL) -> Bool {
        let rootPath = workspaceURL.resolvingSymlinksInPath().standardizedFileURL.path
        let candidatePath = url.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return candidatePath == rootPath || candidatePath.hasPrefix(prefix)
    }
}

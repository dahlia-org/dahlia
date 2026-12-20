import DahliaFoundation
import Foundation

extension AgentHome {
    /// Do not repair identity files before deleting: a replaced or foreign home must be left alone.
    static func deletionURL(agent: AgentRecord, locator: PiAgentDirectoryLocator) throws -> URL? {
        let directory = agent.directory
        guard !directory.isEmpty, directory != ".", directory != "..", !directory.contains("/"), !directory.contains("\\") else {
            throw CocoaError(.fileReadNoPermission)
        }
        let candidates = [locator.agentHomeURL(directory), locator.legacyAgentsURL.appending(path: directory)]
        let existing = try candidates.filter { url in
            var info = stat()
            if lstat(url.path, &info) == 0 { return true }
            if errno == ENOENT { return false }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard existing.count <= 1 else { throw CocoaError(.fileWriteFileExists) }
        guard let home = existing.first else { return nil }
        let values = try home.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true,
              let metadata = try JSONSerialization.jsonObject(with: Data(contentsOf: home.appending(path: "agent.json"))) as? [String: Any],
              metadata["id"] as? String == agent.id else { throw CocoaError(.fileReadNoPermission) }
        return home
    }

    static func moveToTrash(_ home: URL) throws -> URL {
        var trashedURL: NSURL?
        try FileManager.default.trashItem(at: home, resultingItemURL: &trashedURL)
        guard let trashedURL else { throw CocoaError(.fileWriteUnknown) }
        return trashedURL as URL
    }
}

import DahliaFoundation
import Foundation

extension AgentHome {
    static func directoryIdentity(_ home: URL) throws -> String {
        var info = stat()
        guard lstat(home.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw CocoaError(.fileReadNoPermission) }
        return "\(info.st_dev):\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec)"
    }

    static func owns(_ home: URL, agent: AgentRecord) throws -> Bool {
        let parent = URL(fileURLWithPath: CanonicalPath.realPath(home.deletingLastPathComponent()), isDirectory: true)
        let file = parent.appending(path: home.lastPathComponent).appending(path: "agent.json")
        guard let metadata = try JSONSerialization.jsonObject(with: AgentViews.read(file, limit: 262_144)) as? [String: Any]
        else { return false }
        guard metadata["schemaVersion"] as? Int == 2, let expected = agent.settings.homeIdentity else { return false }
        return try directoryIdentity(home) == expected && metadata["id"] as? String == agent.portableDefinition.id
    }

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
              try owns(home, agent: agent) else { throw CocoaError(.fileReadNoPermission) }
        return home
    }

    static func moveToTrash(_ home: URL) throws -> URL {
        var trashedURL: NSURL?
        try FileManager.default.trashItem(at: home, resultingItemURL: &trashedURL)
        guard let trashedURL else { throw CocoaError(.fileWriteUnknown) }
        return trashedURL as URL
    }
}

import DahliaDomain
import DahliaFoundation
import Foundation

/// The folder Dahlia AI's chat works in, set per account under Security. It is writable without additional grants,
/// so it is a folder the user can see rather than one inside Application Support.
package struct PiWorkingDirectory: Sendable {
    package nonisolated static func defaultsKey() -> String {
        "piWorkingDirectory.\(AppAccount.key)"
    }

    /// Outside `~/Documents`, which macOS guards with a permission prompt and may sync to iCloud.
    package nonisolated static var defaultPath: String {
        DahliaApplicationSupport.profile() == .production ? "~/Dahlia" : "~/Dahlia-Development"
    }

    /// Chat writes this folder freely, so it must hold nothing that runs outside chat's sandbox: not the home folder
    /// itself (shell profiles, tools installed under it, among them Pi), not the Library folder (app settings), and
    /// not `~/.dahlia` (the agent's settings and installed code).
    package nonisolated static func isAllowed(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        let folder = URL(fileURLWithPath: path).standardizedFileURL.path
        return path.hasPrefix("/") && !(home + "/").hasPrefix(folder == "/" ? "/" : folder + "/")
            && [home + "/Library", home + "/.dahlia"].allSatisfy { folder != $0 && !folder.hasPrefix($0 + "/") }
    }

    /// Whether the folder is, or contains, a folder on the search path Pi is found and started with. Chat could
    /// replace `pi` there, or put a command in front of the one Pi means to run, and it would run outside the sandbox.
    package nonisolated static func holdsCommands(_ folder: URL, searchPath: String, cwd: URL? = nil) -> Bool {
        let folder = CanonicalPath.realPath(folder)
        return searchPath.split(separator: ":").contains { entry in
            let entry = CanonicalPath.realPath(URL(
                fileURLWithPath: String(entry),
                relativeTo: cwd.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
            ))
            return entry == folder || entry.hasPrefix(folder + "/")
        }
    }

    private static let ownerFile = ".dahlia-workspace-id"

    private static func owner(_ folder: URL) -> String? {
        let marker = folder.appending(path: ownerFile)
        guard let values = try? marker.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink == false, let size = values.fileSize, size <= 36,
              let id = try? String(contentsOf: marker, encoding: .utf8) else { return nil }
        return id
    }

    /// A folder outlives its last agent. Reserve unknown folders too, without adopting their contents.
    static func workspaceFolders(root: URL) -> [String: UUID?] {
        let parent = root.appending(path: "Workspaces")
        guard (try? parent.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let folders = try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isSymbolicLinkKey])
        else { return [:] }
        var result: [String: UUID?] = [:]
        for folder in folders {
            let linked = try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
            let id = linked == false ? owner(folder).flatMap(UUID.init(uuidString:)) : nil
            let name = folder.lastPathComponent
            let valid = id.flatMap { AgentSettings.WorkspaceScope(workspaceID: $0, workspaceFolder: name) }
            result.updateValue(valid?.workspaceID, forKey: name)
        }
        return result
    }

    /// Check every component without following links and keep the spelling the volume actually uses.
    static func existingDirectory(_ url: URL) throws -> URL {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw PiRuntimeError.launchFailed(L10n.agentWorkingDirectoryNotAllowed) }
        defer { close(fd) }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &path) == 0 else { throw PiRuntimeError.launchFailed(L10n.agentWorkingDirectoryNotAllowed) }
        let name = String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: name, isDirectory: true)
    }

    /// Never follow an existing link into another Workspace when preparing a worker's sandbox root.
    static func workerDirectory(root: URL, scope: AgentSettings.WorkspaceScope) throws -> URL {
        var folder = URL(fileURLWithPath: CanonicalPath.realPath(root), isDirectory: true)
        for (index, component) in scope.pathComponents.enumerated() {
            folder.append(path: component, directoryHint: .isDirectory)
            let created = mkdir(folder.path, 0o700) == 0
            if !created, errno != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            folder = try existingDirectory(folder)
            if index == 1 {
                let id = scope.workspaceID?.uuidString ?? AgentSettings.WorkspaceScope.all.workspaceFolder
                if created {
                    try Data(id.utf8).write(to: folder.appending(path: ownerFile), options: .withoutOverwriting)
                }
                guard owner(folder) == id else { throw AgentInboxService.Failure(message: L10n.agentAnalysisConflict) }
            }
        }
        return folder
    }

    /// Tests keep chat out of the home folder.
    package var override: URL?

    /// The account's folder, created when missing.
    package func url(defaults: PreferencesAccess, create: Bool = true) throws -> URL {
        let configured = (defaults.string(for: PreferenceKey(Self.defaultsKey())) ?? "")
            .trimmingCharacters(in: .whitespaces).nilIfBlank ?? Self.defaultPath
        let path = (configured as NSString).expandingTildeInPath
        guard override != nil || Self.isAllowed(path) else {
            throw PiRuntimeError.launchFailed(L10n.agentWorkingDirectoryNotAllowed)
        }
        let url = override ?? URL(fileURLWithPath: path, isDirectory: true)
        do {
            if create { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        } catch {
            throw PiRuntimeError.launchFailed(error.localizedDescription)
        }
        // The folder Seatbelt will see: another spelling, letter case, or a link must not reach a refused folder.
        guard override != nil || Self.isAllowed(CanonicalPath.realPath(url), home: CanonicalPath.realPath(URL(fileURLWithPath: NSHomeDirectory())))
        else {
            throw PiRuntimeError.launchFailed(L10n.agentWorkingDirectoryNotAllowed)
        }
        return url
    }

    package init(override: URL? = nil) {
        self.override = override
    }
}

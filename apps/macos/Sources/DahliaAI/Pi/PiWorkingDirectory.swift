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

    /// Tests keep chat out of the home folder.
    package var override: URL?

    /// The account's folder, created when missing.
    package func url(defaults: PreferencesAccess) throws -> URL {
        let configured = (defaults.string(for: PreferenceKey(Self.defaultsKey())) ?? "")
            .trimmingCharacters(in: .whitespaces).nilIfBlank ?? Self.defaultPath
        let path = (configured as NSString).expandingTildeInPath
        guard override != nil || Self.isAllowed(path) else {
            throw PiRuntimeError.launchFailed(L10n.agentWorkingDirectoryNotAllowed)
        }
        let url = override ?? URL(fileURLWithPath: path, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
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

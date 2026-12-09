import DahliaDomain
import DahliaFoundation
import Foundation

/// Additional disk access for this account's chat on this Mac. Never synchronized to a server.
package struct PiFileAccessSettings: Codable, Equatable, Sendable {
    package enum Access: String, Codable, CaseIterable, Sendable {
        case readOnly
        case readWrite
    }

    package struct Grant: Codable, Equatable, Identifiable, Sendable {
        package var id = UUID.v7()
        package let path: String
        package let isDirectory: Bool
        package var access: Access = .readOnly

        package init(id: UUID = .v7(), path: String, isDirectory: Bool, access: Access = .readOnly) {
            self.id = id
            self.path = path
            self.isDirectory = isDirectory
            self.access = access
        }
    }

    package var grants: [Grant] = []

    package static func defaultsKey() -> String {
        "piFileAccess.\(AppAccount.key)"
    }

    package static func load(defaults: PreferencesAccess) -> Self {
        defaults.optionalValue(for: PreferenceKey<Data>(defaultsKey())).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    package func save(defaults: PreferencesAccess) {
        defaults.set(try? JSONEncoder().encode(self), for: PreferenceKey(Self.defaultsKey()))
    }

    /// Resolve and validate off MainActor, both when editing and when launching (PATH or symlinks may have changed).
    package static func resolved(
        _ grant: Grant,
        searchPath: String,
        home: String = NSHomeDirectory(),
        cwd: URL? = nil,
        environment: [String: String] = [:]
    ) throws -> Grant {
        guard grant.path.hasPrefix("/") else { throw PiRuntimeError.launchFailed(L10n.agentFileAccessNotAllowed) }
        let path = CanonicalPath.realPath(URL(fileURLWithPath: grant.path))
        if grant.access == .readWrite {
            let containsCommands = searchPath.split(separator: ":").contains { entry in
                let commandFolder = CanonicalPath.realPath(URL(
                    fileURLWithPath: String(entry),
                    relativeTo: cwd.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
                ))
                return path == commandFolder || path.hasPrefix(commandFolder + "/")
                    || (grant.isDirectory && commandFolder.hasPrefix(path + "/"))
            }
            guard PiWorkingDirectory.isAllowed(path, home: CanonicalPath.realPath(URL(fileURLWithPath: home))), !containsCommands,
                  try !(Self.overlapsShellStartupFiles(path, isDirectory: grant.isDirectory, home: home, environment: environment, cwd: cwd))
            else {
                throw PiRuntimeError.launchFailed(L10n.agentFileAccessNotAllowed)
            }
        }
        return Grant(id: grant.id, path: path, isDirectory: grant.isDirectory, access: grant.access)
    }

    /// Standard startup inputs plus explicit startup locations from the actual launch environment.
    /// Keep both spellings so a symlink's target and replacement of the link itself stay protected.
    package nonisolated static func shellStartupPaths(
        home: String = NSHomeDirectory(), environment: [String: String], cwd: URL? = nil
    ) throws -> [String] {
        let base = cwd.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
        func url(_ value: String) -> URL {
            let path = value == "~" ? home : value.hasPrefix("~/") ? home + value.dropFirst() : value
            return URL(fileURLWithPath: path, relativeTo: base)
        }
        let zsh = [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".zlogout"]
        let names = zsh + [".bashrc", ".bash_profile", ".bash_login", ".bash_logout", ".profile", ".cshrc", ".tcshrc", ".login", ".logout"]
        var paths: [URL] = []
        let homes = [url(home)] + (environment["HOME"].flatMap(\.nilIfBlank).map { [url($0)] } ?? [])
        for folder in homes {
            paths += names.map { folder.appending(path: $0) }
            paths.append(folder.appending(path: ".config/fish"))
        }
        if let folder = environment["ZDOTDIR"]?.nilIfBlank { paths += zsh.map { url(folder).appending(path: $0) } }
        if let folder = environment["XDG_CONFIG_HOME"]?.nilIfBlank { paths.append(url(folder).appending(path: "fish")) }
        for name in ["BASH_ENV", "ENV"] {
            if let file = environment[name]?.nilIfBlank {
                // Bourne shells expand these values. Accept paths, never evaluate shell expressions outside Seatbelt.
                guard !file.contains("$"), !file.contains("`"), !file.hasPrefix("~") || file == "~" || file.hasPrefix("~/") else {
                    throw PiRuntimeError.launchFailed(L10n.agentShellStartupPathRequired)
                }
                paths.append(url(file))
            }
        }
        return Set(paths.flatMap { [$0.path, CanonicalPath.realPath($0)] }).sorted()
    }

    package nonisolated static func overlapsShellStartupFiles(
        _ path: String,
        isDirectory: Bool,
        home: String = NSHomeDirectory(),
        environment: [String: String],
        cwd: URL? = nil
    ) throws -> Bool {
        try shellStartupPaths(home: home, environment: environment, cwd: cwd).contains {
            path == $0 || path.hasPrefix($0 + "/") || (isDirectory && $0.hasPrefix(path + "/"))
        }
    }

    package init(grants: [Grant] = []) {
        self.grants = grants
    }
}

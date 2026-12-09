import DahliaDomain
import DahliaFoundation
import Foundation

/// What the user wrote about themselves (name, work, anything, in any format). Chats, agents, and summaries on this Mac
/// get it as written, so they know who the user is and how their name is spelled.
package enum UserProfile {
    /// The file the user chose instead of Dahlia's own, such as one another tool keeps up to date. Empty for Dahlia's own.
    package static func filePathKey() -> String {
        "userProfileFilePath.\(AppAccount.key)"
    }

    /// Dahlia's own file, edited in Settings: `~/.dahlia/profile.md` in a released build, beside the agents' homes.
    package static func managedURL(locator: PiAgentDirectoryLocator = .init()) -> URL {
        locator.piDirectoryURL.deletingLastPathComponent().appending(path: "profile.md")
    }

    package static func url(defaults: UserDefaults, locator: PiAgentDirectoryLocator = .init()) -> URL {
        guard let path = defaults.string(forKey: filePathKey()), !path.isEmpty else { return managedURL(locator: locator) }
        return URL(filePath: path)
    }

    package static func load(locator: PiAgentDirectoryLocator = .init(), preferences: PreferencesAccess = PreferencesAccess()) async -> String {
        await read(preferences.withDefaults { url(defaults: $0, locator: locator) })
    }

    /// Empty when the file is missing or unreadable, so a moved profile never stops a chat or a summary.
    @concurrent package static func read(_ url: URL) async -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    @concurrent package static func save(_ text: String, locator: PiAgentDirectoryLocator = .init()) async throws {
        let url = managedURL(locator: locator)
        try PiAgentDirectoryLocator.createPrivateDirectory(url.deletingLastPathComponent())
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// The system prompt section, or nil for a blank profile. The heading keeps a profile that is only a path literal text.
    package static func prompt(_ profile: String?) -> String? {
        guard let profile, profile.nilIfBlank != nil else { return nil }
        return "# About the user\nThe user wrote this about themselves. Use it to know who they are and to spell their name, "
            + "colleagues, and terms correctly.\n\n" + profile
    }
}

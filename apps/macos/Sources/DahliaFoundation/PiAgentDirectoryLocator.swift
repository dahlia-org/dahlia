import CryptoKit
import Foundation

/// The app's one account keeps Pi's files in `pi` (`~/.dahlia/pi` in a released build): credentials, `models.json`,
/// chat sessions, and the skills every agent shares, whose path never moves; another runtime would keep its own folder
/// beside it and link to these skills. Agent homes and work live separately in `~/Dahlia/agents`.
/// `accounts/<account id>/pi` is only read as the migration source and removed with its Dahlia account. Pi never
/// reads `~/.pi`.
package struct PiAgentDirectoryLocator: Sendable {
    private let applicationSupportURL: URL?

    package init(applicationSupportURL: URL? = nil) {
        self.applicationSupportURL = applicationSupportURL
    }

    private var rootURL: URL {
        applicationSupportURL.map { $0.appending(path: "Dahlia", directoryHint: .isDirectory) }
            ?? DahliaApplicationSupport.currentDirectoryURL
    }

    private var accountsURL: URL { rootURL.appending(path: "accounts", directoryHint: .isDirectory) }

    /// Pi's agent directory for the app's one account. A locator given a folder (tests) keeps it inside that folder.
    package var piDirectoryURL: URL {
        guard applicationSupportURL == nil else { return rootURL.appending(path: "pi", directoryHint: .isDirectory) }
        return DahliaApplicationSupport.piDirectoryURL(profile: DahliaApplicationSupport.profile())
    }

    /// An account's agent directory before the app had one account (`accounts/<local or account id>/pi`).
    package func legacyAgentURL(accountKey: String) -> URL {
        accountsURL.appending(path: accountKey, directoryHint: .isDirectory).appending(path: "pi", directoryHint: .isDirectory)
    }

    package static var defaultWorkingDirectoryPath: String {
        workingDirectoryPath(profile: DahliaApplicationSupport.profile(), developmentDirectory: DahliaApplicationSupport.embeddedDevelopmentDirectory)
    }

    package static func workingDirectoryPath(profile: DahliaRuntimeProfile, developmentDirectory: URL?) -> String {
        guard profile == .development else { return "~/Dahlia" }
        guard let developmentDirectory else { return "~/Dahlia-Development" }
        let identity = developmentDirectory.standardizedFileURL.path
        let id = SHA256.hash(data: Data(identity.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "~/Dahlia-Development/worktrees/\(id)"
    }

    /// A test locator keeps both locations inside its disposable root.
    package var agentsURL: URL {
        let work = applicationSupportURL.map { $0.appending(path: "Dahlia-Work", directoryHint: .isDirectory) }
            ?? URL(fileURLWithPath: (Self.defaultWorkingDirectoryPath as NSString).expandingTildeInPath, isDirectory: true)
        return work.appending(path: "agents", directoryHint: .isDirectory)
    }

    package var legacyAgentsURL: URL {
        piDirectoryURL.deletingLastPathComponent().appending(path: "agents", directoryHint: .isDirectory)
    }

    package func agentHomeURL(_ directory: String) -> URL {
        agentsURL.appending(path: directory, directoryHint: .isDirectory)
    }

    package func agentURL() throws -> URL {
        let url = piDirectoryURL
        try Self.createPrivateDirectory(url)
        try Self.createPrivateDirectory(url.appending(path: "skills", directoryHint: .isDirectory))
        return url
    }

    package func sessionsURL() throws -> URL {
        let url = try agentURL().appending(path: "sessions/shared", directoryHint: .isDirectory)
        try Self.createPrivateDirectory(url)
        return url
    }

    /// Chats belong to the account that ran them, like its models; a workspace moved to another account leaves them.
    package func sessionsURL(workspaceID: UUID) throws -> URL {
        let url = try agentURL()
            .appending(path: "sessions/\(workspaceID.uuidString.lowercased())", directoryHint: .isDirectory)
        try Self.createPrivateDirectory(url)
        return url
    }

    /// Removes an account's folder and its Codex-era home, which holds the same kind of data.
    package func removeAccountDirectory(connectionID: UUID) throws {
        let url = accountsURL.appending(path: connectionID.uuidString.lowercased(), directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        let legacyHome = rootURL.appending(path: "CodexAccounts/\(connectionID.uuidString.lowercased())", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: legacyHome.path) {
            try FileManager.default.removeItem(at: legacyHome)
        }
    }

    /// Stable installation ID that Sign in with ChatGPT requires.
    package func deviceID() throws -> String {
        let url = try agentURL().appending(path: "dahlia-device-id")
        if let id = try? String(contentsOf: url, encoding: .utf8), UUID(uuidString: id) != nil {
            return id
        }
        let id = UUID().uuidString.lowercased()
        try Data(id.utf8).write(to: url, options: .atomic)
        return id
    }

    package static func createPrivateDirectory(_ url: URL) throws {
        do {
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        } catch {
            throw PiRuntimeError.launchFailed(error.localizedDescription)
        }
    }
}

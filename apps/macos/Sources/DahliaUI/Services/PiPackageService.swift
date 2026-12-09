import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

/// Package declarations and installations belong to the same account directory as Pi's sessions and credentials.
package actor PiPackageService {
    private var isBusy = false
    private let preferences: PreferencesAccess
    private let locator: PiAgentDirectoryLocator

    package init(locator: PiAgentDirectoryLocator = .init(), preferences: PreferencesAccess = PreferencesAccess()) {
        self.preferences = preferences
        self.locator = locator
    }

    package func packages() throws -> [String] {
        try Self.packageSources(in: locator.agentURL().appending(path: "settings.json"))
    }

    package func isWebAccessInstalled() -> Bool {
        guard let agentURL = try? locator.agentURL() else { return false }
        return FileManager.default.fileExists(atPath: AgentWebAccessSettings.entryURL(agentURL: agentURL).path)
    }

    package func webAccessConfiguration() throws -> AgentWebAccessSettings.Configuration {
        try AgentWebAccessSettings.load(agentURL: locator.agentURL())
    }

    package func saveWebAccessConfiguration(_ configuration: AgentWebAccessSettings.Configuration) throws {
        try AgentWebAccessSettings.save(configuration, agentURL: locator.agentURL())
    }

    package nonisolated static func packageSources(in url: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let settings = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        return Array(Set((settings.objectValue?["packages"]?.arrayValue ?? []).compactMap {
            $0.stringValue ?? $0.objectValue?["source"]?.stringValue
        })).sorted()
    }

    /// A card's name: the package or repository, without its scope's source prefix, version, or ref.
    package nonisolated static func displayName(_ source: String) -> String {
        var name = source.hasPrefix("npm:") ? String(source.dropFirst(4)) : String(source.split { $0 == "/" || $0 == ":" }.last ?? Substring(source))
        // A leading `@` is an npm scope, not a version.
        if let at = name.dropFirst().lastIndex(of: "@") { name = String(name[..<at]) }
        return name.hasSuffix(".git") ? String(name.dropLast(4)) : name
    }

    package nonisolated static func source(_ input: String) throws -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(where: { $0.isWhitespace || $0.isNewline }),
              ["npm:", "git:", "https://", "http://", "ssh://", "git@"].contains(where: value.hasPrefix)
        else { throw PackageError.invalidSource }
        return value
    }

    package func change(_ input: String, installing: Bool) async throws {
        let source = try installing ? Self.source(input) : input
        guard !source.isEmpty, !source.hasPrefix("-") else { throw PackageError.invalidSource }
        if installing, AgentAutoReviewSettings.isPackage(source) { throw PackageError.builtInPackage }
        guard !isBusy else { throw PackageError.busy }
        isBusy = true
        defer { isBusy = false }
        let directory = try locator.agentURL()
        let executable = try preferences.withDefaults { try PiBundle.executableURL(defaults: $0) }
        let environment = try Self.environment(
            directory: directory,
            executable: executable,
            launch: preferences.withDefaults { PiLaunchSettings.load(defaults: $0) }
        )
        try await Self.run(
            executable: executable,
            arguments: [installing ? "install" : "remove", source, "--no-approve"],
            environment: environment,
            directory: directory
        )
    }

    package nonisolated static func environment(
        directory: URL, executable: URL, launch: PiLaunchSettings
    ) throws -> [String: String] {
        var environment = ProcessInfo.processInfo.environment.filter { key, _ in
            !key.hasSuffix("_API_KEY") && !key.hasSuffix("_AUTH_TOKEN") && !key.hasSuffix("_OAUTH_TOKEN") && !key.hasPrefix("PI_")
        }
        environment.merge(launch.environment {
            KeychainService.load(key: PiLaunchSettings.secretKey(id: $0))
        }) { $1 }
        environment["PATH"] = CommandLineToolLocator.searchPath(for: executable, environment: environment)
        environment["PI_CODING_AGENT_DIR"] = directory.path
        environment["PI_SKIP_VERSION_CHECK"] = "1"
        environment["PI_TELEMETRY"] = "0"
        environment["NO_COLOR"] = "1"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment.removeValue(forKey: "PI_OFFLINE")
        try PiSandbox.validateSkillsSearchPath(agentURL: directory, searchPath: environment["PATH"] ?? "", cwd: directory)
        return environment
    }

    /// A file drains both outputs without pipe deadlocks; blocking process I/O stays off the cooperative executor.
    package nonisolated static func run(executable: URL, arguments: [String], environment: [String: String], directory: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let output = FileManager.default.temporaryDirectory.appending(path: "dahlia-package-\(UUID())")
                    FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600])
                    defer { try? FileManager.default.removeItem(at: output) }
                    let handle = try FileHandle(forUpdating: output)
                    defer { try? handle.close() }
                    let command = PiBundle.processCommand(executable, arguments, environment: environment)
                    let process = Process()
                    process.executableURL = command.executable
                    process.arguments = command.arguments
                    process.environment = command.environment
                    process.currentDirectoryURL = directory
                    process.standardInput = FileHandle.nullDevice
                    process.standardOutput = handle
                    process.standardError = handle
                    try process.run()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else {
                        let length = try handle.seekToEnd()
                        try handle.seek(toOffset: length > 16384 ? length - 16384 : 0)
                        let detail = try String(decoding: handle.readToEnd() ?? Data(), as: UTF8.self)
                        throw PackageError.commandFailed(detail)
                    }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    package enum PackageError: LocalizedError {
        case invalidSource
        case builtInPackage
        case busy
        case commandFailed(String)

        package var errorDescription: String? {
            switch self {
            case .invalidSource: L10n.agentPackageInvalidSource
            case .builtInPackage: L10n.agentPackageBuiltIn
            case .busy: L10n.agentPackageBusy
            case let .commandFailed(detail):
                detail.contains("code ENOVERSIONS") ? L10n.agentPackageNoVersions : L10n.agentPackageFailed
            }
        }
    }
}

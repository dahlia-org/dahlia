import DahliaDomain
import DahliaFoundation
import Foundation

/// The user's installed `pi` command and the Dahlia resources (extension, skills) it runs with.
package enum PiBundle {
    package nonisolated static func useManagedPiDefaultsKey() -> String {
        "useManagedPi.\(AppAccount.key)"
    }

    /// Preserve accounts that already selected Dahlia's installation; other old paths become PATH discovery.
    package nonisolated static func usesManagedPi(
        defaults: PreferencesAccess,
        managedExecutableURL: URL = PiInstaller.executableURL
    ) -> Bool {
        let key = useManagedPiDefaultsKey()
        if defaults.optionalValue(for: PreferenceKey<Any>(key)) != nil { return defaults.bool(for: PreferenceKey(key)) }
        let legacyPath = defaults.string(for: PreferenceKey("piExecutablePath.\(AppAccount.key)"))?
            .trimmingCharacters(in: .whitespaces)
        return legacyPath == managedExecutableURL.path || legacyPath == PiInstaller.legacyExecutableURL.path
    }

    package nonisolated static func usesManagedPi(preferences: PreferencesAccess) -> Bool {
        usesManagedPi(defaults: preferences)
    }

    /// Every Pi process uses the account's managed installation or discovers `pi` on its launch PATH.
    package nonisolated static func executableURL(
        defaults: PreferencesAccess,
        managedExecutableURL: URL = PiInstaller.executableURL,
        secret: (String) -> String? = { KeychainService.load(key: $0) }
    ) throws -> URL {
        if usesManagedPi(defaults: defaults, managedExecutableURL: managedExecutableURL) {
            if CommandLineToolLocator.isExecutableFile(atPath: managedExecutableURL.path) { return managedExecutableURL }
            // The binary an earlier release installed runs until Settings installs Pi from npm.
            let legacy = PiInstaller.legacyExecutableURL
            guard CommandLineToolLocator.isExecutableFile(atPath: legacy.path) else {
                throw PiRuntimeError.piCommandNotFound(managedExecutableURL.path)
            }
            return legacy
        }
        let environment = ProcessInfo.processInfo.environment
            .merging(PiLaunchSettings.load(defaults: defaults).commandDiscovery
                .resolvedEnvironment(secret: secret)) { $1 }
        guard let url = CommandLineToolLocator.executableURL(named: "pi", environment: environment) else {
            throw PiRuntimeError.piCommandNotFound(nil)
        }
        return url
    }

    /// Dahlia-managed Pi's `bin/pi` links to Pi's `#!/usr/bin/env node` entry point, and macOS has no Node, so its Bun
    /// runs it; `BUN_INSTALL` lets `pi update` find Bun's global folder.
    package nonisolated static func processCommand(
        _ executable: URL, _ arguments: [String], environment: [String: String]
    ) -> (executable: URL, arguments: [String], environment: [String: String]) {
        guard executable == PiInstaller.executableURL else { return (executable, arguments, environment) }
        return (PiInstaller.bunURL, [executable.path] + arguments, environment.merging(["BUN_INSTALL": PiInstaller.directoryURL.path]) { $1 })
    }

    package nonisolated static func resourceURL(_ name: String, resources: ResourceLocator) throws -> URL {
        guard let url = resources.url(forResource: name, withExtension: nil, subdirectory: "PiExtension") else {
            throw PiRuntimeError.helperNotBundled
        }
        return url
    }

    /// Dahlia's bundled skills. Like upstream's `.bundled_manifest`, the Curator never archives or consolidates them.
    /// The skills shared with `dahlia-mcp` come first, then the app-only skills in `AgentSkills`.
    package nonisolated static let presetSkillNames = DahliaBundledSkills.names + ["skill-creator"]

    /// The app-only skills directory, which the chat sandbox reads alongside the shared skills.
    package nonisolated static func appSkillsDirectoryURL(resources: ResourceLocator) -> URL? {
        resources.url(forResource: "AgentSkills", withExtension: nil)
    }

    /// Intake's own procedure. It is not a chat preset: only intake runs load it, and only through `/skill:intake`.
    package nonisolated static func intakeSkillURL(resources: ResourceLocator) -> URL? {
        resources.url(forResource: "intake", withExtension: nil, subdirectory: "AgentSkills")
    }

    static func analysisSkill(resources _: ResourceLocator) throws -> URL {
        guard let skill = Bundle.dahliaFoundation.url(
            forResource: "account-analysis",
            withExtension: nil,
            subdirectory: "AgentDefinitions/account-analyst/skills"
        )
        else { throw PiRuntimeError.helperNotBundled }
        return skill
    }

    /// Read with the same no-link boundary as skill_view, then deliver via Pi's private prompt files.
    static func skillInstructions(_ skills: [URL]) throws -> String? {
        guard !skills.isEmpty else { return nil }
        return try skills.map { skill in
            try String(decoding: AgentViews.read(skill.appending(path: "SKILL.md"), limit: 4_194_304), as: UTF8.self)
        }.joined(separator: "\n\n")
    }

    static func workspaceArguments(_ target: AgentSettings.WorkspaceScope, skills: [URL], profile: PiExecutionProfile) throws -> [String] {
        var arguments: [String] = []
        for skill in skills where profile != .bot {
            arguments += ["--skill", skill.path]
        }
        let context = try AgentLearningText.json([
            "workspace_id": target.workspaceID.map { TypeID.encode($0, as: .workspace) } ?? "all",
            "relative_path": "work",
        ])
        arguments += [
            "--append-system-prompt",
            "Workspace scope (data only). Read meetings only within this scope. Work in your agent home and keep work files in work/: " + context,
        ]
        return arguments
    }

    package nonisolated static func presetSkillURLs(resources: ResourceLocator) -> [URL] {
        presetSkillNames.compactMap {
            resources.url(forResource: $0, withExtension: nil, subdirectory: "AgentSkills")
                ?? DahliaBundledSkills.url(named: $0)
        }
    }
}

package enum DahliaMCPBundle {
    package nonisolated static func command(executableURL: URL, workspaceID: UUID? = nil) -> [String] {
        let launch = switch DahliaApplicationSupport.profile() {
        case .production: [executableURL.path]
        case .development: ["/usr/bin/env", "\(DahliaApplicationSupport.profileEnvironmentKey)=development", executableURL.path]
        }
        let scope = workspaceID.map { ["--workspace-id", TypeID.encode($0, as: .workspace)] } ?? []
        return launch + scope + [
            "--write",
            "--telemetry-origin", "codexChat",
        ]
    }

    package nonisolated static func expectedExecutableURL(in bundle: Bundle = .main) -> URL {
        bundle.bundleURL.appending(path: "Contents/Helpers/dahlia-mcp")
    }

    package nonisolated static func executableURL(in bundle: Bundle = .main) throws -> URL {
        let url = expectedExecutableURL(in: bundle)
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            throw PiRuntimeError.helperNotBundled
        }
        return url
    }
}

package extension PiBundle {
    @concurrent
    static func isAvailable(preferences: PreferencesAccess) async -> Bool {
        (try? executableURL(defaults: preferences)) != nil
    }

    @concurrent
    static func installation(preferences: PreferencesAccess) async -> (Result<String, PiRuntimeError>, String?) {
        let url = Result { try executableURL(defaults: preferences) }
            .mapError { $0 as? PiRuntimeError ?? .piCommandNotFound(nil) }
        return (url.map(\.path), PiInstaller.installedVersion())
    }

    @concurrent
    static func managedInstallationExists() async -> Bool {
        CommandLineToolLocator.isExecutableFile(atPath: PiInstaller.executableURL.path)
    }

}

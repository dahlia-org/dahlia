import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class PiFileAccessSettingsModel {
    package private(set) var settings: PiFileAccessSettings
    package private(set) var isUpdating = false
    package private(set) var defaultAccess = PiSandbox.DefaultFileAccess()
    package var errorMessage: String?
    private let preferences: PreferencesAccess
    private let secret: @Sendable (String) -> String?

    package init(
        defaults: UserDefaults,
        secret: @escaping @Sendable (String) -> String? = { KeychainService.load(key: $0) }
    ) {
        let preferences = PreferencesAccess(defaults: defaults)
        self.preferences = preferences
        self.secret = secret
        settings = preferences.piFileAccessSettings
    }

    package func add(_ urls: [URL]) async {
        await update { settings, searchPath, cwd, environment in
            for url in urls {
                let path = PiSandbox.realPath(url)
                let isDirectory = try URL(fileURLWithPath: path).resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                let grant = try PiFileAccessSettings.resolved(
                    .init(path: path, isDirectory: isDirectory),
                    searchPath: searchPath,
                    cwd: cwd,
                    environment: environment
                )
                if !settings.grants.contains(where: { $0.path == path }) { settings.grants.append(grant) }
            }
        }
    }

    package func refreshDefaults(workingDirectory: String, resources: ResourceLocator) async {
        do {
            let paths = try await Self.readDefaultAccess(resources: resources, workingDirectory: workingDirectory)
            guard !Task.isCancelled else { return }
            defaultAccess = paths
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    package func setAccess(_ access: PiFileAccessSettings.Access, for id: UUID) async {
        await update { settings, searchPath, cwd, environment in
            guard let index = settings.grants.firstIndex(where: { $0.id == id }) else { return }
            settings.grants[index].access = access
            settings.grants[index] = try PiFileAccessSettings.resolved(
                settings.grants[index],
                searchPath: searchPath,
                cwd: cwd,
                environment: environment
            )
        }
    }

    package func remove(_ id: UUID) {
        settings = preferences.piFileAccessSettings
        settings.grants.removeAll { $0.id == id }
        preferences.piFileAccessSettings = settings
        errorMessage = nil
    }

    private func update(_ change: @escaping @Sendable (inout PiFileAccessSettings, String, URL, [String: String]) throws -> Void) async {
        guard !isUpdating else { return }
        isUpdating = true
        errorMessage = nil
        defer { isUpdating = false }
        let snapshot = preferences.piFileAccessSettings
        let secret = secret
        let securityVariables = CommandLineToolLocator.discoveryEnvironmentNames + ["HOME", "ZDOTDIR", "XDG_CONFIG_HOME", "BASH_ENV", "ENV"]
        let launch = PiLaunchSettings(variables: preferences.piLaunchSettings.variables.filter {
            securityVariables.contains($0.name)
        })
        let preferences = preferences
        let workPath = preferences.piWorkingDirectoryPath
        do {
            let updated = try await Self.resolveAccess(
                snapshot: snapshot,
                launch: launch,
                secret: secret,
                preferences: preferences,
                workPath: workPath,
                change: change
            )
            let current = preferences.piFileAccessSettings
            guard current == snapshot else {
                settings = current
                errorMessage = L10n.agentFileAccessChanged
                return
            }
            settings = updated
            preferences.piFileAccessSettings = settings
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @concurrent
    private nonisolated static func readDefaultAccess(resources: ResourceLocator, workingDirectory: String) async throws -> PiSandbox
        .DefaultFileAccess {
        let path = workingDirectory.trimmingCharacters(in: .whitespaces).nilIfBlank ?? PiWorkingDirectory.defaultPath
        let cwd = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        return try PiSandbox.defaultFileAccess(resources: resources, cwd: cwd, agentURL: PiAgentDirectoryLocator().agentURL())

    }

    @concurrent
    private nonisolated static func resolveAccess(
        snapshot: PiFileAccessSettings,
        launch: PiLaunchSettings,
        secret: @escaping @Sendable (String) -> String?,
        preferences: PreferencesAccess,
        workPath: String,
        change: @escaping @Sendable (inout PiFileAccessSettings, String, URL, [String: String]) throws -> Void
    ) async throws -> PiFileAccessSettings {
        var updated = snapshot
        let environment = ProcessInfo.processInfo.environment.merging(launch.resolvedEnvironment(secret: secret)) { $1 }
        let pi = (try? preferences.withDefaults { try PiBundle.executableURL(defaults: $0) }) ?? URL(fileURLWithPath: "/bin/sh")
        let cwd = URL(fileURLWithPath: (workPath as NSString).expandingTildeInPath, isDirectory: true)
        try change(&updated, CommandLineToolLocator.searchPath(for: pi, environment: environment), cwd, environment)
        return updated

    }

}

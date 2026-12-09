import Foundation

package struct PiRuntimeTraceLaunch: Equatable, Sendable {
    package let environment: [String: String]
    package let secret: String
    package let generation: UUID

    package init(environment: [String: String], secret: String, generation: UUID) {
        self.environment = environment
        self.secret = secret
        self.generation = generation
    }
}

/// The app owns trace authorization; the runtime only scopes it to its admitted child processes.
package protocol PiRuntimeTracing: Sendable {
    func revoke(_ secret: String) async
    func isCurrentChatLaunch(secret: String?) async -> Bool
    func isCurrentTraceGeneration(_ candidate: UUID) async -> Bool
}

package struct PiRuntimeAdapters: Sendable {
    package let launcher: PiRuntimeService.Launcher
    package let tracing: any PiRuntimeTracing
    package let prepareTracing: @Sendable (PiRuntimeService.LaunchOptions) async -> PiRuntimeTraceLaunch?
    package let allowsBackgroundActivity: @Sendable (PiRuntimeService.LaunchOptions) async -> Bool
    package let resourceURL: @Sendable (String) throws -> URL
    package let presetSkillURLs: @Sendable () -> [URL]
    package let removeSecrets: @Sendable () -> Void

    package init(
        launcher: @escaping PiRuntimeService.Launcher,
        tracing: any PiRuntimeTracing,
        prepareTracing: @escaping @Sendable (PiRuntimeService.LaunchOptions) async -> PiRuntimeTraceLaunch?,
        allowsBackgroundActivity: @escaping @Sendable (PiRuntimeService.LaunchOptions) async -> Bool,
        resourceURL: @escaping @Sendable (String) throws -> URL,
        presetSkillURLs: @escaping @Sendable () -> [URL],
        removeSecrets: @escaping @Sendable () -> Void
    ) {
        self.launcher = launcher
        self.tracing = tracing
        self.prepareTracing = prepareTracing
        self.allowsBackgroundActivity = allowsBackgroundActivity
        self.resourceURL = resourceURL
        self.presetSkillURLs = presetSkillURLs
        self.removeSecrets = removeSecrets
    }
}

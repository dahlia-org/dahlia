import DahliaDomain
import DahliaFoundation
import Foundation

package extension AgentMCPSettings {
    /// Retire registrations before changing runtime files, so a stale settings snapshot cannot restore access.
    static func removeProviderAccount(_ id: String, agentURL: URL, defaults: PreferencesAccess) throws {
        retireProviderAccount(id, defaults: defaults)
        guard FileManager.default.fileExists(atPath: agentURL.path) else { return }
        try PiProviderConfiguration.updateProviders(agentURL: agentURL) { $0[id] = nil }
        try PiProviderConfiguration.writeMCPServers([:], agentURL: agentURL)
    }
}

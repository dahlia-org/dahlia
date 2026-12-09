import Foundation

/// A Unity AI Gateway service offered to the current sign-in.
package struct AgentMCPService: Codable, Equatable, Sendable {
    package enum SignInState: String, Codable, Sendable {
        case signedIn
        case signInRequired
        case unknown
    }

    package let name: String
    package var comment: String?
    package var signInState: SignInState?
    /// A failed individual metadata read must not clear a previously cached description.
    package var metadataUnavailable: Bool?

    /// Built-in Databricks data/tools use the workspace sign-in, without a per-user external OAuth credential.
    package static func requiresUserSignIn(_ name: String) -> Bool {
        switch name {
        case "system.ai.dbsql", "system.ai.sandbox", "system.ai.genie_one_mcp", "system.ai.web_search": false
        default: true
        }
    }

    package init(name: String, comment: String? = nil, signInState: SignInState? = nil, metadataUnavailable: Bool? = nil) {
        self.name = name
        self.comment = comment
        self.signInState = signInState
        self.metadataUnavailable = metadataUnavailable
    }
}

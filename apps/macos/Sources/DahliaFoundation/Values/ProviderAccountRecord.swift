import Foundation

/// A provider account (`provider_accounts`): a Dahlia Server, Databricks workspace, or Google identity. The
/// Local Account has no row; its workspaces leave both account columns nil.
package struct ProviderAccountRecord: Codable, Identifiable, Equatable, Sendable {
    package static let dahliaKind = "dahlia"
    package static let databricksKind = "databricks"

    package var id: UUID
    package var origin: String
    package var clientID: String
    package var createdAt: Date
    package var kind: String
    /// The signed-in email and external identity: a Databricks workspace ID or Google subject.
    package var email: String?
    package var workspaceID: String?
    /// The name the user gave this connection; nil shows its host and email.
    package var name: String?
    package var settingsJSON = "{}"

    package init(
        id: UUID,
        origin: String,
        clientID: String,
        createdAt: Date,
        kind: String,
        email: String? = nil,
        workspaceID: String? = nil,
        name: String? = nil,
        settingsJSON: String = "{}"
    ) {
        self.id = id
        self.origin = origin
        self.clientID = clientID
        self.createdAt = createdAt
        self.kind = kind
        self.email = email
        self.workspaceID = workspaceID
        self.name = name
        self.settingsJSON = settingsJSON
    }
}

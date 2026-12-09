import DahliaFoundation
import Foundation

package struct DatabricksConnection: Codable, Hashable, Identifiable, Sendable {
    package init(id: UUID, host: String, email: String? = nil, workspaceID: String? = nil, name: String? = nil) {
        self.id = id
        self.host = host
        self.email = email
        self.workspaceID = workspaceID
        self.name = name
    }

    package let id: UUID
    package let host: String
    /// The signed-in user and workspace ID, fetched after sign-in. Older saved connections have neither until then.
    package var email: String?
    package var workspaceID: String?
    /// The name the user gave the connection, a provider account; nil shows its workspace and email.
    package var name: String?

    /// The workspace's host name without the cloud domain, such as `dbc-a5d4177a-49dc`.
    package var workspaceName: String {
        let name = URL(string: host)?.host() ?? host
        return name.split(separator: ".").first.map(String.init) ?? name
    }

    /// The workspace's host name, such as `dbc-a5d4177a-49dc.cloud.databricks.com`.
    package var hostName: String {
        URL(string: host)?.host() ?? host
    }

    /// "workspace (email)", or the workspace alone until the user is known.
    package var accountLabel: String {
        email.map { "\(workspaceName) (\($0))" } ?? workspaceName
    }

    /// The name the user gave it, or else its workspace and email.
    package var displayName: String {
        name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank ?? accountLabel
    }
}

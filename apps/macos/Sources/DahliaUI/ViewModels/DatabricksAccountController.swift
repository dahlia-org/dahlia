import DahliaProviderAccounts
import Foundation
import Observation

/// Adds Databricks workspaces; Settings > Providers signs out of them. `WorkspaceAISettingsModel.databricksConnections` lists them.
@MainActor
@Observable
package final class DatabricksAccountController {
    package private(set) var isBusy = false
    package private(set) var isNewAccount = false
    package private(set) var errorMessage: String?
    private let service: DatabricksOAuthService

    package init(service: DatabricksOAuthService = .browser()) { self.service = service }

    package func signIn(workspaceURL: String) async -> UUID? {
        guard !isBusy else { return nil }
        isBusy = true
        errorMessage = nil
        isNewAccount = false
        defer { isBusy = false }
        do {
            let existingIDs = try await Set(service.connections().map(\.id))
            let connection = try await service.signIn(workspaceURL: workspaceURL)
            try Task.checkCancellation()
            isNewAccount = !existingIDs.contains(connection.id)
            return connection.id
        } catch is CancellationError {
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}

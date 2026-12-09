import DahliaAI

#if canImport(Testing)
    import DahliaFoundation
    import Foundation

    /// The catalog tests read a gateway as a provider account under the ID every Databricks account used before; the
    /// ID itself does not change what the catalog builds.
    extension PiProviderConfiguration {
        static let databricksProviderIDs = [legacyDatabricksProviderID]

        static func databricksModels(workspaceURL: URL, services: [JSONValue]? = nil) throws -> [DatabricksModel] {
            try databricksModels(
                resources: .testApplication, workspaceURL: workspaceURL, services: services, providerID: legacyDatabricksProviderID,
                isProviderAccount: true
            )
        }

        static func databricksProviders(_ models: [DatabricksModel], choices: [String: Bool], workspaceURL: URL) -> [String: JSONValue] {
            databricksProviders(models, choices: choices, workspaceURL: workspaceURL, providerID: legacyDatabricksProviderID)
        }
    }
#endif

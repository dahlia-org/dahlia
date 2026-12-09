import DahliaAI
import DahliaFoundation
import Foundation

extension PiProviderConfiguration {
    static func databricksModels(
        workspaceURL: URL, services: [JSONValue]? = nil, providerID: String, isProviderAccount: Bool = false
    ) throws -> [DatabricksModel] {
        try databricksModels(
            workspaceURL: workspaceURL, services: services, providerID: providerID, isProviderAccount: isProviderAccount,
            catalogData: Data(contentsOf: PiBundle.resourceURL("databricks-models.json"))
        )
    }

    static func saveGatewayServices(_ services: [JSONValue], providerID: String, agentURL: URL) throws {
        try saveGatewayServices(
            services, providerID: providerID, agentURL: agentURL, catalogData: Data(contentsOf: PiBundle.resourceURL("databricks-models.json"))
        )
    }

}

import DahliaFoundation
import Foundation

package extension PiProviderConfiguration {
    static func databricksModels(
        resources: ResourceLocator, workspaceURL: URL, services: [JSONValue]? = nil, providerID: String, isProviderAccount: Bool = false
    ) throws -> [DatabricksModel] {
        try databricksModels(
            workspaceURL: workspaceURL, services: services, providerID: providerID, isProviderAccount: isProviderAccount,
            catalogData: Data(contentsOf: PiBundle.resourceURL("databricks-models.json", resources: resources))
        )
    }

    static func saveGatewayServices(_ services: [JSONValue], providerID: String, agentURL: URL, resources: ResourceLocator) throws {
        try saveGatewayServices(
            services, providerID: providerID, agentURL: agentURL, catalogData: Data(contentsOf: PiBundle.resourceURL(
                "databricks-models.json",
                resources: resources
            ))
        )
    }

}

import Foundation

/// Non-secret, provider-owned defaults. Credentials remain in Keychain.
package struct ProviderAccountSettings: Codable, Equatable, Sendable {
    package struct DatabricksDefaults: Codable, Equatable, Sendable {
        package init(catalog: String? = nil, schema: String? = nil) { self.catalog = catalog
            self.schema = schema
        }

        package var catalog: String?
        package var schema: String?
    }

    package struct CloudStorage: Codable, Equatable, Sendable {
        package init(googleDriveFolderName: String? = nil) { self.googleDriveFolderName = googleDriveFolderName }
        package var googleDriveFolderName: String?
    }

    package init(databricks: DatabricksDefaults? = nil, cloudStorage: CloudStorage? = nil) {
        self.databricks = databricks
        self.cloudStorage = cloudStorage
    }

    package var databricks: DatabricksDefaults?
    package var cloudStorage: CloudStorage?

    package var catalogSchema: DatabricksCatalogSchema? {
        get throws {
            guard databricks?.catalog != nil || databricks?.schema != nil else { return nil }
            guard let catalog = databricks?.catalog, let schema = databricks?.schema,
                  let location = DatabricksCatalogSchema("\(catalog).\(schema)") else { throw CocoaError(.fileReadCorruptFile) }
            return location
        }
    }

    package var googleDriveLocation: GoogleDriveStorageLocation {
        get throws {
            guard let name = cloudStorage?.googleDriveFolderName
            else { return GoogleDriveStorageLocation(GoogleDriveStorageLocation.defaultFolderName)! }
            guard let location = GoogleDriveStorageLocation(name) else { throw CocoaError(.fileReadCorruptFile) }
            return location
        }
    }

}

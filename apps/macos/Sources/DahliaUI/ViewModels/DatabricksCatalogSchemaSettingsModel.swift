import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import Observation

@Observable
@MainActor
package final class DatabricksCatalogSchemaSettingsModel {
    package private(set) var catalogs: [String] = []
    package private(set) var schemas: [String] = []
    package private(set) var catalog = ""
    package var schema = ""
    package var newSchemaName = ""
    package private(set) var isLoadingCatalogs = false
    package private(set) var isLoadingSchemas = false
    package private(set) var isCreating = false
    package private(set) var errorMessage: String?
    package private(set) var createdSchema: String?
    private let connectionID: UUID
    private let repository: ProviderAccountSettingsStore?
    package private(set) var savedLocation: DatabricksCatalogSchema?
    package private(set) var isSaving = false
    private let makeClient: @Sendable () async throws -> any DatabricksUnityCatalogProviding
    private var client: (any DatabricksUnityCatalogProviding)?
    private var revision = 0

    package init(
        connection: DatabricksConnection,
        repository: ProviderAccountSettingsStore? = nil,
        oauth: DatabricksOAuthService = .browser(),
        makeClient: (@Sendable () async throws -> any DatabricksUnityCatalogProviding)? = nil
    ) {
        connectionID = connection.id
        self.repository = repository
        self.makeClient = makeClient ?? {
            let authorization = try await oauth.storageAuthorization(connectionID: connection.id)
            return try DatabricksUnityCatalogClient(host: oauth.normalizedWorkspaceURL(connection.host), authorization: authorization)
        }
    }

    package var canSave: Bool {
        !isLoadingCatalogs && !isLoadingSchemas && !isCreating && !isSaving && catalogs.contains(catalog) && schemas.contains(schema)
    }

    package var canClear: Bool { savedLocation != nil && !isSaving }

    package var canCreate: Bool {
        !isLoadingCatalogs && !isLoadingSchemas && !isCreating && !isSaving && catalogs.contains(catalog)
            && DatabricksCatalogSchema("\(catalog).\(normalizedNewSchemaName)") != nil
            && !schemas.contains(normalizedNewSchemaName)
    }

    private var normalizedNewSchemaName: String { newSchemaName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    package func loadCatalogs() async {
        guard !isLoadingCatalogs, !isCreating, !isSaving else { return }
        isLoadingCatalogs = true
        errorMessage = nil
        selectCatalog("")
        catalogs = []
        client = nil
        defer { isLoadingCatalogs = false }
        do {
            savedLocation = try await DatabricksCatalogSchema.load(connectionID: connectionID, repository: repository)
            let client = try await makeClient()
            let catalogs = try await client.catalogs()
            try Task.checkCancellation()
            self.client = client
            self.catalogs = catalogs
            if let saved = savedLocation, catalogs.contains(saved.catalog) {
                selectCatalog(saved.catalog)
            }
        } catch { show(error) }
    }

    package func selectCatalog(_ value: String) {
        guard !isCreating else { return }
        revision += 1
        catalog = value
        schema = ""
        schemas = []
        isLoadingSchemas = false
        errorMessage = nil
    }

    package func loadSchemas() async {
        guard !catalog.isEmpty, let client else { return }
        let catalog = catalog
        let revision = revision
        isLoadingSchemas = true
        defer { if self.revision == revision { isLoadingSchemas = false } }
        do {
            let schemas = try await client.schemas(in: catalog)
            try Task.checkCancellation()
            guard self.revision == revision else { return }
            self.schemas = schemas
            if let saved = savedLocation,
               saved.catalog == catalog, schemas.contains(saved.schema) {
                schema = saved.schema
            }
        } catch { if self.revision == revision { show(error) } }
    }

    package func createSchema() async {
        guard canCreate, let client else { return }
        let catalog = catalog
        let name = normalizedNewSchemaName
        isCreating = true
        errorMessage = nil
        defer { isCreating = false }
        do {
            let created = try await client.createSchema(named: name, in: catalog)
            try Task.checkCancellation()
            schemas = Array(Set(schemas + [created])).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            schema = created
            newSchemaName = ""
            createdSchema = "\(catalog).\(created)"
        } catch { show(error) }
    }

    package func save() async -> Bool {
        guard canSave, let client, let location = DatabricksCatalogSchema("\(catalog).\(schema)") else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            try await DatabricksCatalogSchema.save(location, connectionID: connectionID, repository: repository) { try client.validate() }
            savedLocation = location
            return true
        } catch {
            show(error)
            return false
        }
    }

    package func clear() async -> Bool {
        guard !isCreating, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            try await DatabricksCatalogSchema.save(nil, connectionID: connectionID, repository: repository)
            savedLocation = nil
            return true
        } catch {
            show(error)
            return false
        }
    }

    private func show(_ error: any Error) {
        guard !Task.isCancelled else { return }
        errorMessage = error is CancellationError ? L10n.databricksCatalogAccountChanged : error.localizedDescription
    }
}

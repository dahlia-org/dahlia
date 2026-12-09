import DahliaDomain
import DahliaFoundation
import Foundation

package extension DatabricksCatalogSchema {
    static func load(connectionID: UUID, repository: ProviderAccountSettingsStore? = nil) async throws -> Self? {
        guard let repository else { throw ProviderStorageError.authorizationRequired }
        return try await repository.fetchProviderAccountSettings(id: connectionID).catalogSchema
    }

    static func save(
        _ location: Self?,
        connectionID: UUID,
        repository: ProviderAccountSettingsStore? = nil,
        validate: @escaping @Sendable () throws -> Void = {}
    ) async throws {
        guard let repository else { throw ProviderStorageError.authorizationRequired }
        return try await repository.saveDatabricksCatalogSchema(
            location,
            accountID: connectionID,
            validate: validate
        )
    }

}

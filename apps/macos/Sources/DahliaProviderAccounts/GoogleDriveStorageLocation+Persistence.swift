import DahliaDomain
import DahliaFoundation
import Foundation

package extension GoogleDriveStorageLocation {
    static func load(accountID: UUID, repository: ProviderAccountSettingsStore? = nil) async throws -> Self {
        guard let repository else { throw ProviderStorageError.authorizationRequired }
        return try await repository.fetchProviderAccountSettings(id: accountID).googleDriveLocation
    }

    static func save(_ location: Self, accountID: UUID, repository: ProviderAccountSettingsStore? = nil) async throws {
        guard let repository else { throw ProviderStorageError.authorizationRequired }
        return try await repository.saveGoogleDriveLocation(location, accountID: accountID)
    }

}

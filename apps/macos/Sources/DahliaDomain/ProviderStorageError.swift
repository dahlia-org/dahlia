import DahliaFoundation
import Foundation

package enum ProviderStorageError: LocalizedError, Equatable {
    case authorizationRequired
    case ambiguousFolder
    case fileTooLarge
    case schemaNotConfigured
    case unsupportedUserID
    case volumeNotOwned(volume: String, owner: String)
    case requestFailed(statusCode: Int, message: String)
    case invalidResponse

    package var errorDescription: String? {
        switch self {
        case .authorizationRequired: L10n.backupStorageAuthorizationRequired
        case .ambiguousFolder: L10n.backupDriveAmbiguousFolder
        case .fileTooLarge: L10n.backupStorageFileTooLarge
        case .schemaNotConfigured: L10n.backupStorageSchemaNotConfigured
        case .unsupportedUserID: L10n.backupStorageUnsupportedUserID
        case let .volumeNotOwned(volume, owner): L10n.backupStorageVolumeNotOwned(volume, owner)
        case let .requestFailed(statusCode, message): L10n.backupStorageRequestFailed(statusCode, message)
        case .invalidResponse: L10n.backupStorageInvalidResponse
        }
    }
}

import DahliaDomain
import DahliaFoundation
import Foundation

package extension GoogleDriveStorage {
    @MainActor
    init(
        accountID: UUID,
        signIn: any GoogleSignInProviding,
        repository: ProviderAccountSettingsStore? = nil,
        baseURL: URL = GoogleCalendarAPIClient.googleAPIBaseURL,
        session: URLSession = .shared
    ) async throws {
        let generation = GoogleSignInAdapter.storageGeneration(accountID: accountID)
        let location = try await GoogleDriveStorageLocation.load(accountID: accountID, repository: repository)
        let validate: @MainActor @Sendable () async throws -> Void = {
            guard try await GoogleDriveStorageLocation.load(accountID: accountID, repository: repository) == location else {
                throw CancellationError()
            }
            try GoogleSignInAdapter.validateStorageGeneration(generation, accountID: accountID)
            guard !signIn.isDisconnectPending else { throw CancellationError() }
        }
        self.init(folderName: location.folderName, baseURL: baseURL, session: session, validate: validate) { @MainActor in
            // A pre-drive.file grant is insufficient, even when its retired read scope remains stored.
            guard let current = try await signIn.refreshCurrentSession(), current.hasScopes(GoogleOAuthScope.drive) else {
                throw ProviderStorageError.authorizationRequired
            }
            try await validate()
            return current.accessToken
        }
    }

}

import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import Observation

@MainActor
@Observable
package final class GoogleProviderAccountsModel {
    package private(set) var accounts: [GoogleProviderAccount] = []
    package private(set) var controllers: [GoogleProviderAccountController] = []
    package private(set) var errorMessage: String?
    private let resources: ResourceLocator
    private let preferences: PreferencesStore
    private let worker: GoogleProviderAccountWorker
    private let directory: ProviderAccountDirectory
    private let signInProvider: (@MainActor (UUID) -> any GoogleSignInProviding)?
    private var revision = 0
    private var observer: MainActorNotificationObservation<GoogleAccountsChanged>?

    package init(
        resources: ResourceLocator = .unavailable,
        preferences: PreferencesStore? = nil,
        worker: GoogleProviderAccountWorker = GoogleProviderAccountWorker(),
        directory: ProviderAccountDirectory = ProviderAccountDirectory(),
        signInProvider: (@MainActor (UUID) -> any GoogleSignInProviding)? = nil
    ) {
        self.resources = resources
        self.preferences = preferences ?? PreferencesStore()
        self.worker = worker
        self.directory = directory
        self.signInProvider = signInProvider
        observer = MainActorNotificationObservation(message: GoogleAccountsChanged.self) { [weak self] _ in
            Task { await self?.activate() }
        }
    }

    package func activate() async {
        revision += 1
        let revision = revision
        do {
            let accounts = try await worker.load()
            guard revision == self.revision else { return }
            self.accounts = accounts
            errorMessage = nil
            if directory.setGoogleAccounts(accounts) {
                NotificationCenter.default.post(GoogleCalendarRouteChanged())
            }
        } catch {
            guard revision == self.revision else { return }
            errorMessage = error.localizedDescription
        }
        let pendingIDs = await worker.pendingDisconnectIDs()
        guard revision == self.revision else { return }
        let registeredIDs = Set(accounts.map(\.id))
        controllers = accounts.map { account in
            controllers.first { $0.id == account.id } ?? makeController(id: account.id, account: account)
        } + pendingIDs.filter { !registeredIDs.contains($0) }.map { id in
            controllers.first { $0.id == id } ?? makeController(id: id)
        }
    }

    package func registrationController() -> GoogleProviderAccountController { makeController(id: .v7()) }

    private func makeController(id: UUID, account: GoogleProviderAccount? = nil) -> GoogleProviderAccountController {
        GoogleProviderAccountController(
            resources: resources,
            preferences: preferences,
            id: id,
            registeredAccount: account,
            signInProvider: signInProvider?(id),
            worker: worker
        )
    }
}

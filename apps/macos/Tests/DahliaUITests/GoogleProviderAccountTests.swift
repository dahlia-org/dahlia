import DahliaFoundation
import DahliaProviderAccounts
import DahliaStorage
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import AppKit
    import Foundation
    import GRDB
    import Testing
    @testable import DahliaUI

    @MainActor
    struct GoogleProviderAccountTests {
        private func account(_ email: String) -> GoogleProviderAccount {
            GoogleProviderAccount(id: .v7(), account: .init(id: email, displayName: email, email: email))
        }

        @Test
        func registeredGoogleRowsPersistIndependentlyAndPreserveOtherProviders() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let databricks = DatabricksConnection(id: .v7(), host: "https://workspace.example")
            try DatabricksOAuthStorage.local(database: { database.dataStore }).saveConnections([databricks])
            let worker = GoogleProviderAccountWorker(storage: .local(database: { database.dataStore }), pendingDisconnects: { [] })
            var first = account("first@example.com")
            let second = account("second@example.com")
            try await worker.save(first)
            try await worker.save(second)
            first.name = "Personal"
            try await worker.save(first)
            let model = GoogleProviderAccountsModel(worker: worker)
            await model.activate()
            #expect(await pollUntil {
                Dictionary(uniqueKeysWithValues: model.accounts.map { ($0.id, $0) }) == [first.id: first, second.id: second]
            })
            #expect(await pollUntil { model.controllers.map(\.displayName).sorted() == ["Personal", "Google (second@example.com)"].sorted() })
            try await worker.remove(first.id)
            await model.activate()
            #expect(await pollUntil { model.accounts == [second] })
            #expect(try DatabricksOAuthStorage.local(database: { database.dataStore }).loadConnections() == [databricks])
            #expect(try await database.dbQueue.read { try ProviderAccountRecord.fetchCount($0) } == 2)
        }

        @Test
        func calendarChoicesRequireRegistrationAndNeverFallbackToAnotherAccount() throws {
            let first = account("first@example.com")
            let second = account("second@example.com")
            let suite = "RegisteredGoogleChoice.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            TestProviderAccounts.$googleAccounts.withValue([]) {
                #expect(GoogleCalendarProvider
                    .current(defaults: PreferencesAccess(defaults: defaults), directory: TestProviderAccounts.directory) == .unassigned)
                GoogleCalendarProvider.save(
                    .google(accountID: first.id),
                    defaults: PreferencesAccess(defaults: defaults),
                    directory: TestProviderAccounts.directory
                )
                #expect(GoogleCalendarProvider
                    .current(defaults: PreferencesAccess(defaults: defaults), directory: TestProviderAccounts.directory) == .unassigned)
            }
            TestProviderAccounts.$googleAccounts.withValue([first, second]) {
                #expect(GoogleCalendarProvider
                    .current(defaults: PreferencesAccess(defaults: defaults), directory: TestProviderAccounts.directory) ==
                    .google(accountID: first.id))
                GoogleCalendarProvider.save(
                    .google(accountID: second.id),
                    defaults: PreferencesAccess(defaults: defaults),
                    directory: TestProviderAccounts.directory
                )
                #expect(GoogleCalendarProvider
                    .current(defaults: PreferencesAccess(defaults: defaults), directory: TestProviderAccounts.directory) ==
                    .google(accountID: second.id))
                #expect(TestProviderAccounts.directory.accounts.contains(.google(connectionID: first.id)))
                #expect(ProviderAccount.google(connectionID: first.id).capabilities == [.calendar, .storage])
                #expect(!PiProviderConfiguration.bridgedProviderIDs(in: TestProviderAccounts.directory)
                    .contains(TestProviderAccounts.directory.piProviderID(for: .google(connectionID: first.id))))
            }
            TestProviderAccounts.$googleAccounts.withValue([first]) {
                #expect(GoogleCalendarProvider
                    .current(defaults: PreferencesAccess(defaults: defaults), directory: TestProviderAccounts.directory) == .unassigned)
            }
        }

        @Test
        @MainActor
        func pendingDisconnectReadsOnlyTheInjectedPreferences() throws {
            let suite = "GooglePendingPreferences.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let preferences = PreferencesStore(defaults: defaults)
            let first = UUID.v7()
            let second = UUID.v7()
            let adapter = GoogleSignInAdapter(preferences: preferences, accountID: first)
            let other = GoogleSignInAdapter(preferences: preferences, accountID: second)
            let key = GoogleSignInAdapter.disconnectPendingUserDefaultsKey(for: .calendar.forAccount(first))
            #expect(!adapter.isDisconnectPending)
            preferences.set(true, for: key)
            #expect(adapter.isDisconnectPending)
            #expect(!other.isDisconnectPending)
            preferences.remove(for: key)
            #expect(!adapter.isDisconnectPending)
        }

        @Test
        func pendingCleanupDiscoveryUsesOnlyValidDisabledGoogleRegistrationIDs() throws {
            let suite = "GoogleCleanupDiscovery.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let pending = UUID.v7()
            let completed = UUID.v7()
            let key = GoogleSignInAdapter.disconnectPendingUserDefaultsKey(for: .calendar.forAccount(pending))
            defaults.set(true, forKey: key)
            defaults.set(false, forKey: GoogleSignInAdapter.disconnectPendingUserDefaultsKey(for: .calendar.forAccount(completed)))
            defaults.set(true, forKey: key + ".invalid")
            defaults.set(true, forKey: GoogleSignInAdapter.disconnectPendingUserDefaultsKey(for: .calendar))
            #expect(GoogleSignInAdapter.pendingDisconnectAccountIDs(defaults: PreferencesAccess(defaults: defaults)) == [pending])
        }

        @Test
        func googleCredentialsAndPendingDisconnectGenerationsArePerProvider() async {
            let first = UUID.v7()
            let second = UUID.v7()
            let firstCalendar = GoogleAuthSessionKind.calendar.forAccount(first)
            let secondCalendar = GoogleAuthSessionKind.calendar.forAccount(second)
            #expect(firstCalendar.keychainKey != secondCalendar.keychainKey)
            let directory = ProviderAccountDirectory()
            #expect(directory.googleCredentialChanges(accountID: first) !== directory.googleCredentialChanges(accountID: second))
            #expect(GoogleSignInAdapter.disconnectPendingUserDefaultsKey(for: firstCalendar)
                != GoogleSignInAdapter.disconnectPendingUserDefaultsKey(for: secondCalendar))
            let worker = GoogleKeychainWorker()
            let (_, firstGeneration) = await worker.snapshot(for: firstCalendar) {}
            let (_, secondGeneration) = await worker.snapshot(for: secondCalendar) {}
            await worker.beginDisconnect(for: firstCalendar)
            #expect(await worker.performIfCurrent(for: firstCalendar, generation: firstGeneration) {} == false)
            #expect(await worker.performIfCurrent(for: secondCalendar, generation: secondGeneration) {})
            await worker.finishDisconnect(for: firstCalendar)
        }

        @Test
        func routedCalendarUsesOnlyTheSelectedGoogleAndDisconnectKeepsRegistration() async throws {
            let first = account("first@example.com")
            let second = account("second@example.com")
            let suite = "RoutedGoogleAccounts.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            try await TestProviderAccounts.$googleAccounts.withValue([first, second]) {
                let directory = TestProviderAccounts.directory
                let firstSignIn = RegisteredGoogleSignIn(account: first.account)
                let secondSignIn = RegisteredGoogleSignIn(account: second.account)
                let calendar = DatabricksProxyGoogleSignInProvider(
                    directory: directory,
                    directProviderFactory: { $0.id == first.id ? firstSignIn : secondSignIn }, userDefaults: defaults,
                    connectionChanges: MainActorEventSource<Void>()
                )
                #expect(!calendar.isConfigured)
                #expect(await calendar.hasPreviousSignIn == false)
                GoogleCalendarProvider.save(.google(accountID: second.id), defaults: PreferencesAccess(defaults: defaults), directory: directory)
                #expect(try await calendar.restorePreviousSignIn().account == second.account)
                #expect(firstSignIn.restoreCount == 0)
                #expect(secondSignIn.restoreCount == 1)
                try await calendar.disconnect()
                #expect(await calendar.hasPreviousSignIn == false)
                #expect(secondSignIn.disconnectCount == 0)
                GoogleCalendarProvider.save(.google(accountID: first.id), defaults: PreferencesAccess(defaults: defaults), directory: directory)
                #expect(try await calendar.restorePreviousSignIn().account == first.account)
                #expect(secondSignIn.disconnectCount == 0)
            }
        }
    }

    @MainActor
    private final class RegisteredGoogleSignIn: GoogleSignInProviding {
        let account: GoogleCalendarAccount
        let isConfigured = true
        let hasPreviousSignIn = true
        let sessionChanges = MainActorEventSource<Bool>()
        var restoreCount = 0
        var disconnectCount = 0
        init(account: GoogleCalendarAccount) { self.account = account }
        func restorePreviousSignIn() async throws -> GoogleSession {
            restoreCount += 1
            return GoogleSession(account: account, accessToken: "fixture", grantedScopes: GoogleOAuthScope.calendar.union(GoogleOAuthScope.drive))
        }

        func signIn(presentation _: any AuthenticationWindowPresenting, requestedScopes _: Set<String>) async throws -> GoogleSession {
            try await restorePreviousSignIn()
        }

        func refreshCurrentSession() async throws -> GoogleSession? { try await restorePreviousSignIn() }
        func disconnect() async throws { disconnectCount += 1 }
    }
#endif

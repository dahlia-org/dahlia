#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import DahliaDomain

    @MainActor
    struct ProviderAccountMessageTests {
        @Test
        func credentialsShareEventsOnlyWithinTheSameAccountAndDirectory() {
            let directory = ProviderAccountDirectory()
            let otherDirectory = ProviderAccountDirectory()
            let id = UUID()
            let calendar = directory.googleCredentialChanges(accountID: id)
            let drive = directory.googleCredentialChanges(accountID: id)
            #expect(calendar === drive)
            #expect(calendar !== directory.googleCredentialChanges(accountID: UUID()))
            #expect(calendar !== directory.googleCredentialChanges(accountID: nil))
            #expect(calendar !== otherDirectory.googleCredentialChanges(accountID: id))
        }

        @Test
        func typedPostsKeepAccountIdentityAndInvalidateSynchronously() {
            let directory = ProviderAccountDirectory()
            let id = UUID()
            var settingsID: UUID?
            var session: GoogleProviderAccountSessionChange?
            let settings = directory.settingsChanges
            let settingsObserver = settings.observe {
                settingsID = $0.accountID
            }
            let sessionObserver = directory.googleSessionChanges.observe {
                session = $0
            }
            withExtendedLifetime((settingsObserver, sessionObserver)) {
                settings.send(ProviderAccountSettingsChanged(accountID: id))
                #expect(settingsID == id)
                directory.googleSessionChanges.send(GoogleProviderAccountSessionChange(accountID: id, disconnected: true))
                #expect(session?.accountID == id)
                #expect(session?.disconnected == true)
            }
        }
    }
#endif

#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import DahliaDomain

    @MainActor
    struct ProviderAccountMessageTests {
        @Test
        func typedPostsKeepAccountIdentityAndInvalidateSynchronously() {
            let center = NotificationCenter()
            let id = UUID()
            var settingsID: UUID?
            var session: GoogleProviderAccountSessionChange?
            let settings = MainActorEventSource<ProviderAccountSettingsChanged>()
            let settingsObserver = settings.observe {
                settingsID = $0.accountID
            }
            let sessionObserver = MainActorNotificationObservation(message: GoogleProviderAccountSessionChange.self, center: center) {
                session = $0
            }
            withExtendedLifetime((settingsObserver, sessionObserver)) {
                settings.send(ProviderAccountSettingsChanged(accountID: id))
                #expect(settingsID == id)
                center.post(GoogleProviderAccountSessionChange(accountID: id, disconnected: true))
                #expect(session?.accountID == id)
                #expect(session?.disconnected == true)
            }
        }
    }
#endif

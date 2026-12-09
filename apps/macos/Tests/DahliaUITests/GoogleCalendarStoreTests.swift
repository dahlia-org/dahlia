import AppKit
import DahliaFoundation
import Foundation
import Observation
@testable import Dahlia
@testable import DahliaCalendar
@testable import DahliaDomain
@testable import DahliaProviderAccounts
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct GoogleCalendarStoreTests {
        @Test func settingsCatalogReportsSelectionsPerProviderIncludingDisabledProviders() async throws {
            let defaults = googleStoreUserDefaults()
            let first = CalendarProviderConnection(provider: .google(connectionID: .v7()), service: .googleCalendar, displayName: "First")
            let second = CalendarProviderConnection(provider: .databricks(connectionID: .v7()), service: .googleCalendar, displayName: "Second")
            defaults.set("[\"one\"]", forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).google.\(first.provider.connectionID.uuidString)")
            defaults.set(
                "[\"two\"]",
                forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).databricks.\(second.provider.connectionID.uuidString)"
            )
            defaults.set([first.id], forKey: CalendarProviderCollection.enabledConnectionsKey)
            let providers = CalendarProviderCollection(defaults: defaults, observesChanges: false, loadConnections: { [first, second] }) {
                GoogleCalendarStore(
                    directory: TestProviderAccounts.directory,
                    signInProvider: MockGoogleCalendarSignInProvider(isConfigured: false), provider: $0.googleRoute,
                    initiallyActive: false, apiClient: MockGoogleCalendarAPIClient(), preferences: PreferencesStore(defaults: defaults)
                )
            }
            await providers.activateAfterAccountMigration()
            let result = SettingsCatalog.calendarSelection(providers: providers, macIDs: ["mac"], macEnabled: true)
            let rows = try #require(result.objectValue?["providers"]?.arrayValue)
            #expect(rows.compactMap { $0.objectValue?["selectedCalendarIDs"] } == [.array([.string("one")]), .array([.string("two")])])
            #expect(rows.compactMap { $0.objectValue?["enabled"] } == [.bool(true), .bool(false)])
            #expect(result.objectValue?["macOS"]?.objectValue?["selectedCalendarIDs"] == .array([.string("mac")]))
            defaults.set("[\"new\"]", forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).google.\(first.provider.connectionID.uuidString)")
            let store = try #require(providers.stores[first.id] as? GoogleCalendarStore)
            store.reloadSelectedCalendarsAfterMigration()
            let refreshed = SettingsCatalog.calendarSelection(providers: providers, macIDs: [], macEnabled: false)
            #expect(refreshed.objectValue?["providers"]?.arrayValue?.first?.objectValue?["selectedCalendarIDs"] == .array([.string("new")]))
        }

        @Test
        func unconfiguredStoreStartsInUnconfiguredState() {
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(isConfigured: false),
                apiClient: MockGoogleCalendarAPIClient(),
                preferences: PreferencesStore(defaults: googleStoreUserDefaults())
            )

            #expect(store.state == .unconfigured)
            #expect(!store.isConfigured)
        }

        @Test
        func removingSelectedGoogleRegistrationPreservesDatabricksSelection() async throws {
            let proxyID = UUID.v7()
            let google = GoogleProviderAccount(id: .v7(), account: googleStoreFixtureSession.account)
            try await TestProviderAccounts.$connections.withValue([
                .init(id: proxyID, workspaceURL: #require(URL(string: "https://calendar.example"))),
            ]) {
                await TestProviderAccounts.$googleAccounts.withValue([google]) {
                    let defaults = googleStoreUserDefaults()
                    defaults.set(proxyID.uuidString, forKey: GoogleCalendarProvider.userDefaultsKey)
                    seedSelectedCalendars(["primary"], defaults: defaults)
                    let route = Notification.Name("RemovedGoogleRoute.\(UUID())")
                    let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                    let directory = TestProviderAccounts.directory
                    let store = GoogleCalendarStore(
                        directory: directory,
                        signInProvider: signIn, apiClient: MockGoogleCalendarAPIClient(
                            calendars: [googleStorePrimaryCalendar],
                            events: [googleStoreFixtureEvent]
                        ),
                        preferences: PreferencesStore(defaults: defaults), now: { googleStoreFixtureNow }, providerChangeNotification: route
                    )
                    await store.restoreSessionIfNeeded()
                    #expect(store.selectedCalendarIDs == ["primary"])
                    defaults.set("google-\(google.id.uuidString)", forKey: GoogleCalendarProvider.userDefaultsKey)
                    NotificationCenter.default.post(name: route, object: nil)
                    #expect(await pollUntil { signIn.restoreCallCount == 2 })
                    signIn.isConfigured = false
                    directory.setGoogleAccounts([])
                    await TestProviderAccounts.$googleAccounts.withValue([]) {
                        NotificationCenter.default.post(name: route, object: nil)
                        await store.restoreSessionIfNeeded()
                        #expect(store.state == .unconfigured)
                    }
                    signIn.isConfigured = true
                    defaults.set(proxyID.uuidString, forKey: GoogleCalendarProvider.userDefaultsKey)
                    NotificationCenter.default.post(name: route, object: nil)
                    #expect(await pollUntil { signIn.restoreCallCount == 3 })
                    #expect(store.selectedCalendarIDs == ["primary"])
                    #expect(await pollUntil { store.isLoaded })
                }
            }
        }

        @Test
        func unassignedRestoreDoesNotReadOrClearSavedDatabricksSelection() async {
            let defaults = googleStoreUserDefaults()
            defaults.set("[\"primary\"]", forKey: GoogleCalendarStore.selectedCalendarIDsKey)
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(isConfigured: false),
                apiClient: MockGoogleCalendarAPIClient(), preferences: PreferencesStore(defaults: defaults)
            )
            #expect(store.selectedCalendarIDs.isEmpty)
            await store.restoreSessionIfNeeded()
            #expect(defaults.string(forKey: GoogleCalendarStore.accountSelectedCalendarIDsKey) == nil)
            #expect(defaults.string(forKey: GoogleCalendarStore.selectedCalendarIDsKey)?.contains("primary") == true)
        }

        @Test
        func restorePreviousSessionLoadsCalendarsAndEvents() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)

            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(googleStoreFixtureSession)
            )
            let apiClient = MockGoogleCalendarAPIClient(
                calendars: [googleStorePrimaryCalendar],
                events: [googleStoreFixtureEvent]
            )
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )

            await store.restoreSessionIfNeeded()

            #expect(store.state == .loaded)
            #expect(store.account == googleStoreFixtureSession.account)
            #expect(store.availableCalendars == [googleStorePrimaryCalendar])
            #expect(store.upcomingEvents == [googleStoreFixtureEvent])
            #expect(apiClient.fetchEventsCallCount == 1)
        }

        @Test
        func startupReloadsCalendarSelectionCopiedAfterStoreConstruction() async {
            let defaults = googleStoreUserDefaults()
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true, restoreResult: .success(googleStoreFixtureSession)),
                apiClient: MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar], events: [googleStoreFixtureEvent]),
                preferences: PreferencesStore(defaults: defaults), now: { googleStoreFixtureNow }
            )
            #expect(store.selectedCalendarIDs.isEmpty)
            seedSelectedCalendars(["primary"], defaults: defaults)
            store.reloadSelectedCalendarsAfterMigration()
            await store.restoreSessionIfNeeded()
            #expect(store.selectedCalendarIDs == ["primary"])
            #expect(store.upcomingEvents == [googleStoreFixtureEvent])
        }

        @Test(arguments: [false, true])
        func restoreShowsLastFetchedEventsUntilTheFreshFetchFinishes(identityVerified: Bool) async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary", googleStoreSecondaryCalendar.id], defaults: defaults)
            let cacheDirectory = temporaryCacheDirectory()
            defer { try? FileManager.default.removeItem(at: cacheDirectory) }
            let endedEvent = CalendarEvent(
                id: "primary::ended",
                calendarID: "primary",
                calendarName: "Primary",
                calendarColorHex: "#4285F4",
                platformId: "ended",
                title: "Ended",
                description: "",
                icalUid: "ended@google.com",
                startDate: googleStoreFixtureNow.addingTimeInterval(-7200),
                endDate: googleStoreFixtureNow.addingTimeInterval(-3600),
                isAllDay: false,
                conferenceURI: nil
            )
            let firstLaunch = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: MockGoogleCalendarAPIClient(
                    calendars: [googleStorePrimaryCalendar, googleStoreSecondaryCalendar],
                    events: [endedEvent, googleStoreFixtureEvent, calendarEvent(id: "hidden", calendarID: googleStoreSecondaryCalendar.id)]
                ),
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow },
                eventsCacheDirectory: cacheDirectory
            )
            await firstLaunch.restoreSessionIfNeeded()
            await firstLaunch.waitForEventsCacheWrite()
            // Selection persists before its network refresh, so the saved snapshot can still contain a hidden calendar.
            seedSelectedCalendars(["primary"], defaults: defaults)

            var restoredSession = googleStoreFixtureSession
            restoredSession.isAccountIdentityVerified = identityVerified
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true, restoreResult: .success(restoredSession), refreshResult: .success(restoredSession), suspendsRestore: true
            )
            let freshEvent = calendarEvent(id: "fresh")
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [freshEvent], suspendsCalendarList: true)
            let nextLaunch = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: client,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow },
                eventsCacheDirectory: cacheDirectory
            )
            let restore = Task { await nextLaunch.restoreSessionIfNeeded() }
            #expect(await pollUntil { signInProvider.restoreCallCount == 1 })

            #expect(nextLaunch.upcomingEvents.isEmpty)
            signInProvider.finishRestore()
            await client.waitUntilCalendarListFetchStarts()
            #expect(nextLaunch.state == .loading)
            #expect(nextLaunch.upcomingEvents == (identityVerified ? [googleStoreFixtureEvent] : []))
            #expect(!nextLaunch.isLoaded)

            client.suspendsCalendarList = false
            client.finishCalendarListFetch()
            await restore.value
            #expect(nextLaunch.upcomingEvents == [freshEvent])
            #expect(nextLaunch.state == .loaded)
        }

        @Test(arguments: CacheReadInterruption.allCases)
        func obsoleteCacheReadCannotReplaceNewerSession(_ interruption: CacheReadInterruption) async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let readStarted = AsyncStream<Void>.makeStream()
            let cachedEvents = AsyncStream<[CalendarEvent]>.makeStream()
            defer {
                readStarted.continuation.finish()
                cachedEvents.continuation.finish()
            }
            let signInProvider = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar], events: []),
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow },
                presentationProvider: { TestAuthenticationPresentation() },
                eventsCacheDirectory: temporaryCacheDirectory(),
                cachedEventsLoader: { _ in
                    readStarted.continuation.yield(())
                    for await events in cachedEvents.stream {
                        return events
                    }
                    return []
                }
            )
            let restore = Task { await store.restoreSessionIfNeeded() }
            var starts = readStarted.stream.makeAsyncIterator()
            _ = await starts.next()

            switch interruption {
            case .disconnect:
                await store.disconnect()
            case .signIn:
                await store.signIn()
            }
            let expectedState = store.state
            let expectedAccount = store.account
            let expectedRestoreCount = signInProvider.restoreCallCount
            cachedEvents.continuation.yield([googleStoreFixtureEvent])
            await restore.value

            #expect(store.state == expectedState)
            #expect(store.account == expectedAccount)
            #expect(store.upcomingEvents.isEmpty)
            #expect(signInProvider.restoreCallCount == expectedRestoreCount)
        }

        @Test
        func selectionChangeDuringCacheReadDoesNotBlockLaterRefreshes() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let cacheDirectory = temporaryCacheDirectory()
            defer { try? FileManager.default.removeItem(at: cacheDirectory) }
            let readStarted = AsyncStream<Void>.makeStream()
            let cachedEvents = AsyncStream<[CalendarEvent]>.makeStream()
            defer {
                readStarted.continuation.finish()
                cachedEvents.continuation.finish()
            }
            let apiClient = MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar, googleStoreSecondaryCalendar], events: [])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow },
                presentationProvider: { TestAuthenticationPresentation() },
                eventsCacheDirectory: cacheDirectory,
                cachedEventsLoader: { _ in
                    readStarted.continuation.yield(())
                    for await events in cachedEvents.stream {
                        return events
                    }
                    return []
                }
            )
            await store.signIn()
            let restore = Task { await store.restoreSessionIfNeeded() }
            var starts = readStarted.stream.makeAsyncIterator()
            _ = await starts.next()
            store.setCalendarSelection([googleStoreSecondaryCalendar.id])
            cachedEvents.continuation.yield([])
            await restore.value
            await store.refreshIfNeeded(force: true)
            await store.waitForEventsCacheWrite()

            #expect(apiClient.fetchEventsCallCount >= 2)
            #expect(store.state == .loaded)
        }

        @Test
        func emptyFetchReplacesSnapshotAfterClearingSelection() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let cacheDirectory = temporaryCacheDirectory()
            defer { try? FileManager.default.removeItem(at: cacheDirectory) }
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow },
                eventsCacheDirectory: cacheDirectory
            )
            await store.restoreSessionIfNeeded()
            await store.waitForEventsCacheWrite()
            store.setCalendarSelection([])
            #expect(await pollUntil { store.state == .needsCalendarSelection })

            store.setCalendarSelection(["primary"])
            await apiClient.waitForFetchEventsCallCount(2)
            apiClient.resumePendingRequest(at: 0, with: [])
            #expect(await pollUntil { store.state == .loaded })
            await store.waitForEventsCacheWrite()

            let signInProvider = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true, suspendsRestore: true)
            let nextLaunch = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar], events: []),
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow },
                eventsCacheDirectory: cacheDirectory
            )
            let restore = Task { await nextLaunch.restoreSessionIfNeeded() }
            #expect(await pollUntil { signInProvider.restoreCallCount == 1 })
            #expect(nextLaunch.upcomingEvents.isEmpty)
            signInProvider.finishRestore()
            await restore.value
        }

        @Test
        func switchingProvidersNeverRestoresAnotherProvidersCachedEvents() async throws {
            let first = UUID.v7()
            let second = UUID.v7()
            try await TestProviderAccounts.$connections.withValue([
                .init(id: first, workspaceURL: #require(URL(string: "https://first.example"))),
                .init(id: second, workspaceURL: #require(URL(string: "https://second.example"))),
            ]) {
                let defaults = googleStoreUserDefaults()
                defaults.set("google", forKey: GoogleCalendarProvider.userDefaultsKey)
                seedSelectedCalendars(["primary"], defaults: defaults)
                let directory = temporaryCacheDirectory()
                defer { try? FileManager.default.removeItem(at: directory) }
                let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                let routeNotification = Notification.Name("CalendarRoute.\(UUID())")
                let store = GoogleCalendarStore(
                    directory: TestProviderAccounts.directory,
                    signInProvider: signIn, apiClient: MockGoogleCalendarAPIClient(
                        calendars: [googleStorePrimaryCalendar],
                        events: [googleStoreFixtureEvent]
                    ),
                    preferences: PreferencesStore(defaults: defaults), now: { googleStoreFixtureNow }, eventsCacheDirectory: directory,
                    providerChangeNotification: routeNotification
                )
                await store.restoreSessionIfNeeded()
                await store.waitForEventsCacheWrite()
                #expect(!store.upcomingEvents.isEmpty)
                signIn.suspendsRestore = true
                for (index, id) in [first, second].enumerated() {
                    defaults.set(id.uuidString, forKey: GoogleCalendarProvider.userDefaultsKey)
                    NotificationCenter.default.post(name: routeNotification, object: nil)
                    #expect(await pollUntil { signIn.restoreCallCount == index + 2 })
                    #expect(store.upcomingEvents.isEmpty)
                    signIn.finishRestore()
                    #expect(await pollUntil { store.isLoaded })
                    await store.waitForEventsCacheWrite()
                }
                let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                #expect(files.count == 3)
                #expect(files.contains { $0.hasPrefix("local-unassigned-") })
                for id in [first, second] {
                    #expect(files.contains { $0.hasPrefix("local-databricks-\(id.uuidString)-") })
                }
                await store.disconnect()
                await store.waitForEventsCacheWrite()
                let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                #expect(remaining.count == 2)
                #expect(!remaining.contains { $0.hasPrefix("local-databricks-\(second.uuidString)-") })
            }
        }

        @Test
        func registeredGoogleAccountsKeepSeparateSelectionsAndSignOutOnlyDeletesItsOwnCache() async throws {
            let first = GoogleProviderAccount(id: .v7(), account: googleStoreFixtureSession.account)
            let second = GoogleProviderAccount(id: .v7(), account: .init(id: "second", displayName: "Second", email: "second@example.com"))
            try await TestProviderAccounts.$googleAccounts.withValue([first, second]) {
                let defaults = googleStoreUserDefaults()
                let directory = temporaryCacheDirectory()
                defer { try? FileManager.default.removeItem(at: directory) }
                let route = Notification.Name("RegisteredCalendarRoute.\(UUID())")
                let sessionChange = Notification.Name("RegisteredCalendarSession.\(UUID())")
                defaults.set("google-\(first.id.uuidString)", forKey: GoogleCalendarProvider.userDefaultsKey)
                let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                let store = GoogleCalendarStore(
                    directory: TestProviderAccounts.directory,
                    signInProvider: signIn, apiClient: MockGoogleCalendarAPIClient(
                        calendars: [googleStorePrimaryCalendar],
                        events: [googleStoreFixtureEvent]
                    ),
                    preferences: PreferencesStore(defaults: defaults), now: { googleStoreFixtureNow }, eventsCacheDirectory: directory,
                    providerChangeNotification: route,
                    registeredSessionChangeNotification: sessionChange
                )
                await store.restoreSessionIfNeeded()
                store.setCalendarSelection(["primary"])
                await store.refreshIfNeeded(force: true)
                await store.waitForEventsCacheWrite()
                defaults.set("google-\(second.id.uuidString)", forKey: GoogleCalendarProvider.userDefaultsKey)
                NotificationCenter.default.post(name: route, object: nil)
                #expect(await pollUntil { signIn.restoreCallCount == 2 && store.state == .needsCalendarSelection })
                #expect(store.selectedCalendarIDs.isEmpty)
                store.setCalendarSelection(["primary"])
                await store.refreshIfNeeded(force: true)
                await store.waitForEventsCacheWrite()
                let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                #expect(files.contains { $0.hasPrefix("local-google-\(first.id.uuidString)-") })
                #expect(files.contains { $0.hasPrefix("local-google-\(second.id.uuidString)-") })
                NotificationCenter.default.post(
                    name: sessionChange,
                    object: GoogleProviderAccountSessionChange(accountID: first.id, disconnected: true)
                )
                await store.waitForEventsCacheWrite()
                let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                #expect(!remaining.contains { $0.hasPrefix("local-google-\(first.id.uuidString)-") })
                #expect(remaining.contains { $0.hasPrefix("local-google-\(second.id.uuidString)-") })
                #expect(store.selectedCalendarIDs == ["primary"])
                #expect(store.upcomingEvents == [googleStoreFixtureEvent])
                defaults.set("google-\(first.id.uuidString)", forKey: GoogleCalendarProvider.userDefaultsKey)
                NotificationCenter.default.post(name: route, object: nil)
                #expect(await pollUntil { signIn.restoreCallCount == 3 && store.state == .needsCalendarSelection })
                #expect(store.selectedCalendarIDs.isEmpty)
            }
        }

        @Test(arguments: [false, true])
        func directSignOutDeletesOnlyDirectSnapshotsEvenAfterSwitchingToProxy(proxySelected: Bool) async throws {
            let connectionID = UUID.v7()
            try await TestProviderAccounts.$connections.withValue([
                .init(id: connectionID, workspaceURL: #require(URL(string: "https://calendar.example"))),
            ]) {
                let defaults = googleStoreUserDefaults()
                defaults.set("google", forKey: GoogleCalendarProvider.userDefaultsKey)
                seedSelectedCalendars(["primary"], defaults: defaults)
                let directory = temporaryCacheDirectory()
                defer { try? FileManager.default.removeItem(at: directory) }
                let route = Notification.Name("CalendarRoute.\(UUID())")
                let directChange = Notification.Name("DirectGoogleSignOut.\(UUID())")
                let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                let store = GoogleCalendarStore(
                    directory: TestProviderAccounts.directory,
                    signInProvider: signIn, apiClient: MockGoogleCalendarAPIClient(
                        calendars: [googleStorePrimaryCalendar],
                        events: [googleStoreFixtureEvent]
                    ),
                    preferences: PreferencesStore(defaults: defaults), now: { googleStoreFixtureNow }, eventsCacheDirectory: directory,
                    providerChangeNotification: route, directSessionChangeNotification: directChange
                )
                await store.restoreSessionIfNeeded()
                await store.waitForEventsCacheWrite()
                let directFile = try #require(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
                let oldPrincipal = directory.appending(path: "local-unassigned-\(String(repeating: "f", count: 64)).json")
                try FileManager.default.copyItem(at: directFile, to: oldPrincipal)
                if proxySelected {
                    defaults.set(connectionID.uuidString, forKey: GoogleCalendarProvider.userDefaultsKey)
                    NotificationCenter.default.post(name: route, object: nil)
                    #expect(await pollUntil { signIn.restoreCallCount == 2 && store.isLoaded })
                    await store.waitForEventsCacheWrite()
                }
                let filesBefore = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                let proxyFiles = filesBefore.filter { $0.lastPathComponent.hasPrefix("local-databricks-") }
                let proxyData = try proxyFiles.map { try Data(contentsOf: $0) }
                #expect(proxyFiles.count == (proxySelected ? 1 : 0))
                NotificationCenter.default.post(name: directChange, object: GoogleAuthSessionChangeReason.disconnected)
                #expect(await pollUntil {
                    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
                    return !files.contains { $0.hasPrefix("local-unassigned-") }
                })
                await store.waitForEventsCacheWrite()
                #expect(try proxyFiles.map { try Data(contentsOf: $0) } == proxyData)
                if proxySelected {
                    #expect(store.isLoaded)
                    #expect(store.upcomingEvents == [googleStoreFixtureEvent])
                    #expect(store.selectedCalendarIDs == ["primary"])
                    #expect(store.account == googleStoreFixtureSession.account)
                } else {
                    #expect(!store.isAuthorized)
                    #expect(store.upcomingEvents.isEmpty)
                    #expect(store.selectedCalendarIDs.isEmpty)
                }
            }
        }

        @Test
        func directSignOutForwardedBeforeRouteSwitchPreservesProxySelectionAndSnapshots() async throws {
            let connection = DatabricksConnection(id: .v7(), host: "https://calendar.example")
            try await TestProviderAccounts.$connections.withValue([
                .init(id: connection.id, workspaceURL: #require(URL(string: connection.host))),
            ]) {
                let defaults = googleStoreUserDefaults()
                defaults.set(connection.id.uuidString, forKey: GoogleCalendarProvider.userDefaultsKey)
                seedSelectedCalendars(["primary"], defaults: defaults)
                let directory = temporaryCacheDirectory()
                defer { try? FileManager.default.removeItem(at: directory) }
                let route = Notification.Name("CalendarRoute.\(UUID())")
                let direct = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                let memory = DatabricksTestStorage(connection: connection)
                memory.state.withLock {
                    $0.credentials[connection.id] = DatabricksOAuthCredential(
                        accessToken: "fixture-token", refreshToken: "fixture-refresh",
                        expirationDate: Date().addingTimeInterval(3600),
                        tokenEndpoint: URL(string: "https://calendar.example/oidc/v1/token")!
                    )
                }
                let client = MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar], events: [googleStoreFixtureEvent])
                let provider = DatabricksProxyGoogleSignInProvider(
                    directory: TestProviderAccounts.directory,
                    direct: direct,
                    oauth: DatabricksOAuthService(directory: TestProviderAccounts.directory, storage: memory.storage) { _ in
                        throw CancellationError()
                    },
                    connectionLookup: { id in try? memory.storage.loadConnections().first { $0.id == id } }, apiClient: client,
                    userDefaults: defaults,
                    connectionChangeNotification: Notification.Name("CalendarConnection.\(UUID())")
                )
                let store = GoogleCalendarStore(
                    directory: TestProviderAccounts.directory,
                    signInProvider: provider, apiClient: client, preferences: PreferencesStore(defaults: defaults), now: { googleStoreFixtureNow },
                    eventsCacheDirectory: directory, providerChangeNotification: route,
                    directSessionChangeNotification: direct.sessionDidChangeNotification
                )
                await store.restoreSessionIfNeeded()
                await store.waitForEventsCacheWrite()
                let proxyFile = try #require(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
                let proxyData = try Data(contentsOf: proxyFile)
                defaults.set("google", forKey: GoogleCalendarProvider.userDefaultsKey)
                NotificationCenter.default.post(name: route, object: nil)
                #expect(await pollUntil { store.isLoaded && direct.restoreCallCount == 1 })
                await store.waitForEventsCacheWrite()
                #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 2)

                // Switch inside synchronous forwarding, before either buffered Calendar observer can consume it.
                var forwarded = false
                let switchRoute = NotificationCenter.default.publisher(for: provider.sessionDidChangeNotification).sink { notification in
                    #expect(notification.object == nil)
                    forwarded = true
                    defaults.set(connection.id.uuidString, forKey: GoogleCalendarProvider.userDefaultsKey)
                    NotificationCenter.default.post(name: route, object: nil)
                }
                defer { switchRoute.cancel() }
                NotificationCenter.default.post(name: direct.sessionDidChangeNotification, object: GoogleAuthSessionChangeReason.disconnected)
                #expect(await pollUntil {
                    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
                    return forwarded && store.isLoaded && !files.contains { $0.hasPrefix("local-unassigned-") }
                })
                await store.waitForEventsCacheWrite()
                #expect(store.selectedCalendarIDs == ["primary"])
                #expect(store.upcomingEvents == [googleStoreFixtureEvent])
                #expect(store.account?.id == googleStorePrimaryCalendar.id)
                #expect(GoogleCalendarProvider
                    .current(defaults: PreferencesAccess(defaults: defaults), directory: TestProviderAccounts.directory) ==
                    .databricks(connectionID: connection.id))
                #expect(try Data(contentsOf: proxyFile) == proxyData)
            }
        }

        @Test(arguments: CalendarReadinessEntryPoint.allCases, [
            (false, false), (false, true), (true, false), (true, true),
        ])
        func supersededCredentialLookupCannotReplaceProxyLoad(
            entryPoint: CalendarReadinessEntryPoint, outcome: (Bool, Bool)
        ) async throws {
            let (staleResult, proxyAlreadyLoaded) = outcome
            let connection = DatabricksConnection(id: .v7(), host: "https://calendar.example")
            try await TestProviderAccounts.$connections.withValue([
                .init(id: connection.id, workspaceURL: #require(URL(string: connection.host))),
            ]) {
                let defaults = googleStoreUserDefaults()
                defaults.set("google", forKey: GoogleCalendarProvider.userDefaultsKey)
                seedSelectedCalendars(["primary"], defaults: defaults)
                let route = Notification.Name("CalendarReadinessRoute.\(UUID())")
                let direct = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                let memory = DatabricksTestStorage(connection: connection)
                memory.state.withLock {
                    $0.credentials[connection.id] = DatabricksOAuthCredential(
                        accessToken: "fixture-token", refreshToken: "fixture-refresh",
                        expirationDate: Date().addingTimeInterval(3600),
                        tokenEndpoint: URL(string: "https://calendar.example/oidc/v1/token")!
                    )
                }
                let provider = DatabricksProxyGoogleSignInProvider(
                    directory: TestProviderAccounts.directory,
                    direct: direct,
                    oauth: DatabricksOAuthService(directory: TestProviderAccounts.directory, storage: memory.storage) { _ in
                        throw CancellationError()
                    },
                    connectionLookup: { id in try? memory.storage.loadConnections().first { $0.id == id } },
                    apiClient: MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar]),
                    userDefaults: defaults, connectionChangeNotification: Notification.Name("CalendarReadinessConnection.\(UUID())")
                )
                let client = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
                let store = GoogleCalendarStore(
                    directory: TestProviderAccounts.directory,
                    signInProvider: provider, apiClient: client, preferences: PreferencesStore(defaults: defaults), now: { googleStoreFixtureNow },
                    providerChangeNotification: route, directSessionChangeNotification: direct.sessionDidChangeNotification
                )
                if entryPoint == .authChange { await store.restoreSessionIfNeeded() }
                client.suspendsAllEvents = true
                let expectedEventCalls = client.fetchEventsCallCount + 1
                direct.suspendsPreviousSignIn = true
                let request: Task<Void, Never>?
                switch entryPoint {
                case .startup:
                    request = Task { await store.restoreSessionIfNeeded() }
                case .background:
                    request = Task { await store.refreshIfNeeded(force: true) }
                case .authChange:
                    request = nil
                    NotificationCenter.default.post(name: direct.sessionDidChangeNotification, object: nil)
                }
                #expect(await pollUntil { direct.isPreviousSignInLookupPending })
                defaults.set(connection.id.uuidString, forKey: GoogleCalendarProvider.userDefaultsKey)
                NotificationCenter.default.post(name: route, object: nil)
                #expect(await pollUntil { client.fetchEventsCallCount == expectedEventCalls })
                if proxyAlreadyLoaded {
                    client.resumePendingRequest(at: 0, with: [googleStoreFixtureEvent])
                    #expect(await pollUntil { store.isLoaded })
                }
                // Unexpected extra restores must finish so a regression fails instead of hanging.
                client.returnsAllEventsImmediately = true
                direct.finishPreviousSignInLookup(returning: staleResult)
                #expect(await pollUntil { direct.didCompleteSuspendedPreviousSignInLookup })
                await request?.value
                if !proxyAlreadyLoaded { client.resumePendingRequest(at: 0, with: [googleStoreFixtureEvent]) }
                #expect(await pollUntil { store.isLoaded })
                #expect(client.fetchEventsCallCount == expectedEventCalls)
                #expect(store.upcomingEvents == [googleStoreFixtureEvent])
                #expect(store.selectedCalendarIDs == ["primary"])
                #expect(store.account?.id == googleStorePrimaryCalendar.id)
            }
        }

        @Test(arguments: [false, true])
        func returningToAProxyVerifiesItsGoogleUserBeforeShowingCache(identityFails: Bool) async throws {
            let connectionID = UUID.v7()
            try await TestProviderAccounts.$connections.withValue([
                .init(id: connectionID, workspaceURL: #require(URL(string: "https://calendar.example"))),
            ]) {
                let defaults = googleStoreUserDefaults()
                defaults.set(connectionID.uuidString, forKey: GoogleCalendarProvider.userDefaultsKey)
                seedSelectedCalendars(["primary"], defaults: defaults)
                let directory = temporaryCacheDirectory()
                defer { try? FileManager.default.removeItem(at: directory) }
                let route = Notification.Name("CalendarIdentity.\(UUID())")
                let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                let client = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
                let store = GoogleCalendarStore(
                    directory: TestProviderAccounts.directory,
                    signInProvider: signIn, apiClient: client, preferences: PreferencesStore(defaults: defaults), now: { googleStoreFixtureNow },
                    eventsCacheDirectory: directory, providerChangeNotification: route
                )
                await store.restoreSessionIfNeeded()
                await store.waitForEventsCacheWrite()
                #expect(store.upcomingEvents == [googleStoreFixtureEvent])
                signIn.suspendsRestore = true
                defaults.set("google", forKey: GoogleCalendarProvider.userDefaultsKey)
                NotificationCenter.default.post(name: route, object: nil)
                #expect(await pollUntil { signIn.restoreCallCount == 2 })
                defaults.set(connectionID.uuidString, forKey: GoogleCalendarProvider.userDefaultsKey)
                NotificationCenter.default.post(name: route, object: nil)
                #expect(await pollUntil { signIn.restoreCallCount == 3 })
                #expect(store.upcomingEvents.isEmpty)
                let replacement = GoogleSession(
                    account: GoogleCalendarAccount(id: "replacement-user", displayName: "Replacement", email: "replacement@example.com"),
                    accessToken: "same-proxy-token", grantedScopes: GoogleOAuthScope.calendar
                )
                signIn.restoreResult = identityFails ? .failure(CalendarRefreshTestError.requestFailed) : .success(replacement)
                signIn.refreshResult = .success(replacement)
                client.suspendsCalendarList = true
                signIn.finishRestore()
                signIn.finishRestore()
                if identityFails {
                    #expect(await pollUntil { store.state == .failed })
                    #expect(store.upcomingEvents.isEmpty)
                    await store.disconnect()
                    await store.waitForEventsCacheWrite()
                    let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                    #expect(remaining.isEmpty)
                } else {
                    await client.waitUntilCalendarListFetchStarts()
                    #expect(store.account?.id == replacement.account.id)
                    #expect(store.upcomingEvents.isEmpty)
                    client.finishCalendarListFetch()
                    await client.waitForFetchEventsCallCount(2)
                    let fresh = calendarEvent(id: "replacement-event")
                    client.resumePendingRequest(at: 0, with: [fresh])
                    #expect(await pollUntil { store.upcomingEvents == [fresh] })
                }
                await store.waitForEventsCacheWrite()
            }
        }

        @Test
        func refreshWithAChangedGoogleUserDropsOldEventsEvenIfFetchingFails() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signIn,
                apiClient: client,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )
            await store.restoreSessionIfNeeded()
            signIn.refreshResult = .success(GoogleSession(
                account: GoogleCalendarAccount(id: "new-user", displayName: "New", email: "new@example.com"),
                accessToken: "same-token", grantedScopes: GoogleOAuthScope.calendar
            ))
            let refresh = Task { await store.refreshIfNeeded(force: true) }
            await client.waitForFetchEventsCallCount(2)
            #expect(store.account?.id == "new-user")
            #expect(store.state == .loading)
            #expect(!store.isLoaded)
            #expect(store.upcomingEvents.isEmpty)
            client.failPendingRequest(at: 0)
            await refresh.value
            #expect(store.upcomingEvents.isEmpty)
            #expect(store.state == .failed)
        }

        @Test
        func failedReplacementCalendarListIsRetriedForTheSameNewGoogleUser() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signIn,
                apiClient: client,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )
            await store.restoreSessionIfNeeded()
            signIn.refreshResult = .success(GoogleSession(
                account: GoogleCalendarAccount(id: "replacement", displayName: "Replacement", email: "replacement@example.com"),
                accessToken: "same-proxy-token", grantedScopes: GoogleOAuthScope.calendar
            ))
            client.calendarListResult = .failure(CalendarRefreshTestError.requestFailed)
            await store.refreshIfNeeded(force: true)
            #expect(store.state == .failed)
            #expect(store.upcomingEvents.isEmpty)
            #expect(client.fetchEventsCallCount == 1)
            #expect(client.fetchCalendarListCallCount == 2)

            client.calendarListResult = .success([googleStorePrimaryCalendar])
            let retry = Task { await store.refreshIfNeeded(force: true) }
            await client.waitForFetchEventsCallCount(2)
            let fresh = calendarEvent(id: "replacement")
            client.resumePendingRequest(at: 0, with: [fresh])
            await retry.value
            #expect(client.fetchCalendarListCallCount == 3)
            #expect(client.eventCalendars.last == [googleStorePrimaryCalendar])
            #expect(store.upcomingEvents == [fresh])
            #expect(store.state == .loaded)
        }

        @Test(arguments: [false, true])
        func initialCalendarListFailureRetriesEvenWithoutASelection(hasSelection: Bool) async {
            let defaults = googleStoreUserDefaults()
            if hasSelection { seedSelectedCalendars(["primary"], defaults: defaults) }
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            client.calendarListResult = .failure(CalendarRefreshTestError.requestFailed)
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true), apiClient: client,
                preferences: PreferencesStore(defaults: defaults), now: { googleStoreFixtureNow }
            )
            await store.restoreSessionIfNeeded()
            #expect(store.state == .failed)
            #expect(client.fetchEventsCallCount == 0)
            client.calendarListResult = .success([googleStorePrimaryCalendar])
            await store.refreshIfNeeded(force: true)
            #expect(client.fetchCalendarListCallCount == 2)
            #expect(store.availableCalendars == [googleStorePrimaryCalendar])
            #expect(store.upcomingEvents == (hasSelection ? [googleStoreFixtureEvent] : []))
            #expect(store.state == (hasSelection ? .loaded : .needsCalendarSelection))
        }

        @Test
        func aVerifiedIDMatchingAnUnverifiedFallbackDoesNotRetainItsEvents() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            var unverified = googleStoreFixtureSession
            unverified.isAccountIdentityVerified = false
            let signIn = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true, restoreResult: .success(unverified), refreshResult: .success(unverified)
            )
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signIn,
                apiClient: client,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )
            await store.restoreSessionIfNeeded()
            #expect(store.upcomingEvents == [googleStoreFixtureEvent])
            signIn.refreshResult = .success(googleStoreFixtureSession)
            let refresh = Task { await store.refreshIfNeeded(force: true) }
            await client.waitForFetchEventsCallCount(2)
            #expect(store.upcomingEvents.isEmpty)
            #expect(store.state == .loading)
            #expect(!store.isLoaded)
            client.failPendingRequest(at: 0)
            await refresh.value
            #expect(store.upcomingEvents.isEmpty)
            #expect(store.state == .failed)
            #expect(client.fetchCalendarListCallCount == 2)
        }

        @Test
        func aMissingRefreshedSessionCannotReuseOldCredentials() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
            let client = MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar], events: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signIn,
                apiClient: client,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )
            await store.restoreSessionIfNeeded()
            signIn.refreshResult = .success(nil)
            await store.refreshIfNeeded(force: true)
            #expect(!store.isAuthorized)
            #expect(store.state == .signedOut)
            #expect(store.upcomingEvents.isEmpty)
            #expect(client.fetchEventsCallCount == 1)
        }

        @Test
        func aCalendarListFinishingAfterDisconnectCannotPublish() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent], suspendsCalendarList: true)
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true), apiClient: client,
                preferences: PreferencesStore(defaults: defaults), now: { googleStoreFixtureNow }
            )
            let restore = Task { await store.restoreSessionIfNeeded() }
            await client.waitUntilCalendarListFetchStarts()
            await store.disconnect()
            client.finishCalendarListFetch()
            await restore.value
            #expect(store.state == .signedOut)
            #expect(store.availableCalendars.isEmpty)
            #expect(store.upcomingEvents.isEmpty)
            #expect(client.fetchEventsCallCount == 0)
        }

        @Test(arguments: [false, true])
        func successfulListOnlyUpdatesUseTheRefreshInterval(hasCalendars: Bool) async {
            var currentDate = googleStoreFixtureNow
            let defaults = googleStoreUserDefaults()
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            client.calendarListResult = .success(hasCalendars ? [googleStorePrimaryCalendar] : [])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true), apiClient: client,
                preferences: PreferencesStore(defaults: defaults), now: { currentDate }, refreshInterval: 300
            )
            await store.restoreSessionIfNeeded()
            let expectedState: GoogleCalendarStore.State = hasCalendars ? .needsCalendarSelection : .loaded
            #expect(store.state == expectedState)
            var loadingCount = 0
            let observation = MainActorObservation(read: { store.state }, receive: { if $0 == .loading { loadingCount += 1 } })
            for _ in 0 ..< 3 {
                await store.refreshIfNeeded()
            }
            #expect(client.fetchCalendarListCallCount == 1)
            #expect(loadingCount == 0)
            #expect(client.fetchEventsCallCount == 0)
            await store.refreshIfNeeded(force: true)
            #expect(client.fetchCalendarListCallCount == 2)
            currentDate = currentDate.addingTimeInterval(301)
            await store.refreshIfNeeded()
            #expect(client.fetchCalendarListCallCount == 3)
            if hasCalendars {
                store.setCalendarSelection(["primary"])
                #expect(await pollUntil { client.fetchEventsCallCount == 1 })
                #expect(client.fetchCalendarListCallCount == 4)
                #expect(await pollUntil { store.state == .loaded })
            }
            withExtendedLifetime(observation) {}
        }

        @Test
        func aListOnlyFailureCanRetryBeforeThePriorSuccessExpires() async {
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true), apiClient: client,
                preferences: PreferencesStore(defaults: googleStoreUserDefaults()), now: { googleStoreFixtureNow }, refreshInterval: 300
            )
            await store.restoreSessionIfNeeded()
            client.calendarListResult = .failure(CalendarRefreshTestError.requestFailed)
            await store.refreshIfNeeded(force: true)
            #expect(store.state == .failed)
            client.calendarListResult = .success([googleStorePrimaryCalendar])
            await store.refreshIfNeeded()
            #expect(client.fetchCalendarListCallCount == 3)
            #expect(client.fetchEventsCallCount == 0)
            #expect(store.state == .needsCalendarSelection)
        }

        @Test
        func disconnectDropsTheCachedEvents() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let cacheDirectory = temporaryCacheDirectory()
            defer { try? FileManager.default.removeItem(at: cacheDirectory) }
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar], events: [googleStoreFixtureEvent]),
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow },
                eventsCacheDirectory: cacheDirectory
            )
            await store.restoreSessionIfNeeded()
            await store.waitForEventsCacheWrite()
            #expect((try? FileManager.default.contentsOfDirectory(atPath: cacheDirectory.path).count) == 1)

            await store.disconnect()
            await store.waitForEventsCacheWrite()

            #expect((try? FileManager.default.contentsOfDirectory(atPath: cacheDirectory.path).count) == 0)
        }

        @Test
        func refreshTriggeredRestoreDoesNotCancelItsOwnerTask() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(
                initialEvents: [googleStoreFixtureEvent],
                suspendsCalendarList: true
            )
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(
                    hasPreviousSignIn: true,
                    restoreResult: .success(googleStoreFixtureSession),
                    refreshResult: .success(googleStoreFixtureSession)
                ),
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )

            let refresh = Task { await store.refreshIfNeeded() }
            await apiClient.waitUntilCalendarListFetchStarts()
            apiClient.finishCalendarListFetch()
            await refresh.value

            #expect(store.availableCalendars == [googleStorePrimaryCalendar])
            #expect(store.upcomingEvents == [googleStoreFixtureEvent])
            #expect(store.state == .loaded)
        }

        @Test
        func olderRefreshCannotOverwriteANewerResult() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(googleStoreFixtureSession),
                refreshResult: .success(googleStoreFixtureSession)
            )
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )
            await store.restoreSessionIfNeeded()

            let olderRefresh = Task { await store.refreshIfNeeded(force: true) }
            await apiClient.waitForFetchEventsCallCount(2)
            let newerRefresh = Task { await store.refreshIfNeeded(force: true) }
            await apiClient.waitForFetchEventsCallCount(3)

            let newerEvent = calendarEvent(id: "newer")
            apiClient.resumePendingRequest(at: 1, with: [newerEvent])
            await newerRefresh.value
            apiClient.resumePendingRequest(at: 0, with: [calendarEvent(id: "older")])
            await olderRefresh.value

            #expect(store.upcomingEvents == [newerEvent])
            #expect(store.state == .loaded)
        }

        @Test
        func identicalBackgroundRefreshKeepsLoadedStateAndCoalescesRequests() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(
                    hasPreviousSignIn: true,
                    restoreResult: .success(googleStoreFixtureSession),
                    refreshResult: .success(googleStoreFixtureSession)
                ),
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow },
                refreshInterval: 0
            )
            await store.restoreSessionIfNeeded()

            var eventPublicationCount = 0
            var previousEvents = store.upcomingEvents
            let cancellable = MainActorObservation(read: { store.upcomingEvents }, receive: { events in
                if previousEvents != events { eventPublicationCount += 1
                    previousEvents = events
                }
            })
            let firstRefresh = Task { await store.refreshIfNeeded() }
            await apiClient.waitForFetchEventsCallCount(2)
            let coalescedRefresh = Task { await store.refreshIfNeeded() }
            await Task.yield()

            #expect(store.state == .loaded)
            #expect(store.upcomingEvents == [googleStoreFixtureEvent])
            #expect(apiClient.fetchEventsCallCount == 2)

            apiClient.resumePendingRequest(at: 0, with: [googleStoreFixtureEvent])
            await firstRefresh.value
            await coalescedRefresh.value

            #expect(eventPublicationCount == 0)
            #expect(store.state == .loaded)
            withExtendedLifetime(cancellable) {}
        }

        @Test
        func cancellingOneCallerKeepsACoalescedRefreshAlive() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(
                    hasPreviousSignIn: true,
                    restoreResult: .success(googleStoreFixtureSession),
                    refreshResult: .success(googleStoreFixtureSession)
                ),
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow },
                refreshInterval: 0
            )
            await store.restoreSessionIfNeeded()

            let firstCaller = Task { await store.refreshIfNeeded() }
            await apiClient.waitForFetchEventsCallCount(2)
            let remainingCaller = Task { await store.refreshIfNeeded() }
            firstCaller.cancel()

            let updatedEvent = calendarEvent(id: "updated")
            apiClient.resumePendingRequest(at: 0, with: [updatedEvent])
            await firstCaller.value
            await remainingCaller.value

            #expect(apiClient.fetchEventsCallCount == 2)
            #expect(store.upcomingEvents == [updatedEvent])
            #expect(store.state == .loaded)
        }

        @Test
        func initialRefreshCancellationDoesNotMarkTheStoreLoaded() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(
                    hasPreviousSignIn: true,
                    restoreResult: .success(googleStoreFixtureSession),
                    refreshResult: .success(googleStoreFixtureSession)
                ),
                apiClient: MockGoogleCalendarAPIClient(
                    calendars: [googleStorePrimaryCalendar],
                    eventsResult: .failure(CancellationError())
                ),
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )

            await store.restoreSessionIfNeeded()

            #expect(store.state == .loading)
            #expect(store.upcomingEvents.isEmpty)
        }

        @Test
        func revokedDatabricksGoogleCredentialOnRefreshSignsOutWithoutError() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )
            await store.restoreSessionIfNeeded()

            let refresh = Task { await store.refreshIfNeeded(force: true) }
            await apiClient.waitForFetchEventsCallCount(2)
            apiClient.failPendingRequest(at: 0, with: GoogleCalendarAPIError.proxyError(
                errorCode: "UNAUTHENTICATED",
                message: "Credential for user identity('1') is not found for the connection 'system_ai_agent_google_calendar'."
            ))
            await refresh.value

            #expect(store.state == .signedOut)
            #expect(!store.isAuthorized)
            #expect(store.lastErrorMessage == nil)
            #expect(store.selectedCalendarIDs == ["primary"])
        }

        @Test
        func rejectedProxyGoogleCredentialClearsSessionAndPreservesSelectionUntilReconnect() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: apiClient, preferences: PreferencesStore(defaults: defaults), now: { googleStoreFixtureNow },
                presentationProvider: { TestAuthenticationPresentation() }
            )
            await store.restoreSessionIfNeeded()

            let refresh = Task { await store.refreshIfNeeded(force: true) }
            await apiClient.waitForFetchEventsCallCount(2)
            apiClient.failPendingRequest(at: 0, with: GoogleCalendarAPIError.proxyGoogleAuthenticationRequired)
            await refresh.value

            #expect(store.state == .failed)
            #expect(!store.isAuthorized)
            #expect(store.upcomingEvents.isEmpty)
            #expect(store.lastErrorMessage == L10n.googleDatabricksReauthenticationRequired)
            #expect(store.selectedCalendarIDs == ["primary"])

            let reconnect = Task { await store.signIn() }
            await apiClient.waitForFetchEventsCallCount(3)
            apiClient.resumePendingRequest(at: 0, with: [googleStoreFixtureEvent])
            await reconnect.value
            #expect(store.isAuthorized)
            #expect(store.state == .loaded)
            #expect(store.lastErrorMessage == nil)
        }

        @Test
        func retryAfterCachedRefreshFailureShowsLoading() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(
                    hasPreviousSignIn: true,
                    restoreResult: .success(googleStoreFixtureSession),
                    refreshResult: .success(googleStoreFixtureSession)
                ),
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )
            await store.restoreSessionIfNeeded()

            let failedRefresh = Task { await store.refreshIfNeeded(force: true) }
            await apiClient.waitForFetchEventsCallCount(2)
            apiClient.failPendingRequest(at: 0)
            await failedRefresh.value
            #expect(store.state == .failed)

            let retry = Task { await store.refreshIfNeeded(force: true) }
            await apiClient.waitForFetchEventsCallCount(3)
            #expect(store.state == .loading)
            apiClient.resumePendingRequest(at: 0, with: [googleStoreFixtureEvent])
            await retry.value

            #expect(store.state == .loaded)
        }

        @Test
        func disconnectInvalidatesAnInFlightRefresh() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(googleStoreFixtureSession),
                refreshResult: .success(googleStoreFixtureSession)
            )
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [googleStoreFixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )
            await store.restoreSessionIfNeeded()

            let refresh = Task { await store.refreshIfNeeded(force: true) }
            await apiClient.waitForFetchEventsCallCount(2)
            await store.disconnect()
            apiClient.resumePendingRequest(at: 0, with: [calendarEvent(id: "old-account")])
            await refresh.value

            #expect(store.upcomingEvents.isEmpty)
            #expect(store.state == .signedOut)
        }

        @Test
        func refreshIsIgnoredWhileDisconnectIsInProgress() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(googleStoreFixtureSession),
                refreshResult: .success(googleStoreFixtureSession),
                suspendsDisconnect: true
            )
            let apiClient = MockGoogleCalendarAPIClient(
                calendars: [googleStorePrimaryCalendar],
                events: [googleStoreFixtureEvent]
            )
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )
            await store.restoreSessionIfNeeded()

            let disconnect = Task { await store.disconnect() }
            await signInProvider.waitUntilDisconnectStarts()
            await store.refreshIfNeeded(force: true)

            #expect(apiClient.fetchEventsCallCount == 1)
            #expect(store.upcomingEvents.isEmpty)
            signInProvider.finishDisconnect()
            await disconnect.value
            #expect(store.state == .signedOut)
        }

        @Test
        func refreshIsIgnoredUntilRestoredAccountCalendarsAreLoaded() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(googleStoreFixtureSession),
                refreshResult: .success(googleStoreFixtureSession)
            )
            let apiClient = ControllableGoogleCalendarAPIClient(
                initialEvents: [googleStoreFixtureEvent],
                suspendsCalendarList: true
            )
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )

            let restore = Task { await store.restoreSessionIfNeeded() }
            await apiClient.waitUntilCalendarListFetchStarts()
            await store.refreshIfNeeded(force: true)
            #expect(apiClient.fetchEventsCallCount == 0)

            apiClient.finishCalendarListFetch()
            await restore.value
            #expect(store.availableCalendars == [googleStorePrimaryCalendar])
            #expect(store.upcomingEvents == [googleStoreFixtureEvent])
            #expect(store.state == .loaded)
        }

        @Test
        func restoreFailureMapsWebClientIDErrorToActionableMessage() async {
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .failure(
                    NSError(
                        domain: "GoogleSignIn",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "invalid_request: client_secret is missing."]
                    )
                )
            )
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(),
                preferences: PreferencesStore(defaults: googleStoreUserDefaults())
            )

            await store.restoreSessionIfNeeded()

            #expect(store.state == .failed)
            #expect(store.lastErrorMessage == L10n.googleCalendarClientSecretMissingMessage)
            #expect(store.account == nil)
        }

        @Test
        func restoreWithoutSelectedCalendarsRequiresSelection() async {
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(googleStoreFixtureSession)
            )
            let apiClient = MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar], events: [])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: googleStoreUserDefaults()),
                now: { googleStoreFixtureNow }
            )

            await store.restoreSessionIfNeeded()

            #expect(store.state == .needsCalendarSelection)
            #expect(store.upcomingEvents.isEmpty)
        }

        @Test
        func disconnectClearsSelectionAndCachedData() async {
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)

            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(googleStoreFixtureSession)
            )
            let apiClient = MockGoogleCalendarAPIClient(
                calendars: [googleStorePrimaryCalendar],
                events: [googleStoreFixtureEvent]
            )
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )

            await store.restoreSessionIfNeeded()
            await store.disconnect()

            #expect(signInProvider.disconnectCallCount == 1)
            #expect(store.state == .signedOut)
            #expect(store.selectedCalendarIDs.isEmpty)
            #expect(store.account == nil)
            #expect(store.availableCalendars.isEmpty)
            #expect(store.upcomingEvents.isEmpty)
        }

        @Test
        func setCalendarSelectionPersistsIDs() async {
            let defaults = googleStoreUserDefaults()
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(googleStoreFixtureSession),
                refreshResult: .success(googleStoreFixtureSession)
            )
            let apiClient = MockGoogleCalendarAPIClient(
                calendars: [googleStorePrimaryCalendar, googleStoreSecondaryCalendar],
                events: [googleStoreFixtureEvent]
            )
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: apiClient,
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow }
            )

            await store.restoreSessionIfNeeded()
            store.setCalendarSelection([googleStoreSecondaryCalendar.id])

            #expect(store.selectedCalendarIDs == [googleStoreSecondaryCalendar.id])

            let saved = defaults.string(forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).unassigned")
            #expect(saved?.contains(googleStoreSecondaryCalendar.id) == true)
        }

        @Test
        func signInRequestsCalendarScopes() async {
            let signInProvider = MockGoogleCalendarSignInProvider(signInResult: .success(googleStoreFixtureSession))
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar], events: []),
                preferences: PreferencesStore(defaults: googleStoreUserDefaults()),
                now: { googleStoreFixtureNow },
                presentationProvider: { TestAuthenticationPresentation() }
            )

            await store.signIn()

            #expect(signInProvider.signInRequestedScopes == [GoogleOAuthScope.calendar])
        }

        @Test
        func ignoresUnrelatedSessionChangeNotification() async {
            let watchedNotification = Notification.Name("GoogleCalendarStoreTests.watched.\(UUID().uuidString)")
            let ignoredNotification = Notification.Name("GoogleCalendarStoreTests.ignored.\(UUID().uuidString)")
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                sessionDidChangeNotification: watchedNotification,
                restoreResult: .success(googleStoreFixtureSession)
            )
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar], events: []),
                preferences: PreferencesStore(defaults: googleStoreUserDefaults())
            )

            NotificationCenter.default.post(name: ignoredNotification, object: nil)
            await Task.yield()

            #expect(store.state == .signedOut)
            #expect(signInProvider.restoreCallCount == 0)
        }

        @Test
        func disconnectNotificationImmediatelySignsOut() async {
            let watchedNotification = Notification.Name("GoogleCalendarStoreTests.disconnect.\(UUID().uuidString)")
            let defaults = googleStoreUserDefaults()
            seedSelectedCalendars([googleStorePrimaryCalendar.id], defaults: defaults)
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                sessionDidChangeNotification: watchedNotification,
                signInResult: .success(googleStoreFixtureSession)
            )
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(calendars: [googleStorePrimaryCalendar], events: [googleStoreFixtureEvent]),
                preferences: PreferencesStore(defaults: defaults),
                now: { googleStoreFixtureNow },
                presentationProvider: { TestAuthenticationPresentation() }
            )

            NotificationCenter.default.post(
                name: watchedNotification,
                object: GoogleAuthSessionChangeReason.disconnected
            )

            #expect(await pollUntil { store.selectedCalendarIDs.isEmpty })
            #expect(store.state == .signedOut)
            #expect(signInProvider.restoreCallCount == 0)
        }

        @Test
        func eventTransformationPrefersConferenceEntryPointAndFiltersFutureWindow() throws {
            let conferenceItem = GoogleCalendarAPIClient.EventItem(
                id: "event-1",
                summary: "Weekly sync",
                description: "Discuss launch plan",
                iCalUID: "event-1@google.com",
                htmlLink: nil,
                hangoutLink: nil,
                start: .init(date: nil, dateTime: "2026-04-17T01:00:00Z"),
                end: .init(date: nil, dateTime: "2026-04-17T02:00:00Z"),
                originalStartTime: nil,
                conferenceData: .init(entryPoints: [
                    .init(uri: "tel:+81-3-1234-5678"),
                    .init(uri: "https://meet.google.com/abc-defg-hij"),
                ]),
                eventType: nil
            )
            let transformedEvent = try GoogleCalendarAPIClient.makeEvent(
                from: conferenceItem,
                calendarItem: googleStorePrimaryCalendar,
                calendar: .current
            )
            let event = try #require(transformedEvent)

            #expect(event.conferenceURI?.absoluteString == "https://meet.google.com/abc-defg-hij")
            #expect(event.platformId == "event-1")
            #expect(event.description == "Discuss launch plan")
            #expect(event.icalUid == "event-1@google.com")
            #expect(event.recurrenceId.isEmpty)
            #expect(!event.isAllDay)

            let intervalEnd = try #require(Calendar.current.date(byAdding: .day, value: 7, to: googleStoreFixtureNow))
            let filtered = try GoogleCalendarAPIClient.sortAndFilter(
                [
                    event,
                    CalendarEvent(
                        id: "late",
                        calendarID: googleStorePrimaryCalendar.id,
                        calendarName: googleStorePrimaryCalendar.title,
                        calendarColorHex: nil,
                        platformId: "late",
                        title: "Outside window",
                        description: "",
                        icalUid: nil,
                        startDate: #require(Calendar.current.date(byAdding: .day, value: 9, to: googleStoreFixtureNow)),
                        endDate: #require(Calendar.current.date(byAdding: .day, value: 9, to: googleStoreFixtureNow)),
                        isAllDay: true,
                        conferenceURI: nil
                    ),
                ],
                now: googleStoreFixtureNow,
                intervalEnd: intervalEnd
            )

            #expect(filtered == [event])
        }

        @Test
        func allDayEventIsAvailableForDisplayFiltering() throws {
            let allDayItem = GoogleCalendarAPIClient.EventItem(
                id: "event-2",
                summary: nil,
                description: nil,
                iCalUID: nil,
                htmlLink: nil,
                hangoutLink: nil,
                start: .init(date: "2026-04-18", dateTime: nil),
                end: .init(date: "2026-04-19", dateTime: nil),
                originalStartTime: nil,
                conferenceData: nil,
                eventType: nil
            )

            let event = try GoogleCalendarAPIClient.makeEvent(
                from: allDayItem,
                calendarItem: googleStoreSecondaryCalendar,
                calendar: Calendar(identifier: .gregorian)
            )

            #expect(event?.isAllDay == true)
        }

        @Test
        func outOfOfficeEventIsAvailableForDisplayFiltering() throws {
            let outOfOfficeItem = GoogleCalendarAPIClient.EventItem(
                id: "event-3",
                summary: "Out of office",
                description: nil,
                iCalUID: nil,
                htmlLink: nil,
                hangoutLink: nil,
                start: .init(date: nil, dateTime: "2026-04-18T01:00:00Z"),
                end: .init(date: nil, dateTime: "2026-04-18T02:00:00Z"),
                originalStartTime: nil,
                conferenceData: nil,
                eventType: "outOfOffice"
            )

            let event = try GoogleCalendarAPIClient.makeEvent(
                from: outOfOfficeItem,
                calendarItem: googleStoreSecondaryCalendar,
                calendar: .current
            )

            #expect(event?.isOutOfOffice == true)
        }
    }

#endif

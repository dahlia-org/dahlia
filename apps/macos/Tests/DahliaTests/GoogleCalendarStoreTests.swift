import AppKit
import Combine
import DahliaRuntimeSupport
import Foundation
@testable import Dahlia

#if canImport(Testing)
    import Testing

    @MainActor
    struct GoogleCalendarStoreTests {
        @Test func settingsCatalogReportsSelectionsPerProviderIncludingDisabledProviders() async throws {
            let defaults = isolatedUserDefaults()
            let first = CalendarProviderConnection(provider: .google(connectionID: .v7()), service: .googleCalendar, displayName: "First")
            let second = CalendarProviderConnection(provider: .databricks(connectionID: .v7()), service: .googleCalendar, displayName: "Second")
            defaults.set("[\"one\"]", forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).google.\(first.provider.connectionID.uuidString)")
            defaults.set("[\"two\"]", forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).databricks.\(second.provider.connectionID.uuidString)")
            defaults.set([first.id], forKey: CalendarProviderCollection.enabledConnectionsKey)
            let providers = CalendarProviderCollection(defaults: defaults, observesChanges: false, loadConnections: { [first, second] }) {
                GoogleCalendarStore(
                    signInProvider: MockGoogleCalendarSignInProvider(isConfigured: false), provider: $0.googleRoute,
                    initiallyActive: false, apiClient: MockGoogleCalendarAPIClient(), userDefaults: defaults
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
                signInProvider: MockGoogleCalendarSignInProvider(isConfigured: false),
                apiClient: MockGoogleCalendarAPIClient(),
                userDefaults: isolatedUserDefaults()
            )

            #expect(store.state == .unconfigured)
            #expect(!store.isConfigured)
        }

        @Test
        func removingSelectedGoogleRegistrationPreservesDatabricksSelection() async throws {
            let proxyID = UUID.v7()
            let google = GoogleProviderAccount(id: .v7(), account: fixtureSession.account)
            try await ProviderAccountDirectory.$connections.withValue([
                .init(id: proxyID, workspaceURL: #require(URL(string: "https://calendar.example"))),
            ]) {
                await ProviderAccountDirectory.$googleAccounts.withValue([google]) {
                    let defaults = isolatedUserDefaults()
                    defaults.set(proxyID.uuidString, forKey: GoogleCalendarProvider.userDefaultsKey)
                    seedSelectedCalendars(["primary"], defaults: defaults)
                    let route = Notification.Name("RemovedGoogleRoute.\(UUID())")
                    let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                    let store = GoogleCalendarStore(
                        signInProvider: signIn, apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: [fixtureEvent]),
                        userDefaults: defaults, now: { fixtureNow }, providerChangeNotification: route
                    )
                    await store.restoreSessionIfNeeded()
                    #expect(store.selectedCalendarIDs == ["primary"])
                    defaults.set("google-\(google.id.uuidString)", forKey: GoogleCalendarProvider.userDefaultsKey)
                    NotificationCenter.default.post(name: route, object: nil)
                    #expect(await pollUntil { signIn.restoreCallCount == 2 })
                    signIn.isConfigured = false
                    await ProviderAccountDirectory.$googleAccounts.withValue([]) {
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
            let defaults = isolatedUserDefaults()
            defaults.set("[\"primary\"]", forKey: GoogleCalendarStore.selectedCalendarIDsKey)
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(isConfigured: false),
                apiClient: MockGoogleCalendarAPIClient(), userDefaults: defaults
            )
            #expect(store.selectedCalendarIDs.isEmpty)
            await store.restoreSessionIfNeeded()
            #expect(defaults.string(forKey: GoogleCalendarStore.accountSelectedCalendarIDsKey) == nil)
            #expect(defaults.string(forKey: GoogleCalendarStore.selectedCalendarIDsKey)?.contains("primary") == true)
        }

        @Test
        func restorePreviousSessionLoadsCalendarsAndEvents() async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)

            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(fixtureSession)
            )
            let apiClient = MockGoogleCalendarAPIClient(
                calendars: [primaryCalendar],
                events: [fixtureEvent]
            )
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow }
            )

            await store.restoreSessionIfNeeded()

            #expect(store.state == .loaded)
            #expect(store.account == fixtureSession.account)
            #expect(store.availableCalendars == [primaryCalendar])
            #expect(store.upcomingEvents == [fixtureEvent])
            #expect(apiClient.fetchEventsCallCount == 1)
        }

        @Test
        func startupReloadsCalendarSelectionCopiedAfterStoreConstruction() async {
            let defaults = isolatedUserDefaults()
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true, restoreResult: .success(fixtureSession)),
                apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: [fixtureEvent]),
                userDefaults: defaults, now: { fixtureNow }
            )
            #expect(store.selectedCalendarIDs.isEmpty)
            seedSelectedCalendars(["primary"], defaults: defaults)
            store.reloadSelectedCalendarsAfterMigration()
            await store.restoreSessionIfNeeded()
            #expect(store.selectedCalendarIDs == ["primary"])
            #expect(store.upcomingEvents == [fixtureEvent])
        }

        @Test(arguments: [false, true])
        func restoreShowsLastFetchedEventsUntilTheFreshFetchFinishes(identityVerified: Bool) async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary", secondaryCalendar.id], defaults: defaults)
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
                startDate: fixtureNow.addingTimeInterval(-7200),
                endDate: fixtureNow.addingTimeInterval(-3600),
                isAllDay: false,
                conferenceURI: nil
            )
            let firstLaunch = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: MockGoogleCalendarAPIClient(
                    calendars: [primaryCalendar, secondaryCalendar],
                    events: [endedEvent, fixtureEvent, calendarEvent(id: "hidden", calendarID: secondaryCalendar.id)]
                ),
                userDefaults: defaults,
                now: { fixtureNow },
                eventsCacheDirectory: cacheDirectory
            )
            await firstLaunch.restoreSessionIfNeeded()
            await firstLaunch.waitForEventsCacheWrite()
            // Selection persists before its network refresh, so the saved snapshot can still contain a hidden calendar.
            seedSelectedCalendars(["primary"], defaults: defaults)

            var restoredSession = fixtureSession
            restoredSession.isAccountIdentityVerified = identityVerified
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true, restoreResult: .success(restoredSession), refreshResult: .success(restoredSession), suspendsRestore: true
            )
            let freshEvent = calendarEvent(id: "fresh")
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [freshEvent], suspendsCalendarList: true)
            let nextLaunch = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: client,
                userDefaults: defaults,
                now: { fixtureNow },
                eventsCacheDirectory: cacheDirectory
            )
            let restore = Task { await nextLaunch.restoreSessionIfNeeded() }
            #expect(await pollUntil { signInProvider.restoreCallCount == 1 })

            #expect(nextLaunch.upcomingEvents.isEmpty)
            signInProvider.finishRestore()
            await client.waitUntilCalendarListFetchStarts()
            #expect(nextLaunch.state == .loading)
            #expect(nextLaunch.upcomingEvents == (identityVerified ? [fixtureEvent] : []))
            #expect(!nextLaunch.isLoaded)

            client.suspendsCalendarList = false
            client.finishCalendarListFetch()
            await restore.value
            #expect(nextLaunch.upcomingEvents == [freshEvent])
            #expect(nextLaunch.state == .loaded)
        }

        @Test(arguments: CacheReadInterruption.allCases)
        func obsoleteCacheReadCannotReplaceNewerSession(_ interruption: CacheReadInterruption) async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let readStarted = AsyncStream<Void>.makeStream()
            let cachedEvents = AsyncStream<[CalendarEvent]>.makeStream()
            defer {
                readStarted.continuation.finish()
                cachedEvents.continuation.finish()
            }
            let signInProvider = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: []),
                userDefaults: defaults,
                now: { fixtureNow },
                presentingWindowProvider: { NSWindow() },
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
            cachedEvents.continuation.yield([fixtureEvent])
            await restore.value

            #expect(store.state == expectedState)
            #expect(store.account == expectedAccount)
            #expect(store.upcomingEvents.isEmpty)
            #expect(signInProvider.restoreCallCount == expectedRestoreCount)
        }

        @Test
        func selectionChangeDuringCacheReadDoesNotBlockLaterRefreshes() async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let cacheDirectory = temporaryCacheDirectory()
            defer { try? FileManager.default.removeItem(at: cacheDirectory) }
            let readStarted = AsyncStream<Void>.makeStream()
            let cachedEvents = AsyncStream<[CalendarEvent]>.makeStream()
            defer {
                readStarted.continuation.finish()
                cachedEvents.continuation.finish()
            }
            let apiClient = MockGoogleCalendarAPIClient(calendars: [primaryCalendar, secondaryCalendar], events: [])
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow },
                presentingWindowProvider: { NSWindow() },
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
            store.setCalendarSelection([secondaryCalendar.id])
            cachedEvents.continuation.yield([])
            await restore.value
            await store.refreshIfNeeded(force: true)
            await store.waitForEventsCacheWrite()

            #expect(apiClient.fetchEventsCallCount >= 2)
            #expect(store.state == .loaded)
        }

        @Test
        func emptyFetchReplacesSnapshotAfterClearingSelection() async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let cacheDirectory = temporaryCacheDirectory()
            defer { try? FileManager.default.removeItem(at: cacheDirectory) }
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow },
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
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: []),
                userDefaults: defaults,
                now: { fixtureNow },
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
            try await ProviderAccountDirectory.$connections.withValue([
                .init(id: first, workspaceURL: #require(URL(string: "https://first.example"))),
                .init(id: second, workspaceURL: #require(URL(string: "https://second.example"))),
            ]) {
                let defaults = isolatedUserDefaults()
                defaults.set("google", forKey: GoogleCalendarProvider.userDefaultsKey)
                seedSelectedCalendars(["primary"], defaults: defaults)
                let directory = temporaryCacheDirectory()
                defer { try? FileManager.default.removeItem(at: directory) }
                let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                let routeNotification = Notification.Name("CalendarRoute.\(UUID())")
                let store = GoogleCalendarStore(
                    signInProvider: signIn, apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: [fixtureEvent]),
                    userDefaults: defaults, now: { fixtureNow }, eventsCacheDirectory: directory, providerChangeNotification: routeNotification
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
            let first = GoogleProviderAccount(id: .v7(), account: fixtureSession.account)
            let second = GoogleProviderAccount(id: .v7(), account: .init(id: "second", displayName: "Second", email: "second@example.com"))
            try await ProviderAccountDirectory.$googleAccounts.withValue([first, second]) {
                let defaults = isolatedUserDefaults()
                let directory = temporaryCacheDirectory()
                defer { try? FileManager.default.removeItem(at: directory) }
                let route = Notification.Name("RegisteredCalendarRoute.\(UUID())")
                let sessionChange = Notification.Name("RegisteredCalendarSession.\(UUID())")
                defaults.set("google-\(first.id.uuidString)", forKey: GoogleCalendarProvider.userDefaultsKey)
                let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                let store = GoogleCalendarStore(
                    signInProvider: signIn, apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: [fixtureEvent]),
                    userDefaults: defaults, now: { fixtureNow }, eventsCacheDirectory: directory, providerChangeNotification: route,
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
                #expect(store.upcomingEvents == [fixtureEvent])
                defaults.set("google-\(first.id.uuidString)", forKey: GoogleCalendarProvider.userDefaultsKey)
                NotificationCenter.default.post(name: route, object: nil)
                #expect(await pollUntil { signIn.restoreCallCount == 3 && store.state == .needsCalendarSelection })
                #expect(store.selectedCalendarIDs.isEmpty)
            }
        }

        @Test(arguments: [false, true])
        func directSignOutDeletesOnlyDirectSnapshotsEvenAfterSwitchingToProxy(proxySelected: Bool) async throws {
            let connectionID = UUID.v7()
            try await ProviderAccountDirectory.$connections.withValue([
                .init(id: connectionID, workspaceURL: #require(URL(string: "https://calendar.example"))),
            ]) {
                let defaults = isolatedUserDefaults()
                defaults.set("google", forKey: GoogleCalendarProvider.userDefaultsKey)
                seedSelectedCalendars(["primary"], defaults: defaults)
                let directory = temporaryCacheDirectory()
                defer { try? FileManager.default.removeItem(at: directory) }
                let route = Notification.Name("CalendarRoute.\(UUID())")
                let directChange = Notification.Name("DirectGoogleSignOut.\(UUID())")
                let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                let store = GoogleCalendarStore(
                    signInProvider: signIn, apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: [fixtureEvent]),
                    userDefaults: defaults, now: { fixtureNow }, eventsCacheDirectory: directory,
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
                    #expect(store.upcomingEvents == [fixtureEvent])
                    #expect(store.selectedCalendarIDs == ["primary"])
                    #expect(store.account == fixtureSession.account)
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
            try await ProviderAccountDirectory.$connections.withValue([
                .init(id: connection.id, workspaceURL: #require(URL(string: connection.host))),
            ]) {
                let defaults = isolatedUserDefaults()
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
                let client = MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: [fixtureEvent])
                let provider = DatabricksProxyGoogleSignInProvider(
                    direct: direct, oauth: DatabricksOAuthService(storage: memory.storage) { _ in throw CancellationError() },
                    storage: memory.storage, apiClient: client, userDefaults: defaults,
                    connectionChangeNotification: Notification.Name("CalendarConnection.\(UUID())")
                )
                let store = GoogleCalendarStore(
                    signInProvider: provider, apiClient: client, userDefaults: defaults, now: { fixtureNow },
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
                #expect(store.upcomingEvents == [fixtureEvent])
                #expect(store.account?.id == primaryCalendar.id)
                #expect(GoogleCalendarProvider.current(defaults: defaults) == .databricks(connectionID: connection.id))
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
            try await ProviderAccountDirectory.$connections.withValue([
                .init(id: connection.id, workspaceURL: #require(URL(string: connection.host))),
            ]) {
                let defaults = isolatedUserDefaults()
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
                    direct: direct, oauth: DatabricksOAuthService(storage: memory.storage) { _ in throw CancellationError() },
                    storage: memory.storage, apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar]),
                    userDefaults: defaults, connectionChangeNotification: Notification.Name("CalendarReadinessConnection.\(UUID())")
                )
                let client = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
                let store = GoogleCalendarStore(
                    signInProvider: provider, apiClient: client, userDefaults: defaults, now: { fixtureNow },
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
                    client.resumePendingRequest(at: 0, with: [fixtureEvent])
                    #expect(await pollUntil { store.isLoaded })
                }
                // Unexpected extra restores must finish so a regression fails instead of hanging.
                client.returnsAllEventsImmediately = true
                direct.finishPreviousSignInLookup(returning: staleResult)
                #expect(await pollUntil { direct.didCompleteSuspendedPreviousSignInLookup })
                await request?.value
                if !proxyAlreadyLoaded { client.resumePendingRequest(at: 0, with: [fixtureEvent]) }
                #expect(await pollUntil { store.isLoaded })
                #expect(client.fetchEventsCallCount == expectedEventCalls)
                #expect(store.upcomingEvents == [fixtureEvent])
                #expect(store.selectedCalendarIDs == ["primary"])
                #expect(store.account?.id == primaryCalendar.id)
            }
        }

        @Test(arguments: [false, true])
        func returningToAProxyVerifiesItsGoogleUserBeforeShowingCache(identityFails: Bool) async throws {
            let connectionID = UUID.v7()
            try await ProviderAccountDirectory.$connections.withValue([
                .init(id: connectionID, workspaceURL: #require(URL(string: "https://calendar.example"))),
            ]) {
                let defaults = isolatedUserDefaults()
                defaults.set(connectionID.uuidString, forKey: GoogleCalendarProvider.userDefaultsKey)
                seedSelectedCalendars(["primary"], defaults: defaults)
                let directory = temporaryCacheDirectory()
                defer { try? FileManager.default.removeItem(at: directory) }
                let route = Notification.Name("CalendarIdentity.\(UUID())")
                let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
                let client = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
                let store = GoogleCalendarStore(
                    signInProvider: signIn, apiClient: client, userDefaults: defaults, now: { fixtureNow },
                    eventsCacheDirectory: directory, providerChangeNotification: route
                )
                await store.restoreSessionIfNeeded()
                await store.waitForEventsCacheWrite()
                #expect(store.upcomingEvents == [fixtureEvent])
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
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(signInProvider: signIn, apiClient: client, userDefaults: defaults, now: { fixtureNow })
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
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(signInProvider: signIn, apiClient: client, userDefaults: defaults, now: { fixtureNow })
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

            client.calendarListResult = .success([primaryCalendar])
            let retry = Task { await store.refreshIfNeeded(force: true) }
            await client.waitForFetchEventsCallCount(2)
            let fresh = calendarEvent(id: "replacement")
            client.resumePendingRequest(at: 0, with: [fresh])
            await retry.value
            #expect(client.fetchCalendarListCallCount == 3)
            #expect(client.eventCalendars.last == [primaryCalendar])
            #expect(store.upcomingEvents == [fresh])
            #expect(store.state == .loaded)
        }

        @Test(arguments: [false, true])
        func initialCalendarListFailureRetriesEvenWithoutASelection(hasSelection: Bool) async {
            let defaults = isolatedUserDefaults()
            if hasSelection { seedSelectedCalendars(["primary"], defaults: defaults) }
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            client.calendarListResult = .failure(CalendarRefreshTestError.requestFailed)
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true), apiClient: client,
                userDefaults: defaults, now: { fixtureNow }
            )
            await store.restoreSessionIfNeeded()
            #expect(store.state == .failed)
            #expect(client.fetchEventsCallCount == 0)
            client.calendarListResult = .success([primaryCalendar])
            await store.refreshIfNeeded(force: true)
            #expect(client.fetchCalendarListCallCount == 2)
            #expect(store.availableCalendars == [primaryCalendar])
            #expect(store.upcomingEvents == (hasSelection ? [fixtureEvent] : []))
            #expect(store.state == (hasSelection ? .loaded : .needsCalendarSelection))
        }

        @Test
        func aVerifiedIDMatchingAnUnverifiedFallbackDoesNotRetainItsEvents() async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            var unverified = fixtureSession
            unverified.isAccountIdentityVerified = false
            let signIn = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true, restoreResult: .success(unverified), refreshResult: .success(unverified)
            )
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(signInProvider: signIn, apiClient: client, userDefaults: defaults, now: { fixtureNow })
            await store.restoreSessionIfNeeded()
            #expect(store.upcomingEvents == [fixtureEvent])
            signIn.refreshResult = .success(fixtureSession)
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
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signIn = MockGoogleCalendarSignInProvider(hasPreviousSignIn: true)
            let client = MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: [fixtureEvent])
            let store = GoogleCalendarStore(signInProvider: signIn, apiClient: client, userDefaults: defaults, now: { fixtureNow })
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
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent], suspendsCalendarList: true)
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true), apiClient: client,
                userDefaults: defaults, now: { fixtureNow }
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
            var currentDate = fixtureNow
            let defaults = isolatedUserDefaults()
            let client = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            client.calendarListResult = .success(hasCalendars ? [primaryCalendar] : [])
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true), apiClient: client,
                userDefaults: defaults, now: { currentDate }, refreshInterval: 300
            )
            await store.restoreSessionIfNeeded()
            let expectedState: GoogleCalendarStore.State = hasCalendars ? .needsCalendarSelection : .loaded
            #expect(store.state == expectedState)
            var loadingCount = 0
            let observation = store.$state.sink { if $0 == .loading { loadingCount += 1 } }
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
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true), apiClient: client,
                userDefaults: isolatedUserDefaults(), now: { fixtureNow }, refreshInterval: 300
            )
            await store.restoreSessionIfNeeded()
            client.calendarListResult = .failure(CalendarRefreshTestError.requestFailed)
            await store.refreshIfNeeded(force: true)
            #expect(store.state == .failed)
            client.calendarListResult = .success([primaryCalendar])
            await store.refreshIfNeeded()
            #expect(client.fetchCalendarListCallCount == 3)
            #expect(client.fetchEventsCallCount == 0)
            #expect(store.state == .needsCalendarSelection)
        }

        @Test
        func disconnectDropsTheCachedEvents() async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let cacheDirectory = temporaryCacheDirectory()
            defer { try? FileManager.default.removeItem(at: cacheDirectory) }
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: [fixtureEvent]),
                userDefaults: defaults,
                now: { fixtureNow },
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
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(
                initialEvents: [fixtureEvent],
                suspendsCalendarList: true
            )
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(
                    hasPreviousSignIn: true,
                    restoreResult: .success(fixtureSession),
                    refreshResult: .success(fixtureSession)
                ),
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow }
            )

            let refresh = Task { await store.refreshIfNeeded() }
            await apiClient.waitUntilCalendarListFetchStarts()
            apiClient.finishCalendarListFetch()
            await refresh.value

            #expect(store.availableCalendars == [primaryCalendar])
            #expect(store.upcomingEvents == [fixtureEvent])
            #expect(store.state == .loaded)
        }

        @Test
        func olderRefreshCannotOverwriteANewerResult() async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(fixtureSession),
                refreshResult: .success(fixtureSession)
            )
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow }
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
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(
                    hasPreviousSignIn: true,
                    restoreResult: .success(fixtureSession),
                    refreshResult: .success(fixtureSession)
                ),
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow },
                refreshInterval: 0
            )
            await store.restoreSessionIfNeeded()

            var eventPublicationCount = 0
            let cancellable = store.$upcomingEvents.dropFirst().sink { _ in eventPublicationCount += 1 }
            let firstRefresh = Task { await store.refreshIfNeeded() }
            await apiClient.waitForFetchEventsCallCount(2)
            let coalescedRefresh = Task { await store.refreshIfNeeded() }
            await Task.yield()

            #expect(store.state == .loaded)
            #expect(store.upcomingEvents == [fixtureEvent])
            #expect(apiClient.fetchEventsCallCount == 2)

            apiClient.resumePendingRequest(at: 0, with: [fixtureEvent])
            await firstRefresh.value
            await coalescedRefresh.value

            #expect(eventPublicationCount == 0)
            #expect(store.state == .loaded)
            withExtendedLifetime(cancellable) {}
        }

        @Test
        func cancellingOneCallerKeepsACoalescedRefreshAlive() async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(
                    hasPreviousSignIn: true,
                    restoreResult: .success(fixtureSession),
                    refreshResult: .success(fixtureSession)
                ),
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow },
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
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(
                    hasPreviousSignIn: true,
                    restoreResult: .success(fixtureSession),
                    refreshResult: .success(fixtureSession)
                ),
                apiClient: MockGoogleCalendarAPIClient(
                    calendars: [primaryCalendar],
                    eventsResult: .failure(CancellationError())
                ),
                userDefaults: defaults,
                now: { fixtureNow }
            )

            await store.restoreSessionIfNeeded()

            #expect(store.state == .loading)
            #expect(store.upcomingEvents.isEmpty)
        }

        @Test
        func revokedDatabricksGoogleCredentialOnRefreshSignsOutWithoutError() async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow }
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
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: apiClient, userDefaults: defaults, now: { fixtureNow },
                presentingWindowProvider: { NSWindow() }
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
            apiClient.resumePendingRequest(at: 0, with: [fixtureEvent])
            await reconnect.value
            #expect(store.isAuthorized)
            #expect(store.state == .loaded)
            #expect(store.lastErrorMessage == nil)
        }

        @Test
        func retryAfterCachedRefreshFailureShowsLoading() async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(
                signInProvider: MockGoogleCalendarSignInProvider(
                    hasPreviousSignIn: true,
                    restoreResult: .success(fixtureSession),
                    refreshResult: .success(fixtureSession)
                ),
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow }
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
            apiClient.resumePendingRequest(at: 0, with: [fixtureEvent])
            await retry.value

            #expect(store.state == .loaded)
        }

        @Test
        func disconnectInvalidatesAnInFlightRefresh() async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(fixtureSession),
                refreshResult: .success(fixtureSession)
            )
            let apiClient = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow }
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
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(fixtureSession),
                refreshResult: .success(fixtureSession),
                suspendsDisconnect: true
            )
            let apiClient = MockGoogleCalendarAPIClient(
                calendars: [primaryCalendar],
                events: [fixtureEvent]
            )
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow }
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
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(fixtureSession),
                refreshResult: .success(fixtureSession)
            )
            let apiClient = ControllableGoogleCalendarAPIClient(
                initialEvents: [fixtureEvent],
                suspendsCalendarList: true
            )
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow }
            )

            let restore = Task { await store.restoreSessionIfNeeded() }
            await apiClient.waitUntilCalendarListFetchStarts()
            await store.refreshIfNeeded(force: true)
            #expect(apiClient.fetchEventsCallCount == 0)

            apiClient.finishCalendarListFetch()
            await restore.value
            #expect(store.availableCalendars == [primaryCalendar])
            #expect(store.upcomingEvents == [fixtureEvent])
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
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(),
                userDefaults: isolatedUserDefaults()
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
                restoreResult: .success(fixtureSession)
            )
            let apiClient = MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: [])
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: apiClient,
                userDefaults: isolatedUserDefaults(),
                now: { fixtureNow }
            )

            await store.restoreSessionIfNeeded()

            #expect(store.state == .needsCalendarSelection)
            #expect(store.upcomingEvents.isEmpty)
        }

        @Test
        func disconnectClearsSelectionAndCachedData() async {
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars(["primary"], defaults: defaults)

            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(fixtureSession)
            )
            let apiClient = MockGoogleCalendarAPIClient(
                calendars: [primaryCalendar],
                events: [fixtureEvent]
            )
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow }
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
            let defaults = isolatedUserDefaults()
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                restoreResult: .success(fixtureSession),
                refreshResult: .success(fixtureSession)
            )
            let apiClient = MockGoogleCalendarAPIClient(
                calendars: [primaryCalendar, secondaryCalendar],
                events: [fixtureEvent]
            )
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: apiClient,
                userDefaults: defaults,
                now: { fixtureNow }
            )

            await store.restoreSessionIfNeeded()
            store.setCalendarSelection([secondaryCalendar.id])

            #expect(store.selectedCalendarIDs == [secondaryCalendar.id])

            let saved = defaults.string(forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).unassigned")
            #expect(saved?.contains(secondaryCalendar.id) == true)
        }

        @Test
        func signInRequestsCalendarScopes() async {
            let signInProvider = MockGoogleCalendarSignInProvider(signInResult: .success(fixtureSession))
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: []),
                userDefaults: isolatedUserDefaults(),
                now: { fixtureNow },
                presentingWindowProvider: { NSWindow() }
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
                restoreResult: .success(fixtureSession)
            )
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: []),
                userDefaults: isolatedUserDefaults()
            )

            NotificationCenter.default.post(name: ignoredNotification, object: nil)
            await Task.yield()

            #expect(store.state == .signedOut)
            #expect(signInProvider.restoreCallCount == 0)
        }

        @Test
        func disconnectNotificationImmediatelySignsOut() async {
            let watchedNotification = Notification.Name("GoogleCalendarStoreTests.disconnect.\(UUID().uuidString)")
            let defaults = isolatedUserDefaults()
            seedSelectedCalendars([primaryCalendar.id], defaults: defaults)
            let signInProvider = MockGoogleCalendarSignInProvider(
                hasPreviousSignIn: true,
                sessionDidChangeNotification: watchedNotification,
                signInResult: .success(fixtureSession)
            )
            let store = GoogleCalendarStore(
                signInProvider: signInProvider,
                apiClient: MockGoogleCalendarAPIClient(calendars: [primaryCalendar], events: [fixtureEvent]),
                userDefaults: defaults,
                now: { fixtureNow },
                presentingWindowProvider: { NSWindow() }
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
                calendarItem: primaryCalendar,
                calendar: .current
            )
            let event = try #require(transformedEvent)

            #expect(event.conferenceURI?.absoluteString == "https://meet.google.com/abc-defg-hij")
            #expect(event.platformId == "event-1")
            #expect(event.description == "Discuss launch plan")
            #expect(event.icalUid == "event-1@google.com")
            #expect(event.recurrenceId.isEmpty)
            #expect(!event.isAllDay)

            let intervalEnd = try #require(Calendar.current.date(byAdding: .day, value: 7, to: fixtureNow))
            let filtered = try GoogleCalendarAPIClient.sortAndFilter(
                [
                    event,
                    CalendarEvent(
                        id: "late",
                        calendarID: primaryCalendar.id,
                        calendarName: primaryCalendar.title,
                        calendarColorHex: nil,
                        platformId: "late",
                        title: "Outside window",
                        description: "",
                        icalUid: nil,
                        startDate: #require(Calendar.current.date(byAdding: .day, value: 9, to: fixtureNow)),
                        endDate: #require(Calendar.current.date(byAdding: .day, value: 9, to: fixtureNow)),
                        isAllDay: true,
                        conferenceURI: nil
                    ),
                ],
                now: fixtureNow,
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
                calendarItem: secondaryCalendar,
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
                calendarItem: secondaryCalendar,
                calendar: .current
            )

            #expect(event?.isOutOfOffice == true)
        }
    }

#endif

private let fixtureNow = Date(timeIntervalSince1970: 1_776_384_000)

enum CacheReadInterruption: CaseIterable {
    case disconnect
    case signIn
}

private let fixtureSession = GoogleSession(
    account: GoogleCalendarAccount(
        id: "user-1",
        displayName: "Kazuki Matsuda",
        email: "kazuki@example.com"
    ),
    accessToken: "token-1",
    grantedScopes: GoogleOAuthScope.authorizationScopes(for: GoogleOAuthScope.calendar)
)

private let primaryCalendar = CalendarListItem(
    id: "primary",
    title: "Primary",
    colorHex: "#4285F4",
    isPrimary: true
)

private let secondaryCalendar = CalendarListItem(
    id: "team@example.com",
    title: "Team",
    colorHex: "#34A853",
    isPrimary: false
)

private let fixtureEvent = CalendarEvent(
    id: "primary::event-1",
    calendarID: "primary",
    calendarName: "Primary",
    calendarColorHex: "#4285F4",
    platformId: "event-1",
    title: "Design review",
    description: "Review draft",
    icalUid: "event-1@google.com",
    startDate: fixtureNow.addingTimeInterval(3600),
    endDate: fixtureNow.addingTimeInterval(7200),
    isAllDay: false,
    conferenceURI: URL(string: "https://meet.google.com/test-link")
)

private func calendarEvent(id: String, calendarID: String = "primary") -> CalendarEvent {
    CalendarEvent(
        id: "\(calendarID)::\(id)",
        calendarID: calendarID,
        calendarName: "Primary",
        calendarColorHex: "#4285F4",
        platformId: id,
        title: id,
        description: "",
        icalUid: "\(id)@google.com",
        startDate: fixtureNow.addingTimeInterval(3600),
        endDate: fixtureNow.addingTimeInterval(7200),
        isAllDay: false,
        conferenceURI: nil
    )
}

@MainActor
private final class MockGoogleCalendarSignInProvider: GoogleSignInProviding {
    var isConfigured: Bool
    private let previousSignInResult: Bool
    var suspendsPreviousSignIn = false
    private var previousSignInContinuation: CheckedContinuation<Bool, Never>?
    private(set) var didCompleteSuspendedPreviousSignInLookup = false
    var isPreviousSignInLookupPending: Bool { previousSignInContinuation != nil }
    var hasPreviousSignIn: Bool {
        get async {
            guard suspendsPreviousSignIn else { return previousSignInResult }
            let result = await withCheckedContinuation { previousSignInContinuation = $0 }
            didCompleteSuspendedPreviousSignInLookup = true
            return result
        }
    }

    func finishPreviousSignInLookup(returning result: Bool) {
        suspendsPreviousSignIn = false
        previousSignInContinuation?.resume(returning: result)
        previousSignInContinuation = nil
    }

    let sessionDidChangeNotification: Notification.Name
    var restoreResult: Result<GoogleSession, Error>
    var signInResult: Result<GoogleSession, Error>
    var refreshResult: Result<GoogleSession?, Error>
    private let suspendsDisconnect: Bool
    private var disconnectContinuation: CheckedContinuation<Void, Never>?
    var suspendsRestore: Bool
    private var restoreContinuations: [CheckedContinuation<Void, Never>] = []
    private(set) var restoreCallCount = 0
    private(set) var disconnectCallCount = 0
    private(set) var signInRequestedScopes: [Set<String>] = []

    init(
        isConfigured: Bool = true,
        hasPreviousSignIn: Bool = false,
        // Unique per mock, so a live provider reacting to another suite's workspace switch cannot reach this store.
        sessionDidChangeNotification: Notification.Name = Notification.Name("MockGoogleCalendarSignInProvider.\(UUID().uuidString)"),
        restoreResult: Result<GoogleSession, Error> = .success(fixtureSession),
        signInResult: Result<GoogleSession, Error> = .success(fixtureSession),
        refreshResult: Result<GoogleSession?, Error> = .success(fixtureSession),
        suspendsDisconnect: Bool = false,
        suspendsRestore: Bool = false
    ) {
        self.isConfigured = isConfigured
        self.previousSignInResult = hasPreviousSignIn
        self.sessionDidChangeNotification = sessionDidChangeNotification
        self.restoreResult = restoreResult
        self.signInResult = signInResult
        self.refreshResult = refreshResult
        self.suspendsDisconnect = suspendsDisconnect
        self.suspendsRestore = suspendsRestore
    }

    func restorePreviousSignIn() async throws -> GoogleSession {
        restoreCallCount += 1
        if suspendsRestore {
            await withCheckedContinuation { restoreContinuations.append($0) }
        }
        return try restoreResult.get()
    }

    /// Resumes the oldest suspended restore.
    func finishRestore() {
        guard !restoreContinuations.isEmpty else { return }
        restoreContinuations.removeFirst().resume()
    }

    func signIn(withPresentingWindow _: NSWindow, requestedScopes: Set<String>) async throws -> GoogleSession {
        signInRequestedScopes.append(requestedScopes)
        return try signInResult.get()
    }

    func refreshCurrentSession() async throws -> GoogleSession? {
        try refreshResult.get()
    }

    func disconnect() async throws {
        disconnectCallCount += 1
        if suspendsDisconnect {
            await withCheckedContinuation { continuation in
                disconnectContinuation = continuation
            }
        }
    }

    func waitUntilDisconnectStarts() async {
        while disconnectCallCount == 0 {
            await Task.yield()
        }
    }

    func finishDisconnect() {
        disconnectContinuation?.resume()
        disconnectContinuation = nil
    }
}

@MainActor
private final class MockGoogleCalendarAPIClient: GoogleCalendarAPIClientProviding {
    private let calendarsResult: Result<[CalendarListItem], Error>
    private let eventsResult: Result<[CalendarEvent], Error>
    private(set) var fetchEventsCallCount = 0

    init(
        calendars: [CalendarListItem] = [],
        events: [CalendarEvent] = [],
        eventsResult: Result<[CalendarEvent], Error>? = nil
    ) {
        calendarsResult = .success(calendars)
        self.eventsResult = eventsResult ?? .success(events)
    }

    func fetchCalendarList(session _: GoogleSession) async throws -> [CalendarListItem] {
        try calendarsResult.get()
    }

    func fetchUpcomingEvents(
        session _: GoogleSession,
        calendars _: [CalendarListItem],
        now _: Date,
        daysAhead _: Int
    ) async throws -> [CalendarEvent] {
        fetchEventsCallCount += 1
        return try eventsResult.get()
    }
}

@MainActor
private final class ControllableGoogleCalendarAPIClient: GoogleCalendarAPIClientProviding {
    private let initialEvents: [CalendarEvent]
    var suspendsCalendarList: Bool
    var suspendsAllEvents = false
    var returnsAllEventsImmediately = false
    private var calendarListContinuation: CheckedContinuation<Void, Never>?
    private var pendingRequests: [CheckedContinuation<[CalendarEvent], any Error>] = []
    private(set) var fetchEventsCallCount = 0
    private(set) var fetchCalendarListCallCount = 0
    private(set) var eventCalendars: [[CalendarListItem]] = []
    var calendarListResult: Result<[CalendarListItem], Error> = .success([primaryCalendar])

    init(initialEvents: [CalendarEvent], suspendsCalendarList: Bool = false) {
        self.initialEvents = initialEvents
        self.suspendsCalendarList = suspendsCalendarList
    }

    func fetchCalendarList(session _: GoogleSession) async throws -> [CalendarListItem] {
        fetchCalendarListCallCount += 1
        if suspendsCalendarList {
            await withCheckedContinuation { continuation in
                calendarListContinuation = continuation
            }
            try Task.checkCancellation()
        }
        return try calendarListResult.get()
    }

    func fetchUpcomingEvents(
        session _: GoogleSession,
        calendars: [CalendarListItem],
        now _: Date,
        daysAhead _: Int
    ) async throws -> [CalendarEvent] {
        fetchEventsCallCount += 1
        eventCalendars.append(calendars)
        if returnsAllEventsImmediately || (fetchEventsCallCount == 1 && !suspendsAllEvents) {
            return initialEvents
        }
        let events = try await withCheckedThrowingContinuation { continuation in
            pendingRequests.append(continuation)
        }
        try Task.checkCancellation()
        return events
    }

    func waitForFetchEventsCallCount(_ expectedCount: Int) async {
        while fetchEventsCallCount < expectedCount {
            await Task.yield()
        }
    }

    func waitUntilCalendarListFetchStarts() async {
        while calendarListContinuation == nil {
            await Task.yield()
        }
    }

    func finishCalendarListFetch() {
        calendarListContinuation?.resume()
        calendarListContinuation = nil
    }

    func resumePendingRequest(at index: Int, with events: [CalendarEvent]) {
        pendingRequests.remove(at: index).resume(returning: events)
    }

    func failPendingRequest(at index: Int, with error: any Error = CalendarRefreshTestError.requestFailed) {
        pendingRequests.remove(at: index).resume(throwing: error)
    }
}

private func temporaryCacheDirectory() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "GoogleCalendarStoreTests.\(UUID().uuidString)", directoryHint: .isDirectory)
}

private func isolatedUserDefaults() -> UserDefaults {
    let suiteName = "GoogleCalendarStoreTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    return defaults
}

@MainActor
private func seedSelectedCalendars(_ ids: [String], defaults: UserDefaults) {
    guard let data = try? JSONEncoder().encode(ids) else {
        preconditionFailure("Static calendar identifiers must be JSON encodable")
    }
    let json = String(data: data, encoding: .utf8)
    defaults.set(json, forKey: GoogleCalendarStore.selectedCalendarIDsKey)
    defaults.set(json, forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).unassigned")
}

enum CalendarReadinessEntryPoint: CaseIterable {
    case startup, authChange, background
}

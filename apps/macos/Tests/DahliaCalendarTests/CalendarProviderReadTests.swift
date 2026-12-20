import DahliaFoundation
import Foundation
import Observation
@testable import DahliaCalendar

#if canImport(Testing)
    import Testing

    @MainActor
    struct CalendarProviderReadTests {
        @Test(arguments: ["enabled", "disabled", "unknown"])
        func liveReadOnlyQueriesTheRequestedEnabledConnection(selection: String) async {
            let catalog = [connection(google: true), connection()]
            let first = Store(events: [event("first")])
            let other = Store(events: [event("other")])
            let collection = CalendarProviderCollection(
                preferences: preferences(enabling: catalog), observesChanges: false,
                loadConnections: { catalog }, makeStore: { $0.id == catalog[0].id ? first : other }
            )
            await collection.activateAfterAccountMigration()
            if selection == "disabled" { collection.setEnabled(false, for: catalog[0].id) }
            let providerID = selection == "unknown" ? "unknown" : catalog[0].id
            let result = await collection.events(
                from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 3000), providerID: providerID
            )
            #expect(result.providers == (selection == "enabled" ? [providerID] : []))
            #expect(first.readCount == (selection == "enabled" ? 1 : 0))
            #expect(other.readCount == 0)
        }

        @Test(arguments: ["disable", "delete", "reenable", "cancel", "stop"])
        func scopedReadRejectsResultsAfterConnectionChanges(change: String) async throws {
            let provider = connection()
            let store = Store(events: [event("stale")])
            store.blocksReads = true
            var catalog = [provider]
            let collection = CalendarProviderCollection(
                preferences: preferences(enabling: [provider]),
                observesChanges: false,
                loadConnections: { catalog },
                makeStore: { _ in store }
            )
            await collection.activateAfterAccountMigration()
            let read = Task {
                await collection.events(
                    from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 3000),
                    providerID: provider.id
                )
            }
            defer { read.cancel()
                store.finishRead()
            }
            try #require(await pollUntil { store.isReadPending })
            if change == "delete" {
                catalog = []
                await collection.reloadConnections()
            } else if change == "stop" {
                collection.stop()
            } else if change == "cancel" {
                read.cancel()
            } else {
                collection.setEnabled(false, for: provider.id)
                if change == "reenable" { collection.setEnabled(true, for: provider.id) }
            }
            store.finishRead()
            let result = await read.value
            #expect(result.events.isEmpty && result.providers.isEmpty)
        }

        private func connection(google: Bool = false) -> CalendarProviderConnection {
            CalendarProviderConnection(
                provider: google ? .google(connectionID: .v7()) : .databricks(connectionID: .v7()),
                service: .googleCalendar, displayName: "Provider"
            )
        }

        private func preferences(enabling connections: [CalendarProviderConnection]) -> PreferencesStore {
            let defaults = UserDefaults(suiteName: "CalendarProviderReadTests.\(UUID())")!
            defaults.set(connections.map(\.id), forKey: CalendarProviderCollection.enabledConnectionsKey)
            return PreferencesStore(defaults: defaults)
        }

        private func event(_ id: String) -> CalendarEvent {
            CalendarEvent(
                id: id, calendarID: "primary", calendarName: "Calendar", calendarColorHex: nil, platformId: id,
                title: id, description: "", icalUid: nil, startDate: Date(timeIntervalSince1970: 1000),
                endDate: Date(timeIntervalSince1970: 2000), isAllDay: false, conferenceURI: nil
            )
        }

        @MainActor @Observable
        final class Store: CalendarConnectionStore {
            let source: CalendarSource = .google
            var state: CalendarConnectionState { .loaded }
            var isLoaded: Bool { true }
            var hasFetchedEvents: Bool { true }
            var lastErrorMessage: String? { nil }
            var readRevision: UInt64 { 0 }
            let upcomingEvents: [CalendarEvent]
            var readCount = 0
            var blocksReads = false
            private var pendingRead: CheckedContinuation<Void, Never>?
            var isReadPending: Bool { pendingRead != nil }

            init(events: [CalendarEvent]) { upcomingEvents = events }
            func setActive(_: Bool) {}
            func refreshIfNeeded(force _: Bool) async {}
            func events(from start: Date, to end: Date) async -> [CalendarEvent] {
                readCount += 1
                let events = upcomingEvents.filter { $0.startDate < end && $0.endDate > start }
                if blocksReads { await withCheckedContinuation { pendingRead = $0 } }
                return events
            }

            func finishRead() {
                pendingRead?.resume()
                pendingRead = nil
            }
        }
    }
#endif

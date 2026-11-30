import DahliaRuntimeSupport
import Foundation

extension SettingsCatalog {
    static let calendarSelectionEntry = SettingsCatalogEntry(
        id: "calendar.selection", scope: .app, name: "Selected calendars",
        detail: "Selected macOS calendar IDs and each connected provider's enabled state and selected calendar IDs. Reads cached settings without fetching events.",
        location: "Settings → Calendar → Sources", page: .calendar, kind: .summary, defaultValue: "[]",
        rule: .dataFlow, applies: now, title: { L10n.calendarSources },
        access: .main(read: {
            calendarSelection(
                providers: CalendarProviderCollection.shared, macIDs: MacCalendarStore.shared.selectedCalendarIDs,
                macEnabled: AppSettings.shared.isCalendarSourceEnabled(.macOS)
            )
        }, write: nil)
    )

    @MainActor
    static func calendarSelection(providers: CalendarProviderCollection, macIDs: Set<String>, macEnabled: Bool) -> JSONValue {
        let connections: [JSONValue] = providers.connections.map { connection in
            let store = providers.stores[connection.id] as? GoogleCalendarStore
            return .object([
                "id": .string(connection.id), "name": .string(connection.displayName),
                "enabled": .bool(providers.enabledIDs.contains(connection.id)),
                "selectedCalendarIDs": store.map { .array($0.selectedCalendarIDs.sorted().map(JSONValue.string)) } ?? .null,
                "calendars": .array((store?.availableCalendars ?? []).map { .object(["id": .string($0.id), "name": .string($0.title)]) }),
            ])
        }
        return .object([
            "macOS": .object(["enabled": .bool(macEnabled), "selectedCalendarIDs": .array(macIDs.sorted().map(JSONValue.string))]),
            "providers": .array(connections),
            "catalogError": providers.catalogError.map(JSONValue.string) ?? .null,
        ])
    }
}

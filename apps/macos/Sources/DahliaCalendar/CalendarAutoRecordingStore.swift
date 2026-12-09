import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

/// カレンダー予定ごとの一回限りの自動録音予約をローカル設定に保存する。
@MainActor
@Observable
package final class CalendarAutoRecordingStore {
    package static let selectionsUserDefaultsKey = "calendarAutoRecordingSelections"

    package private(set) var selections: [CalendarAutoRecordingSelection]

    private let preferences: PreferencesStore

    package init(preferences: PreferencesStore) {
        self.preferences = preferences
        selections = Self.loadSelections(from: preferences)
    }

    package func activateAfterAccountMigration() {
        let original = preferences.read { CalendarPreferences.originalDatabricksConnectionID(in: $0) }
        replaceSelections(Self.loadSelections(from: preferences).map {
            CalendarAutoRecordingSelection(
                eventID: $0.eventID.retainingLegacyGoogleProvider(original), startDate: $0.startDate, endDate: $0.endDate
            )
        })
    }

    package var hasSelections: Bool {
        !selections.isEmpty
    }

    package func isEnabled(for event: CalendarEvent) -> Bool {
        let eventID = CalendarAutoRecordingEventID(event: event)
        return selections.contains { $0.eventID == eventID }
    }

    package func setEnabled(_ isEnabled: Bool, for event: CalendarEvent) {
        guard !event.isAllDay else { return }
        let eventID = CalendarAutoRecordingEventID(event: event)
        var updated = selections.filter { $0.eventID != eventID }
        if isEnabled {
            updated.append(CalendarAutoRecordingSelection(event: event))
        }
        replaceSelections(updated)
    }

    package func synchronize(with events: [CalendarEvent], now: Date) {
        let eventsByID = Dictionary(
            events.map { (CalendarAutoRecordingEventID(event: $0), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let updated = selections.compactMap { selection -> CalendarAutoRecordingSelection? in
            if let event = eventsByID[selection.eventID] {
                guard event.endDate > now, !event.isAllDay else { return nil }
                return CalendarAutoRecordingSelection(event: event)
            }
            return selection.endDate > now ? selection : nil
        }
        replaceSelections(updated)
    }

    package func consume(_ eventIDs: Set<CalendarAutoRecordingEventID>) {
        replaceSelections(selections.filter { !eventIDs.contains($0.eventID) })
    }

    private func replaceSelections(_ updated: [CalendarAutoRecordingSelection]) {
        let sorted = updated.sorted { $0.eventID.sortKey < $1.eventID.sortKey }
        guard sorted != selections else { return }
        selections = sorted
        Self.persist(sorted, to: preferences)
    }

    private static func loadSelections(from preferences: PreferencesStore) -> [CalendarAutoRecordingSelection] {
        guard let data = preferences.read({ $0.optionalValue(for: PreferenceKey<Data>(selectionsUserDefaultsKey)) }),
              let decoded = try? JSONDecoder().decode([CalendarAutoRecordingSelection].self, from: data)
        else { return [] }
        return decoded.sorted { $0.eventID.sortKey < $1.eventID.sortKey }
    }

    private static func persist(_ selections: [CalendarAutoRecordingSelection], to preferences: PreferencesStore) {
        guard !selections.isEmpty else {
            preferences.remove(for: selectionsUserDefaultsKey)
            return
        }
        guard let data = try? JSONEncoder().encode(selections) else { return }
        preferences.set(data, for: selectionsUserDefaultsKey)
    }
}

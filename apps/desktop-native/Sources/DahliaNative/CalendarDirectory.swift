import EventKit
import Foundation

struct CalendarScope {
    let identifiers: Set<String>
    let incomplete: Bool

    init(_ selected: [String]?, available: [String]) throws {
        let current = Set(available)
        guard let selected else {
            identifiers = current
            incomplete = false
            return
        }
        identifiers = current.intersection(selected)
        guard !identifiers.isEmpty else { throw NativeError("表示するカレンダーを選び直してください。") }
        incomplete = identifiers.count != selected.count
    }
}

struct CalendarChoice: Encodable {
    let id: String
    let title: String
    let account: String?
    let writable: Bool
    let primary: Bool

    init(_ calendar: EKCalendar, primaryID: String?) {
        id = calendar.calendarIdentifier
        title = calendar.title
        account = calendar.source?.title
        writable = calendar.allowsContentModifications
        primary = id == primaryID
    }
}

func authorizedCalendarStore() async throws -> EKEventStore {
    let store = EKEventStore()
    guard try await store.requestFullAccessToEvents() else {
        throw NativeError("システム設定でカレンダーのアクセスを許可してください。")
    }
    return store
}

func availableCalendars() async throws -> [CalendarChoice] {
    let store = try await authorizedCalendarStore()
    let primaryID = store.defaultCalendarForNewEvents?.calendarIdentifier
    return store.calendars(for: .event).map { CalendarChoice($0, primaryID: primaryID) }.sorted { left, right in
        if left.primary != right.primary { return left.primary }
        return left.title.localizedStandardCompare(right.title) == .orderedAscending
    }
}

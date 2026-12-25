import EventKit
import Foundation

func revisionOrder<T>(_ attendees: [T], key: (T) -> [String]) -> [T] {
    attendees.map { ($0, key($0)) }.sorted { $0.1.lexicographicallyPrecedes($1.1) }.map(\.0)
}

private struct EventState: Encodable {
    let entry: CalendarEntry
    let identifier: String?
    let occurrence: Date?
    let modified: Date?
    let notes: String?
    let location: String?
    let organizer: String?
    let participants: [[String]]
    let timeZone: String?

    init(_ event: EKEvent) {
        // EventKit can return the same attendees in a different order between reads.
        let attendees = revisionOrder(event.attendees ?? []) { person in
            [person.url.absoluteString, person.name ?? "", String(person.participantStatus.rawValue),
             String(person.isCurrentUser), String(person.participantType.rawValue)]
        }
        entry = CalendarEntry(event, attendees: attendees)
        identifier = event.eventIdentifier
        occurrence = event.occurrenceDate
        modified = event.lastModifiedDate
        notes = event.notes
        location = event.location
        organizer = event.organizer?.url.absoluteString
        participants = attendees.map { person in
            [person.url.absoluteString, person.name ?? "", String(person.participantStatus.rawValue), String(person.isCurrentUser)]
        }
        timeZone = event.timeZone?.identifier
    }
}

private struct CalendarState: Encodable {
    let calendar: CalendarChoice
    let current: EventState?
    let invitation: CalendarInvitation?
}

private struct CalendarPreview: Encodable {
    let calendar: CalendarChoice
    let current: CalendarEntry?
    let invitation: CalendarInvitation?
    let revision: String
}

enum CalendarCommitFailure: Error { case changed }

func calendarOccurrence(_ matches: [EKEvent]) throws -> EKEvent {
    guard matches.count == 1, let event = matches.first else { throw CalendarCommitFailure.changed }
    return event
}

private struct CalendarWriter {
    let store = EKEventStore()
    let request: CalendarMutation

    func resolve() throws -> (CalendarPreview, EKEvent) {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
              let calendar = store.calendar(withIdentifier: request.calendarID), calendar.allowsContentModifications,
              calendar.allowedEntityTypes.contains(.event)
        else { throw NativeError("Calendar unavailable") }
        let event: EKEvent
        if request.action == .create {
            event = EKEvent(eventStore: store)
            event.calendar = calendar
        } else {
            event = try existing(in: calendar)
        }
        let current = request.action == .create ? nil : EventState(event)
        try request.validate(currentStart: current?.entry.start, currentEnd: current?.entry.end)
        let state = CalendarState(
            calendar: CalendarChoice(calendar, primaryID: nil), current: current,
            invitation: request.action == .respond ? CalendarInvitation(event) : nil
        )
        let preview = try CalendarPreview(
            calendar: state.calendar, current: current?.entry, invitation: state.invitation, revision: request.revision(of: state)
        )
        return (preview, event)
    }

    private func existing(in calendar: EKCalendar) throws -> EKEvent {
        guard let identifier = request.event, let start = request.eventStart, (-62_135_596_800_000 ... 253_402_300_799_999).contains(start)
        else { throw NativeError("An exact calendar occurrence is required") }
        let date = Date(timeIntervalSince1970: Double(start) / 1000)
        let predicate = store.predicateForEvents(
            withStart: date.addingTimeInterval(-86400), end: date.addingTimeInterval(86400), calendars: [calendar]
        )
        let matches = store.events(matching: predicate).filter { item in
            item.status != .canceled && item.calendar.calendarIdentifier == request.calendarID &&
                item.calendarItemIdentifier == identifier && Int(item.startDate.timeIntervalSince1970 * 1000) == start
        }
        return try calendarOccurrence(matches)
    }

    func commit(revision: String) throws {
        let (preview, event) = try resolve()
        guard preview.revision == revision else { throw CalendarCommitFailure.changed }
        if let fields = request.fields {
            if let title = fields.title { event.title = title }
            if let allDay = fields.allDay { event.isAllDay = allDay }
            if let start = fields.start { event.startDate = Date(timeIntervalSince1970: Double(start) / 1000) }
            if let end = fields.end { event.endDate = Date(timeIntervalSince1970: Double(end) / 1000) }
            if let location = fields.location { event.location = location }
            if let description = fields.description { event.notes = description }
        }
        if let response = request.response { try CalendarInvitation.apply(response, to: event) }
        guard event.calendar.calendarIdentifier == request.calendarID, event.calendar.allowsContentModifications,
              EKEventStore.authorizationStatus(for: .event) == .fullAccess
        else { throw NativeError("Calendar unavailable") }
        try Task.checkCancellation()
        if request.action == .delete {
            try store.remove(event, span: .thisEvent, commit: true)
        } else {
            try store.save(event, span: .thisEvent, commit: true)
        }
    }
}

func handleCalendarMutation(commit: Bool) throws {
    guard let line = readLine() else { throw NativeError("Missing calendar operation") }
    let request = try JSONDecoder().decode(CalendarMutation.self, from: Data(line.utf8))
    let (preview, _) = try CalendarWriter(request: request).resolve()
    let output = FileHandle.standardOutput
    if !commit {
        try output.write(JSONEncoder().encode(preview))
        return
    }
    output.write(Data((preview.revision + "\n").utf8))
    guard readLine() == "commit" else { throw NativeError("Calendar operation cancelled") }
    do {
        try CalendarWriter(request: request).commit(revision: preview.revision)
    } catch CalendarCommitFailure.changed {
        output.write(Data("changed\n".utf8))
        throw CalendarCommitFailure.changed
    } catch {
        output.write(Data("failed:\((error as NSError).code)\n".utf8))
        throw error
    }
    output.write(Data("saved\n".utf8))
}

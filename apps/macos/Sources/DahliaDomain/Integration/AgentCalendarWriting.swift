import CryptoKit
import DahliaFoundation
import Foundation

/// The fields an agent sets on an Apple Calendar event; nil leaves a field as it is.
package struct AgentCalendarChange: Equatable, Sendable {
    package init(title: String? = nil, start: Date? = nil, end: Date? = nil, isAllDay: Bool? = nil, location: String? = nil, notes: String? = nil) {
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
    }

    package var title: String?
    package var start: Date?
    package var end: Date?
    package var isAllDay: Bool?
    package var location: String?
    package var notes: String?
}

/// The full invitation state stays native; only its revision crosses the approval bridge.
package struct AgentCalendarInvitationRevision: Encodable {
    package init(event: CalendarEvent, sourceURL: URL? = nil, lastModifiedDate: Date? = nil) {
        self.event = event
        self.sourceURL = sourceURL
        self.lastModifiedDate = lastModifiedDate
    }

    package let event: CalendarEvent
    package var sourceURL: URL?
    package var lastModifiedDate: Date?

    package func token() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(self)
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }
}

/// Apple Calendar writes for agents, limited to the calendars the user selected. A repeating event changes at one occurrence.
package protocol AgentCalendarWriting: Sendable {
    func creationCalendar(_ calendarID: String?, in calendarIDs: Set<String>) async throws -> CalendarListItem
    func event(_ eventID: String, start: Date?, in calendarIDs: Set<String>) async throws -> CalendarEvent
    func save(
        _ change: AgentCalendarChange,
        eventID: String?,
        start: Date?,
        calendarID: String?,
        in calendarIDs: Set<String>,
        validate: @Sendable () throws -> Void
    ) async throws
        -> CalendarEvent
    func delete(_ eventID: String, start: Date?, in calendarIDs: Set<String>, validate: @Sendable () throws -> Void) async throws
    /// With no commit callback, checks whether an invitation can be answered and returns the current event.
    func respond(
        _ eventID: String,
        start: Date?,
        status: CalendarEvent.ResponseStatus,
        in calendarIDs: Set<String>,
        commit: (@Sendable (String) throws -> Void)?
    ) async throws -> (event: CalendarEvent, revision: String)
}

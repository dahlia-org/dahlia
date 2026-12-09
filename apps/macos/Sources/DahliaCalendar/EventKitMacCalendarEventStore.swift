import CoreGraphics
import CryptoKit
import DahliaDomain
import DahliaFoundation
@preconcurrency import EventKit
import Foundation
import Observation

package actor EventKitMacCalendarEventStore: MacCalendarEventStoreProviding, AgentCalendarWriting {
    package nonisolated let initialAuthorizationStatus: MacCalendarAuthorizationStatus
    private var eventStore: EKEventStore?

    package init(eventStore: EKEventStore? = nil) {
        self.initialAuthorizationStatus = Self.currentAuthorizationStatus()
        self.eventStore = eventStore
    }

    package func authorizationStatus() -> MacCalendarAuthorizationStatus {
        Self.currentAuthorizationStatus()
    }

    package func requestFullAccessToEvents() async throws -> Bool {
        let eventStore = resolvedEventStore()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
            eventStore.requestFullAccessToEvents { granted, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    package func fetchCalendarList() throws -> [CalendarListItem] {
        try Task.checkCancellation()
        let eventStore = resolvedEventStore()
        let defaultCalendarID = eventStore.defaultCalendarForNewEvents?.calendarIdentifier
        return eventStore.calendars(for: .event)
            .map { calendar in
                CalendarListItem(
                    id: calendar.calendarIdentifier,
                    title: calendar.title.nilIfBlank ?? L10n.macOSCalendarUntitledCalendar,
                    colorHex: calendar.cgColor?.hexString,
                    isPrimary: calendar.calendarIdentifier == defaultCalendarID,
                    isWritable: calendar.allowsContentModifications
                )
            }
            .sorted { lhs, rhs in
                if lhs.isPrimary != rhs.isPrimary {
                    return lhs.isPrimary && !rhs.isPrimary
                }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
    }

    package func fetchUpcomingEvents(calendars: [CalendarListItem], now: Date, until intervalEnd: Date) throws -> [CalendarEvent] {
        try Task.checkCancellation()
        let eventStore = resolvedEventStore()
        let selectedCalendars = calendars.compactMap { eventStore.calendar(withIdentifier: $0.id) }
        guard !selectedCalendars.isEmpty else { return [] }

        let predicate = eventStore.predicateForEvents(withStart: now, end: intervalEnd, calendars: selectedCalendars)
        let events = eventStore.events(matching: predicate).compactMap { Self.makeEvent(from: $0) }
        return Self.sortAndFilter(events, now: now, intervalEnd: intervalEnd)
    }

    // MARK: - Agent writes

    private func existingEvent(_ eventID: String, start: Date?, in calendarIDs: Set<String>) throws -> EKEvent {
        let failure = CalendarAccessError(message: "No such event in the Apple calendars selected in Dahlia. List the events again.")
        // event_id is "<eventIdentifier>::<occurrence seconds>".
        guard let range = eventID.range(of: "::", options: .backwards),
              let seconds = TimeInterval(eventID[range.upperBound...]), seconds.isFinite else { throw failure }
        let identifier = String(eventID[..<range.lowerBound])
        let occurrence = Date(timeIntervalSince1970: seconds)
        let searchStart = start ?? occurrence
        let eventStore = resolvedEventStore()
        let predicate = eventStore.predicateForEvents(
            withStart: searchStart.addingTimeInterval(-1),
            end: searchStart.addingTimeInterval(86400),
            calendars: nil
        )
        // Search the listed current date, but match the original occurrence identity after a recurring event moves.
        let event = eventStore.events(matching: predicate).first {
            $0.eventIdentifier == identifier && ($0.occurrenceDate ?? $0.startDate).timeIntervalSince1970.rounded(.towardZero) == seconds
                .rounded(.towardZero)
        } ?? eventStore.event(withIdentifier: identifier).flatMap { $0.hasRecurrenceRules ? nil : $0 }
        guard let event, calendarIDs.contains(event.calendar.calendarIdentifier) else { throw failure }
        guard event.calendar.allowsContentModifications else {
            throw CalendarAccessError(message: "This calendar is read-only in Apple Calendar.")
        }
        return event
    }

    package func event(_ eventID: String, start: Date?, in calendarIDs: Set<String>) throws -> CalendarEvent {
        guard let event = try Self.makeEvent(from: existingEvent(eventID, start: start, in: calendarIDs)) else {
            throw CalendarAccessError(message: "This event cannot be read.")
        }
        return event
    }

    private func resolvedCreationCalendar(_ calendarID: String?, in calendarIDs: Set<String>) throws -> EKCalendar {
        let store = resolvedEventStore()
        let calendar = calendarID.map { store.calendar(withIdentifier: $0) } ?? store.defaultCalendarForNewEvents
        guard let calendar, calendarIDs.contains(calendar.calendarIdentifier), calendar.allowsContentModifications else {
            throw CalendarAccessError(
                message: "Pass calendar_id: one of the writable Apple calendars selected in Dahlia, from calendar_event_list's providers."
            )
        }
        return calendar
    }

    package func creationCalendar(_ calendarID: String?, in calendarIDs: Set<String>) throws -> CalendarListItem {
        let calendar = try resolvedCreationCalendar(calendarID, in: calendarIDs)
        return CalendarListItem(
            id: calendar.calendarIdentifier, title: calendar.title, colorHex: nil,
            isPrimary: calendar.calendarIdentifier == resolvedEventStore().defaultCalendarForNewEvents?.calendarIdentifier,
            isWritable: true
        )
    }

    package func save(
        _ change: AgentCalendarChange,
        eventID: String?,
        start: Date?,
        calendarID: String?,
        in calendarIDs: Set<String>,
        validate: @Sendable () throws -> Void
    ) throws -> CalendarEvent {
        let eventStore = resolvedEventStore()
        let event: EKEvent
        if let eventID {
            event = try existingEvent(eventID, start: start, in: calendarIDs)
        } else {
            let calendar = try resolvedCreationCalendar(calendarID, in: calendarIDs)
            event = EKEvent(eventStore: eventStore)
            event.calendar = calendar
        }
        if let title = change.title { event.title = title }
        if let isAllDay = change.isAllDay { event.isAllDay = isAllDay }
        if let start = change.start { event.startDate = start }
        if let end = change.end { event.endDate = end }
        if let location = change.location { event.location = location }
        if let notes = change.notes { event.notes = notes }
        guard event.endDate >= event.startDate else { throw CalendarAccessError(message: "The event must end after it starts.") }
        try validate()
        try eventStore.save(event, span: .thisEvent, commit: true)
        guard let saved = Self.makeEvent(from: event) else { throw CalendarAccessError(message: "The saved event cannot be read.") }
        return saved
    }

    package func delete(_ eventID: String, start: Date?, in calendarIDs: Set<String>, validate: @Sendable () throws -> Void) throws {
        let event = try existingEvent(eventID, start: start, in: calendarIDs)
        try validate()
        try resolvedEventStore().remove(event, span: .thisEvent, commit: true)
    }

    package func respond(
        _ eventID: String,
        start: Date?,
        status: CalendarEvent.ResponseStatus,
        in calendarIDs: Set<String>,
        commit: (@Sendable (String) throws -> Void)?
    ) throws -> (event: CalendarEvent, revision: String) {
        let event = try existingEvent(eventID, start: start, in: calendarIDs)
        let participationStatus: EKParticipantStatus = switch status {
        case .accepted: .accepted
        case .declined: .declined
        case .tentative: .tentative
        default: throw CalendarAccessError(message: "Respond with accepted, declined, or tentative.")
        }
        // EventKit has no public API for the user's own response. These are the private EKEvent accessors Calendar.app
        // uses; responds(to:) guards each, since KVC on a missing key raises.
        let keys = ["allowsParticipationStatusModifications", "responseMustApplyToAll"]
        guard keys.allSatisfy({ event.responds(to: NSSelectorFromString($0)) }),
              event.responds(to: NSSelectorFromString("setParticipationStatus:")) else {
            throw CalendarAccessError(message: "This version of macOS does not let Dahlia answer invitations.")
        }
        guard event.value(forKey: "allowsParticipationStatusModifications") as? Bool == true else {
            throw CalendarAccessError(message: "This event is not an invitation the user can answer.")
        }
        // EventKit can widen .thisEvent to the whole series when the server requires it.
        guard event.value(forKey: "responseMustApplyToAll") as? Bool == false else {
            throw CalendarAccessError(message: "This invitation needs a reply for the whole series. Answer it in Calendar.")
        }
        guard let current = Self.makeEvent(from: event), current.platformId == eventID else {
            throw CalendarAccessError(message: "This invitation has changed. List the events again.")
        }
        let revision = try AgentCalendarInvitationRevision(
            event: current, sourceURL: event.url, lastModifiedDate: event.lastModifiedDate
        ).token()
        guard let commit else { return (current, revision) }
        try commit(revision)
        event.setValue(participationStatus.rawValue, forKey: "participationStatus")
        try resolvedEventStore().save(event, span: .thisEvent, commit: true)
        guard let saved = Self.makeEvent(from: event) else { throw CalendarAccessError(message: "The saved event cannot be read.") }
        return (saved, revision)
    }

    package static func responseStatus(_ status: EKParticipantStatus?) -> CalendarEvent.ResponseStatus {
        switch status {
        case .pending: .pending
        case .tentative: .tentative
        case .accepted: .accepted
        case .declined: .declined
        default: .unknown
        }
    }

    package static func makeEvent(from event: EKEvent) -> CalendarEvent? {
        guard let startDate = event.startDate,
              let endDate = event.endDate,
              let calendar = event.calendar
        else { return nil }

        let occurrenceDate = event.occurrenceDate ?? startDate
        let platformId = "\(event.eventIdentifier ?? event.calendarItemIdentifier)::\(Int(occurrenceDate.timeIntervalSince1970))"
        let recurrenceId = recurrenceId(
            occurrenceDate: event.occurrenceDate,
            isAllDay: event.isAllDay
        )
        return CalendarEvent(
            id: "\(calendar.calendarIdentifier)::\(platformId)",
            calendarID: calendar.calendarIdentifier,
            calendarName: calendar.title.nilIfBlank ?? L10n.macOSCalendarUntitledCalendar,
            calendarColorHex: calendar.cgColor?.hexString,
            platform: CalendarEventPlatform.macOSCalendar,
            platformId: platformId,
            title: event.title.nilIfBlank ?? L10n.macOSCalendarUntitledEvent,
            description: event.notes?.nilIfBlank ?? "",
            icalUid: event.calendarItemExternalIdentifier.nilIfBlank,
            recurrenceId: recurrenceId,
            startDate: startDate,
            endDate: max(endDate, startDate),
            isAllDay: event.isAllDay,
            isFree: event.availability == .free,
            hasOtherAttendees: event.attendees?.contains { !$0.isCurrentUser } == true,
            isDeclined: event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined,
            isAttending: event.attendees?.isEmpty != false
                || event.organizer?.isCurrentUser == true
                || event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .accepted,
            responseStatus: event.organizer?.isCurrentUser == true || event.attendees?.isEmpty != false
                ? .accepted : Self.responseStatus(event.attendees?.first(where: \.isCurrentUser)?.participantStatus),
            isOutOfOffice: event.availability == .unavailable,
            participants: calendarParticipants(from: event),
            location: event.location,
            conferenceURI: CalendarConferenceURIExtractor.conferenceURI(
                url: event.url,
                textFields: [event.notes, event.location]
            )
        )
    }

    private static func calendarParticipants(from event: EKEvent) -> [CalendarParticipant] {
        var participants = (event.attendees ?? []).map { calendarParticipant($0) }
        if let organizer = event.organizer {
            participants.insert(calendarParticipant(organizer), at: 0)
        }
        return participants
    }

    private static func calendarParticipant(_ participant: EKParticipant) -> CalendarParticipant {
        CalendarParticipant(
            email: participantEmail(participant),
            displayName: participant.name,
            kind: participantKind(participant),
            isCurrentUser: participant.isCurrentUser
        )
    }

    private static func participantEmail(_ participant: EKParticipant) -> String? {
        let absoluteString = participant.url.absoluteString
        guard absoluteString.lowercased().hasPrefix("mailto:") else { return nil }
        let value = String(absoluteString.dropFirst("mailto:".count))
            .split(separator: "?", maxSplits: 1)
            .first
            .map(String.init)?
            .removingPercentEncoding
        return value?.nilIfBlank
    }

    private static func participantKind(_ participant: EKParticipant) -> CalendarParticipantKind {
        switch participant.participantType {
        case .person:
            .person
        case .room:
            .room
        case .resource:
            .resource
        case .group:
            .group
        case .unknown:
            .unknown
        @unknown default:
            .unknown
        }
    }

    package static func sortAndFilter(_ events: [CalendarEvent], now: Date, intervalEnd: Date) -> [CalendarEvent] {
        events
            .filter { $0.endDate >= now && $0.startDate <= intervalEnd }
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate {
                    return lhs.startDate < rhs.startDate
                }
                if lhs.isAllDay != rhs.isAllDay {
                    return lhs.isAllDay && !rhs.isAllDay
                }
                let titleComparison = lhs.title.localizedStandardCompare(rhs.title)
                if titleComparison != .orderedSame {
                    return titleComparison == .orderedAscending
                }
                return lhs.id < rhs.id
            }
    }

    package static func recurrenceId(
        occurrenceDate: Date?,
        isAllDay: Bool,
        defaultTimeZone: TimeZone = .current
    ) -> String {
        guard let occurrenceDate else { return ICalendarRecurrenceID.singleEvent }
        return isAllDay
            ? ICalendarRecurrenceID.date(occurrenceDate, timeZone: defaultTimeZone)
            : ICalendarRecurrenceID.dateTime(occurrenceDate)
    }

    private static func authorizationStatus(from status: EKAuthorizationStatus) -> MacCalendarAuthorizationStatus {
        switch status {
        case .notDetermined:
            .notDetermined
        case .restricted:
            .restricted
        case .denied:
            .denied
        case .fullAccess:
            .fullAccess
        case .writeOnly:
            .writeOnly
        @unknown default:
            .denied
        }
    }

    private static func currentAuthorizationStatus() -> MacCalendarAuthorizationStatus {
        authorizationStatus(from: EKEventStore.authorizationStatus(for: .event))
    }

    private func resolvedEventStore() -> EKEventStore {
        if let eventStore {
            return eventStore
        }
        let newStore = EKEventStore()
        eventStore = newStore
        return newStore
    }
}

private extension CGColor {
    var hexString: String? {
        guard let color = converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil),
              let components = color.components, components.count >= 3 else { return nil }
        let red = Int(round(components[0] * 255))
        let green = Int(round(components[1] * 255))
        let blue = Int(round(components[2] * 255))
        return String(format: "#%02X%02X%02X", red, green, blue)
    }
}

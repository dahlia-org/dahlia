import EventKit
import Foundation

struct CalendarInvitee: Encodable, Equatable {
    let email: String
    let displayName: String?

    init?(url: URL, name: String?, type: EKParticipantType, isSelf: Bool) {
        guard type == .person, !isSelf, let address = Self.address(url) else { return nil }
        email = address
        displayName = name
    }

    private static func address(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "mailto",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host == nil, !components.path.isEmpty
        else { return nil }
        return components.path
    }

    static func filterValues(url: URL, name: String?, type: EKParticipantType) -> [String] {
        guard type != .room, type != .resource else { return [] }
        return [name, address(url)].compactMap { $0 }
    }
}

struct CalendarAttendees {
    private(set) var names: [String] = []
    private(set) var rooms: [String] = []
    private(set) var hasGuests = false

    mutating func add(name: String?, type: EKParticipantType, status: EKParticipantStatus, isSelf: Bool) {
        let room = type == .room || type == .resource
        if !room, !isSelf { hasGuests = true }
        guard status != .declined, let name, !name.isEmpty else { return }
        if room {
            rooms.append(name)
        } else {
            names.append(name)
        }
    }
}

struct CalendarEntry: Encodable {
    let event: String
    let eventIdentifier: String?
    let series: String
    let start: Int
    let end: Int
    let url: String
    let title: String
    let participants: String
    let attendees: [CalendarInvitee]
    let filterParticipants: [String]?
    let rooms: [String]
    let location: String
    let description: String
    let allDay: Bool
    let hasGuests: Bool
    let response: String
    let participation: String
    let canRespond: Bool
    let away: Bool
    let free: Bool
    let calendarID: String
    let shortened: Bool

    init(_ item: EKEvent) {
        self.init(item, attendees: item.attendees ?? [], includeFilters: true)
    }

    init(_ item: EKEvent, attendees: [EKParticipant], includeFilters: Bool = false) {
        let status = attendees.first(where: \.isCurrentUser)?.participantStatus
        let organizer = item.organizer?.isCurrentUser == true
        let confirmed = attendees.isEmpty || organizer || status == .accepted
        if attendees.isEmpty {
            participation = "personal"
        } else if organizer {
            participation = "organizer"
        } else {
            participation = status == nil ? "unknown" : "invitee"
        }
        canRespond = participation == "invitee" && item.calendar.allowsContentModifications && CalendarInvitation(item) == .allowed
        event = item.calendarItemIdentifier
        eventIdentifier = item.eventIdentifier
        calendarID = item.calendar.calendarIdentifier
        series = item.hasRecurrenceRules ? item.calendarItemIdentifier : ""
        start = Int(item.startDate.timeIntervalSince1970 * 1000)
        end = Int(item.endDate.timeIntervalSince1970 * 1000)
        url = item.url?.absoluteString ?? ""
        title = item.title ?? "予定"
        var guests = CalendarAttendees()
        for person in attendees {
            guests.add(name: person.name, type: person.participantType, status: person.participantStatus, isSelf: person.isCurrentUser)
        }
        participants = guests.names.joined(separator: "、")
        let people = [item.organizer].compactMap { $0 } + attendees
        filterParticipants = includeFilters ? people.flatMap { person in
            CalendarInvitee.filterValues(url: person.url, name: person.name, type: person.participantType)
        } : nil
        self.attendees = people.compactMap { person in
            CalendarInvitee(url: person.url, name: person.name, type: person.participantType, isSelf: person.isCurrentUser)
        }
        rooms = guests.rooms
        location = String((item.location ?? "").prefix(1024))
        description = String((item.notes ?? "").prefix(8192))
        shortened = location != (item.location ?? "") || description != (item.notes ?? "")
        allDay = item.isAllDay
        hasGuests = guests.hasGuests
        response = switch status {
        case .declined: "declined"
        case .tentative: "tentative"
        case .pending: "unconfirmed"
        default: confirmed ? "accepted" : "unknown"
        }
        away = item.availability == .unavailable
        free = item.availability == .free
    }
}

struct CalendarWindow {
    let start: Date
    let end: Date
    let requiresCompleteResults: Bool

    init(arguments: [String], now: Date = Date()) throws {
        requiresCompleteResults = !arguments.isEmpty
        if arguments.isEmpty {
            start = now
            end = now.addingTimeInterval(7 * 86400)
            return
        }
        guard arguments.count == 2, let from = Int64(arguments[0]), let to = Int64(arguments[1]),
              from >= -62_135_596_800_000, to <= 253_402_300_799_999, from < to, to - from <= 31 * 86_400_000
        else { throw NativeError("カレンダーの期間を確認してください。") }
        start = Date(timeIntervalSince1970: Double(from) / 1000)
        end = Date(timeIntervalSince1970: Double(to) / 1000)
    }
}

struct CalendarPage: Encodable {
    let entries: [CalendarEntry]
    let incomplete: Bool
    let calendars: [CalendarChoice]
}

func upcomingEvents(in window: CalendarWindow, selection: [String]?) async throws -> CalendarPage {
    let store = try await authorizedCalendarStore()
    let calendars = store.calendars(for: .event)
    let scope = try CalendarScope(selection, available: calendars.map(\.calendarIdentifier))
    let selected = calendars.filter { scope.identifiers.contains($0.calendarIdentifier) }
    guard !selected.isEmpty else { return CalendarPage(entries: [], incomplete: false, calendars: []) }
    let interval = store.predicateForEvents(withStart: window.start, end: window.end, calendars: selected)
    let events = store.events(matching: interval).filter {
        $0.status != .canceled && $0.endDate > window.start && $0.startDate < window.end
    }
    if window.requiresCompleteResults, events.count > 2000 {
        throw NativeError("カレンダーの取得上限を超えました。")
    }
    let entries = events.sorted { $0.startDate < $1.startDate }.prefix(2000).map(CalendarEntry.init)
    let primaryID = store.defaultCalendarForNewEvents?.calendarIdentifier
    let choices = window.requiresCompleteResults ? selected.map { CalendarChoice($0, primaryID: primaryID) } : []
    return CalendarPage(entries: entries, incomplete: scope.incomplete || events.count > entries.count, calendars: choices)
}

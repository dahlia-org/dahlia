import EventKit
import Foundation
import Testing
@testable import DahliaNative

@Test func calendarInviteeUsesPersonalMailAddressesWithoutURLParameters() throws {
    let url = try #require(URL(string: "mailto:alex%2Bguest@example.org?subject=private"))
    let guest = try #require(CalendarInvitee(url: url, name: "Alex", type: .person, isSelf: false))
    #expect(guest.email == "alex+guest@example.org")
    #expect(guest.displayName == "Alex")
    #expect(CalendarInvitee.filterValues(url: url, name: "開発、営業", type: .person) == ["開発、営業", "alex+guest@example.org"])
    #expect(CalendarInvitee.filterValues(url: url, name: "Meeting", type: .room).isEmpty)
    #expect(CalendarInvitee(url: url, name: nil, type: .person, isSelf: true) == nil)
    for kind in [EKParticipantType.room, .resource, .group, .unknown] {
        #expect(CalendarInvitee(url: url, name: nil, type: kind, isSelf: false) == nil)
    }
    let other = try #require(URL(string: "https://example.org/alex@example.org"))
    #expect(CalendarInvitee(url: other, name: nil, type: .person, isSelf: false) == nil)
}

@Test func calendarRoomsAreNotGuestsOrMeetingParticipants() {
    var attendees = CalendarAttendees()
    attendees.add(name: "Room 1", type: .room, status: .accepted, isSelf: false)
    attendees.add(name: "Desk 2", type: .resource, status: .pending, isSelf: false)
    attendees.add(name: "Room 3", type: .room, status: .declined, isSelf: false)
    attendees.add(name: "Me", type: .person, status: .accepted, isSelf: true)
    #expect(!attendees.hasGuests)
    #expect(attendees.rooms == ["Room 1", "Desk 2"])
    attendees.add(name: "Guest", type: .person, status: .accepted, isSelf: false)
    #expect(attendees.hasGuests)
    #expect(attendees.names == ["Me", "Guest"])
}

@Test func calendarSelectionNeverExpandsMissingIdentifiersToAllEvents() throws {
    let available = ["work", "home"]
    let all = try CalendarScope(nil, available: available)
    #expect(all.identifiers == Set(available))
    #expect(!all.incomplete)
    let work = try CalendarScope(["work", "deleted"], available: available)
    #expect(work.identifiers == ["work"])
    #expect(work.incomplete)
    #expect(throws: NativeError.self) { try CalendarScope(["deleted"], available: available) }
    #expect(throws: NativeError.self) { try CalendarScope([], available: available) }
}

@Test func calendarWindowKeepsAgendaSeparateFromBoundedQueries() throws {
    let now = Date(timeIntervalSince1970: 123)
    let agenda = try CalendarWindow(arguments: [], now: now)
    #expect(agenda.start == now)
    #expect(agenda.end.timeIntervalSince(now) == 7 * 86400)
    #expect(!agenda.requiresCompleteResults)
    let query = try CalendarWindow(arguments: ["123000", "2678523000"])
    #expect(query.start == now)
    #expect(query.end.timeIntervalSince(now) == 31 * 86400)
    #expect(query.requiresCompleteResults)
    let invalid = [
        ["1"], ["0", "0"], ["1", "2", "3"], ["-2", "2678400000"], ["a", "2"], ["0", "-1"],
        [String(Int64.min), String(Int64.max)],
    ]
    for arguments in invalid {
        #expect(throws: NativeError.self) { try CalendarWindow(arguments: arguments) }
    }
}

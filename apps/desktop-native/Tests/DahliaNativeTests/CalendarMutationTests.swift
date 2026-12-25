import EventKit
import Foundation
import Testing
@testable import DahliaNative

private func mutation(_ json: String) throws -> CalendarMutation {
    try JSONDecoder().decode(CalendarMutation.self, from: Data(json.utf8))
}

@Test func calendarMutationRequiresACompleteCreateOrAnExactOccurrence() throws {
    let create = try mutation(#"{"action":"create","calendarID":"work","fields":{"title":"Meeting","start":1,"end":2}}"#)
    try create.validate(currentStart: nil, currentEnd: nil)
    #expect(throws: NativeError.self) { try create.validate(currentStart: 1, currentEnd: 2) }
    let update = try mutation(#"{"action":"update","calendarID":"work","event":"one","eventStart":1,"fields":{"end":3}}"#)
    try update.validate(currentStart: 1, currentEnd: 2)
    #expect(throws: NativeError.self) { try update.validate(currentStart: 0, currentEnd: 2) }
    let invalid = [
        #"{"action":"update","calendarID":"work","event":"one","eventStart":1,"fields":{"start":2}}"#,
        #"{"action":"update","calendarID":"work","event":"one","eventStart":1,"fields":{}}"#,
        #"{"action":"delete","calendarID":"work","eventStart":1}"#,
        #"{"action":"delete","calendarID":"work","event":"one","eventStart":1,"fields":{"title":"Other"}}"#,
        #"{"action":"respond","calendarID":"work","event":"one","eventStart":1}"#,
    ]
    for input in invalid {
        let request = try mutation(input)
        #expect(throws: NativeError.self) { try request.validate(currentStart: 1, currentEnd: 2) }
    }
}

@Test func calendarMutationRevisionBindsActionDestinationAndFullState() throws {
    let input = #"{"action":"respond","calendarID":"work","event":"one","eventStart":1,"response":"tentative"}"#
    let request = try mutation(input)
    try request.validate(currentStart: 1, currentEnd: 2)
    let snapshot = ["notes": String(repeating: "長", count: 9000), "location": "A", "participant": "Alex", "url": "example"]
    let token = try request.revision(of: snapshot)
    #expect(try token == request.revision(of: snapshot))
    for key in snapshot.keys {
        var changed = snapshot
        changed[key]?.append("!")
        #expect(try token != request.revision(of: changed))
    }
    for (before, after) in [("work", "home"), ("tentative", "declined"), ("one", "two"), ("Start\":1", "Start\":2")] {
        let changed = try mutation(input.replacingOccurrences(of: before, with: after))
        #expect(try token != changed.revision(of: snapshot))
    }
}

@Test func invitationRevisionIgnoresOnlyAttendeeOrder() throws {
    let request = try mutation(#"{"action":"respond","calendarID":"work","event":"one","eventStart":1,"response":"tentative"}"#)
    func revision(_ attendees: [[String]]) throws -> String {
        try request.revision(of: revisionOrder(attendees) { $0 })
    }
    let a = ["A", "accepted"], b = ["B", "tentative"]
    let token = try revision([a, b])
    #expect(try token == revision([b, a]))
    #expect(try token != revision([a]))
    #expect(try token != revision([a, b, ["C", "accepted"]]))
    #expect(try token != revision([a, ["B", "declined"]]))
}

@Test func calendarOccurrenceRequiresOneUnchangedMatch() throws {
    let event = EKEvent(eventStore: EKEventStore())
    #expect(try calendarOccurrence([event]) === event)
    #expect(throws: CalendarCommitFailure.self) { try calendarOccurrence([]) }
    #expect(throws: CalendarCommitFailure.self) { try calendarOccurrence([event, event]) }
}

import DahliaStorage
@testable import DahliaAI
@testable import DahliaCalendar
@testable import DahliaDomain
@testable import DahliaProviderAccounts
#if canImport(Testing)
    import DahliaFoundation
    import EventKit
    import Foundation
    import GRDB
    import Synchronization
    import Testing
    @testable import DahliaUI

    struct AgentCalendarInboxTests {
        private let now = Date(timeIntervalSince1970: 1_800_000_000)

        private func service() throws -> (AgentInboxService, String) {
            let queue = try AppDatabaseManager(path: ":memory:").dbQueue
            let agent = try queue.write { try AgentRecord.insertForTest(in: $0) }
            let service = AgentInboxService(dbQueue: queue, agentID: agent.id)
            var source = AgentSourceRecord(
                id: UUID.v7().uuidString,
                agentID: agent.id,
                name: "Calendar",
                server: "calendar",
                instructions: "",
                intervalMinutes: 5,
                allowedSenders: "[]",
                cursor: nil,
                enabled: true,
                lastIntakeAt: nil,
                createdAt: now,
                updatedAt: now
            )
            source.kind = "calendar"
            source.leadHours = 24
            try service.saveSource(source, now: now)
            return (service, source.id)
        }

        private func event(
            _ id: String = "event",
            provider: String = "provider-a",
            start: Date? = nil,
            accepted: Bool = false,
            isFree: Bool = false,
            description: String = "Untrusted description",
            location: String? = nil,
            conferenceURI: URL? = nil,
            participants: [CalendarParticipant] = []
        ) -> CalendarEvent {
            let start = start ?? now.addingTimeInterval(3600)
            return CalendarEvent(
                id: id,
                calendarID: "primary",
                calendarName: "Calendar",
                calendarColorHex: nil,
                platformId: id,
                title: "Meeting",
                description: description,
                icalUid: nil,
                startDate: start,
                endDate: start.addingTimeInterval(1800),
                isAllDay: false,
                isFree: isFree,
                isAttending: accepted,
                responseStatus: accepted ? .accepted : .tentative,
                participants: participants,
                location: location,
                conferenceURI: conferenceURI,
                url: URL(string: "https://www.google.com/calendar/event?eid=\(id)")
            ).scoped(to: provider)
        }

        @Test func meetingSignalNamesTheMeetingAndKeepsItsWebLink() throws {
            let (service, _) = try service()
            try service.reconcileCalendar(.init(events: [event()], successfulProviders: ["provider-a"]), now: now)
            let signal = try #require(try service.recentEvents().first)
            #expect(signal.note == L10n.agentCalendarMeetingNote("Meeting") && signal.note.contains("Meeting"))
            #expect(signal.url == "https://www.google.com/calendar/event?eid=event")
        }

        @Test func appleCalendarEventOpensInCalendar() {
            let event = CalendarEvent(
                id: "cal::ABC:DEF::1700000000", calendarID: "cal", calendarName: "Calendar", calendarColorHex: nil,
                platform: CalendarEventPlatform.macOSCalendar, platformId: "ABC:DEF::1700000000", title: "Meeting",
                description: "", icalUid: nil, startDate: now, endDate: now, isAllDay: false, conferenceURI: nil
            )
            #expect(AgentInboxService.pageURL(event) == "ical://ekevent/ABC:DEF?method=show&options=more")
        }

        /// Earlier versions reserved future signals; reconciliation removes them and keeps arrived and handled ones.
        @Test(arguments: [false, true])
        func reconciliationRemovesReservationsFromEarlierVersions(paused: Bool) throws {
            let (service, sourceID) = try service()
            var source = try #require(try service.sources().first)
            source.enabled = !paused
            try service.saveSource(source, now: now)
            let originals = [("daily:arrived", -3600.0, false), ("weekly:future", 3600.0, false), ("daily:done", -7200.0, true)]
                .map { key, offset, handled in
                    AgentEventRecord(
                        id: UUID.v7().uuidString, agentID: service.agentID, sourceID: sourceID, key: key, topic: nil,
                        note: "Old wording", ref: "{\"date\":\"retained\"}", occurredAt: now.addingTimeInterval(offset),
                        taskID: nil, handledAt: handled ? now : nil, createdAt: now
                    )
                }
            try service.dbQueue.write { db in
                for original in originals {
                    try original.insert(db)
                }
            }
            try service.reconcileCalendar(.init(selectedProviders: ["provider-a"]), now: now)
            let events = try service.recentEvents()
            #expect(Set(events.map(\.id)) == Set(originals.filter { $0.occurredAt <= now }.map(\.id)))
            #expect(events.allSatisfy { $0.note == "Old wording" })
        }

        @Test(arguments: ["disable", "daily", "weekly", "lead", "filter"])
        func savingCalendarSourceRemovesLegacyReservationsBeforeADeferredReconcile(edit: String) throws {
            let (service, sourceID) = try service()
            var source = try #require(try service.sources().first)
            source.dailyAt = "08:00"
            source.sourceOptions = .init(weeklyAt: "08:00", weekday: 2)
            try service.saveSource(source, now: now)
            let originals = [
                ("daily:future", 3600.0, false), ("weekly:future", 3600.0, false), ("meeting:future", 3600.0, false),
                ("daily:arrived", 0.0, false), ("weekly:handled", 3600.0, true), ("reminder", 3600.0, false),
            ].map { key, offset, handled in
                AgentEventRecord(
                    id: UUID.v7().uuidString, agentID: service.agentID, sourceID: key == "reminder" ? nil : sourceID,
                    key: key, topic: nil, note: "Original", ref: nil, occurredAt: now.addingTimeInterval(offset),
                    taskID: nil, handledAt: handled ? now : nil, createdAt: now
                )
            }
            try service.dbQueue.write { db in
                for original in originals {
                    try original.insert(db)
                }
            }
            switch edit {
            case "disable": source.enabled = false
            case "daily": source.dailyAt = "09:00"
            case "weekly": source.sourceOptions.weekday = 3
            case "lead": source.leadHours = nil
            default: source.sourceOptions.acceptedOnly = true
            }
            try service.saveSource(source, now: now)
            let retained = originals.filter { $0.occurredAt <= now || $0.handledAt != nil || $0.sourceID == nil }
            #expect(try Set(service.recentEvents().map(\.id)) == Set(retained.map(\.id)))
            // Always-on was paused until after the old due time; a failed provider refresh must not revive a reservation.
            try service.reconcileCalendar(.init(selectedProviders: ["provider-a"]), now: now.addingTimeInterval(7200))
            #expect(try Set(service.recentEvents().map(\.id)) == Set(retained.map(\.id)))
        }

        @Test(arguments: [false, true], [(0, false), (0, true), (40, false), (40, true)])
        func agendaDisclosesPartialCoverageAndStaysOneSignal(weekly: Bool, coverage: (Int, Bool)) throws {
            let (eventCount, partial) = coverage
            let (service, _) = try service()
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
            var source = try #require(try service.sources().first)
            source.leadHours = nil
            if weekly {
                source.sourceOptions = .init(weeklyAt: "08:00", weekday: calendar.component(.weekday, from: now))
            } else {
                source.dailyAt = "08:00"
            }
            try service.saveSource(source, now: now)
            let healthy = (0 ..< eventCount).map { event("healthy-\($0)", start: now.addingTimeInterval(3600 + Double($0) * 60)) }
            try service.reconcileCalendar(.init(
                events: healthy, successfulProviders: ["provider-a"], selectedProviders: partial ? ["provider-a", "provider-b"] : ["provider-a"]
            ), now: now, calendar: calendar)
            let signal = try #require(try service.recentEvents().first)
            #expect(signal.note.contains(L10n.agentCalendarPartialAgendaNote) == partial)
            #expect(signal.note.hasPrefix(weekly ? L10n.agentCalendarWeeklyAgenda(eventCount) : L10n.agentCalendarDailyAgenda(eventCount)))
            #expect(signal.note.count <= AgentInboxService.noteLimit)
            if eventCount > 0 { #expect(signal.note.contains("Meeting")) }
            // Provider recovery preserves the original single snapshot instead of adding another notification.
            try service.reconcileCalendar(.init(
                events: healthy + [event("recovered", provider: "provider-b")],
                successfulProviders: ["provider-a", "provider-b"], selectedProviders: ["provider-a", "provider-b"]
            ), now: now.addingTimeInterval(60), calendar: calendar)
            let after = try service.recentEvents()
            #expect(after.count == 1 && after.first?.id == signal.id && after.first?.note == signal.note)
            try service.close(eventIDs: [signal.id])
            try service.reconcileCalendar(.init(
                events: healthy, successfulProviders: ["provider-a"], selectedProviders: ["provider-a"]
            ), now: now.addingTimeInterval(120), calendar: calendar)
            #expect(try service.recentEvents().count == 1)
        }

        @Test func meetingSignalArrivesAtItsLeadTime() throws {
            let (service, _) = try service()
            let meeting = event(start: now.addingTimeInterval(2 * 86400))
            let due = meeting.startDate.addingTimeInterval(-24 * 3600)
            let snapshot = AgentCalendarSnapshot(events: [meeting], successfulProviders: ["provider-a"])
            try service.reconcileCalendar(snapshot, now: due.addingTimeInterval(-60))
            #expect(try service.recentEvents().isEmpty)
            try service.reconcileCalendar(snapshot, now: due)
            try service.reconcileCalendar(snapshot, now: due.addingTimeInterval(60))
            let signal = try #require(try service.inbox(now: due).events.first)
            #expect(try service.recentEvents().count == 1 && signal.occurredAt == due)
            #expect(try service.source(signal.sourceID ?? "")?.lastRecordedCount == 0)
        }

        @Test func agendaListsEventNamesAndShortensToTheNoteLimit() throws {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
            let events = (0 ..< 40).map { index in
                var event = event("e\(index)", start: now.addingTimeInterval(Double(index) * 600))
                event = CalendarEvent(
                    id: event.id, calendarID: event.calendarID, calendarName: event.calendarName, calendarColorHex: nil,
                    platformId: event.platformId, title: "Meeting \(index) " + String(repeating: "x", count: 20), description: "",
                    icalUid: nil, startDate: event.startDate, endDate: event.endDate, isAllDay: index == 0, conferenceURI: nil
                )
                return event
            }
            let short = AgentInboxService.agendaNote(L10n.agentCalendarDailyAgenda, "Check.", Array(events.prefix(2)), showsDate: false, calendar)
            #expect(short == [
                L10n.agentCalendarDailyAgenda(2),
                "- \(L10n.agentCalendarAllDay) \(events[0].title)",
                "- 08:10 \(events[1].title)",
                "Check.",
            ].joined(separator: "\n"))
            let long = AgentInboxService.agendaNote(L10n.agentCalendarWeeklyAgenda, "Check.", events.reversed(), showsDate: true, calendar)
            #expect(long.count <= AgentInboxService.noteLimit && long.hasPrefix(L10n.agentCalendarWeeklyAgenda(40)))
            #expect(long.contains("- 1/15 \(L10n.agentCalendarAllDay) \(events[0].title)\n- 1/15 08:10 \(events[1].title)"))
            #expect(!long.contains(events[39].title) && long.hasSuffix("\nCheck."))
            #expect(long.contains(L10n.agentCalendarAgendaMore(40 - long.components(separatedBy: "\n- 1/").count + 1)))
        }

        @Test func duplicateMovedDeletedAndStartedMeetingsReconcileEvenAfterTheSignalIsDue() throws {
            let (service, _) = try service()
            let original = event()
            try service.reconcileCalendar(.init(events: [original], successfulProviders: ["provider-a"]), now: now)
            try service.reconcileCalendar(.init(events: [original], successfulProviders: ["provider-a"]), now: now)
            let first = try #require(try service.inbox(now: now).events.first)
            #expect(try service.recentEvents().count == 1)
            let moved = event(start: now.addingTimeInterval(7200))
            try service.reconcileCalendar(.init(events: [moved], successfulProviders: ["provider-a"]), now: now)
            let second = try #require(try service.inbox(now: now).events.first)
            #expect(second.id != first.id && second.key != first.key)
            #expect(try service.recentEvents().count == 1)
            try service.reconcileCalendar(.init(events: [moved], successfulProviders: ["provider-a"]), now: moved.startDate)
            #expect(try service.recentEvents().isEmpty)
            try service.reconcileCalendar(.init(events: [original], successfulProviders: ["provider-a"]), now: now)
            try service.reconcileCalendar(.init(events: [], successfulProviders: ["provider-a"]), now: now)
            #expect(try service.recentEvents().isEmpty)
        }

        @Test func failedOrUnloadedProvidersKeepTheirPendingSignals() throws {
            let (service, _) = try service()
            try service.reconcileCalendar(.init(
                events: [event(), event("other", provider: "provider-b")],
                successfulProviders: ["provider-a", "provider-b"]
            ), now: now)
            try service.reconcileCalendar(.init(), now: now)
            #expect(try service.recentEvents().count == 2)
            try service.reconcileCalendar(.init(successfulProviders: ["provider-a"]), now: now)
            let remaining = try service.recentEvents()
            #expect(remaining.count == 1 && remaining.first?.ref?.contains("provider-b") == true)
        }

        @Test(arguments: [false, true])
        func deselectedProvidersCancelSignalsWhileFetchFailuresRetainThem(disabled: Bool) throws {
            let (service, _) = try service()
            try service.reconcileCalendar(
                .init(events: [event(start: now.addingTimeInterval(4 * 3600))], successfulProviders: ["provider-a"]),
                now: now
            )
            #expect(try service.recentEvents().count == 1)
            try service.reconcileCalendar(.init(selectedProviders: disabled ? [] : ["provider-a"]), now: now.addingTimeInterval(3 * 3600))
            #expect(try service.recentEvents().count == (disabled ? 0 : 1))
            #expect(try service.inbox(now: now.addingTimeInterval(3 * 3600)).events.count == (disabled ? 0 : 1))
        }

        @Test(arguments: [false, true], [false, true])
        func pausedSourcesRetainSelectedSignalsButHonorDeselection(disabled: Bool, anotherSourceEnabled: Bool) throws {
            let (service, _) = try service()
            let snapshot = AgentCalendarSnapshot(events: [event()], successfulProviders: ["provider-a"], selectedProviders: ["provider-a"])
            try service.reconcileCalendar(snapshot, now: now)
            let arrived = try #require(try service.inbox(now: now).events.first)
            var source = try #require(try service.sources().first)
            source.enabled = false
            try service.saveSource(source, now: now)
            if anotherSourceEnabled {
                var other = source
                other.id = UUID.v7().uuidString
                other.enabled = true
                try service.saveSource(other, now: now)
            }
            let paused = try #require(try service.sources().first { $0.id == source.id })
            try service.reconcileCalendar(.init(
                events: [event(), event("new")], successfulProviders: ["provider-a"],
                selectedProviders: disabled ? [] : ["provider-a"]
            ), now: now)
            let retained = try service.recentEvents().filter { $0.sourceID == source.id }
            #expect(retained.map(\.id) == (disabled ? [] : [arrived.id]))
            #expect(try service.sources().first { $0.id == source.id }?.lastIntakeAt == paused.lastIntakeAt)
        }

        @Test(arguments: [false, true])
        func noSelectedCalendarCancelsThePendingDailySignal(paused: Bool) throws {
            let (service, _) = try service()
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
            var source = try #require(try service.sources().first)
            source.dailyAt = "08:00"
            try service.saveSource(source, now: now)
            try service.reconcileCalendar(.init(successfulProviders: ["provider-a"]), now: now, calendar: calendar)
            #expect(try service.recentEvents().contains { $0.key?.hasPrefix("daily:") == true })
            if paused {
                source.enabled = false
                try service.saveSource(source, now: now)
            }
            try service.reconcileCalendar(.init(selectedProviders: []), now: now, calendar: calendar)
            #expect(try service.recentEvents().isEmpty)
        }

        @Test func dailyAgendaArrivesOnceAtItsTimeAndListsTheDay() throws {
            let (service, _) = try service()
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
            var source = try #require(try service.sources().first)
            source.dailyAt = "08:00"
            source.leadHours = nil
            try service.saveSource(source, now: now)
            let today = event("today", start: now.addingTimeInterval(3600))
            let declined = CalendarEvent(
                id: "declined", calendarID: "primary", calendarName: "Calendar", calendarColorHex: nil, platformId: "declined",
                title: "Declined", description: "", icalUid: nil, startDate: now.addingTimeInterval(3600),
                endDate: now.addingTimeInterval(5400), isAllDay: false, isDeclined: true, conferenceURI: nil
            ).scoped(to: "provider-a")
            let tomorrow = event("tomorrow", start: now.addingTimeInterval(86400))
            let snapshot = AgentCalendarSnapshot(events: [today, declined, tomorrow], successfulProviders: ["provider-a"])
            try service.reconcileCalendar(snapshot, now: now.addingTimeInterval(-60), calendar: calendar)
            #expect(try service.recentEvents().isEmpty)
            try service.reconcileCalendar(snapshot, now: now, calendar: calendar)
            try service.reconcileCalendar(snapshot, now: now.addingTimeInterval(3600), calendar: calendar)
            let daily = try #require(try service.recentEvents().first)
            #expect(try service.recentEvents().count == 1 && daily.key == "daily:2027-01-15" && daily.occurredAt == now)
            #expect(daily.note == AgentInboxService.agendaNote(
                L10n.agentCalendarDailyAgenda, AgentSourcePrompt.agendaInstruction(source), [today], showsDate: false, calendar
            ))
            try service.close(eventIDs: [daily.id])
            source.dailyAt = "09:00"
            try service.saveSource(source, now: now)
            try service.reconcileCalendar(snapshot, now: now.addingTimeInterval(7200), calendar: calendar)
            let after = try service.recentEvents()
            #expect(after.map(\.id) == [daily.id] && after.first?.handledAt != nil)
        }

        /// A weekly check alone is a valid schedule. It signals once, only on its weekday.
        @Test func weeklyAgendaAloneSignalsOnceOnItsWeekday() throws {
            let (service, _) = try service()
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
            var source = try #require(try service.sources().first)
            source.leadHours = nil
            source.sourceOptions.weeklyAt = "08:00"
            source.sourceOptions.weekday = calendar.component(.weekday, from: now) % 7 + 1
            try service.saveSource(source, now: now)
            let snapshot = AgentCalendarSnapshot(successfulProviders: ["provider-a"])
            try service.reconcileCalendar(snapshot, now: now, calendar: calendar)
            #expect(try service.recentEvents().isEmpty)

            source = try #require(try service.sources().first)
            source.sourceOptions.weekday = calendar.component(.weekday, from: now)
            try service.saveSource(source, now: now)
            try service.reconcileCalendar(snapshot, now: now, calendar: calendar)
            try service.reconcileCalendar(snapshot, now: now.addingTimeInterval(60), calendar: calendar)
            let weekly = try #require(try service.recentEvents().first)
            #expect(try service.recentEvents().count == 1)
            #expect(weekly.key == "weekly:2027-W02" && weekly.occurredAt == now)
            #expect(weekly.note == AgentInboxService.agendaNote(
                L10n.agentCalendarWeeklyAgenda, AgentSourcePrompt.agendaInstruction(source), [], showsDate: true, calendar
            ))

            source = try #require(try service.sources().first)
            source.sourceOptions.weeklyAt = nil
            source.dailyAt = nil
            #expect(throws: AgentInboxService.Failure.self) { try service.saveSource(source, now: now) }
            source.sourceOptions.weeklyAt = "09:00"
            source.sourceOptions.weekday = 8
            #expect(throws: AgentInboxService.Failure.self) { try service.saveSource(source, now: now) }
        }

        @Test(arguments: [false, true])
        func arrivedAgendasKeepTheirOccurrenceWhenRescheduled(weekly: Bool) throws {
            let (service, _) = try service()
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
            // Monday08:00 and Wednesday07:00 are in the same ISO week.
            let monday = now.addingTimeInterval(-4 * 86400)
            let beforeNewTime = weekly ? monday.addingTimeInterval(2 * 86400 - 3600) : monday.addingTimeInterval(1800)
            var source = try #require(try service.sources().first)
            source.leadHours = nil
            if weekly {
                source.sourceOptions = .init(weeklyAt: "08:00", weekday: 2)
            } else {
                source.dailyAt = "08:00"
            }
            try service.saveSource(source, now: now)
            let snapshot = AgentCalendarSnapshot(successfulProviders: ["provider-a"])
            try service.reconcileCalendar(snapshot, now: monday, calendar: calendar)
            let arrived = try #require(try service.inbox(now: monday).events.first)
            if weekly {
                source.sourceOptions.weekday = 4
            } else {
                source.dailyAt = "09:00"
            }
            try service.saveSource(source, now: now)
            try service.reconcileCalendar(snapshot, now: beforeNewTime, calendar: calendar)
            let retained = try #require(try service.inbox(now: beforeNewTime).events.first)
            #expect(try service.recentEvents().count == 1)
            #expect(retained.id == arrived.id && retained.key == arrived.key)
            #expect(retained.occurredAt == arrived.occurredAt && retained.ref == arrived.ref)
            #expect(retained.note == arrived.note)
            try service.close(eventIDs: [retained.id])
            try service.reconcileCalendar(snapshot, now: beforeNewTime.addingTimeInterval(7200), calendar: calendar)
            let handled = try #require(try service.recentEvents().first)
            #expect(handled.handledAt != nil && handled.occurredAt == arrived.occurredAt)
        }

        @Test func agendaFollowsTheLocalDateAndTime() throws {
            let (service, _) = try service()
            var tokyo = Calendar(identifier: .gregorian)
            tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
            // Sunday 23:00 UTC is Monday 08:00 in Tokyo.
            let at = now.addingTimeInterval(2 * 86400 + 15 * 3600)
            var source = try #require(try service.sources().first)
            source.leadHours = nil
            source.dailyAt = "08:00"
            source.sourceOptions = .init(weeklyAt: "08:00", weekday: 2)
            try service.saveSource(source, now: now)
            let snapshot = AgentCalendarSnapshot(successfulProviders: ["provider-a"], selectedProviders: ["provider-a"])
            try service.reconcileCalendar(snapshot, now: at.addingTimeInterval(-60), calendar: tokyo)
            #expect(try service.recentEvents().isEmpty)
            try service.reconcileCalendar(snapshot, now: at, calendar: tokyo)
            #expect(try Set(service.recentEvents().compactMap(\.key)) == ["daily:2027-01-18", "weekly:2027-W03"])
        }

        @Test func pausedSourceReconcilesEligibilityWithoutIssuingSignals() throws {
            let (service, _) = try service()
            let accepted = event("accepted", accepted: true), tentative = event("tentative")
            let decided = event("decided"), failedProvider = event("failed-provider", provider: "provider-b")
            try service.reconcileCalendar(.init(
                events: [accepted, tentative, decided, failedProvider], successfulProviders: ["provider-a", "provider-b"]
            ), now: now)
            let original = try service.recentEvents()
            let handled = try #require(original.first { $0.key?.contains("decided") == true })
            try service.close(eventIDs: [handled.id])
            let history = try #require(try service.recentEvents().first { $0.id == handled.id })
            var source = try #require(try service.sources().first)
            source.enabled = false
            try service.saveSource(source, now: now)
            source.sourceOptions.acceptedOnly = true
            try service.saveSource(source, now: now)
            let paused = try #require(try service.source(source.id))
            try service.reconcileCalendar(.init(selectedProviders: ["provider-a", "provider-b"]), now: now)
            #expect(try service.recentEvents().count == 4)
            try service.reconcileCalendar(.init(
                events: [accepted, tentative, decided, event("new", accepted: true)],
                successfulProviders: ["provider-a"], selectedProviders: ["provider-a", "provider-b"]
            ), now: now)
            let remaining = try service.recentEvents()
            #expect(Set(remaining.map(\.id)) == Set(original.filter { $0.key?.contains("tentative") != true }.map(\.id)))
            let after = try #require(remaining.first { $0.id == history.id })
            #expect(after.handledAt == history.handledAt && after.note == history.note && after.occurredAt == history.occurredAt)
            #expect(try service.source(source.id)?.lastIntakeAt == paused.lastIntakeAt)
            #expect(try !service.inbox(now: now).events.contains { $0.key?.contains("tentative") == true })
            // A later successful refresh may invalidate retained signals from the other provider too.
            try service.reconcileCalendar(.init(successfulProviders: ["provider-b"]), now: now)
            #expect(try !service.recentEvents().contains { $0.key?.contains("failed-provider") == true })
        }

        /// Turning on accepted-only drops waiting signals for meetings not accepted; arrived agendas keep their wording.
        @Test func acceptedOnlyDropsWaitingSignalsAndKeepsDecidedOnes() throws {
            let (service, _) = try service()
            var source = try #require(try service.sources().first)
            source.dailyAt = "00:00"
            try service.saveSource(source, now: now)
            let accepted = event("accepted", accepted: true), tentative = event("tentative")
            let decided = event("decided", start: now.addingTimeInterval(7200))
            let snapshot = AgentCalendarSnapshot(events: [accepted, tentative, decided], successfulProviders: ["provider-a"])
            try service.reconcileCalendar(snapshot, now: now)
            let decidedSignal = try #require(try service.recentEvents().first { $0.key?.contains("decided") == true })
            try service.close(eventIDs: [decidedSignal.id])
            #expect(try service.recentEvents().count == 4)

            source = try #require(try service.sources().first)
            source.sourceOptions.acceptedOnly = true
            try service.saveSource(source, now: now)
            try service.reconcileCalendar(snapshot, now: now)
            let events = try service.recentEvents()
            #expect(events.count == 3)
            #expect(events.contains { $0.key?.contains("accepted") == true } && !events.contains { $0.key?.contains("tentative") == true })
            let daily = try #require(events.first { $0.key?.hasPrefix("daily:") == true })
            #expect(!daily.note.hasSuffix(L10n.agentCalendarAcceptedOnlyNote))
            #expect(events.first { $0.id == decidedSignal.id }?.handledAt != nil)
        }

        @Test(arguments: ["", ", \"attendees\": []"])
        func acceptedOnlyKeepsEventsWithoutAttendees(_ attendeesJSON: String) async throws {
            let (service, _) = try service()
            var source = try #require(try service.sources().first)
            source.sourceOptions.acceptedOnly = true
            try service.saveSource(source, now: now)
            let data = Data("""
            {
              "items": [{
                "id": "solo",
                "start": { "dateTime": "\(now.addingTimeInterval(3600).ISO8601Format())" },
                "end": { "dateTime": "\(now.addingTimeInterval(7200).ISO8601Format())" }
                \(attendeesJSON)
              }]
            }
            """.utf8)
            let response = try JSONDecoder().decode(GoogleCalendarAPIClient.EventListResponse.self, from: data)
            let payload = try #require(response.items.first)
            let event = try await MainActor.run {
                try #require(try GoogleCalendarAPIClient.makeEvent(
                    from: payload, calendarItem: CalendarListItem(id: "primary", title: "Primary", colorHex: nil, isPrimary: true)
                )).scoped(to: "provider-a")
            }
            let snapshot = AgentCalendarSnapshot(events: [event], successfulProviders: ["provider-a"])
            try service.reconcileCalendar(snapshot, now: now)
            try service.reconcileCalendar(snapshot, now: now)
            #expect(try service.recentEvents().count == 1)
            #expect(try service.inbox(now: now).events.first?.key?.hasPrefix("meeting:") == true)
        }

        @Test func calendarLeadMustFitInsideTheFetchedHorizon() throws {
            let (service, _) = try service()
            var source = try #require(try service.sources().first)
            for hours in [0.0, -1, 168, Double.infinity, Double.nan] {
                source.leadHours = hours
                #expect(throws: AgentInboxService.Failure.self) { try service.saveSource(source, now: now) }
            }
            source.leadHours = 167
            try service.saveSource(source, now: now)
            #expect(try service.dueSources(now: now).isEmpty)
        }

        @Test func disablingMeetingSignalsKeepsArrivedSignalsUntilTheMeetingChanges() throws {
            let (service, _) = try service()
            var source = try #require(try service.sources().first)
            source.dailyAt = "00:00"
            try service.saveSource(source, now: now)
            let due = event("due"), future = event("future", start: now.addingTimeInterval(2 * 86400))
            let snapshot = AgentCalendarSnapshot(events: [due, future], successfulProviders: ["provider-a"])
            try service.reconcileCalendar(snapshot, now: now)
            let arrived = try #require(try service.inbox(now: now).events.first { $0.key?.hasPrefix("meeting:") == true })
            #expect(try !service.recentEvents().contains { $0.key?.contains("future") == true })

            source.leadHours = nil
            try service.saveSource(source, now: now)
            try service.reconcileCalendar(snapshot, now: now)
            #expect(try service.inbox(now: now).events.contains { $0.id == arrived.id })

            // A disabled notification still discards obsolete signals when the meeting itself disappears.
            try service.reconcileCalendar(.init(successfulProviders: ["provider-a"]), now: now)
            #expect(try !service.recentEvents().contains { $0.id == arrived.id })
        }

        @Test func remindersAreHiddenUntilDueAndCanBeCancelled() throws {
            let (service, _) = try service()
            let id = try service.remind(at: now.addingTimeInterval(60), note: "Follow up", now: now)
            #expect(try !service.hasUndecidedEvents(now: now))
            #expect(try service.hasUndecidedEvents(now: now.addingTimeInterval(60)))
            try service.close(eventIDs: [id])
            #expect(try !service.hasUndecidedEvents(now: now.addingTimeInterval(60)))
            #expect(throws: AgentInboxService.Failure.self) { try service.remind(at: now, note: "Too late", now: now) }
            #expect(throws: AgentInboxService.Failure.self) { try service.remind(at: now.addingTimeInterval(60), note: "", now: now) }
        }

        @Test func calendarToolsReadTheInjectedSnapshot() async throws {
            let later = event("later", start: now.addingTimeInterval(4500))
            let snapshot = AgentCalendarSnapshot(
                events: [event(), later], successfulProviders: ["provider-a"], providers: [.init(id: "provider-a", name: "Work")]
            )
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, calendarSnapshot: { snapshot })
            let list = try await chat.calendarTool("calendar_event_list", args: [:], now: now).objectValue
            #expect(list?["events"]?.arrayValue?.first?.objectValue?["response_status"] == .string("tentative"))
            let provider = list?["providers"]?.arrayValue?.first?.objectValue
            #expect(provider?["writable"] == .bool(false) && provider?["loaded"] == .bool(true))
            let got = try await chat.calendarTool(
                "calendar_event_get",
                args: ["provider": .string("provider-a"), "event_id": .string("event")],
                now: now
            )
            #expect(got.objectValue?["event"]?.objectValue?["url"] == .string("https://www.google.com/calendar/event?eid=event"))
            // Overlapping events merge into one busy period.
            let busy = try await chat.calendarTool("calendar_freebusy_query", args: [:], now: now).objectValue?["busy"]?.arrayValue
            #expect(busy == [.object([
                "start": .string(now.addingTimeInterval(3600).ISO8601Format()), "end": .string(now.addingTimeInterval(6300).ISO8601Format()),
            ])])
            for tool in PiExecutionProfile.calendarReadTools + PiExecutionProfile.calendarWriteTools {
                #expect(PiExecutionProfile.bot.allows(tool) && !PiExecutionProfile.intake.allows(tool))
            }
            #expect(PiExecutionProfile.bot.allows("remind") && PiExecutionProfile.bot.allows("schedule") && !PiExecutionProfile.intake
                .allows("schedule"))
        }

        @Test func calendarReadsQueryTheCalendarsBeyondTheCachedWeek() async throws {
            let future = event("future", start: now.addingTimeInterval(40 * 86400))
            let failed = event("failed", provider: "provider-b", start: now.addingTimeInterval(40 * 86400))
            var snapshot = AgentCalendarSnapshot(
                successfulProviders: ["provider-a", "provider-b"],
                providers: [.init(id: "provider-a", name: "Work"), .init(id: "provider-b", name: "Home")]
            )
            // The cache holds nothing for that week; provider-b fails to load at the call.
            snapshot.fetchEvents = { start, end, _ in
                ([future, failed].filter { $0.startDate < end && $0.endDate > start }, ["provider-a"])
            }
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, calendarSnapshot: { [snapshot] in snapshot })
            let from = now.addingTimeInterval(35 * 86400)
            let range: [String: JSONValue] = [
                "from": .string(from.ISO8601Format()), "to": .string(from.addingTimeInterval(14 * 86400).ISO8601Format()),
            ]
            let list = try await chat.calendarTool("calendar_event_list", args: range, now: now).objectValue
            #expect(list?["events"]?.arrayValue?.map { $0.objectValue?["event_id"] } == [.string("future")])
            #expect(list?["providers"]?.arrayValue?.map { $0.objectValue?["loaded"] } == [.bool(true), .bool(false)])
            let busy = try await chat.calendarTool("calendar_freebusy_query", args: range, now: now).objectValue?["busy"]?.arrayValue
            #expect(busy?.count == 1)
            // Without `to`, the range is 14 days: the event ten days after `from` is listed.
            let tenDaysBefore = future.startDate.addingTimeInterval(-10 * 86400).ISO8601Format()
            let byDefault = try await chat.calendarTool("calendar_event_list", args: ["from": .string(tenDaysBefore)], now: now).objectValue
            #expect(byDefault?["events"]?.arrayValue?.count == 1)
            let got = try await chat.calendarTool("calendar_event_get", args: [
                "provider": .string("provider-a"), "event_id": .string("future"), "start": .string(future.startDate.ISO8601Format()),
            ], now: now)
            #expect(got.objectValue?["event"]?.objectValue?["event_id"] == .string("future"))
            await #expect(throws: AgentInboxService.Failure.self) {
                try await chat.calendarTool("calendar_event_list", args: [
                    "from": .string(from.ISO8601Format()), "to": .string(from.addingTimeInterval(32 * 86400).ISO8601Format()),
                ], now: now)
            }
        }

        @Test func freeEventsStayListedWithoutBlockingTime() async throws {
            let snapshot = AgentCalendarSnapshot(events: [
                event("free", start: now.addingTimeInterval(900), isFree: true),
                event("overlap", start: now.addingTimeInterval(4500), isFree: true), event(),
            ], successfulProviders: ["provider-a"])
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, calendarSnapshot: { snapshot })
            let list = try await chat.calendarTool("calendar_event_list", args: [:], now: now)
            #expect(list.objectValue?["events"]?.arrayValue?.count == 3)
            let busy = try await chat.calendarTool("calendar_freebusy_query", args: [:], now: now)
            #expect(busy.objectValue?["busy"]?.arrayValue == [.object([
                "start": .string(now.addingTimeInterval(3600).ISO8601Format()), "end": .string(now.addingTimeInterval(5400).ISO8601Format()),
            ])])
        }

        @MainActor
        struct ProviderAvailabilityTests {
            @Test(arguments: ["transparent", "opaque"])
            func googleAvailabilitySurvivesTheCache(transparency: String) throws {
                let data = try JSONSerialization.data(withJSONObject: [
                    "id": "event", "transparency": transparency,
                    "start": ["dateTime": "2030-01-01T12:00:00Z"], "end": ["dateTime": "2030-01-01T13:00:00Z"],
                ])
                let item = try JSONDecoder().decode(GoogleCalendarAPIClient.EventItem.self, from: data)
                let converted = try #require(try GoogleCalendarAPIClient.makeEvent(
                    from: item, calendarItem: .init(id: "home", title: "Home", colorHex: nil, isPrimary: true)
                ))
                #expect(converted.isFree == (transparency == "transparent"))
                let cached = try JSONDecoder().decode(CalendarEvent.self, from: JSONEncoder().encode(converted))
                #expect(cached.isFree == converted.isFree)
                var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(converted)) as? [String: Any])
                legacy.removeValue(forKey: "isFree")
                #expect(try !JSONDecoder().decode(CalendarEvent.self, from: JSONSerialization.data(withJSONObject: legacy)).isFree)
            }
        }

        @Test(arguments: Array(0 ..< 16))
        func anyEnabledCalendarWriteKeepsItsApprovalServer(deniedMask: Int) {
            let writes = PiExecutionProfile.calendarWriteTools
            let denied = writes.enumerated().compactMap { deniedMask & (1 << $0.offset) != 0 ? $0.element : nil }
            let tools = AgentWorkerTools.tools(PiExecutionProfile.calendarReadTools + writes, denied: denied)
            #expect(ChatSessionEngine.calendarApprovalServers(tools) == (deniedMask == 15 ? [] : ["calendar"]))
        }

        @Test func calendarWritesReachOnlySelectedAppleCalendars() async throws {
            let apple = CalendarEventPlatform.macOSCalendar
            let writer = CalendarWriterSpy(event: event())
            let snapshot = AgentCalendarSnapshot(providers: [
                .init(id: "provider-a", name: "Work"),
                .init(
                    id: apple,
                    name: "Apple Calendar",
                    calendars: [.init(id: "home", title: "Home", colorHex: nil, isPrimary: true, isWritable: true)]
                ),
            ])
            let chat = ChatSessionEngine(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                calendarSnapshot: { snapshot },
                calendarWriter: writer
            )
            // A Google provider, signed in directly or through Databricks, is read-only.
            await #expect(throws: AgentInboxService.Failure.self) {
                try await chat.calendarTool("calendar_event_delete", args: ["provider": .string("provider-a"), "event_id": .string("event")])
            }
            await #expect(throws: AgentInboxService.Failure.self) {
                try await chat.calendarTool("calendar_event_create", args: ["title": .string("Lunch"), "start": .string("2030-01-01T12:00:00Z")])
            }
            let createArgs: [String: JSONValue] = [
                "title": .string("Lunch"), "start": .string("2030-01-01T12:00:00Z"), "end": .string("2030-01-01T13:00:00Z"),
            ]
            let destination = try await chat.calendarTool("calendar_event_create", args: createArgs, checkOnly: true)
            #expect(destination.objectValue?["calendar_id"] == .string("home"))
            await #expect(throws: AgentInboxService.Failure.self) {
                try await chat.calendarTool(
                    "calendar_event_create",
                    args: createArgs.merging(["calendar_id": .string("missing")]) { _, new in new },
                    checkOnly: true
                )
            }
            // The approval check names the event and changes nothing.
            let check = try await chat.calendarTool(
                "calendar_event_delete",
                args: ["provider": .string(apple), "event_id": .string("event")],
                checkOnly: true
            )
            #expect(check.objectValue?["event"]?.objectValue?["title"] == .string("Meeting"))
            #expect(await writer.calls.isEmpty)
            _ = try await chat.calendarTool(
                "calendar_event_create", args: [
                    "title": .string("Lunch"),
                    "start": .string("2030-01-01T12:00:00Z"),
                    "end": .string("2030-01-01T13:00:00Z"),
                ]
            )
            _ = try await chat.calendarTool(
                "calendar_event_update",
                args: ["provider": .string(apple), "event_id": .string("event"), "title": .string("Moved")]
            )
            _ = try await chat.calendarTool("calendar_event_delete", args: ["provider": .string(apple), "event_id": .string("event")])
            // An answer is one of the three responses, to an Apple Calendar invitation only.
            for response in ["pending", "maybe"] {
                await #expect(throws: AgentInboxService.Failure.self) {
                    try await chat.calendarTool(
                        "calendar_event_respond",
                        args: ["provider": .string(apple), "event_id": .string("event"), "response": .string(response)],
                        checkOnly: true
                    )
                }
            }
            await #expect(throws: AgentInboxService.Failure.self) {
                try await chat.calendarTool(
                    "calendar_event_respond",
                    args: ["provider": .string("provider-a"), "event_id": .string("event"), "response": .string("accepted")]
                )
            }
            let reply: [String: JSONValue] = ["provider": .string(apple), "event_id": .string("event"), "response": .string("declined")]
            let preview = try await chat.calendarTool("calendar_event_respond", args: reply, checkOnly: true)
            let approvedRevision = try #require(preview.objectValue?["revision"]?.stringValue)
            #expect(await writer.calls.count == 3)
            await writer.replaceEvent(event(start: now.addingTimeInterval(7200)))
            await #expect(throws: AgentInboxService.Failure.self) {
                try await chat.calendarTool("calendar_event_respond", args: reply, approvedRevision: approvedRevision)
            }
            #expect(await writer.calls.count == 3)
            let movedPreview = try await chat.calendarTool("calendar_event_respond", args: reply, checkOnly: true)
            let movedRevision = try #require(movedPreview.objectValue?["revision"]?.stringValue)
            _ = try await chat.calendarTool("calendar_event_respond", args: reply, approvedRevision: movedRevision)
            #expect(await writer.calls == [
                "save nil Lunch [\"home\"]", "save event Moved [\"home\"]", "delete event [\"home\"]", "respond event declined [\"home\"]",
            ])
            // Without a selected Apple calendar nothing is writable.
            let readOnly = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, calendarSnapshot: { .init(providers: [.init(
                id: apple, name: "Apple Calendar", calendars: [.init(id: "subscribed", title: "Holidays", colorHex: nil, isPrimary: false)]
            )]) }, calendarWriter: writer)
            let listed = try await readOnly.calendarTool("calendar_event_list", args: [:])
            #expect(listed.objectValue?["providers"]?.arrayValue?.first?.objectValue?["writable"] == .bool(false))
            await #expect(throws: AgentInboxService.Failure.self) {
                try await readOnly.calendarTool("calendar_event_create", args: createArgs, checkOnly: true)
            }
            let none = ChatSessionEngine(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                calendarSnapshot: { .init(providers: [.init(id: apple, name: "Apple Calendar")]) },
                calendarWriter: writer
            )
            await #expect(throws: AgentInboxService.Failure.self) {
                try await none.calendarTool("calendar_event_delete", args: ["provider": .string(apple), "event_id": .string("event")])
            }
        }

        @Test(arguments: ["calendar_event_update", "calendar_event_delete", "calendar_event_respond"])
        func futureMovedOccurrenceWritesCarryTheListedStart(tool: String) async throws {
            let listedStart = now.addingTimeInterval(40 * 86400)
            let future = event("series::1800000000", start: listedStart)
            let writer = CalendarWriterSpy(event: future)
            let apple = CalendarEventPlatform.macOSCalendar
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, calendarSnapshot: { .init(providers: [.init(
                id: apple, name: "Apple Calendar",
                calendars: [.init(id: "home", title: "Home", colorHex: nil, isPrimary: true, isWritable: true)]
            )]) }, calendarWriter: writer)
            let replacementStart = listedStart.addingTimeInterval(3600)
            let args: [String: JSONValue] = [
                "provider": .string(apple), "event_id": .string(future.platformId),
                "event_start": .string(listedStart.ISO8601Format()), "start": .string(replacementStart.ISO8601Format()),
                "response": .string("accepted"),
            ]
            let preview = try await chat.calendarTool(tool, args: args, checkOnly: true)
            _ = try await chat.calendarTool(tool, args: args, approvedRevision: preview.objectValue?["revision"]?.stringValue)
            #expect(await writer.lookupStarts == [listedStart, listedStart])
            if tool == "calendar_event_update" { #expect(await writer.savedStart == replacementStart) }
        }

        @Test func calendarReplyRejectsChangesOutsideTheCompactPreview() async throws {
            let notes = String(repeating: "a", count: 2000)
            let original = event(description: notes + " old", location: "Room A")
            let writer = CalendarWriterSpy(event: original)
            let apple = CalendarEventPlatform.macOSCalendar
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, calendarSnapshot: { .init(providers: [.init(
                id: apple, name: "Apple Calendar",
                calendars: [.init(id: "home", title: "Home", colorHex: nil, isPrimary: true, isWritable: true)]
            )]) }, calendarWriter: writer)
            let args: [String: JSONValue] = ["provider": .string(apple), "event_id": .string("event"), "response": .string("accepted")]
            let preview = try await chat.calendarTool("calendar_event_respond", args: args, checkOnly: true)
            let revision = try #require(preview.objectValue?["revision"]?.stringValue)
            #expect(preview.objectValue?["event"]?.objectValue?["location"] == .string("Room A"))

            for changed in [
                event(description: notes + " old", location: "Room B"),
                event(description: notes + " old", location: "Room A", conferenceURI: URL(string: "https://meet.google.com/abc-defg-hij")),
                event(description: notes + " new", location: "Room A"),
                event(description: notes + " old", location: "Room A", participants: [
                    .init(email: "guest@example.com", displayName: "Guest", kind: .person, isCurrentUser: false),
                ]),
            ] {
                #expect(changed.platformId == original.platformId && changed.startDate == original.startDate)
                await writer.replaceEvent(changed)
                await #expect(throws: AgentInboxService.Failure.self) {
                    try await chat.calendarTool("calendar_event_respond", args: args, approvedRevision: revision)
                }
            }
            #expect(await writer.calls.isEmpty)
        }

        @Test(arguments: [-3.0, 3.0])
        func movedOccurrenceLookupUsesTheListedStart(daysMoved: Double) async throws {
            let store = CalendarLookupStore()
            let writer = EventKitMacCalendarEventStore(eventStore: store)
            let movedStart = now.addingTimeInterval(daysMoved * 86400)
            let id = "series::\(Int(now.timeIntervalSince1970))"
            await #expect(throws: CalendarAccessError.self) {
                try await writer.event(id, start: movedStart, in: ["home"])
            }
            await #expect(throws: CalendarAccessError.self) {
                try await writer.delete(id, start: movedStart, in: ["home"], validate: {})
            }
            #expect(store.queryStarts.withLock { $0 } == [movedStart.addingTimeInterval(-1), movedStart.addingTimeInterval(-1)])
        }

        @Test @MainActor func nativeCalendarSelectionDoesNotReserveAnMCPServerName() {
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service
            )
            model.servers = ["calendar"]
            model.services = ["calendar": "system.ai.gmail"]
            model.edit(nil)
            model.choose(server: "calendar")
            #expect(model.draft?.kind == "mcp" && model.draft?.server == "calendar")
            model.chooseCalendar()
            #expect(model.draft?.kind == "calendar" && model.draft?.server.isEmpty == true)
            model.choose(server: "calendar")
            #expect(model.draft?.kind == "mcp" && model.draft?.server == "calendar")
        }

        @Test @MainActor func platformStatusesPreserveUnansweredAndTentativeInvitations() {
            #expect(EventKitMacCalendarEventStore.responseStatus(.pending) == .pending)
            #expect(EventKitMacCalendarEventStore.responseStatus(.tentative) == .tentative)
            #expect(EventKitMacCalendarEventStore.responseStatus(.accepted) == .accepted)
            #expect(EventKitMacCalendarEventStore.responseStatus(.declined) == .declined)
            #expect(EventKitMacCalendarEventStore.responseStatus(nil) == .unknown)
            #expect(CalendarEvent.ResponseStatus(google: "needsAction") == .pending)
            #expect(CalendarEvent.ResponseStatus(google: "tentative") == .tentative)
        }
    }

    private final class CalendarLookupStore: EKEventStore {
        let queryStarts = Mutex<[Date]>([])
        override func predicateForEvents(withStart startDate: Date, end _: Date, calendars _: [EKCalendar]?) -> NSPredicate {
            queryStarts.withLock { $0.append(startDate) }
            return NSPredicate(value: false)
        }

        override func events(matching _: NSPredicate) -> [EKEvent] { [] }
        override func event(withIdentifier _: String) -> EKEvent? { nil }
    }

    private actor CalendarWriterSpy: AgentCalendarWriting {
        var event: CalendarEvent
        var calls: [String] = []
        var lookupStarts: [Date?] = []
        var savedStart: Date?

        init(event: CalendarEvent) { self.event = event }

        func replaceEvent(_ event: CalendarEvent) { self.event = event }

        func creationCalendar(_ calendarID: String?, in calendarIDs: Set<String>) throws -> CalendarListItem {
            guard calendarIDs.contains(calendarID ?? "home") else { throw AgentInboxService.Failure(message: "Invalid calendar") }
            return .init(id: calendarID ?? "home", title: "Home", colorHex: nil, isPrimary: true, isWritable: true)
        }

        func event(_: String, start: Date?, in _: Set<String>) -> CalendarEvent {
            lookupStarts.append(start)
            return event
        }

        func save(
            _ change: AgentCalendarChange,
            eventID: String?,
            start: Date?,
            calendarID _: String?,
            in calendarIDs: Set<String>,
            validate: @Sendable () throws -> Void
        ) throws -> CalendarEvent {
            try validate()
            lookupStarts.append(start)
            savedStart = change.start
            calls.append("save \(eventID ?? "nil") \(change.title ?? "") \(calendarIDs.sorted())")
            return event
        }

        func delete(_ eventID: String, start: Date?, in calendarIDs: Set<String>, validate: @Sendable () throws -> Void) throws {
            try validate()
            lookupStarts.append(start)
            calls.append("delete \(eventID) \(calendarIDs.sorted())")
        }

        func respond(
            _ eventID: String,
            start: Date?,
            status: CalendarEvent.ResponseStatus,
            in calendarIDs: Set<String>,
            commit: (@Sendable (String) throws -> Void)?
        ) throws -> (event: CalendarEvent, revision: String) {
            lookupStarts.append(start)
            let revision = try AgentCalendarInvitationRevision(event: event).token()
            if let commit {
                try commit(revision)
                calls.append("respond \(eventID) \(status.rawValue) \(calendarIDs.sorted())")
            }
            return (event, revision)
        }
    }
#endif

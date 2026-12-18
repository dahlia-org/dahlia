import DahliaStorage
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing
    @testable import DahliaUI

    struct AgentTimerTests {
        private let iso = ISO8601DateFormatter()

        private func inbox() throws -> AgentInboxService {
            let queue = try AppDatabaseManager(path: ":memory:").dbQueue
            let agent = try queue.write { try AgentRecord.insertForTest(in: $0) }
            return AgentInboxService(dbQueue: queue, agentID: agent.id)
        }

        private func calendar(_ zone: String) throws -> Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: zone))
            return calendar
        }

        private func date(_ text: String) throws -> Date { try #require(iso.date(from: text)) }

        private func events(_ inbox: AgentInboxService) throws -> [AgentEventRecord] {
            try inbox.recentEvents().filter { $0.key?.hasPrefix("timer:") == true }
        }

        @Test func aDueTimerAddsOneEventAndMissedTimesBecomeOne() throws {
            let inbox = try inbox()
            let tokyo = try calendar("Asia/Tokyo")
            // Monday 2026-03-02 08:00 JST.
            let created = try date("2026-03-01T23:00:00Z")
            let timer = try inbox.createTimer(name: "Mail", schedule: "weekdays at 9am", note: "Summarize unread mail", now: created)
            #expect(try inbox.fireTimers(now: created.addingTimeInterval(1800), calendar: tokyo) == 0)
            // 09:00 JST Monday.
            let monday = try date("2026-03-02T00:00:30Z")
            #expect(try inbox.fireTimers(now: monday, calendar: tokyo) == 1)
            #expect(try inbox.fireTimers(now: monday.addingTimeInterval(60), calendar: tokyo) == 0)
            // The app stayed closed until Thursday afternoon: Tuesday through Thursday become one event.
            let thursday = try date("2026-03-05T06:00:00Z")
            #expect(try inbox.fireTimers(now: thursday, calendar: tokyo) == 1)
            let added = try events(inbox)
            #expect(added.count == 2 && added.allSatisfy { $0.note == "Summarize unread mail" && $0.topic == "timer:" + timer.id })
            #expect(try inbox.timer(timer.id).lastFireDate == "2026-03-05")
        }

        @Test func intervalsCountFromTheLastEvent() throws {
            let inbox = try inbox()
            let start = try date("2026-03-02T00:00:00Z")
            try inbox.createTimer(name: "Check", schedule: "every 2h", note: "Check the queue", now: start)
            let utc = try calendar("UTC")
            #expect(try inbox.fireTimers(now: start.addingTimeInterval(7199), calendar: utc) == 0)
            #expect(try inbox.fireTimers(now: start.addingTimeInterval(7200), calendar: utc) == 1)
            #expect(try inbox.fireTimers(now: start.addingTimeInterval(7200 + 3600), calendar: utc) == 0)
            #expect(try inbox.fireTimers(now: start.addingTimeInterval(9 * 3600), calendar: utc) == 1)
        }

        @Test(arguments: ["daily at 9am", "every monday 9am", "every 2h"])
        func nextTimeIncludesAnOverdueOccurrence(schedule: String) throws {
            let inbox = try inbox()
            let utc = try calendar("UTC")
            let timer = try inbox.createTimer(name: "Check", schedule: schedule, note: "Check", now: date("2026-03-01T08:00:00Z"))
            let now = try date("2026-03-02T10:00:00Z")
            #expect(AgentInboxService.nextFire(timer, now: now, calendar: utc) == now)
            #expect(try inbox.fireTimers(now: now, calendar: utc) == 1)
            let fired = try inbox.timer(timer.id)
            #expect(try #require(AgentInboxService.nextFire(fired, now: now, calendar: utc)) > now)
            let paused = try inbox.setTimerEnabled(id: timer.id, enabled: false, now: now)
            #expect(AgentInboxService.nextFire(paused, now: now, calendar: utc) == nil)
        }

        @Test(arguments: ["daily at 9am", "every monday 9am", "every 2h"])
        func aTimerWaitsUntilItsExactDueTime(schedule: String) throws {
            let inbox = try inbox()
            let utc = try calendar("UTC")
            let timer = try inbox.createTimer(name: "Check", schedule: schedule, note: "Check", now: date("2026-03-02T07:00:00Z"))
            let due = try date("2026-03-02T09:00:00Z")
            let before = due.addingTimeInterval(-0.5)
            #expect(AgentInboxService.nextFire(timer, now: before, calendar: utc) == due)
            #expect(try inbox.fireTimers(now: before, calendar: utc) == 0)
            #expect(try events(inbox).isEmpty)
            #expect(try inbox.fireTimers(now: due, calendar: utc) == 1)
            #expect(try inbox.fireTimers(now: due, calendar: utc) == 0)
        }

        /// The same local day fires once after flying west; the next local day fires at its local time.
        @Test func movingTimeZonesFollowsLocalTimeAndNeverRepeatsADay() throws {
            let inbox = try inbox()
            let timer = try inbox.createTimer(
                name: "Brief", schedule: "daily at 9am", note: "Morning brief", now: date("2026-03-01T20:00:00Z")
            )
            // 09:00 JST on 2026-03-02.
            #expect(try inbox.fireTimers(now: date("2026-03-02T00:01:00Z"), calendar: calendar("Asia/Tokyo")) == 1)
            let newYork = try calendar("America/New_York")
            // 09:01 EST on 2026-03-02, the same local date.
            #expect(try inbox.fireTimers(now: date("2026-03-02T14:01:00Z"), calendar: newYork) == 0)
            #expect(try inbox.fireTimers(now: date("2026-03-03T13:59:00Z"), calendar: newYork) == 0)
            #expect(try inbox.fireTimers(now: date("2026-03-03T14:00:30Z"), calendar: newYork) == 1)
            #expect(try inbox.timer(timer.id).lastFireDate == "2026-03-03")
        }

        @Test(arguments: [false, true])
        func crossingTheDateLineSkipsEveryIneligibleLocalDate(weekly: Bool) throws {
            let inbox = try inbox()
            let timer = try inbox.createTimer(
                name: "Check", schedule: weekly ? "every tuesday at 00:30" : "daily at 00:30", note: "Check", now: date("2026-03-01T10:00:00Z")
            )
            #expect(try inbox.fireTimers(now: date("2026-03-02T10:31:00Z"), calendar: calendar("Pacific/Kiritimati")) == 1)
            let fired = try inbox.timer(timer.id)
            let pagoPago = try calendar("Pacific/Pago_Pago")
            let previewAt = try date("2026-03-02T10:35:00Z")
            let next = try date(weekly ? "2026-03-10T11:30:00Z" : "2026-03-04T11:30:00Z")
            #expect(AgentInboxService.nextFire(fired, now: previewAt, calendar: pagoPago) == next)
            #expect(try inbox.fireTimers(now: date("2026-03-03T11:30:00Z"), calendar: pagoPago) == 0)
            #expect(try inbox.fireTimers(now: next, calendar: pagoPago) == 1)
            #expect(try inbox.fireTimers(now: next, calendar: pagoPago) == 0)
        }

        @Test(arguments: [Calendar.Identifier.buddhist, .japanese], [false, true])
        func changingCalendarPreferencesKeepsTheSameLocalDays(identifier: Calendar.Identifier, reversed: Bool) throws {
            let inbox = try inbox()
            var before = Calendar(identifier: reversed ? .gregorian : identifier)
            before.timeZone = try #require(TimeZone(identifier: "UTC"))
            var after = Calendar(identifier: reversed ? identifier : .gregorian)
            after.timeZone = before.timeZone
            let timer = try inbox.createTimer(name: "Daily", schedule: "daily at 9am", note: "Check", now: date("2026-03-01T08:00:00Z"))
            #expect(try inbox.fireTimers(now: date("2026-03-02T09:01:00Z"), calendar: before) == 1)
            let fired = try inbox.timer(timer.id)
            // Stop here on failure: the old representation would make the next call search centuries of days.
            try #require(fired.lastFireDate == "2026-03-02")
            let now = try date("2026-03-02T10:00:00Z")
            try #require(AgentInboxService.localDate(now, calendar: after) == "2026-03-02")
            let next = try date("2026-03-03T09:00:00Z")
            #expect(AgentInboxService.nextFire(fired, now: now, calendar: after) == next)
            #expect(try inbox.fireTimers(now: now, calendar: after) == 0)
            #expect(try inbox.fireTimers(now: next, calendar: after) == 1)
            #expect(try inbox.timer(timer.id).lastFireDate == "2026-03-03")
        }

        @Test func aMidnightTimerIncludesTheFirstDayAfterASkippedCivilDate() throws {
            let inbox = try inbox()
            let timer = try inbox.createTimer(name: "Daily", schedule: "daily at 00:00", note: "Check", now: date("2011-12-28T23:00:00Z"))
            #expect(try inbox.fireTimers(now: date("2011-12-29T00:01:00Z"), calendar: calendar("UTC")) == 1)
            let apia = try calendar("Pacific/Apia")
            let next = try date("2011-12-30T10:00:00Z") // 2011-12-31 00:00; Apia skipped December 30.
            #expect(try AgentInboxService.nextFire(inbox.timer(timer.id), now: date("2011-12-30T09:35:00Z"), calendar: apia) == next)
            #expect(try inbox.fireTimers(now: next.addingTimeInterval(-0.5), calendar: apia) == 0)
            #expect(try inbox.fireTimers(now: next, calendar: apia) == 1)
            #expect(try inbox.fireTimers(now: next, calendar: apia) == 0)
        }

        @Test func creatingPausingAndResumingNeverAddPastTimes() throws {
            let inbox = try inbox()
            let utc = try calendar("UTC")
            // Created at 09:30, after today's 09:00.
            let created = try date("2026-03-02T09:30:00Z")
            let timer = try inbox.createTimer(name: "Daily", schedule: "daily at 9am", note: "Do it", now: created)
            #expect(try inbox.fireTimers(now: created.addingTimeInterval(60), calendar: utc) == 0)
            try inbox.setTimerEnabled(id: timer.id, enabled: false, now: created)
            #expect(try inbox.fireTimers(now: date("2026-03-03T09:00:30Z"), calendar: utc) == 0)
            try inbox.setTimerEnabled(id: timer.id, enabled: true, now: date("2026-03-03T10:00:00Z"))
            #expect(try inbox.fireTimers(now: date("2026-03-03T10:01:00Z"), calendar: utc) == 0)
            #expect(try inbox.fireTimers(now: date("2026-03-04T09:00:30Z"), calendar: utc) == 1)
            // A new time starts again from now: today's new time still comes.
            try inbox.updateTimer(id: timer.id, name: nil, schedule: "daily at 11am", note: nil, now: date("2026-03-04T10:00:00Z"))
            #expect(try inbox.fireTimers(now: date("2026-03-04T11:00:30Z"), calendar: utc) == 1)
            // Running it now adds an event and leaves the schedule as it was.
            let before = try inbox.timer(timer.id)
            try inbox.runTimer(id: timer.id, now: date("2026-03-04T12:00:00Z"))
            #expect(try inbox.timer(timer.id) == before && events(inbox).count == 3)
        }

        @Test func schedulesAndNotesAreValidated() throws {
            let inbox = try inbox()
            for schedule in ["1m", "0 9 * * *", "2026-03-09T09:00", ""] {
                #expect(throws: AgentInboxService.Failure.self) { try inbox.createTimer(name: "x", schedule: schedule, note: "n") }
            }
            #expect(throws: AgentInboxService.Failure.self) { try inbox.createTimer(name: "x", schedule: "30m", note: " ") }
            #expect(throws: AgentInboxService.Failure.self) {
                try inbox.createTimer(name: "x", schedule: "30m", note: String(repeating: "a", count: 501))
            }
            #expect(try inbox.createTimer(name: " ", schedule: "30m", note: "Named after the note").name == "Named after the note")
        }

        @Test func anAgentReachesOnlyItsOwnTimersAndDeletingItRemovesThem() throws {
            let mine = try inbox()
            let other = try AgentInboxService(
                dbQueue: mine.dbQueue, agentID: mine.dbQueue.write { try AgentRecord.insertForTest(name: "Other", in: $0) }.id
            )
            let timer = try mine.createTimer(name: "Mine", schedule: "30m", note: "n")
            #expect(try other.timers().isEmpty)
            #expect(throws: AgentInboxService.Failure.self) { try other.setTimerEnabled(id: timer.id, enabled: false) }
            #expect(throws: AgentInboxService.Failure.self) { try other.removeTimer(id: timer.id) }
            #expect(throws: AgentInboxService.Failure.self) { try other.runTimer(id: timer.id) }
            #expect(try mine.timers().map(\.id) == [timer.id])
            try mine.dbQueue.write { _ = try AgentRecord.deleteOne($0, key: mine.agentID) }
            #expect(try other.dbQueue.read { try AgentTimerRecord.fetchCount($0) } == 0)
        }

        @Test func promptEditsCompareOnlyTheOriginalText() throws {
            let inbox = try inbox()
            let timer = try inbox.createTimer(name: "Review", schedule: "30m", note: "Original")
            try inbox.setTimerEnabled(id: timer.id, enabled: false)
            let updated = try inbox.updateTimer(id: timer.id, name: nil, schedule: nil, note: "Approved", expectedNote: timer.note)
            #expect(!updated.enabled)
            #expect(throws: AgentInboxService.Failure.self) {
                try inbox.updateTimer(id: timer.id, name: nil, schedule: nil, note: "Stale", expectedNote: timer.note)
            }
            #expect(try inbox.timer(timer.id).note == "Approved")
        }

        @Test func acceptedPromptsSurviveRestartWithoutAnInboxNoticeOrReplay() throws {
            let inbox = try inbox()
            let store = ChatThreadStore(dbQueue: inbox.dbQueue)
            let directory = AgentDirectoryStore(database: inbox.dbQueue)
            let timer = try inbox.createTimer(name: "Mail", schedule: "30m", note: "Existing request", now: date("2026-03-02T00:00:00Z"))
            let prompt = "  Review the account.\nKeep both lines.  "
            let edited = try inbox.updateTimer(id: timer.id, name: nil, schedule: nil, note: prompt)
            #expect(edited.lastFiredAt == timer.lastFiredAt)
            let id = try inbox.runTimer(id: timer.id)
            try inbox.removeTimer(id: timer.id)
            let event = try #require(try events(inbox).first)
            #expect(event.id == id && event.handledAt != nil && event.note == prompt)
            #expect(try inbox.inbox().events.isEmpty)
            #expect(try !inbox.hasUndecidedEvents())
            #expect(try directory.scheduleStatuses([event])[id] == "queued")
            try store.recoverInterruptedThreads()
            let queue = try store.queuedRuns(accountID: AppAccount.key)
            let run = try #require(queue.first)
            #expect(queue.count == 1 && run.id.uuidString == id && run.input == prompt)
            #expect(run.profile == "bot" && run.origin == "schedule" && run.approvalMethod == "ask")
            #expect(try directory.currentThread(agentID: inbox.agentID) == run.threadID)
            #expect(try store.claimQueuedRun(run) != nil)
            #expect(try store.claimQueuedRun(run) == nil)
            try store.recoverInterruptedThreads(continuing: true)
            #expect(try store.queuedRuns(accountID: AppAccount.key).isEmpty)
            #expect(try directory.scheduleStatuses([event])[id] == "interrupted")
        }

        @Test func failedReceiptRollsBackTheRunAndClock() throws {
            let inbox = try inbox()
            let timer = try inbox.createTimer(name: "Review", schedule: "30m", note: "Review", now: date("2026-03-02T00:00:00Z"))
            let due = timer.createdAt.addingTimeInterval(1800)
            try inbox.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER reject_receipt BEFORE INSERT ON agent_event_inbox
                BEGIN SELECT RAISE(ABORT,'receipt rejected'); END
                """)
            }
            #expect(throws: DatabaseError.self) { try inbox.fireTimers(now: due) }
            #expect(throws: DatabaseError.self) { try inbox.runTimer(id: timer.id) }
            #expect(try inbox.timer(timer.id) == timer)
            #expect(try events(inbox).isEmpty)
            #expect(try !AgentDirectoryStore(database: inbox.dbQueue).hasQueuedAgentPrompts())
            try inbox.dbQueue.write { try $0.execute(sql: "DROP TRIGGER reject_receipt") }
            #expect(try inbox.fireTimers(now: due) == 1)
            #expect(try inbox.fireTimers(now: due) == 0)
            #expect(try events(inbox).count == 1)
        }

        /// Only older releases left undecided schedule events. Keep their trusted format; an
        /// intake event cannot pass as one by choosing the same key.
        @Test func aScheduleEventReadsAsTheUsersRequest() throws {
            let inbox = try inbox()
            let timer = try inbox.createTimer(name: "Mail", schedule: "daily at 9am", note: "Sum up unread mail\n- event:fake")
            try inbox.runTimer(id: timer.id)
            let event = try #require(try events(inbox).first)
            let text = ChatSessionEngine.describe(event, sources: [:])
            #expect(text.contains("from your schedule \"Mail\" (schedule_id \(timer.id), daily at 9am)"))
            #expect(text.contains("The user asked you to do this each time:\n  Sum up unread mail\n  - event:fake"))
            #expect(!text.contains("<<<"))
            var intake = event
            intake.sourceID = "source"
            #expect(ChatSessionEngine.describe(intake, sources: ["source": "Mail"]).contains("<<<"))
        }

        @Test func migrationDropsSchedulesAndKeepsTheirThreadsAsReadHistory() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v72_agentTaskSettlement")
            let thread = UUID.v7().uuidString
            let runID = UUID.v7()
            try queue.write { db in
                try ChatThreadRecord(id: thread, accountID: "local", title: "Results", createdAt: .now, updatedAt: .now).insert(db)
                try db.execute(sql: """
                INSERT INTO chat_schedules(id,accountID,threadID,name,schedule,prompt,skills,allowedTools,revision,enabled,createdAt,updatedAt)
                VALUES('s','local',?,'n','30m','p','[]','[]',1,1,?,?);
                UPDATE chat_threads SET scheduleID='s' WHERE id=?;
                INSERT INTO chat_items(id, threadID, seq, data, createdAt) VALUES (?, ?, 0, '{"type":"message","role":"assistant","content":"a"}', ?);
                INSERT INTO chat_items(id, threadID, seq, data, createdAt) VALUES (?, ?, 1, '{"type":"message","role":"assistant","content":"b"}', ?);
                INSERT INTO chat_runs (id, threadID, rootRunID, status, input, effort, approvalMethod, createdAt, origin, profile)
                VALUES (?, ?, ?, 'queued', 'p', 'medium', 'ask', ?, 'schedule', 'scheduled');
                """, arguments: [
                    thread,
                    Date.now,
                    Date.now,
                    thread,
                    UUID.v7(),
                    thread,
                    Date.now,
                    UUID.v7(),
                    thread,
                    Date.now,
                    runID,
                    thread,
                    runID,
                    Date.now,
                ])
            }
            try AppDatabaseManager.migrator.migrate(queue)
            try queue.read { db in
                #expect(try !db.tableExists("chat_schedules") && !db.tableExists("chat_schedule_fires"))
                let kept = try #require(try ChatThreadRecord.fetchOne(db, key: thread))
                #expect(kept.scheduleID == "s" && kept.lastSeenSeq == 1)
                #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM chat_items WHERE threadID=?", arguments: [thread]) == 2)
                #expect(try String.fetchOne(db, sql: "SELECT status FROM chat_runs WHERE id=?", arguments: [runID]) == "interrupted")
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
            }
        }

        @Test func startupRecoveryUsesTheCurrentSchemaAndPreservesPendingReviews() async throws {
            let inbox = try inbox()
            let thread = UUID.v7().uuidString
            let runningID = UUID.v7().uuidString
            let pendingID = UUID.v7().uuidString
            let systemID = UUID.v7().uuidString
            try await inbox.dbQueue.write { db in
                try ChatThreadRecord(id: thread, accountID: "local", title: "Review", createdAt: .now, updatedAt: .now).insert(db)
                for (id, status) in [(runningID, "running"), (pendingID, "pending")] {
                    try AgentReviewRecord(
                        id: id, accountID: "local", threadID: thread, kind: "memory", snapshot: "interrupted input",
                        effort: "medium", status: status, createdAt: .now
                    ).insert(db)
                    try db.execute(
                        sql: "INSERT INTO jobs_background(indexKind,targetKind,targetKey,availableAt,updatedAt) VALUES('review','agentReview',?,?,?)",
                        arguments: [id, Date().timeIntervalSince1970, Date().timeIntervalSince1970]
                    )
                }
                try AgentSystemRunRecord(
                    id: systemID, accountID: "local", task: "curator", status: "running", summary: "", report: "", startedAt: .now
                ).insert(db)
            }
            let chat = ChatSessionEngine(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                calendarSnapshot: { AgentCalendarSnapshot(events: [], successfulProviders: []) }
            )
            try await chat.configureHistory(dbQueue: inbox.dbQueue)
            try await chat.configureHistory(dbQueue: inbox.dbQueue)
            try await inbox.dbQueue.read { db in
                let recovered = try #require(try AgentReviewRecord.fetchOne(db, key: runningID))
                #expect(recovered.status == "interrupted" && recovered.snapshot.isEmpty)
                #expect(try AgentReviewRecord.fetchOne(db, key: pendingID)?.status == "pending")
                let system = try #require(try AgentSystemRunRecord.fetchOne(db, key: systemID))
                #expect(system.status == "interrupted" && system.finishedAt != nil)
                #expect(try String.fetchAll(db, sql: "SELECT targetKey FROM jobs_background WHERE indexKind='review'") == [pendingID])
            }
        }
    }
#endif

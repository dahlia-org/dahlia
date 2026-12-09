@testable import DahliaAI
@testable import DahliaCalendar
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    extension AlwaysOnRuntimeTests.DahliaBotRuntimeTests {
        func cleanUp(_ fixture: Fixture) {
            try? FileManager.default.removeItem(at: fixture.pi.rootURL)
        }

        private actor CalendarSnapshotGate {
            var armed = false
            var entered = false
            var continuation: CheckedContinuation<Void, Never>?
            func arm() { armed = true }
            func wait() async {
                guard armed else { return }
                entered = true
                await withCheckedContinuation { continuation = $0 }
            }

            func release() { continuation?.resume()
                continuation = nil
            }
        }

        private actor CalendarMutationSpy: AgentCalendarWriting {
            var mutations = 0
            let gate: CalendarSnapshotGate?
            init(gate: CalendarSnapshotGate? = nil) { self.gate = gate }
            func creationCalendar(_: String?, in _: Set<String>) -> CalendarListItem {
                .init(id: "home", title: "Home", colorHex: nil, isPrimary: true, isWritable: true)
            }

            func event(_: String, start _: Date?, in _: Set<String>) throws -> CalendarEvent { throw CancellationError() }
            func save(
                _: AgentCalendarChange,
                eventID _: String?,
                start _: Date?,
                calendarID _: String?,
                in _: Set<String>,
                validate: @Sendable () throws -> Void
            ) async throws -> CalendarEvent {
                await gate?.wait()
                try validate()
                mutations += 1
                throw CancellationError()
            }

            func delete(_: String, start _: Date?, in _: Set<String>, validate: @Sendable () throws -> Void) async throws {
                await gate?.wait()
                try validate()
                mutations += 1
            }

            func respond(
                _: String,
                start _: Date?,
                status _: CalendarEvent.ResponseStatus,
                in _: Set<String>,
                commit: (@Sendable (String) throws -> Void)?
            ) async throws -> (event: CalendarEvent, revision: String) {
                await gate?.wait()
                let event = CalendarEvent(
                    id: "event", calendarID: "home", calendarName: "Home", calendarColorHex: nil,
                    platform: CalendarEventPlatform.macOSCalendar, platformId: "event", title: "Lunch",
                    description: "", icalUid: nil, startDate: .now, endDate: .now, isAllDay: false, conferenceURI: nil
                )
                guard let commit else { return (event, "test-revision") }
                try commit("test-revision")
                mutations += 1
                throw CancellationError()
            }
        }

        @Test(
            arguments: ["cancel", "recording"],
            ["calendar_event_create", "calendar_event_update", "calendar_event_delete", "calendar_event_respond"]
        )
        func calendarWritesRecheckActivityAfterPauseLookup(interruption: String, tool: String) async throws {
            let writer = CalendarMutationSpy()
            let snapshot = AgentCalendarSnapshot(providers: [.init(
                id: CalendarEventPlatform.macOSCalendar, name: "Apple Calendar",
                calendars: [.init(id: "home", title: "Home", colorHex: nil, isPrimary: true, isWritable: true)]
            )])
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:], ending: [], calendarWriter: writer)
            defer { fixture.pi.contextStore.recordingActivity.update(.idle)
                cleanUp(fixture)
            }
            let write = Task {
                try await fixture.service.calendarTool(tool, args: [
                    "provider": .string(CalendarEventPlatform.macOSCalendar), "event_id": .string("event"),
                    "title": .string("Lunch"), "response": .string("accepted"), "start": .string("2030-01-01T12:00:00Z"),
                    "end": .string("2030-01-01T13:00:00Z"),
                ], snapshot: snapshot, validateWrite: {
                    try ChatSessionEngine.validateUnattendedCalendarWrite(isPaused: {
                        // Transition while the synchronous lookup is in progress, before it returns an unpaused result.
                        if interruption == "recording" {
                            fixture.pi.contextStore.recordingActivity.update(.active)
                        } else {
                            withUnsafeCurrentTask { $0?.cancel() }
                        }
                        return false
                    }, isConfigured: { true }, recordingActivity: fixture.pi.contextStore.recordingActivity)
                })
            }
            await #expect(throws: CancellationError.self) { try await write.value }
            #expect(await writer.mutations == 0)
        }

        @Test(
            arguments: ["stop", "pause", "recording"],
            ["calendar_event_create", "calendar_event_update", "calendar_event_delete", "calendar_event_respond"]
        )
        func calendarWritesRecheckActivityAfterSnapshot(interruption: String, tool: String) async throws {
            for duringWrite in [false, true] {
                let db = try AppDatabaseManager(path: ":memory:").dbQueue
                let gate = CalendarSnapshotGate()
                let writer = CalendarMutationSpy(gate: duringWrite ? gate : nil)
                let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:], ending: [], calendarSnapshot: {
                    if !duringWrite { await gate.wait() }
                    return AgentCalendarSnapshot(providers: [.init(
                        id: CalendarEventPlatform.macOSCalendar, name: "Apple Calendar",
                        calendars: [.init(id: "home", title: "Home", colorHex: nil, isPrimary: true, isWritable: true)]
                    )])
                }, calendarWriter: writer)
                defer { fixture.pi.contextStore.recordingActivity.update(.idle)
                    cleanUp(fixture)
                }
                _ = try recordMail(fixture, excerpt: "Hello")
                let threadID = try await fixture.service.botThread(fixture.agentID)
                await fixture.service.orchestrator.drainAlwaysOn()
                #expect(await pollUntil { await fixture.service.sessions[threadID]?.turn != nil })
                let processID = try #require(await fixture.service.sessions[threadID]?.processID)
                await gate.arm()
                let write = Task {
                    try await fixture.service.calendarTool(.object([
                        "name": .string(tool), "args": .object([
                            "provider": .string(CalendarEventPlatform.macOSCalendar), "event_id": .string("event"),
                            "title": .string("Lunch"), "response": .string("accepted"), "start": .string("2030-01-01T12:00:00Z"),
                            "end": .string("2030-01-01T13:00:00Z"),
                        ]),
                    ]), threadID: threadID, processID: processID)
                }
                #expect(await pollUntil { await gate.entered })
                switch interruption {
                case "stop": await fixture.service.abort(threadID: threadID)
                case "pause": try fixture.inbox.setPaused(true)
                default: fixture.pi.contextStore.recordingActivity.update(.active)
                }
                await gate.release()
                await #expect(throws: CancellationError.self) { try await write.value }
                #expect(await writer.mutations == 0)
                await fixture.service.closeSession(threadID)
            }
        }

    }
#endif

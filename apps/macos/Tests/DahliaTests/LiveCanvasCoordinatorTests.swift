import DahliaAI
import DahliaFoundation
import DahliaStorage
#if canImport(Testing)
    import Foundation
    import GRDB
    import Testing
    @testable import Dahlia
    @testable import DahliaDomain
    @testable import DahliaUI

    @MainActor
    struct LiveCanvasCoordinatorTests {
        @Test(arguments: [false, true])
        func aNewRecordingCanStartWhileThePreviousDeliveryFinishes(sameMeeting: Bool) async throws {
            let (db, first, other) = try await Task.detached { try Self.fixture() }.value
            let second = sameMeeting ? first : other
            let deliveries = Deliveries()
            let coordinator = coordinator(deliveries)
            coordinator.startFollowing(meetingID: first, dbQueue: AppDataStore(writer: db), fromStart: true) { "first" }
            try #require(await pollUntil { await deliveries.runs.count == 1 })
            let firstRun = try #require(await deliveries.runs.first)
            await coordinator.recordingDidStop(meetingID: first, dbQueue: AppDataStore(writer: db))
            try await db.write { db in
                try TranscriptContent(
                    id: .v7(), meetingId: second, startTime: .now, text: "next recording", isConfirmed: true,
                    createdAt: .now.addingTimeInterval(1)
                ).insert(db)
            }
            coordinator.startFollowing(meetingID: second, dbQueue: AppDataStore(writer: db), fromStart: true) { "second" }
            defer { coordinator.stop() }
            try #require(await pollUntil { await deliveries.runs.count == 2 })
            let next = try #require(await deliveries.runs.last)
            #expect(next.thread == (sameMeeting ? "first" : "second"))
            #expect(firstRun.delivery.isCancelled == sameMeeting)
            #expect(coordinator.meetingID == second)

            await deliveries.setStatus(firstRun.id, "completed")
            if sameMeeting {
                #expect(coordinator.threadID == "first")
                return
            }
            try #require(await pollUntil {
                await deliveries.runs.contains { $0.thread == "first" && $0.input.contains("state=\"stopped\"") }
            })
            let final = try #require(await deliveries.runs.last { $0.thread == "first" })
            #expect(!final.input.contains("next recording"))
            await deliveries.setStatus(final.id, "completed")
            try #require(await pollUntil { await deliveries.wasRead(final.id) })
            #expect(coordinator.meetingID == second)
            #expect(coordinator.threadID == "second")
        }

        @Test(arguments: [false, true])
        func finalDeliveryRetriesAndReportsTwoFailures(failsAgain: Bool) async throws {
            let (db, meeting, _) = try await Task.detached { try Self.fixture() }.value
            let deliveries = Deliveries()
            let coordinator = coordinator(deliveries)
            coordinator.startFollowing(meetingID: meeting, dbQueue: AppDataStore(writer: db), fromStart: true) { "thread" }
            try #require(await pollUntil { await deliveries.runs.count == 1 })
            let initial = try #require(await deliveries.runs.first)
            await coordinator.recordingDidStop(meetingID: meeting, dbQueue: AppDataStore(writer: db))
            await deliveries.setStatus(initial.id, "completed")
            try #require(await pollUntil { await deliveries.runs.count == 2 })
            let final = try #require(await deliveries.runs.last)
            #expect(final.input.contains("state=\"stopped\""))
            await deliveries.setStatus(final.id, "failed")
            try #require(await pollUntil { await deliveries.runs.count == 3 })
            let retry = try #require(await deliveries.runs.last)
            #expect(retry.input == final.input)
            await deliveries.setStatus(retry.id, failsAgain ? "failed" : "completed")
            if failsAgain {
                try #require(await pollUntil { coordinator.failedMeetingID == meeting })
            } else {
                try #require(await pollUntil { await deliveries.wasRead(retry.id) })
                #expect(coordinator.failedMeetingID == nil)
            }
        }

        @Test func stoppingWhileStatusLoadsCannotPublishIntoTheReplacement() async throws {
            let (db, first, second) = try await Task.detached { try Self.fixture() }.value
            let deliveries = Deliveries()
            await deliveries.holdNextStatus()
            let coordinator = coordinator(deliveries)
            coordinator.startFollowing(meetingID: first, dbQueue: AppDataStore(writer: db), fromStart: true) { "first" }
            try #require(await pollUntil { await deliveries.statusWaiting })
            coordinator.stop()
            coordinator.startFollowing(meetingID: second, dbQueue: AppDataStore(writer: db), fromStart: true) { "second" }
            defer { coordinator.stop() }
            await deliveries.resumeStatus()
            try #require(await pollUntil { await deliveries.runs.contains { $0.thread == "second" } })
            #expect(await deliveries.runs.filter { $0.thread == "first" }.count == 1)
            #expect(coordinator.meetingID == second)
        }

        @Test func frozenTailAndExactRetrySurviveCanonicalReplacement() async throws {
            let (db, meeting, _) = try await Task.detached { try Self.fixture() }.value
            let deliveries = Deliveries()
            let coordinator = coordinator(deliveries)
            coordinator.startFollowing(meetingID: meeting, dbQueue: AppDataStore(writer: db), fromStart: true) { "thread" }
            try #require(await pollUntil { await deliveries.runs.count == 1 })
            let initial = try #require(await deliveries.runs.first)
            try await db.write { db in
                try TranscriptContent(id: .v7(), meetingId: meeting, startTime: .now, text: "last decision", isConfirmed: true).insert(db)
            }
            await coordinator.recordingDidStop(meetingID: meeting, dbQueue: AppDataStore(writer: db))
            try await db.write { db in
                try db.execute(sql: "DELETE FROM transcript_segments WHERE meetingId=?", arguments: [meeting])
                try TranscriptContent(id: .v7(), meetingId: meeting, startTime: .now, text: "replacement", isConfirmed: true).insert(db)
            }
            await deliveries.setStatus(initial.id, "failed")
            try #require(await pollUntil { await deliveries.runs.count == 2 })
            let retry = try #require(await deliveries.runs.last)
            #expect(retry.input == initial.input)
            await deliveries.setStatus(retry.id, "completed")
            try #require(await pollUntil { await deliveries.runs.count == 3 })
            let final = try #require(await deliveries.runs.last)
            #expect(final.input.contains("last decision"))
            #expect(final.input.contains("state=\"stopped\""))
            #expect(!final.input.contains("replacement"))
            await deliveries.setStatus(final.id, "completed")
            try #require(await pollUntil { await deliveries.wasRead(final.id) })
        }

        @Test func anAdmissionOverlappingTheSealIsDeliveredOnlyOnce() async throws {
            let (db, meeting, _) = try await Task.detached { try Self.fixture() }.value
            let deliveries = Deliveries()
            await deliveries.holdNextQueue()
            let coordinator = coordinator(deliveries)
            coordinator.startFollowing(meetingID: meeting, dbQueue: AppDataStore(writer: db), fromStart: true) { "thread" }
            try #require(await pollUntil { await deliveries.queueWaiting })
            await coordinator.recordingDidStop(meetingID: meeting, dbQueue: AppDataStore(writer: db))
            await deliveries.resumeQueue()
            try #require(await pollUntil { await deliveries.runs.count == 1 })
            let initial = try #require(await deliveries.runs.first)
            await deliveries.setStatus(initial.id, "completed")
            try #require(await pollUntil { await deliveries.runs.count == 2 })
            let final = try #require(await deliveries.runs.last)
            #expect(!final.input.contains("<transcript"))
            #expect(final.input.contains("state=\"stopped\""))
            await deliveries.setStatus(final.id, "completed")
            try #require(await pollUntil { await deliveries.wasRead(final.id) })
        }

        @Test func stoppingDuringAdmissionWithdrawsOnlyThatDelivery() async throws {
            let (db, meeting, _) = try await Task.detached { try Self.fixture() }.value
            let deliveries = Deliveries()
            await deliveries.holdNextQueue()
            let coordinator = coordinator(deliveries)
            coordinator.startFollowing(meetingID: meeting, dbQueue: AppDataStore(writer: db), fromStart: true) { "thread" }
            try #require(await pollUntil { await deliveries.queueWaiting })
            coordinator.stop()
            await deliveries.resumeQueue()
            try #require(await pollUntil { await deliveries.withdrawalFinished })
            #expect(await deliveries.runs.isEmpty)
        }

        @Test func aStoppedReplyIsSkippedButNewSpeechStillArrives() async throws {
            let (db, meeting, _) = try await Task.detached { try Self.fixture() }.value
            let deliveries = Deliveries()
            let coordinator = coordinator(deliveries)
            coordinator.startFollowing(meetingID: meeting, dbQueue: AppDataStore(writer: db), fromStart: true) { "thread" }
            defer { coordinator.stop() }
            try #require(await pollUntil { await deliveries.runs.count == 1 })
            let initial = try #require(await deliveries.runs.first)
            try await db.write { db in
                try TranscriptContent(id: .v7(), meetingId: meeting, startTime: .now, text: "new decision", isConfirmed: true).insert(db)
            }
            await deliveries.setStatus(initial.id, "interrupted")
            try #require(await pollUntil { await deliveries.runs.count == 2 })
            let next = try #require(await deliveries.runs.last)
            #expect(next.input.contains("new decision"))
            #expect(!next.input.contains("\nspeech\n"))
            #expect(coordinator.failedMeetingID == nil)
        }

        private func coordinator(_ deliveries: Deliveries) -> LiveCanvasCoordinator {
            let coordinator = LiveCanvasCoordinator(
                service: ChatSessionEngine(runtime: PiRuntimeService()),
                queueRun: { try await deliveries.queue(thread: $0, input: $1, delivery: $2) },
                runStatus: { await deliveries.status($0) },
                withdrawRuns: { await deliveries.withdraw($0) }
            )
            coordinator.interval = .milliseconds(1)
            return coordinator
        }

        private nonisolated static func fixture() throws -> (any DatabaseWriter, UUID, UUID) {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let meetings = [UUID.v7(), UUID.v7()]
            try db.write { db in
                let workspace = WorkspaceRecord(id: .v7(), path: URL.temporaryDirectory.path, name: "Live", createdAt: .now, lastOpenedAt: .now)
                try workspace.insert(db)
                for meeting in meetings {
                    try MeetingRecord(id: meeting, workspaceId: workspace.id, projectId: nil, name: "Live", createdAt: .now, updatedAt: .now)
                        .insert(db)
                    try TranscriptContent(
                        id: .v7(), meetingId: meeting, startTime: .now, text: "speech", isConfirmed: true, audioSource: "mic"
                    ).insert(db)
                }
            }
            return (db, meetings[0], meetings[1])
        }
    }

    private actor Deliveries {
        struct Run: Sendable {
            let id: UUID
            let thread: String
            let input: String
            let delivery: LiveCanvasTranscript.Delivery
        }

        private(set) var runs: [Run] = []
        private var statuses: [UUID: String] = [:]
        private var reads: Set<UUID> = []
        private var holdsStatus = false
        private var statusContinuation: CheckedContinuation<Void, Never>?
        private var holdsQueue = false
        private var queueContinuation: CheckedContinuation<Void, Never>?
        var statusWaiting: Bool { statusContinuation != nil }
        var queueWaiting: Bool { queueContinuation != nil }
        private(set) var queueFinished = false
        private(set) var withdrawals = 0
        var withdrawalFinished: Bool { queueFinished && withdrawals == 1 }

        func withdraw(_ delivery: LiveCanvasTranscript.Delivery) {
            withdrawals += 1
            for run in runs where run.delivery === delivery {
                statuses[run.id] = "interrupted"
            }
        }

        func queue(thread: String, input: String, delivery: LiveCanvasTranscript.Delivery) async throws -> UUID {
            if holdsQueue {
                holdsQueue = false
                await withCheckedContinuation { queueContinuation = $0 }
            }
            queueFinished = true
            guard !delivery.isCancelled else { throw CancellationError() }
            let id = UUID.v7()
            runs.append(Run(id: id, thread: thread, input: input, delivery: delivery))
            statuses[id] = "running"
            return id
        }

        func status(_ id: UUID) async -> String? {
            if holdsStatus {
                holdsStatus = false
                await withCheckedContinuation { statusContinuation = $0 }
            }
            reads.insert(id)
            return statuses[id]
        }

        func holdNextStatus() { holdsStatus = true }
        func holdNextQueue() { holdsQueue = true }
        func resumeQueue() {
            queueContinuation?.resume()
            queueContinuation = nil
        }

        func resumeStatus() {
            statusContinuation?.resume()
            statusContinuation = nil
        }

        func wasRead(_ id: UUID) -> Bool { reads.contains(id) }
        func setStatus(_ id: UUID, _ status: String) {
            reads.remove(id)
            statuses[id] = status
        }
    }
#endif

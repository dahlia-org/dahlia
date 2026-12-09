@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing

    @MainActor
    struct SummaryRequestQueueTests {
        @Test
        func inputGroupsWaitForEverySessionAndFailureCannotBeClearedByLateProgress() throws {
            let database = try AppDataStore(writer: DatabaseQueue())
            let queue = SummaryRequestQueue()
            let entry = pending(database: database)
            let second = UUID.v7()
            queue.insert(entry)
            #expect(try queue
                .registerSessions(anchorSessionID: #require(entry.sessionIDs.first), meetingID: entry.meetingId, sessionIDs: [second]) === entry)
            #expect(queue.pendingSessionCount == 1)
            #expect(queue.takeReady(meetingID: entry.meetingId, blocked: false) == nil)
            let third = UUID.v7()
            _ = queue.registerSessions(anchorSessionID: second, meetingID: entry.meetingId, sessionIDs: [second, third])
            queue.update(.init(meetingId: entry.meetingId, state: .completed(sessionId: second)))
            #expect(entry.transcriptionProgress == 0.5)
            #expect(queue.takeReady(meetingID: entry.meetingId, blocked: false) == nil)
            queue.update(.init(meetingId: entry.meetingId, state: .failed(sessionId: third, message: "failed")))
            queue.update(.init(meetingId: entry.meetingId, state: .completed(sessionId: third)))
            #expect(entry.hasFailure)
            #expect(!entry.isTranscriptionCompleted)
            #expect(queue.takeReady(meetingID: entry.meetingId, blocked: false) == nil)
        }

        @Test(arguments: [false, true])
        func onlyLegacyInputsInTheSamePersistenceContextCoalesce(durable: Bool) throws {
            let database = try AppDataStore(writer: DatabaseQueue())
            let otherDatabase = try AppDataStore(writer: DatabaseQueue())
            let queue = SummaryRequestQueue()
            let meetingID = UUID.v7()
            let first = pending(database: database, meetingID: meetingID, durable: durable)
            let second = pending(database: database, meetingID: meetingID, durable: durable)
            let different = pending(database: otherDatabase, meetingID: meetingID)
            for entry in [first, second, different] {
                queue.insert(entry, completedSessionIDs: entry.sessionIDs)
            }
            let result = try #require(queue.takeReady(
                meetingID: meetingID, blocked: false,
                preceding: .init(database: database, workspaceURL: first.workspaceURL, options: .manual)
            ))
            #expect(result.first.dbQueue === database)
            #expect(result.redundantJobIDs.count == (durable ? 0 : 1))
            #expect(queue.pendingSessionCount == (durable ? 2 : 1))
            #expect(try queue[#require(different.sessionIDs.first)] === different)
        }

        @Test
        func activeJobsAreCountedPerMeetingAndOldAliasRemovalPreservesANewerRequest() throws {
            let database = try AppDataStore(writer: DatabaseQueue())
            let queue = SummaryRequestQueue()
            let entry = pending(database: database)
            queue.insert(entry, completedSessionIDs: entry.sessionIDs)
            let active = UUID.v7()
            let next = UUID.v7()
            queue.markStarted(meetingID: entry.meetingId, jobID: active)
            queue.markStarted(meetingID: entry.meetingId, jobID: next)
            queue.markFinished(meetingID: entry.meetingId, jobID: active)
            #expect(queue.takeReady(meetingID: entry.meetingId, blocked: false) == nil)
            queue.markFinished(meetingID: entry.meetingId, jobID: next)
            #expect(queue.takeReady(meetingID: entry.meetingId, blocked: true) == nil)
            #expect(queue.takeReady(meetingID: entry.meetingId, blocked: false)?.first === entry)
            let replacement = pending(database: database)
            queue.insert(entry)
            queue.insert(replacement, sessionIDs: entry.sessionIDs)
            queue.remove(entry)
            #expect(queue.pendingSessionCount == 1)
            #expect(try queue[#require(entry.sessionIDs.first)] === replacement)
        }

        private func pending(database: AppDataStore, meetingID: UUID = .v7(), durable: Bool = false) -> SummaryRequestQueue.Pending {
            let sessionID = UUID.v7()
            return .init(
                sessionID: sessionID, meetingId: meetingID, options: .manual,
                dbQueue: database, workspaceURL: URL(filePath: "/tmp/summary-queue-fixture"), jobID: .v7(),
                recordingSessionID: durable ? sessionID : nil,
                generationSettings: .init(modelID: "test", reasoningEffort: "low", detailLevelInstruction: "detail", languageDisplayName: "English")
            )
        }
    }
#endif

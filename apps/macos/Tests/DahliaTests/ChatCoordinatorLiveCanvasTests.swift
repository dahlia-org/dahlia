import DahliaAI
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    extension ChatCoordinatorTests {
        @Test(arguments: [false, true])
        func liveStartupRetriesFailureButReusesAnOpeningInFlight(openingInFlight: Bool) async throws {
            let (db, workspace, meeting) = try await Task.detached { try Self.liveMeeting() }.value
            let service = CoordinatorTestChatService(delaysThreadStart: openingInFlight)
            if !openingInFlight { await service.failNextThreadStart() }
            let chats = ChatCoordinator(service: service, settings: AppSettings())
            let live = Self.liveCoordinator()
            live.start(meetingID: meeting, workspaceID: workspace, dbQueue: AppDataStore(writer: db), chatCoordinator: chats, fromStart: true)
            defer { live.stop() }
            let session = chats.dockedSession
            if openingInFlight {
                try #require(await pollUntil { await service.isThreadStartWaiting })
            } else {
                try #require(await pollUntil { !session.hasPendingGenerationWork && session.errorMessage != nil })
            }
            live.stop()
            live.start(meetingID: meeting, workspaceID: workspace, dbQueue: AppDataStore(writer: db), chatCoordinator: chats, fromStart: true)
            #expect(chats.dockedSession === session)
            if openingInFlight { await service.resumeThreadStart() }
            try #require(await pollUntil { session.backendThreadID != nil && !session.hasPendingGenerationWork })
            #expect(await service.threadStartCount == (openingInFlight ? 1 : 2))
        }

        @Test(arguments: [false, true])
        func finishedLiveChatSurvivesEvictionAndReusesAnExistingHistoryView(reopenHistory: Bool) async throws {
            let (db, workspace, meeting) = try await Task.detached { try Self.liveMeeting() }.value
            let service = CoordinatorTestChatService()
            let chats = ChatCoordinator(service: service, settings: AppSettings())
            let live = Self.liveCoordinator()
            live.start(meetingID: meeting, workspaceID: workspace, dbQueue: AppDataStore(writer: db), chatCoordinator: chats, fromStart: true)
            defer { live.stop() }
            try #require(await pollUntil { live.threadID != nil && !chats.dockedSession.hasPendingGenerationWork })
            let session = chats.dockedSession
            let thread = try #require(session.backendThreadID)
            await live.recordingDidStop(meetingID: meeting, dbQueue: AppDataStore(writer: db))
            try #require(await pollUntil { !live.hasPendingDeliveries })
            chats.newDockedChat()
            #expect(chats.session(for: session.id) == nil)
            var historyID: ChatSessionID?
            if reopenHistory {
                historyID = await chats.openHistoryThread(ChatThreadSummary(id: thread, title: "History", updatedAt: .now))
            }
            live.start(meetingID: meeting, workspaceID: workspace, dbQueue: AppDataStore(writer: db), chatCoordinator: chats, fromStart: true)
            #expect(chats.dockedSession.backendThreadID == thread)
            if let historyID { #expect(chats.dockedSession.id == historyID) }
            #expect(await service.threadStartCount == 1)
        }

        @Test(arguments: [false, true])
        func liveThreadBindingSurvivesStoppingBeforeStartupAndEviction(recordingStops: Bool) async throws {
            let (db, workspace, meeting) = try await Task.detached { try Self.liveMeeting() }.value
            let service = CoordinatorTestChatService(delaysThreadStart: true)
            let chats = ChatCoordinator(service: service, settings: AppSettings())
            let live = Self.liveCoordinator()
            live.start(meetingID: meeting, workspaceID: workspace, dbQueue: AppDataStore(writer: db), chatCoordinator: chats, fromStart: true)
            defer { live.stop() }
            let session = chats.dockedSession
            try #require(await pollUntil { await service.isThreadStartWaiting })
            if recordingStops {
                await live.recordingDidStop(meetingID: meeting, dbQueue: AppDataStore(writer: db))
            } else {
                live.stop()
            }
            try #require(await pollUntil { !live.hasPendingDeliveries })
            await service.resumeThreadStart()
            try #require(await pollUntil { session.backendThreadID != nil && !session.hasPendingGenerationWork })
            let thread = try #require(session.backendThreadID)
            chats.newDockedChat()
            #expect(chats.session(for: session.id) == nil)
            live.start(meetingID: meeting, workspaceID: workspace, dbQueue: AppDataStore(writer: db), chatCoordinator: chats, fromStart: true)
            #expect(chats.dockedSession.backendThreadID == thread)
            #expect(await service.threadStartCount == 1)
        }

        private static func liveCoordinator() -> LiveCanvasCoordinator {
            let live = LiveCanvasCoordinator(
                service: ChatSessionEngine(runtime: PiRuntimeService()),
                queueRun: { _, _, _ in .v7() },
                runStatus: { _ in "completed" },
                withdrawRuns: { _ in }
            )
            live.interval = .milliseconds(1)
            return live
        }

        private nonisolated static func liveMeeting() throws -> (any DatabaseWriter, UUID, UUID) {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let workspace = WorkspaceRecord(id: .v7(), path: URL.temporaryDirectory.path, name: "Live", createdAt: .now, lastOpenedAt: .now)
            let meeting = UUID.v7()
            try db.write { db in
                try workspace.insert(db)
                try MeetingRecord(id: meeting, workspaceId: workspace.id, projectId: nil, name: "Live", createdAt: .now, updatedAt: .now).insert(db)
            }
            return (db, workspace.id, meeting)
        }

    }
#endif

import DahliaRecordingWorkflow
import DahliaStorage
import Foundation
import GRDB
import Observation
import Synchronization
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    final class BlockingSummaryRunner {
        struct Call {
            let meetingID: UUID
            let transcriptText: String
            let recordedAt: Date
            let noteText: String?
            let projectName: String?
            let projectDescription: String?
            let settings: SummaryGenerationSettings
            let recordingSessionIDs: [UUID]
        }

        enum TestError: Error {
            case failed
        }

        private(set) var calls: [Call] = []
        private var continuations: [UUID: CheckedContinuation<Result<SummaryService.GeneratedSummary, Error>, Never>] = [:]

        func run(_ input: SummaryGenerationRunnerInput) async throws -> SummaryService.GeneratedSummary {
            calls.append(Call(
                meetingID: input.promptContext.meetingId,
                transcriptText: input.transcriptText,
                recordedAt: input.promptContext.recordedAt,
                noteText: input.noteText,
                projectName: input.promptContext.projectName,
                projectDescription: input.promptContext.projectDescription,
                settings: input.generationSettings,
                recordingSessionIDs: input.recordingSessions.map(\.id)
            ))
            let result = await withCheckedContinuation { continuation in
                continuations[input.promptContext.meetingId] = continuation
            }
            return try result.get()
        }

        func waitForCallCount(_ count: Int) async throws {
            try #require(await pollUntil { calls.count >= count })
        }

        func complete(meetingID: UUID, title: String) {
            continuations.removeValue(forKey: meetingID)?.resume(returning: .success(.init(
                document: SummaryDocument(title: title, sections: []),
                fileName: "summary.md",
                markdown: title
            )))
        }

        func fail(meetingID: UUID) {
            continuations.removeValue(forKey: meetingID)?.resume(returning: .failure(TestError.failed))
        }

    }

    @MainActor
    final class BlockingSummaryDocumentLoader {
        private var continuation: CheckedContinuation<SummaryDocument?, Never>?
        private var callWaiter: CheckedContinuation<Void, Never>?

        func load(_: UUID, _: any WriteDatabase) async throws -> SummaryDocument? {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                callWaiter?.resume()
                callWaiter = nil
            }
        }

        func waitForCall() async {
            if continuation != nil { return }
            await withCheckedContinuation { callWaiter = $0 }
        }

        func complete(document: SummaryDocument?) {
            continuation?.resume(returning: document)
            continuation = nil
        }
    }

    actor ControlledSummaryJobSleeper {
        private var continuation: CheckedContinuation<Void, Never>?

        func sleep(for _: Duration) async throws {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
            }
        }

        func waitUntilSleeping() async throws {
            try #require(await pollUntil { continuation != nil })
        }

        func resume() {
            continuation?.resume()
            continuation = nil
        }
    }

    @MainActor
    final class SummaryGenerationFixture {
        let database: AppDatabaseManager
        let workspace: WorkspaceRecord
        let workspaceURL: URL
        let first: MeetingRecord
        let second: MeetingRecord

        init() throws {
            database = try AppDatabaseManager(path: ":memory:")
            workspaceURL = FileManager.default.temporaryDirectory
                .appending(path: "dahlia-summary-vm-\(UUID.v7())", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: true)
            let now = Date(timeIntervalSince1970: 1_776_384_000)
            workspace = WorkspaceRecord(id: .v7(), path: workspaceURL.path, name: "Test", createdAt: now, lastOpenedAt: now)
            first = MeetingRecord(
                id: .v7(), workspaceId: workspace.id, projectId: nil, name: "First", createdAt: now, updatedAt: now
            )
            second = MeetingRecord(
                id: .v7(),
                workspaceId: workspace.id,
                projectId: nil,
                name: "Second",
                createdAt: now.addingTimeInterval(60),
                updatedAt: now.addingTimeInterval(60)
            )
            let firstSegment = TranscriptSegment(
                startTime: now, text: "first transcript", isConfirmed: true, audioSource: "mic"
            )
            let secondSegment = TranscriptSegment(
                startTime: now.addingTimeInterval(60), text: "second transcript", isConfirmed: true, audioSource: "mic"
            )
            try database.dbQueue.write { db in
                try workspace.insert(db)
                try first.insert(db)
                try second.insert(db)
                try TranscriptContent(from: firstSegment, meetingId: first.id).insert(db)
                try TranscriptContent(from: secondSegment, meetingId: second.id).insert(db)
            }
        }

        func select(
            _ meeting: MeetingRecord,
            in viewModel: RecordingStore,
            note: String,
            usesExportFolder: Bool = true
        ) async {
            viewModel.details.loadMeeting(
                meeting.id,
                dbQueue: database.dataStore,
                projectURL: nil,
                projectId: nil,
                workspaceURL: usesExportFolder ? workspaceURL : nil
            )
            _ = await pollUntil {
                viewModel.details.currentMeetingId == meeting.id
                    && viewModel.details.currentMeetingHasTranscriptSegments
            }
            viewModel.notes.text = note
        }

        func summary(for meetingID: UUID) throws -> SummaryContent? {
            try database.dbQueue.read { db in
                try SummaryContent.fetchOne(db, key: meetingID)
            }
        }

        func summaryPath(for meetingID: UUID) throws -> String? {
            try database.dbQueue.read { db in
                try SummaryExportRecord.fetchOne(
                    meetingId: meetingID,
                    type: .workspace,
                    in: db
                )?.workspaceRelativePath
            }
        }

        func projectId(for meetingID: UUID) throws -> UUID? {
            try database.dbQueue.read { db in
                try MeetingRecord.fetchOne(db, key: meetingID)?.projectId
            }
        }

        func insertProject(name: String, description: String) throws -> ProjectRecord {
            let projectURL = workspaceURL.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
            let project = ProjectRecord(
                id: .v7(),
                workspaceId: workspace.id,
                path: name,
                createdAt: first.createdAt,
                description: description
            )
            try database.dbQueue.write { db in try project.insert(db) }
            return project
        }

        func assign(_ meeting: MeetingRecord, to project: ProjectRecord) throws {
            _ = try database.dbQueue.write { db in
                try MeetingRecord
                    .filter(key: meeting.id)
                    .updateAll(db, Column("projectId").set(to: project.id))
            }
        }

        func insertRecordingSession(
            for meeting: MeetingRecord,
            id: UUID = .v7(),
            offset: TimeInterval
        ) throws -> UUID {
            let startedAt = meeting.createdAt.addingTimeInterval(offset)
            let session = RecordingSessionRecord(
                id: id,
                meetingId: meeting.id,
                startedAt: startedAt,
                endedAt: startedAt.addingTimeInterval(30),
                duration: 30,
                offsetSeconds: offset,
                createdAt: startedAt,
                updatedAt: startedAt,
                transcriptionMode: .batch,
                batchCompletedAt: startedAt.addingTimeInterval(30)
            )
            try database.dbQueue.write { db in try session.insert(db) }
            return id
        }

        func insertMeeting(id: UUID, name: String, transcript: String) throws {
            let createdAt = Date(timeIntervalSince1970: 1_776_384_120)
            let meeting = MeetingRecord(
                id: id,
                workspaceId: workspace.id,
                projectId: nil,
                name: name,
                createdAt: createdAt,
                updatedAt: createdAt
            )
            let segment = TranscriptSegment(
                startTime: createdAt,
                text: transcript,
                isConfirmed: true,
                audioSource: "mic"
            )
            try database.dbQueue.write { db in
                try meeting.insert(db)
                try TranscriptContent(from: segment, meetingId: id).insert(db)
            }
        }

        func removeFiles() {
            try? FileManager.default.removeItem(at: workspaceURL)
        }
    }
#endif

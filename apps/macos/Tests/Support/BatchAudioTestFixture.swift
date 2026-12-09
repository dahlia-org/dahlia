import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaDomain
#if canImport(Testing)
    import Testing

    struct BatchAudioTestFixture {
        let database: AppDatabaseManager
        let testRootURL: URL
        let managedRootURL: URL
        let workspaceURL: URL
        let now: Date
        let meeting: MeetingRecord
        let session: RecordingSessionRecord

        init(
            name: String,
            meetingStatus: MeetingStatus = .transcriptNotFound,
            endedAt: Date? = nil,
            duration: TimeInterval? = nil,
            batchCompletedAt: Date? = nil
        ) throws {
            database = try AppDatabaseManager(path: ":memory:")
            testRootURL = FileManager.default.temporaryDirectory
                .appending(path: "dahlia-\(name)-test-\(UUID.v7().uuidString)", directoryHint: .isDirectory)
            managedRootURL = testRootURL.appending(path: "Managed", directoryHint: .isDirectory)
            workspaceURL = testRootURL.appending(path: "Workspace", directoryHint: .isDirectory)
            now = Date(timeIntervalSince1970: 1_776_384_000)

            let workspace = WorkspaceRecord(id: .v7(), path: workspaceURL.path, name: "Test", createdAt: now, lastOpenedAt: now)
            meeting = MeetingRecord(
                id: .v7(),
                workspaceId: workspace.id,
                projectId: nil,
                name: name,
                status: meetingStatus,
                duration: duration,
                createdAt: now,
                updatedAt: now
            )
            session = RecordingSessionRecord(
                id: .v7(),
                meetingId: meeting.id,
                startedAt: now,
                endedAt: endedAt,
                duration: duration,
                offsetSeconds: 0,
                createdAt: now,
                updatedAt: now,
                transcriptionMode: .batch,
                batchCompletedAt: batchCompletedAt
            )
            try database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                try session.insert(db)
            }
        }

        func removeFiles() {
            try? FileManager.default.removeItem(at: testRootURL)
        }

    }
#endif

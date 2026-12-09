#if canImport(Testing)
    import DahliaFoundation
    import DahliaStorage
    import Foundation
    import GRDB
    import Testing
    @testable import DahliaDomain

    struct MeetingDeletionStoreTests {
        @Test(arguments: [false, true])
        func failedParentDeletionRestoresAudioAndRows(workspaceDeletion: Bool) async throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: "CREATE TRIGGER reject_delete BEFORE DELETE ON meetings BEGIN SELECT RAISE(ABORT, 'injected'); END")
            }
            await #expect(throws: DatabaseError.self) { try await fixture.delete(workspace: workspaceDeletion) }
            #expect(try Data(contentsOf: fixture.audio) == fixture.bytes)
            #expect(try await fixture.database.dbQueue.read { try MeetingRecord.fetchOne($0, key: fixture.meeting.id) } != nil)
            #expect(try await fixture.database.dbQueue
                .read { try RecordingAudioSegmentRecord.fetchOne($0, key: fixture.segment.id)?.state } == .ready)
            #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.audio.deletingLastPathComponent().path).allSatisfy {
                !$0.hasPrefix(".dahlia-delete-")
            })
            try await fixture.database.dbQueue.write { try $0.execute(sql: "DROP TRIGGER reject_delete") }
            try await fixture.delete(workspace: workspaceDeletion)
            #expect(!FileManager.default.fileExists(atPath: fixture.audio.path))
            #expect(try await fixture.database.dbQueue.read { try MeetingRecord.fetchOne($0, key: fixture.meeting.id) } == nil)
        }

        @Test
        func activeReaderPreventsDeletionWithoutMovingAudio() async throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let lease = try RecordingAudioFileLease.acquireParentDeletionLease(
                sessions: [.init(meetingId: fixture.meeting.id, sessionId: fixture.segment.recordingSessionId)], managedRootURL: fixture.root
            )
            defer { withExtendedLifetime(lease) {} }
            await #expect(throws: RecordingAudioStoreError.activeSession) { try await fixture.delete(workspace: false) }
            #expect(try Data(contentsOf: fixture.audio) == fixture.bytes)
        }

        @Test
        func deletionRejectsASymlinkWithoutDeletingItsTarget() async throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let retained = fixture.root.appending(path: "retained.caf")
            try fixture.bytes.write(to: retained)
            try FileManager.default.removeItem(at: fixture.audio)
            try FileManager.default.createSymbolicLink(at: fixture.audio, withDestinationURL: retained)
            await #expect(throws: RecordingAudioStoreError.invalidPath) { try await fixture.delete(workspace: false) }
            #expect(try Data(contentsOf: retained) == fixture.bytes)
            #expect(try await fixture.database.dbQueue.read { try MeetingRecord.fetchOne($0, key: fixture.meeting.id) } != nil)
        }

        @Test
        func deletionKeepsUntrackedFilesInTheSessionDirectory() async throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let retained = fixture.audio.deletingLastPathComponent().appending(path: "retained.caf")
            try fixture.bytes.write(to: retained)
            try await fixture.delete(workspace: false)
            #expect(try Data(contentsOf: retained) == fixture.bytes)
        }

        private struct Fixture: Sendable {
            let root: URL
            let database: DatabaseEngine
            let meeting: MeetingRecord
            let segment: RecordingAudioSegmentRecord
            let bytes = Data([1, 2, 3, 4])
            var audio: URL { root.appending(path: segment.finalRelativePath) }

            init() throws {
                root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                database = try DatabaseEngine(path: ":memory:")
                let workspace = WorkspaceRecord(id: .v7(), name: "Workspace", createdAt: .now, lastOpenedAt: .now)
                meeting = MeetingRecord(id: .v7(), workspaceId: workspace.id, name: "Meeting", createdAt: .now, updatedAt: .now)
                let session = RecordingSessionRecord(
                    id: .v7(), meetingId: meeting.id, startedAt: .now, endedAt: .now, offsetSeconds: 0, createdAt: .now, updatedAt: .now
                )
                let path = "\(meeting.id.uuidString)/\(session.id.uuidString)/microphone"
                segment = RecordingAudioSegmentRecord(
                    id: .v7(), recordingSessionId: session.id, source: .microphone, segmentIndex: 0, generationId: .v7(), state: .ready,
                    partialRelativePath: "\(path).partial.caf", finalRelativePath: "\(path).caf", sampleRate: 16000, channelCount: 1,
                    sessionStartOffsetSeconds: 0, createdAt: .now, updatedAt: .now
                )
                try database.dbQueue.write { [meeting, segment] db in
                    try workspace.insert(db)
                    try meeting.insert(db)
                    try session.insert(db)
                    try segment.insert(db)
                }
                try FileManager.default.createDirectory(at: audio.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: audio)
            }

            func delete(workspace: Bool) async throws {
                let store = MeetingDeletionStore(database: database.dbQueue)
                if workspace {
                    try await store.deleteWorkspace(id: meeting.workspaceId, managedRootURL: root)
                } else {
                    try await store.deleteMeetings(ids: [meeting.id], managedRootURL: root)
                }
            }
        }
    }
#endif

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

        @Test(arguments: [false, true])
        func restartRecoversStagingUsingDatabaseCommit(committed: Bool) async throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let staged = try fixture.interruptDeletion(committed: committed)
            #expect(!FileManager.default.fileExists(atPath: fixture.audio.path))
            #expect(FileManager.default.fileExists(atPath: staged.path))
            try await MeetingDeletionStore(database: fixture.database).recoverInterruptedAudioDeletions(managedRootURL: fixture.root)
            #expect(FileManager.default.fileExists(atPath: fixture.audio.path) == !committed)
            #expect(!FileManager.default.fileExists(atPath: staged.path))
            if !committed {
                #expect(try Data(contentsOf: fixture.audio) == fixture.bytes)
                #expect(try await fixture.database.dbQueue
                    .read { try RecordingAudioSegmentRecord.fetchOne($0, key: fixture.segment.id)?.state } == .ready)
            }
            // Recovery is idempotent, including cleanup whose files are already absent.
            try await MeetingDeletionStore(database: fixture.database).recoverInterruptedAudioDeletions(managedRootURL: fixture.root)
        }

        @Test
        func restartRestoresPartiallyStagedPlanAndRetriesWithoutOverwriting() async throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let second = fixture.audio.deletingLastPathComponent().appending(path: "system.caf")
            try fixture.bytes.write(to: second)
            let staged = try fixture.interruptPartialStaging(second: second)
            let replacement = Data([9, 8, 7])
            try replacement.write(to: fixture.audio)
            await #expect(throws: (any Error).self) {
                try await MeetingDeletionStore(database: fixture.database).recoverInterruptedAudioDeletions(managedRootURL: fixture.root)
            }
            #expect(try Data(contentsOf: fixture.audio) == replacement)
            #expect(try Data(contentsOf: staged) == fixture.bytes)
            #expect(try Data(contentsOf: second) == fixture.bytes)
            try FileManager.default.removeItem(at: fixture.audio)
            try await MeetingDeletionStore(database: fixture.database).recoverInterruptedAudioDeletions(managedRootURL: fixture.root)
            #expect(try Data(contentsOf: fixture.audio) == fixture.bytes)
            #expect(try Data(contentsOf: second) == fixture.bytes)
        }

        @Test
        func recoverySkipsLiveDeletion() async throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let deletion = try RecordingAudioDeletion(meetingIds: [fixture.meeting.id], database: fixture.database, managedRootURL: fixture.root)
            defer { withExtendedLifetime(deletion) {} }
            try await MeetingDeletionStore(database: fixture.database).recoverInterruptedAudioDeletions(managedRootURL: fixture.root)
            #expect(!FileManager.default.fileExists(atPath: fixture.audio.path))
            #expect(try FileManager.default.fileExists(atPath: #require(deletion.files.first).stagedURL.path))
        }

        @Test
        func committedCleanupFailureKeepsSuccessAndRetriesOnRestart() async throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try fixture.bytes.write(to: fixture.root.appending(path: fixture.segment.partialRelativePath))
            let staged = try fixture.interruptDeletion(committed: true, failCleanup: true)
            #expect(try await fixture.database.dbQueue.read { try MeetingRecord.fetchOne($0, key: fixture.meeting.id) } == nil)
            #expect(FileManager.default.fileExists(atPath: staged.path))
            try await MeetingDeletionStore(database: fixture.database).recoverInterruptedAudioDeletions(managedRootURL: fixture.root)
            #expect(!FileManager.default.fileExists(atPath: staged.path))
            #expect(!FileManager.default.fileExists(atPath: fixture.audio.path))
        }

        @Test(arguments: [false, true])
        func unavailableWorkspaceVolumeRetainsPlanUntilItReturns(committed: Bool) throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let volume = fixture.root.appending(path: "workspace-volume")
            let offline = fixture.root.appending(path: "offline-volume")
            try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
            let original = volume.appending(path: "legacy.caf")
            try fixture.bytes.write(to: original)
            let staged = try fixture.interruptExternalStaging(original: original, committed: committed)
            try FileManager.default.moveItem(at: volume, to: offline)
            let recovery = {
                try RecordingAudioDeletionJournal.recover(database: fixture.database, managedRootURL: fixture.root) { _ in
                    throw RecordingAudioStoreError.storageUnavailable
                }
            }
            if committed {
                try recovery()
            } else {
                #expect(throws: RecordingAudioStoreError.storageUnavailable, performing: recovery)
            }
            let journalRoot = fixture.root.appending(path: ".parent-deletions")
            #expect(try FileManager.default.contentsOfDirectory(atPath: journalRoot.path).count == 1)
            try FileManager.default.moveItem(at: offline, to: volume)
            try RecordingAudioDeletionJournal.recover(database: fixture.database, managedRootURL: fixture.root)
            #expect(!FileManager.default.fileExists(atPath: staged.path))
            #expect(FileManager.default.fileExists(atPath: original.path) == !committed)
            if !committed { #expect(try Data(contentsOf: original) == fixture.bytes) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: journalRoot.path).isEmpty)
        }

        @Test
        func recoveryRetainsPlanIfVolumeDisappearsDuringIO() throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            _ = try fixture.interruptDeletion(committed: false)
            var checks = 0
            #expect(throws: RecordingAudioStoreError.storageUnavailable) {
                try RecordingAudioDeletionJournal.recover(database: fixture.database, managedRootURL: fixture.root) { _ in
                    checks += 1
                    if checks == 2 { throw RecordingAudioStoreError.storageUnavailable }
                }
            }
            #expect(checks == 2)
            #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appending(path: ".parent-deletions").path).count == 1)
            try RecordingAudioDeletionJournal.recover(database: fixture.database, managedRootURL: fixture.root)
            #expect(try Data(contentsOf: fixture.audio) == fixture.bytes)
        }

        @Test
        func inProcessCleanupAlsoRetainsPlanForUnavailableVolume() throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let files = try BatchAudioCleanupService.planFiles([.init(baseURL: fixture.root, relativePath: fixture.segment.finalRelativePath)])
            let journal = try RecordingAudioDeletionJournal(
                meetingIds: [fixture.meeting.id],
                sessions: [],
                files: files,
                managedRootURL: fixture.root
            )
            #expect(throws: RecordingAudioStoreError.storageUnavailable) {
                try journal.remove { _ in throw RecordingAudioStoreError.storageUnavailable }
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appending(path: ".parent-deletions").path).count == 1)
            try journal.remove()
        }

        @Test
        func recordedVolumeRejectsAReplacementWithDifferentIdentity() throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let volume = try RecordingAudioDeletionJournal.Volume(containing: fixture.root)
            try volume.validate()
            let replacement = try JSONDecoder().decode(RecordingAudioDeletionJournal.Volume.self, from: JSONSerialization.data(withJSONObject: [
                "url": volume.url.absoluteString, "uuid": UUID().uuidString,
            ]))
            #expect(throws: RecordingAudioStoreError.storageUnavailable) { try replacement.validate() }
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

            func interruptDeletion(committed: Bool, failCleanup: Bool = false) throws -> URL {
                let deletion = try RecordingAudioDeletion(meetingIds: [meeting.id], database: database, managedRootURL: root)
                defer { withExtendedLifetime(deletion) {} }
                let staged = try #require(failCleanup ? deletion.files.last : deletion.files.first).stagedURL
                if committed {
                    try database.dbQueue.write { try MeetingRecord.deleteOne($0, key: meeting.id) }
                }
                if failCleanup {
                    // Postcommit cleanup must not throw through the parent operation.
                    var removedOne = false
                    deletion.discard { url in
                        if removedOne { throw CocoaError(.fileWriteNoPermission) }
                        try FileManager.default.removeItem(at: url)
                        removedOne = true
                    }
                }
                return staged
            }

            func interruptExternalStaging(original: URL, committed: Bool) throws -> URL {
                let files = try BatchAudioCleanupService.planFiles([
                    .init(baseURL: original.deletingLastPathComponent(), relativePath: original.lastPathComponent),
                ])
                let journal = try RecordingAudioDeletionJournal(meetingIds: [meeting.id], sessions: [], files: files, managedRootURL: root)
                defer { withExtendedLifetime(journal) {} }
                try BatchAudioCleanupService.stagePlannedFiles(files)
                if committed { try database.dbQueue.write { try MeetingRecord.deleteOne($0, key: meeting.id) } }
                return try #require(files.first).stagedURL
            }

            func interruptPartialStaging(second: URL) throws -> URL {
                let files = try BatchAudioCleanupService.planFiles([
                    .init(baseURL: root, relativePath: segment.finalRelativePath),
                    .init(baseURL: second.deletingLastPathComponent(), relativePath: second.lastPathComponent),
                ])
                let journal = try RecordingAudioDeletionJournal(
                    meetingIds: [meeting.id], sessions: [.init(meetingId: meeting.id, sessionId: segment.recordingSessionId)],
                    files: files, managedRootURL: root
                )
                defer { withExtendedLifetime(journal) {} }
                let file = try #require(files.first)
                try FileManager.default.moveItem(at: file.originalURL, to: file.stagedURL)
                return file.stagedURL
            }

            func delete(workspace: Bool) async throws {
                let store = MeetingDeletionStore(database: database)
                if workspace {
                    try await store.deleteWorkspace(id: meeting.workspaceId, managedRootURL: root)
                } else {
                    try await store.deleteMeetings(ids: [meeting.id], managedRootURL: root)
                }
            }
        }
    }
#endif

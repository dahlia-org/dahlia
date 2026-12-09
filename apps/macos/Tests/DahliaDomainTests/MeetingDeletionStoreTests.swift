#if canImport(Testing)
    import DahliaFoundation
    import DahliaStorage
    import Foundation
    import GRDB
    import Testing
    @testable import DahliaDomain

    struct MeetingDeletionStoreTests {
        @Test(arguments: [false, true])
        func failedParentDeletionKeepsOriginalAudioAndRows(workspaceDeletion: Bool) async throws {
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
        func interruptionNeverMovesAudioBeforeDatabaseCommit(committed: Bool) throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try fixture.interruptDeletion(committed: committed)
            #expect(try Data(contentsOf: fixture.audio) == fixture.bytes)
            fixture.recover()
            #expect(FileManager.default.fileExists(atPath: fixture.audio.path) == !committed)
            #expect(try fixture.journalCount == 0)
            fixture.recover()
        }

        @Test
        func committedPartialCleanupFailureRetainsSuccessAndRetries() throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let partial = fixture.root.appending(path: fixture.segment.partialRelativePath)
            try fixture.bytes.write(to: partial)
            try fixture.interruptDeletion(committed: true, failCleanup: true)
            #expect(try fixture.database.dbQueue.read { try MeetingRecord.fetchOne($0, key: fixture.meeting.id) } == nil)
            #expect(!FileManager.default.fileExists(atPath: fixture.audio.path))
            #expect(FileManager.default.fileExists(atPath: partial.path))
            #expect(try fixture.journalCount == 1)
            fixture.recover()
            #expect(!FileManager.default.fileExists(atPath: partial.path))
            #expect(try fixture.journalCount == 0)
        }

        @Test
        func pendingCleanupNeverDeletesAReplacementAtTheSamePath() throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try fixture.interruptDeletion(committed: true)
            let replacement = fixture.root.appending(path: "replacement.caf")
            let bytes = Data([9, 8, 7])
            try bytes.write(to: replacement)
            try FileManager.default.removeItem(at: fixture.audio)
            try FileManager.default.moveItem(at: replacement, to: fixture.audio)
            fixture.recover()
            #expect(try Data(contentsOf: fixture.audio) == bytes)
            #expect(try fixture.journalCount == 1)
        }

        @Test
        func replaySkipsLiveDeletion() throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let deletion = try RecordingAudioDeletion(meetingIds: [fixture.meeting.id], database: fixture.database, managedRootURL: fixture.root)
            defer { withExtendedLifetime(deletion) {} }
            fixture.recover()
            #expect(try Data(contentsOf: fixture.audio) == fixture.bytes)
            #expect(try fixture.journalCount == 1)
        }

        @Test(arguments: [false, true])
        func unavailableVolumeNeverBlocksReplayAndRetriesCommittedCleanup(committed: Bool) throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let volume = fixture.root.appending(path: "workspace-volume")
            let offline = fixture.root.appending(path: "offline-volume")
            try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
            let original = volume.appending(path: "legacy.caf")
            try fixture.bytes.write(to: original)
            try fixture.interruptExternalCleanup(original: original, committed: committed)
            try FileManager.default.moveItem(at: volume, to: offline)
            RecordingAudioDeletionJournal.recover(database: fixture.database, managedRootURL: fixture.root) { _ in
                throw RecordingAudioStoreError.storageUnavailable
            }
            #expect(try fixture.journalCount == (committed ? 1 : 0))
            try FileManager.default.moveItem(at: offline, to: volume)
            fixture.recover()
            #expect(FileManager.default.fileExists(atPath: original.path) == !committed)
            if !committed { #expect(try Data(contentsOf: original) == fixture.bytes) }
            #expect(try fixture.journalCount == 0)
        }

        @Test(arguments: [false, true])
        func unknownPersistentVolumeIdentityNeverAuthorizesCleanup(committed: Bool) throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try fixture.interruptDeletion(committed: committed)
            let directory = try #require(FileManager.default.contentsOfDirectory(at: fixture.journalRoot, includingPropertiesForKeys: nil).first)
            let planURL = directory.appending(path: "plan.json")
            var plan = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: planURL)) as? [String: Any])
            var volumes = try #require(plan["volumes"] as? [[String: Any]])
            for index in volumes.indices {
                volumes[index].removeValue(forKey: "uuid")
            }
            plan["volumes"] = volumes
            try JSONSerialization.data(withJSONObject: plan).write(to: planURL)
            fixture.recover()
            #expect(try Data(contentsOf: fixture.audio) == fixture.bytes)
            #expect(try fixture.journalCount == (committed ? 1 : 0))
        }

        @Test
        func volumeFailureAfterCleanupRetainsIntentForIdempotentRetry() throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try fixture.interruptDeletion(committed: true)
            var checks = 0
            RecordingAudioDeletionJournal.recover(database: fixture.database, managedRootURL: fixture.root) { _ in
                checks += 1
                if checks == 2 { throw RecordingAudioStoreError.storageUnavailable }
            }
            #expect(checks == 2)
            #expect(!FileManager.default.fileExists(atPath: fixture.audio.path))
            #expect(try fixture.journalCount == 1)
            fixture.recover()
            #expect(try fixture.journalCount == 0)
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

        @Test
        func committedCleanupCoversArchiveDirectories() throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let archive = fixture.root.appending(path: "archive")
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
            try fixture.bytes.write(to: archive.appending(path: "audio.m4a"))
            try fixture.interruptExternalCleanup(original: archive, committed: true)
            fixture.recover()
            #expect(!FileManager.default.fileExists(atPath: archive.path))
            #expect(try fixture.journalCount == 0)
        }

        @Test
        func deferredArchiveCleanupPreservesReplacedAndNewDescendants() throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let archive = fixture.root.appending(path: "archive")
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
            let original = archive.appending(path: "microphone.m4a")
            let unchanged = archive.appending(path: "system.m4a")
            try fixture.bytes.write(to: original)
            try fixture.bytes.write(to: unchanged)
            try fixture.interruptExternalCleanup(original: archive, committed: true)
            let replacement = fixture.root.appending(path: "replacement.m4a")
            let bytes = Data([9, 8, 7])
            try bytes.write(to: replacement)
            try FileManager.default.removeItem(at: original)
            try FileManager.default.moveItem(at: replacement, to: original)
            let addedDirectory = archive.appending(path: "new")
            try FileManager.default.createDirectory(at: addedDirectory, withIntermediateDirectories: true)
            let added = addedDirectory.appending(path: "keep.m4a")
            try bytes.write(to: added)
            fixture.recover()
            #expect(try Data(contentsOf: original) == bytes)
            #expect(try Data(contentsOf: added) == bytes)
            #expect(!FileManager.default.fileExists(atPath: unchanged.path))
            #expect(try fixture.journalCount == 1)
            try FileManager.default.removeItem(at: original)
            fixture.recover()
            #expect(try Data(contentsOf: added) == bytes)
            #expect(try fixture.journalCount == 0)
        }

        @Test
        func deferredCleanupPreservesADirectoryReplacingAFile() throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            try fixture.interruptDeletion(committed: true)
            try FileManager.default.removeItem(at: fixture.audio)
            try FileManager.default.createDirectory(at: fixture.audio, withIntermediateDirectories: true)
            let added = fixture.audio.appending(path: "keep.caf")
            try fixture.bytes.write(to: added)
            fixture.recover()
            #expect(try Data(contentsOf: added) == fixture.bytes)
            #expect(try fixture.journalCount == 1)
        }

        @Test(arguments: ["archive", "nested", "storage", "file-parent"], [false, true])
        func replayPreservesRelocatedAudioBehindAReplacedAncestor(location: String, symbolicLink: Bool) throws {
            let fixture = try Fixture()
            defer { try? FileManager.default.removeItem(at: fixture.root) }
            let volume = fixture.root.appending(path: "volume")
            let archive = volume.appending(path: "archive")
            let nested = archive.appending(path: "nested")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            let audio = nested.appending(path: "audio.m4a")
            try fixture.bytes.write(to: audio)
            try fixture.interruptExternalCleanup(original: location == "file-parent" ? audio : archive, committed: true)
            let ancestor: URL
            let relative: String
            switch location {
            case "storage":
                ancestor = volume
                relative = "archive/nested/audio.m4a"
            case "archive":
                ancestor = archive
                relative = "nested/audio.m4a"
            default:
                ancestor = nested
                relative = "audio.m4a"
            }
            let relocated = fixture.root.appending(path: "relocated")
            try FileManager.default.moveItem(at: ancestor, to: relocated)
            if symbolicLink {
                try FileManager.default.createSymbolicLink(at: ancestor, withDestinationURL: relocated)
            } else {
                try FileManager.default.createDirectory(at: audio.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.linkItem(at: relocated.appending(path: relative), to: audio)
            }
            fixture.recover()
            #expect(try Data(contentsOf: relocated.appending(path: relative)) == fixture.bytes)
            #expect(try Data(contentsOf: audio) == fixture.bytes)
            #expect(try fixture.journalCount == 1)
            try FileManager.default.removeItem(at: ancestor)
            try FileManager.default.moveItem(at: relocated, to: ancestor)
            fixture.recover()
            #expect(!FileManager.default.fileExists(atPath: audio.path))
            #expect(try fixture.journalCount == 0)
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

            func interruptDeletion(committed: Bool, failCleanup: Bool = false) throws {
                let deletion = try RecordingAudioDeletion(meetingIds: [meeting.id], database: database, managedRootURL: root)
                defer { withExtendedLifetime(deletion) {} }
                if committed { try database.dbQueue.write { try MeetingRecord.deleteOne($0, key: meeting.id) } }
                if failCleanup {
                    var removedOne = false
                    deletion.discard { url in
                        if removedOne { throw CocoaError(.fileWriteNoPermission) }
                        try FileManager.default.removeItem(at: url)
                        removedOne = true
                    }
                }
            }

            func interruptExternalCleanup(original: URL, committed: Bool) throws {
                let files = try BatchAudioCleanupService.planFiles([
                    .init(baseURL: original.deletingLastPathComponent(), relativePath: original.lastPathComponent),
                ])
                let journal = try RecordingAudioDeletionJournal(meetingIds: [meeting.id], sessions: [], files: files, managedRootURL: root)
                defer { withExtendedLifetime(journal) {} }
                if committed { try database.dbQueue.write { try MeetingRecord.deleteOne($0, key: meeting.id) } }
            }

            var journalRoot: URL { root.appending(path: ".parent-deletions") }
            var journalCount: Int { get throws { try FileManager.default.contentsOfDirectory(atPath: journalRoot.path).count } }

            func recover() { RecordingAudioDeletionJournal.recover(database: database, managedRootURL: root) }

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

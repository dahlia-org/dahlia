import DahliaAI
import DahliaFoundation
import DahliaRecordingWorkflow
import DahliaStorage
import Foundation
import GRDB
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct BackupServiceTests {
        @MainActor @Test
        func startupRemovesInterruptedTransfersAndPreservesRetainedAndConfirmedRestore() async throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "transfer-startup-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let databaseURL = root.appending(path: "live.sqlite")
            let database = try await Task.detached { try AppDatabaseManager(path: databaseURL.path) }.value
            let settings = try SettingsCatalogFixture()
            settings.settings.preferences.set(true, for: ScreenshotContentProvider.localScreenshotConversionCompletedKey)
            let workspace = makeWorkspace(name: "Original", path: root.appending(path: "Workspace").path)
            try await database.dbQueue.write { try workspace.insert($0) }
            let service = BackupService(dbQueue: database.dbQueue, applicationSupportURL: root)
            let retained = try await service.createGeneration(workspaceIds: [workspace.id])
            let safety = try await service.createGeneration(workspaceIds: [workspace.id], reason: .beforeRestore)
            let upload = try await service.createGeneration(workspaceIds: [workspace.id], transferCopy: true)
            let download = try await service.importGeneration(from: retained.fileURL, transferCopy: true)
            #expect(try await service.listGenerations().count == 2)
            #expect(upload.fileURL.deletingLastPathComponent().lastPathComponent == BackupService.transferDirectoryName)
            await #expect(throws: BackupServiceError.generationNotFound) { try await service.deleteGeneration(upload) }
            await #expect(throws: BackupServiceError.generationNotFound) { try await service.discardTransferCopy(retained) }
            let restoredID = UUID.v7()
            let marker = try await service.prepareRestore(from: download, requests: [WorkspaceBackupRestoreRequest(
                sourceWorkspaceId: workspace.id, targetWorkspaceId: restoredID, mode: .newWorkspace, name: "Restored"
            )])
            let staged = root.appending(path: BackupService.restoreDirectoryName).appending(path: marker.stagedFilename)
            let interruptedWork = upload.fileURL.deletingLastPathComponent().appending(path: ".interrupted.tmp.sqlite")
            try Data("unfinished snapshot".utf8).write(to: interruptedWork)
            let abandonedExtraction = upload.fileURL.deletingLastPathComponent().appending(path: "abandoned-extraction")
            try BackupArchive.withExtracted(at: download.fileURL, scratchDirectory: abandonedExtraction.deletingLastPathComponent()) { directory, _ in
                #expect(directory.deletingLastPathComponent() == abandonedExtraction.deletingLastPathComponent())
                #expect(FileManager.default.fileExists(atPath: directory.appending(path: "database.sqlite").path))
                // Preserve the actual extraction past defer, reproducing files left by process death.
                try FileManager.default.moveItem(at: directory, to: abandonedExtraction)
            }
            #expect(FileManager.default.fileExists(atPath: abandonedExtraction.appending(path: "database.sqlite").path))
            #expect(FileManager.default.fileExists(atPath: staged.path))
            try database.close()

            // Simulate process death: no model dismissal or transfer cleanup runs before launch.
            let (reopened, outcome) = try await PreparedAppDatabase.prepareDatabase(
                applicationSupportURL: root, databaseURL: databaseURL, preferences: settings.settings.preferences, onPhase: { _ in }
            )
            defer { try? reopened.close() }
            #expect(outcome == .completed([WorkspaceBackupRestoreResult(request: marker.requests[0], error: nil)]))
            #expect(settings.defaults.object(forKey: ScreenshotContentProvider.localScreenshotConversionCompletedKey) == nil)
            #expect(try FileManager.default.contentsOfDirectory(atPath: upload.fileURL.deletingLastPathComponent().path).isEmpty)
            #expect(FileManager.default.fileExists(atPath: retained.fileURL.path))
            #expect(FileManager.default.fileExists(atPath: safety.fileURL.path))
            #expect(try await reopened.dbQueue.read { try WorkspaceRecord.fetchOne($0, key: restoredID)?.name } == "Restored")
        }

        @Test
        func abandonedTransferCleanupDoesNotFollowDirectorySymlinks() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "transfer-symlink-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let outside = root.appending(path: "preserved")
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
            let file = outside.appending(path: "backup.tar.gz")
            try Data("preserved".utf8).write(to: file)
            let transfers = root.appending(path: BackupService.transferDirectoryName)
            try FileManager.default.createSymbolicLink(at: transfers, withDestinationURL: outside)
            try BackupService.removeAbandonedTransfers(applicationSupportURL: root)
            #expect(FileManager.default.fileExists(atPath: file.path))
            #expect(!FileManager.default.fileExists(atPath: transfers.path))
        }

        @Test(arguments: [false, true])
        func missingTranscriptBodyCannotBecomeAnEmptyBackup(hasResidentSegment: Bool) async throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "incomplete-backup-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Converted", createdAt: .now, lastOpenedAt: .now)
            let meeting = MeetingRecord(id: .v7(), workspaceId: workspace.id, name: "Unavailable", createdAt: .now, updatedAt: .now)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                if hasResidentSegment {
                    let segment = TranscriptSegmentRecord(id: .v7(), meetingId: meeting.id, startTime: .now)
                    try segment.insert(db)
                    try db.execute(sql: "INSERT INTO transcript_segment_bodies(segmentId, text) VALUES (?, 'partial')", arguments: [segment.id])
                }
                try TranscriptSegmentRecord(id: .v7(), meetingId: meeting.id, startTime: .now).insert(db)
            }
            let service = BackupService(dbQueue: database.dbQueue, applicationSupportURL: root)
            await #expect(throws: TextContentError.incomplete) { try await service.createGeneration(workspaceIds: [workspace.id]) }
            #expect(try await service.listGenerations().isEmpty)
            #expect(try await database.dbQueue
                .read { try TextContentAccess.availability(entity: .transcript, id: meeting.id, in: $0).state } == .missing)
        }

        @Test
        func generationFromWALDatabaseCanBeReadAfterMovingIntoPlace() async throws {
            let rootURL = FileManager.default.temporaryDirectory
                .appending(path: "dahlia-wal-backup-\(UUID.v7().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: rootURL) }
            let live = try AppDatabaseManager(
                path: rootURL.appending(path: "live.sqlite").path,
                usesDatabasePool: true
            )
            defer { try? live.close() }
            let service = BackupService(dbQueue: live.dbQueue, applicationSupportURL: rootURL)
            let journalMode = try await live.dbQueue.read { db in
                try String.fetchOne(db, sql: "PRAGMA journal_mode")
            }

            let workspace = makeWorkspace(name: "WAL", path: rootURL.appending(path: "Workspace").path)
            try await live.dbQueue.write { try workspace.insert($0) }
            _ = try await service.createGeneration(workspaceIds: [workspace.id])

            #expect(journalMode?.lowercased() == "wal")
            #expect(try await service.listGenerations().first?.isValid == true)
        }

        @Test
        func walGenerationReadsACommittedSnapshotWhileTheLiveWriterHoldsItsLock() async throws {
            let rootURL = FileManager.default.temporaryDirectory
                .appending(path: "dahlia-wal-locked-backup-\(UUID.v7().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: rootURL) }
            let databaseURL = rootURL.appending(path: "live.sqlite")
            let live = try AppDatabaseManager(path: databaseURL.path, usesDatabasePool: true)
            defer { try? live.close() }
            let workspace = makeWorkspace(name: "Committed", path: rootURL.appending(path: "Workspace").path)
            try await live.dbQueue.write { try workspace.insert($0) }
            let dbQueue = live.dbQueue
            // The app's own queue is mid-write for the whole backup, as with a sync apply or an index batch.
            // A backup that write-locks the source or waits on that queue cannot finish.
            let generation = try await Task.detached {
                var generation: BackupGeneration?
                try dbQueue.writer.writeWithoutTransaction { db in
                    try db.inTransaction(.immediate) {
                        try db.execute(sql: "UPDATE workspaces SET name = 'Uncommitted' WHERE id = ?", arguments: [workspace.id])
                        generation = try BackupService.createGeneration(
                            workspaceIds: [workspace.id], dbQueue: dbQueue, directoryURL: rootURL.appending(path: "Backups"),
                            reason: .manual, appVersion: "test", appBuild: "0"
                        )
                        return .rollback
                    }
                }
                return generation
            }.value

            #expect(generation?.metadata?.workspaces.map(\.name) == ["Committed"])
        }

        @Test

        func generationEmbedsSchemaAndRemovesAudioReferences() async throws {
            let fixture = try BatchAudioTestFixture(
                name: "BackupSanitization",
                meetingStatus: .ready,
                endedAt: Date(timeIntervalSince1970: 1_776_384_060),
                duration: 60,
                batchCompletedAt: Date(timeIntervalSince1970: 1_776_384_070)
            )
            defer { fixture.removeFiles() }
            let segment = makeAudioSegment(fixture: fixture)
            let transcript = TranscriptContent(
                id: .v7(),
                meetingId: fixture.meeting.id,
                sessionId: fixture.session.id,
                startTime: fixture.now,
                endTime: fixture.now.addingTimeInterval(1),
                text: "Preserved transcript",
                translatedText: nil,
                isConfirmed: true,
                audioSource: "mic"
            )
            try await fixture.database.dbQueue.write { db in
                try segment.insert(db)
                try RecordingAudioSegmentRangeRecord(
                    id: .v7(),
                    audioSegmentId: segment.id,
                    startFrame: 0,
                    frameCount: 160,
                    sessionOffsetSeconds: 0,
                    localeIdentifier: "ja_JP",
                    createdAt: fixture.now,
                    updatedAt: fixture.now
                ).insert(db)
                try RecordingAudioSourceProgressRecord(
                    recordingSessionId: fixture.session.id,
                    source: .microphone,
                    isRequired: true,
                    captureState: .ended,
                    durableThroughOffsetSeconds: 1,
                    lastContiguousReadySegmentIndex: 0,
                    failureCode: nil,
                    createdAt: fixture.now,
                    updatedAt: fixture.now
                ).insert(db)
                try RecordingAudioReconciliationIssueRecord(
                    id: .v7(),
                    recordingSessionId: fixture.session.id,
                    audioSegmentId: segment.id,
                    relativePath: segment.finalRelativePath,
                    reason: "test",
                    firstObservedAt: fixture.now,
                    lastObservedAt: fixture.now,
                    resolvedAt: nil
                ).insert(db)
                try transcript.insert(db)
            }
            await BackgroundJobWorker(
                dbQueue: fixture.database.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            ).drain()

            let service = BackupService(
                dbQueue: fixture.database.dbQueue,
                applicationSupportURL: fixture.testRootURL,
                appVersion: "1.2.3",
                appBuild: "45"
            )
            let generation = try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId])
            let metadata = try #require(generation.metadata)
            #expect(metadata.schemaVersion == AppDatabaseManager.currentSchemaVersion)
            #expect(metadata.migrationIdentifier == AppDatabaseManager.currentMigrationIdentifier)
            #expect(metadata.appVersion == "1.2.3")
            #expect(metadata.appBuild == "45")

            var configuration = Configuration()
            configuration.readonly = true
            let backup = try DatabaseQueue(path: extractedBackupDatabase(generation.fileURL).path, configuration: configuration)
            let result = try await backup.read { db in
                let transcriptText = try String.fetchOne(
                    db,
                    sql: "SELECT text FROM transcript_segment_bodies WHERE segmentId = ?",
                    arguments: [transcript.id]
                )
                let session = try RecordingSessionRecord.fetchOne(db, key: fixture.session.id)
                return try (
                    transcriptText,
                    #require(session),
                    RecordingAudioSegmentRecord.fetchCount(db),
                    RecordingAudioSegmentRangeRecord.fetchCount(db),
                    RecordingAudioSourceProgressRecord.fetchCount(db),
                    RecordingAudioReconciliationIssueRecord.fetchCount(db)
                )
            }
            #expect(result.0 == "Preserved transcript")
            #expect(result.2 == 0)
            #expect(result.3 == 0)
            #expect(result.4 == 0)
            #expect(result.5 == 0)
        }

        @Test
        func unresolvedAudioBlocksGenerationAndAppearsInPreflight() async throws {
            let fixture = try BatchAudioTestFixture(
                name: "BackupPreflight",
                endedAt: Date(timeIntervalSince1970: 1_776_384_060),
                duration: 60
            )
            defer { fixture.removeFiles() }
            let segment = makeAudioSegment(fixture: fixture)
            try await fixture.database.dbQueue.write { db in
                try segment.insert(db)
            }
            let service = BackupService(
                dbQueue: fixture.database.dbQueue,
                applicationSupportURL: fixture.testRootURL
            )

            let items = try await service.preflightItems()
            #expect(items.count == 1)
            #expect(items.first?.state == .awaitingConfirmation)
            #expect(items.first?.canTranscribe == false)
            #expect(items.first?.canStartTranscription == false)
            #expect(items.first?.isWorkInProgress == false)
            #expect(items.first?.canDiscard == true)
            #expect(items.first?.hasUnavailableAudio == true)
            #expect(items.first?.statusDescription == L10n.batchRecordingAudioUnavailable)
            await #expect(throws: BackupServiceError.unresolvedAudio(1)) {
                try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId])
            }
        }

        @Test
        func legacyAudioReferencesAreIgnoredAndRemovedFromBackup() async throws {
            let fixture = try BatchAudioTestFixture(
                name: "BackupLegacyAudio",
                endedAt: Date(timeIntervalSince1970: 1_776_384_060),
                duration: 60
            )
            defer { fixture.removeFiles() }
            try await fixture.database.dbQueue.write { db in
                try db.execute(
                    sql: """
                    INSERT INTO recording_audio_files
                        (id, recordingSessionId, source, relativePath, sampleRate, channelCount,
                         finalizedAt, totalFrameCount, createdAt, updatedAt, storageLocation)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        UUID.v7(), fixture.session.id, RecordingAudioSource.microphone.rawValue,
                        "legacy/microphone.caf", 16000, 1, fixture.now, 160,
                        fixture.now, fixture.now, RecordingAudioStorageLocation.workspace.rawValue,
                    ]
                )
            }
            let service = BackupService(
                dbQueue: fixture.database.dbQueue,
                applicationSupportURL: fixture.testRootURL
            )

            #expect(try await service.preflightItems().isEmpty)
            let generation = try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId])
            let backup = try DatabaseQueue(path: extractedBackupDatabase(generation.fileURL).path)
            let legacyCount = try await backup.read { db in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM recording_audio_files")
            }
            #expect(legacyCount == 0)
        }

        @Test
        func restorePreparationStagesWorkspaceAndDefersSafetyBackupUntilStartup() async throws {
            let fixture = try BatchAudioTestFixture(
                name: "BackupRestorePreparation",
                meetingStatus: .ready,
                endedAt: Date(timeIntervalSince1970: 1_776_384_060),
                duration: 60,
                batchCompletedAt: Date(timeIntervalSince1970: 1_776_384_070)
            )
            defer { fixture.removeFiles() }
            let service = BackupService(
                dbQueue: fixture.database.dbQueue,
                applicationSupportURL: fixture.testRootURL,
                appVersion: "1.2.3",
                appBuild: "45"
            )
            let generation = try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId])

            let marker = try await service.prepareRestore(from: generation, requests: [WorkspaceBackupRestoreRequest(
                sourceWorkspaceId: fixture.meeting.workspaceId, targetWorkspaceId: fixture.meeting.workspaceId, mode: .overwrite, name: "Test"
            )])
            let generations = try await service.listGenerations()
            #expect(generations.count == 1)
            #expect(!generations.contains { $0.metadata?.reason == .beforeRestore })

            let stagedURL = fixture.testRootURL
                .appending(path: BackupService.restoreDirectoryName)
                .appending(path: marker.stagedFilename)
            #expect(try BackupService.sha256(of: stagedURL) == marker.sha256)
            var configuration = Configuration()
            configuration.readonly = true
            let staged = try DatabaseQueue(path: extractedBackupDatabase(stagedURL).path, configuration: configuration)
            let isClean = try await staged.read { db in
                let hasMetadata = try db.tableExists(BackupService.metadataTableName)
                let migrationsComplete = try AppDatabaseManager.migrator.hasCompletedMigrations(db)
                let audioCount = try RecordingAudioSegmentRecord.fetchCount(db)
                return hasMetadata && migrationsComplete && audioCount == 0
            }
            #expect(isClean)
        }

        @Test
        func importRejectsBackupWhoseMetadataClaimsUnknownSchema() async throws {
            let fixture = try BatchAudioTestFixture(
                name: "BackupFutureSchema",
                endedAt: Date(timeIntervalSince1970: 1_776_384_060),
                duration: 60,
                batchCompletedAt: Date(timeIntervalSince1970: 1_776_384_070)
            )
            defer { fixture.removeFiles() }
            let service = BackupService(
                dbQueue: fixture.database.dbQueue,
                applicationSupportURL: fixture.testRootURL
            )
            let generation = try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId])
            let editedURL = fixture.testRootURL.appending(path: "future.sqlite")
            try FileManager.default.copyItem(at: generation.fileURL, to: editedURL)
            try editBackupDatabase(editedURL) { db in
                try db.execute(
                    sql: "UPDATE \(BackupService.metadataTableName) SET schemaVersion = 999, migrationIdentifier = 'v999_future'"
                )
            }

            await #expect(throws: BackupServiceError.newerSchema("v999_future")) {
                try await service.importGeneration(from: editedURL)
            }
        }

        @Test
        func restoreRejectsBackupWithUnexpectedTriggerBeforeSanitizingIt() async throws {
            let fixture = try BatchAudioTestFixture(
                name: "BackupTrigger",
                endedAt: Date(timeIntervalSince1970: 1_776_384_060),
                duration: 60,
                batchCompletedAt: Date(timeIntervalSince1970: 1_776_384_070)
            )
            defer { fixture.removeFiles() }
            let service = BackupService(
                dbQueue: fixture.database.dbQueue,
                applicationSupportURL: fixture.testRootURL
            )
            let generation = try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId])
            try editBackupDatabase(generation.fileURL) { db in
                try db.execute(
                    sql: """
                    CREATE TRIGGER malicious_audio_delete
                    AFTER DELETE ON recording_audio_segments
                    BEGIN
                        DELETE FROM workspaces;
                    END
                    """
                )
            }

            await #expect(throws: BackupServiceError.invalidBackup) {
                try await service.prepareRestore(from: generation, requests: [WorkspaceBackupRestoreRequest(
                    sourceWorkspaceId: fixture.meeting.workspaceId, targetWorkspaceId: fixture.meeting.workspaceId, mode: .overwrite, name: "Test"
                )])
            }
            let workspaceCount = try await fixture.database.dbQueue.read { db in try WorkspaceRecord.fetchCount(db) }
            #expect(workspaceCount == 1)
        }

        @Test(arguments: [1, 2, 3, 4])
        func importRejectsLegacyFormat(format: Int) async throws {
            let fixture = try BatchAudioTestFixture(name: "LegacyBackup")
            defer { fixture.removeFiles() }
            let service = BackupService(dbQueue: fixture.database.dbQueue, applicationSupportURL: fixture.testRootURL)
            let generation = try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId])
            try editBackupDatabase(generation.fileURL) { db in
                try db.execute(sql: "UPDATE dahlia_backup_metadata SET formatVersion = ?", arguments: [format])
            }

            await #expect(throws: BackupServiceError.incompatibleFormat(format)) {
                try await service.importGeneration(from: generation.fileURL)
            }
        }

        @Test
        func unprocessedAudioInAnotherWorkspaceDoesNotBlockBackup() async throws {
            let fixture = try BatchAudioTestFixture(name: "ScopedPreflight", endedAt: .now)
            defer { fixture.removeFiles() }
            let other = makeWorkspace(name: "Other", path: fixture.testRootURL.appending(path: "Other").path)
            let segment = makeAudioSegment(fixture: fixture)
            try await fixture.database.dbQueue.write { db in
                try segment.insert(db)
                try other.insert(db)
            }
            let service = BackupService(dbQueue: fixture.database.dbQueue, applicationSupportURL: fixture.testRootURL)
            #expect(try await service.preflightItems(workspaceId: other.id).isEmpty)
            let generation = try await service.createGeneration(workspaceIds: [other.id])
            #expect(generation.metadata?.workspaces.first?.id == other.id)
            await #expect(throws: BackupServiceError.unresolvedAudio(1)) {
                try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId])
            }
        }

        @Test
        func runningRetranscriptionBlocksRestoreEvenWithPreviousTranscript() async throws {
            let fixture = try BatchAudioTestFixture(name: "RetranscriptionBackup", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            let service = BackupService(dbQueue: fixture.database.dbQueue, applicationSupportURL: fixture.testRootURL)
            let generation = try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId])
            let segment = makeAudioSegment(fixture: fixture)
            try await fixture.database.dbQueue.write { db in
                try segment.insert(db)
                try db.execute(
                    sql: "UPDATE recording_sessions SET batchLastAttemptAt = ? WHERE id = ?",
                    arguments: [Date().addingTimeInterval(1), fixture.session.id]
                )
            }
            #expect(try await service.hasProcessingAudio())
            await #expect(throws: BackupServiceError.unresolvedAudio(1)) {
                try await service.prepareRestore(from: generation, requests: [WorkspaceBackupRestoreRequest(
                    sourceWorkspaceId: fixture.meeting.workspaceId, targetWorkspaceId: .v7(), mode: .newWorkspace, name: "New"
                )])
            }
        }

        @Test
        func malformedMetadataIsRejectedWithoutCrashing() async throws {
            let fixture = try BatchAudioTestFixture(name: "MalformedBackup")
            defer { fixture.removeFiles() }
            let service = BackupService(dbQueue: fixture.database.dbQueue, applicationSupportURL: fixture.testRootURL)
            let generation = try await service.createGeneration(workspaceIds: [fixture.meeting.workspaceId])
            try editBackupDatabase(generation.fileURL) { db in
                try db
                    .execute(
                        sql: "DROP TABLE dahlia_backup_metadata; CREATE TABLE dahlia_backup_metadata (formatVersion); INSERT INTO dahlia_backup_metadata VALUES (2)"
                    )
            }

            await #expect(throws: (any Error).self) { try await service.importGeneration(from: generation.fileURL) }
            // Listing reads the manifest; import performs the full content validation above.
            #expect(try await service.listGenerations().first?.isValid == true)
        }

        private func makeAudioSegment(fixture: BatchAudioTestFixture) -> RecordingAudioSegmentRecord {
            RecordingAudioSegmentRecord(
                id: .v7(),
                recordingSessionId: fixture.session.id,
                source: .microphone,
                segmentIndex: 0,
                generationId: .v7(),
                state: .ready,
                partialRelativePath: "session/microphone/0.partial.caf",
                finalRelativePath: "session/microphone/0.caf",
                sampleRate: 16000,
                channelCount: 1,
                sealedFrameCount: 160,
                sessionStartOffsetSeconds: 0,
                sessionEndOffsetSeconds: 1,
                byteCount: 320,
                sha256: Data(repeating: 1, count: 32),
                finalizationStartedAt: fixture.now,
                integrityVerifiedAt: fixture.now,
                finalizedAt: fixture.now,
                purgeRequestedAt: nil,
                purgedAt: nil,
                failureStage: nil,
                failureCode: nil,
                createdAt: fixture.now,
                updatedAt: fixture.now
            )
        }

        private func makeWorkspace(name: String, path: String) -> WorkspaceRecord {
            WorkspaceRecord(id: .v7(), path: path, name: name, createdAt: .now, lastOpenedAt: .now)
        }
    }
#endif

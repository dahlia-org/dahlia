import DahliaRecordingWorkflow
import DahliaStorage
#if canImport(Testing)
    import AVFoundation
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing
    @testable import Dahlia
    @testable import DahliaDomain
    @testable import DahliaUI

    /// Deliberate generation only. Normal CI reads committed fixtures and never rebuilds its oracle.
    struct ArchitectureGoldenFixtureGenerator {
        @Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_GENERATE_ARCHITECTURE_FIXTURES"] != nil))
        func generate() async throws {
            let destination = try #require(ProcessInfo.processInfo.environment["DAHLIA_GENERATE_ARCHITECTURE_FIXTURES"])
            let root = URL(filePath: destination, directoryHint: .isDirectory)
            for generation in ArchitectureGoldenFixture.generations {
                let directory = root.appending(path: "v\(generation)")
                // Never overwrite an existing oracle, including from a normal test run.
                try #require(!FileManager.default.fileExists(atPath: directory.path))
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let queue = try DatabaseQueue(
                    path: directory.appending(path: "dahlia.sqlite").path,
                    configuration: AppDatabaseManager.configuration()
                )
                let migration = try #require(ArchitectureGoldenFixture.migrations[generation])
                try AppDatabaseManager.migrator.migrate(queue, upTo: migration)
                try await queue.write { try seed(in: $0, generation: generation) }
                try queue.close()
                try writeAudio(to: directory)
                try writeFileStore(to: directory)
                try finishAudioMetadata(in: directory)
                if generation == 74 { try writePreferencesAndAgentHome(to: directory) }
                let scratch = FileManager.default.temporaryDirectory.appending(path: "golden-oracle-\(UUID())")
                defer { try? FileManager.default.removeItem(at: scratch) }
                try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
                let upgradedURL = scratch.appending(path: "dahlia.sqlite")
                try FileManager.default.copyItem(at: directory.appending(path: "dahlia.sqlite"), to: upgradedURL)
                let upgraded = try AppDatabaseManager(path: upgradedURL.path)
                try await writeJSON(
                    upgraded.dbQueue.read { try ArchitectureGoldenFixture.rows(in: $0) },
                    to: directory.appending(path: "expected.json")
                )
                if generation == 74 {
                    let service = BackupService(dbQueue: upgraded.dbQueue, applicationSupportURL: directory, appVersion: "2.0.5", appBuild: "fixture")
                    let backup = try await service.createGeneration(workspaceIds: [ArchitectureGoldenFixture.workspaceID])
                    try FileManager.default.moveItem(at: backup.fileURL, to: directory.appending(path: "format-v5.tar.gz"))
                    try FileManager.default.removeItem(at: directory.appending(path: "Backups"))
                }
                try upgraded.close()
                try writeJSON(ArchitectureGoldenFixture.files(in: directory), to: directory.appending(path: "files.json"))
            }
        }

        private func seed(in db: Database, generation: Int) throws {
            let id = ArchitectureGoldenFixture.id
            let date = ArchitectureGoldenFixture.date
            try db.execute(sql: """
            INSERT INTO workspaces(id, name, createdAt, lastOpenedAt) VALUES (?, 'Golden Workspace', ?, ?);
            INSERT INTO projects(id, workspace_id, name, nameKey, projectType, createdAt) VALUES (?, ?, 'Parent', 'parent', 'undefined', ?);
            INSERT INTO projects(id, workspace_id, parentProjectId, name, nameKey, createdAt) VALUES (?, ?, ?, 'Child', 'child', ?);
            """, arguments: [id(1), date, date, id(2), id(1), date, id(12), id(1), id(2), date])
            for (meeting, session, mode) in [(id(3), id(4), "realtime"), (id(13), id(14), "batch")] {
                try db.execute(sql: """
                INSERT INTO meetings(id, workspace_id, projectId, name, status, duration, createdAt, updatedAt)
                VALUES (?, ?, ?, 'Golden meeting 日本語', 'READY', 1, ?, ?);
                INSERT INTO recording_sessions(id, meetingId, startedAt, endedAt, duration, offsetSeconds, createdAt, updatedAt,
                    transcriptionMode, batchCompletedAt) VALUES (?, ?, ?, ?, 1, 0, ?, ?, ?, ?);
                INSERT INTO transcript_segments(id, meetingId, sessionId, startedAt, endedAt, translatedText)
                VALUES (?, ?, ?, ?, ?, '保存した翻訳');
                INSERT INTO transcript_segment_bodies(segmentId, text) VALUES (?, 'Golden transcript 日本語');
                """, arguments: [
                    meeting,
                    id(1),
                    id(12),
                    date,
                    date,
                    session,
                    meeting,
                    date,
                    date.addingTimeInterval(1),
                    date,
                    date,
                    mode,
                    date,
                    session,
                    meeting,
                    session,
                    date,
                    date.addingTimeInterval(1),
                    session,
                ])
            }
            let document = SummaryDocument(title: "Golden summary", sections: [
                SummarySection(
                    id: id(20),
                    heading: "Decisions",
                    blocks: [SummaryBlock(id: id(21), content: .paragraph(SummaryText("Keep all data")))]
                ),
            ])
            let json = try String(decoding: JSONEncoder().encode(document), as: UTF8.self)
            try SummaryContent(meetingId: id(3), title: document.title, document: json, createdAt: date).insert(db)
            try RecordingAudioSegmentRecord(
                id: id(22), recordingSessionId: id(4), source: .microphone, segmentIndex: 0, generationId: id(23), state: .ready,
                partialRelativePath: "golden.partial.caf", finalRelativePath: "golden.caf", sampleRate: 16000, channelCount: 1,
                sealedFrameCount: 1600, sessionStartOffsetSeconds: 0, sessionEndOffsetSeconds: 0.1,
                createdAt: date, updatedAt: date
            ).insert(db)
            let processing = RecordingProcessing(
                id: id(24), automatic: false, liveDraft: false, localeIdentifier: "ja_JP", method: .transcript,
                options: .manual, generationSettings: SummaryGenerationSettings(
                    modelID: nil, reasoningEffort: "medium", detailLevelInstruction: "", languageDisplayName: "日本語"
                ), workspaceSettings: nil, summaryMode: .local, sessionIDs: [id(4)], stage: .succeeded
            )
            let processingJSON = try String(decoding: JSONEncoder().encode(processing), as: UTF8.self)
            try db.execute(sql: "UPDATE recording_sessions SET processingJSON = ? WHERE id = ?", arguments: [processingJSON, id(4)])
            try seedFiles(in: db)
            if generation >= 54 { try seedDocument(in: db) }
            if generation >= 67 { try seedChat(in: db) }
            if generation >= 74 { try seedAgentAndArtifacts(in: db) }
        }

        private func seedFiles(in db: Database) throws {
            let id = ArchitectureGoldenFixture.id
            let date = ArchitectureGoldenFixture.date
            let bytes =
                try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII="))
            let source = ScreenshotRemoteReference(
                origin: "local",
                accountConnectionId: nil,
                fileId: id(6),
                contentHash: ScreenshotRemoteReference.digest(bytes)
            )
            let reference = try String(decoding: JSONEncoder().encode(source), as: UTF8.self)
            try MeetingScreenshotRecord(
                id: id(6),
                meetingId: id(3),
                sessionId: id(4),
                capturedAt: date,
                imageData: nil,
                mimeType: "image/png",
                ocrText: "Golden screenshot",
                caption: "Saved image",
                contentHash: source.contentHash,
                contentLength: bytes.count,
                localReference: reference
            ).insert(db)
            try db.execute(sql: "INSERT INTO file_migration_content(fileId, imageData) VALUES (?, ?)", arguments: [id(6), bytes])
        }

        private func seedDocument(in db: Database) throws {
            let date = ArchitectureGoldenFixture.date
            let fixture = try #require(Bundle.module.url(forResource: "documents", withExtension: "json", subdirectory: "Fixtures"))
            let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [String: Any])
            let checkpoint = try #require(json["checkpoint"] as? String)
            try DocumentRecord(
                id: ArchitectureGoldenFixture.id(7),
                workspaceId: ArchitectureGoldenFixture.workspaceID,
                meetingId: ArchitectureGoldenFixture.meetingID,
                checkpoint: checkpoint,
                createdAt: date,
                updatedAt: date
            ).insert(db)
            let update = try #require(json["lateUpdate"] as? String)
            var pending = DocumentUpdateRecord(documentId: ArchitectureGoldenFixture.id(7), payload: update, pending: true, createdAt: date)
            try pending.insert(db)
            try DocumentRecoveryRecord(
                id: ArchitectureGoldenFixture.id(25),
                documentId: ArchitectureGoldenFixture.id(7),
                blocksJSON: #"[{"id":"saved","type":"paragraph","text":"Unsaved edit"}]"#,
                reason: "concurrent_delete",
                pending: true,
                createdAt: date
            ).insert(db)
            try DocumentPrivateCopyRecord(
                id: ArchitectureGoldenFixture.id(26),
                workspaceId: ArchitectureGoldenFixture.workspaceID,
                meetingId: ArchitectureGoldenFixture.meetingID,
                checkpoint: checkpoint,
                text: "Private notes",
                createdAt: date,
                updatedAt: date
            ).insert(db)
            try DocumentLocalArchiveRecord(
                id: ArchitectureGoldenFixture.id(27),
                workspaceId: ArchitectureGoldenFixture.workspaceID,
                meetingId: ArchitectureGoldenFixture.meetingID,
                name: "Archived notes",
                payload: checkpoint,
                createdAt: date
            ).insert(db)

        }

        private func seedChat(in db: Database) throws {
            let id = ArchitectureGoldenFixture.id
            let date = ArchitectureGoldenFixture.date
            try db.execute(sql: """
            INSERT INTO chat_threads(id, accountID, title, createdAt, updatedAt) VALUES (?, 'local', 'Golden chat', ?, ?)
            """, arguments: [id(8).uuidString, date, date])
            try ChatItemRecord(
                id: id(9),
                threadID: id(8).uuidString,
                seq: 0,
                data: #"{"type":"message","role":"user","content":"Saved conversation"}"#,
                createdAt: date
            ).insert(db)
            try db.execute(sql: """
            INSERT INTO chat_runs(id, threadID, rootRunID, status, input, effort, approvalMethod, createdAt)
            VALUES (?, ?, ?, 'completed', 'Saved input', 'medium', 'default', ?)
            """, arguments: [id(30), id(8).uuidString, id(30), date])
            try db.execute(sql: """
            INSERT INTO agent_memories(id, accountID, target, content, createdBy, createdAt, updatedAt, position)
            VALUES (?, 'local', 'memory', 'Saved memory', 'user', ?, ?, 0)
            """, arguments: [id(10), date, date])
            try db.execute(sql: """
            INSERT INTO provider_accounts(id, kind, origin, clientID, createdAt, name)
            VALUES (?, 'databricks', 'https://golden.example.invalid', 'desktop', ?, 'Golden provider')
            """, arguments: [id(11), date])
        }

        private func seedAgentAndArtifacts(in db: Database) throws {
            let id = ArchitectureGoldenFixture.id
            let date = ArchitectureGoldenFixture.date
            try AgentRecord(
                id: "golden-agent",
                name: "Golden agent",
                directory: "golden",
                avatar: "mascot:default",
                color: "#4488ff",
                threadID: id(8).uuidString,
                createdAt: date,
                updatedAt: date
            ).insert(db)
            try AgentTimerRecord(
                id: "golden-timer",
                agentID: "golden-agent",
                name: "Daily",
                schedule: "0 9 * * *",
                note: "Saved timer",
                enabled: true,
                lastFiredAt: date,
                createdAt: date,
                updatedAt: date
            ).insert(db)
            try AgentTaskRecord(
                id: "golden-task",
                agentID: "golden-agent",
                title: "Saved task",
                instructions: "Keep history",
                threadID: nil,
                status: "done",
                createdAt: date,
                updatedAt: date
            ).insert(db)
            try AgentEventRecord(
                id: "golden-event",
                agentID: "golden-agent",
                note: "Saved event",
                occurredAt: date,
                taskID: "golden-task",
                createdAt: date
            ).insert(db)
            try db.execute(sql: """
            INSERT INTO agent_user_inbox(id, agentID, kind, status, taskID, title, body, createdAt, updatedAt)
            VALUES ('golden-inbox', 'golden-agent', 'report', 'open', 'golden-task', 'Saved report', 'Keep this report', ?, ?)
            """, arguments: [date, date])
            try MeetingCanvasRecord(
                meetingId: id(3),
                body: #"{"apiVersion":"canvas/v1","title":"Golden canvas","blocks":[]}"#,
                revision: 3,
                createdAt: date,
                updatedAt: date
            ).insert(db)
            try ArtifactRecord(
                id: id(16),
                workspaceId: id(1),
                kind: "slides",
                apiVersion: "slides/v1",
                title: "Golden slides",
                header: "{}",
                revision: 2,
                createdAt: date,
                updatedAt: date
            ).insert(db)
            try ArtifactPageRecord(
                id: id(17),
                artifactId: id(16),
                position: 0,
                body: #"{"title":"Saved slide","body":[{"type":"text","text":"Keep all data"}]}"#,
                revision: 1,
                updatedAt: date
            ).insert(db)
            try MeetingArtifactRecord(meetingId: id(3), artifactId: id(16), createdAt: date).insert(db)
        }

        private func finishAudioMetadata(in directory: URL) throws {
            let queue = try DatabaseQueue(path: directory.appending(path: "dahlia.sqlite").path, configuration: AppDatabaseManager.configuration())
            defer { try? queue.close() }
            let audio = directory.appending(path: "BatchAudio")
            let caf = try Data(contentsOf: audio.appending(path: "golden.caf"))
            let archive = try Data(contentsOf: audio.appending(path: "golden.m4a"))
            let manifest = RecordingArchiveManifest(sampleRate: 16000, frameCount: 1600, ranges: [
                .init(startFrame: 0, frameCount: 1600, sessionOffsetSeconds: 0, localeIdentifier: "ja_JP"),
            ])
            let prepared = try RecordingArchiveEncoder.Prepared(
                relativePath: "golden.m4a",
                size: Int64(archive.count),
                checksum: RecordingArchiveEncoder.checksum(audio.appending(path: "golden.m4a")),
                manifest: manifest
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let json = try String(decoding: encoder.encode(["microphone": prepared]), as: UTF8.self)
            try queue.write { db in
                try db.execute(
                    sql: "UPDATE recording_audio_segments SET byteCount = ? WHERE id = ?",
                    arguments: [caf.count, ArchitectureGoldenFixture.id(22)]
                )
                try RecordingArchiveRecord(
                    sessionId: ArchitectureGoldenFixture.id(14),
                    meetingId: ArchitectureGoldenFixture.id(13),
                    workspaceId: ArchitectureGoldenFixture.workspaceID,
                    preparedJSON: json,
                    state: "saved"
                ).insert(db)
            }
        }

        private func writeFileStore(to directory: URL) throws {
            let bytes =
                try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII="))
            let source = ScreenshotRemoteReference(
                origin: "local",
                accountConnectionId: nil,
                fileId: ArchitectureGoldenFixture.id(6),
                contentHash: ScreenshotRemoteReference.digest(bytes)
            )
            let store = try ScreenshotFileStore(directory: directory.appending(path: "FileStore"))
            try store.write(
                ScreenshotContent(data: bytes, mimeType: "image/png", variant: .original),
                source: source,
                required: true,
                recordAccess: false,
                now: ArchitectureGoldenFixture.date
            )
        }

        private func writeAudio(to directory: URL) throws {
            let audio = directory.appending(path: "BatchAudio")
            try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
            buffer.frameLength = 1600
            let channel = try #require(buffer.floatChannelData?[0])
            for index in 0 ..< 1600 {
                channel[index] = Float(sin(Double(index) * 0.1) * 0.1)
            }
            let file = try AVAudioFile(forWriting: audio.appending(path: "golden.caf"), settings: format.settings)
            try file.write(from: buffer)
            let archive = try AVAudioFile(forWriting: audio.appending(path: "golden.m4a"), settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32000,
            ])
            try archive.write(from: buffer)
        }

        private func writePreferencesAndAgentHome(to directory: URL) throws {
            let preferences: [String: Any] = [
                "llmSummaryLanguage": "en",
                "enabledCalendarSources.local": ["golden-calendar"],
                "singleAccountMigration.completed": true,
            ]
            try PropertyListSerialization.data(fromPropertyList: preferences, format: .xml, options: 0)
                .write(to: directory.appending(path: "UserDefaults.plist"))
            for (path, text) in [
                ("agents/golden/SOUL.md", "# Golden agent\nPreserve my notes.\n"),
                ("pi/auth.json", "{}\n"),
                ("pi/sessions/golden.jsonl", "{\"type\":\"session\",\"version\":3}\n"),
            ] {
                let url = directory.appending(path: ".dahlia/\(path)")
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: url)
            }
        }

        private func writeJSON(_ value: some Encodable, to url: URL) throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(value).write(to: url)
        }
    }
#endif

import DahliaAI
import DahliaRecordingWorkflow
import DahliaStorage
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing
    @testable import DahliaDomain
    @testable import DahliaUI

    @MainActor
    struct RecordingProcessingTests {
        private let testSettingsFixture: SettingsCatalogFixture
        private var testSettings: AppSettings { testSettingsFixture.settings }

        init() throws { testSettingsFixture = try SettingsCatalogFixture() }

        @Test(arguments: RecordingProcessingMethod.allCases)
        func recordingCapturesWorkspaceDefaultsAndRoutesSummaryByOwnership(method: RecordingProcessingMethod) throws {
            let appSettings = testSettings
            let previous = (
                appSettings.automaticTranscriptionLanguageDetectionEnabled,
                appSettings.appLanguageScope,
                appSettings.enabledLanguageIdentifiers
            )
            defer {
                appSettings.automaticTranscriptionLanguageDetectionEnabled = previous.0
                appSettings.appLanguageScope = previous.1
                appSettings.enabledLanguageIdentifiers = previous.2
            }
            appSettings.automaticTranscriptionLanguageDetectionEnabled = true
            appSettings.appLanguageScope = .selected
            appSettings.enabledLanguageIdentifiers = ["en", "fr"]
            var workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Capture", createdAt: .now, lastOpenedAt: .now)
            workspace.generationSettings.processing.location = method == .transcript ? .local : .remote
            workspace.generationSettings.processing.remote.workflow = method == .audio ? .combined : .transcribeThenSummarize
            workspace.generationSettings.outputLanguage = .en
            workspace.generationSettings.automaticProcessing = false
            let expected = AccountInferenceSettings(workspace: workspace, defaults: PreferencesAccess(defaults: testSettings.preferences.defaults))
                .generationSettings(outputLanguage: .en)
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.supportedLocales = [Locale(identifier: "en-US"), Locale(identifier: "fr-FR")]
            let processing = viewModel.processingSnapshot(
                workspace: workspace,
                plan: .init(finalMode: .batch, liveSubtitlesEnabled: false, liveTranscriptDraftEnabled: true),
                locale: Locale(identifier: "fr-FR")
            )
            workspace.generationSettings = WorkspaceGenerationSettings()
            var restored = try JSONDecoder().decode(RecordingProcessing.self, from: JSONEncoder().encode(processing))
            restored.prepareRetry()
            #expect(restored.method == .transcript)
            #expect(restored.summaryMode == .local)
            #expect(restored.workspaceSettings == expected)
            #expect(restored.generationSettings.workspacePreferences == expected)
            #expect(!restored.automatic && restored.liveDraft)
            #expect(restored.localeIdentifier == "fr-FR")
            #expect(restored.automaticLanguageDetection == true)
            #expect(restored.automaticLanguageCandidates?.identifierSet == ["en", "fr"])
        }

        /// Fixed JSON using the released v0.24.2 Codable field and enum shapes.
        nonisolated static let releasedProcessingJSON = #"""
        {"id":"019d4a01-0000-7000-8000-000000000001","automatic":true,"liveDraft":false,
         "localeIdentifier":"ja-JP","method":"audio","summaryMode":"remote","stage":"uploading","sessionIDs":[],
         "options":{"exportOptions":{"exportsToWorkspace":false,"exportsToGoogleDocs":false}},
         "generationSettings":{"modelID":"saved-model","reasoningEffort":"high","detailLevelInstruction":"Detailed",
           "languageDisplayName":"日本語","runtimeProvider":{"chatGPTSubscription":{}},
           "accountConnectionID":"019d4a01-0000-7000-8000-000000000002"},
         "workspaceSettings":{"processing":{"location":"remote","remote":{"workflow":"combined","summaryModel":"gemini"}},
           "local":{"model":"saved-model","reasoningEffort":"high"}},
         "serverRequest":{"id":"019d4a01-0000-7000-8000-000000000001","input":{"type":"recording","recordings":[]},
           "model":"gemini","detailLevel":"max","summaryLanguage":"ja","reasoningEffort":"high"}}
        """#

        @Test(arguments: ["audio", "cloudTranscription", "transcript"])
        func decodesReleasedProcessingJSON(method: String) throws {
            let json = Self.releasedProcessingJSON.replacingOccurrences(of: #""method":"audio""#, with: "\"method\":\"\(method)\"")
            let processing = try JSONDecoder().decode(RecordingProcessing.self, from: Data(json.utf8))
            #expect(processing.method.rawValue == method)
            #expect(processing.summaryMode == .remote)
            #expect(processing.workspaceSettings?.processing.location == .remote)
            #expect(processing.generationSettings.modelID == "saved-model")
        }

        @Test
        func workspaceSettingsRemainFrozenAfterReload() throws {
            var settings = WorkspaceGenerationSettings()
            settings.processing.location = .remote
            settings.processing.remote.summaryModel = "saved"
            let processing = Self.processing(workspaceSettings: settings)
            let restored = try JSONDecoder().decode(RecordingProcessing.self, from: JSONEncoder().encode(processing))
            #expect(restored.workspaceSettings == settings)
        }

        @Test(arguments: [false, true])
        func priorCancellationAllowsNewWorkButNewCancellationRejectsInFlightWork(cancelDuringWork: Bool) async throws {
            let fixture = try BatchAudioTestFixture(name: "PriorCancellation", endedAt: .now)
            defer { fixture.removeFiles() }
            let priorID = UUID.v7()
            var prior = Self.processing()
            prior.stage = cancelDuringWork ? .transcribing : .cancelled
            let initial = prior
            try await fixture.database.dbQueue.write { db in
                var session = fixture.session
                session.id = priorID
                try session.insert(db)
                try initial.save(sessionID: priorID, in: db)
            }
            let expected = try await fixture.database.dbQueue.read { db in try RecordingSessionRecord.fetchAll(db) }
            prior.stage = .cancelled
            let cancelled = prior
            try await fixture.database.dbQueue.write { db in try cancelled.save(sessionID: priorID, in: db) }
            let complete = {
                try BatchTranscriptionPersistence.complete(
                    sessionId: fixture.session.id, meetingId: fixture.meeting.id, records: [], completedAt: .now,
                    dbQueue: fixture.database.dbQueue, replacingMeeting: true, expectedSessions: expected
                )
            }
            if cancelDuringWork { #expect(throws: CancellationError.self) { try complete() } } else { try complete() }
        }

        @Test
        func migrationPreservesExistingRecording() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v41_vaultAISettingsBackfill")
            let workspaceID = UUID.v7(), meetingID = UUID.v7(), sessionID = UUID.v7()
            try queue.write { db in
                try db.execute(
                    sql: "INSERT INTO vaults(id, path, name, createdAt, lastOpenedAt) VALUES (?, '/tmp/existing', 'Existing', ?, ?)",
                    arguments: [workspaceID, Date.now, Date.now]
                )
                try db.execute(
                    sql: "INSERT INTO meetings(id, vaultId, name, status, duration, createdAt, updatedAt) VALUES (?, ?, 'Existing', 'READY', 0, ?, ?)",
                    arguments: [meetingID, workspaceID, Date.now, Date.now]
                )
                try db.execute(sql: """
                INSERT INTO recording_sessions(id, meetingId, startedAt, endedAt, offsetSeconds, createdAt, updatedAt, transcriptionMode,
                    batchLastError, batchAttemptCount) VALUES (?, ?, ?, ?, 0, ?, ?, 'batch', 'interrupted', 2)
                """, arguments: [sessionID, meetingID, Date.now, Date.now, Date.now, Date.now])
            }
            try AppDatabaseManager.migrator.migrate(queue)
            try queue.read { db in
                let session = try #require(try RecordingSessionRecord.fetchOne(db, key: sessionID))
                #expect(session.meetingId == meetingID)
                #expect(session.batchLastError == "interrupted")
                #expect(session.batchAttemptCount == 2)
                #expect(session.processingJSON == nil)
                #expect(try MeetingRecord.fetchOne(db, key: meetingID)?.name == "Existing")
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
            }
        }

        @Test(arguments: RecordingProcessingMethod.allCases, [false, true])
        func settingsAndStageSurviveReload(method: RecordingProcessingMethod, automatic: Bool) throws {
            let fixture = try BatchAudioTestFixture(name: "ProcessingSnapshot", endedAt: .now)
            defer { fixture.removeFiles() }
            var processing = Self.processing(method: method, automatic: automatic)
            processing.stage = .generating
            processing.sessionIDs = [fixture.session.id]
            try fixture.database.dbQueue.write { db in try processing.save(sessionID: fixture.session.id, in: db) }
            let saved = try #require(fixture.database.dbQueue.read { db in try RecordingProcessing.load(sessionID: fixture.session.id, in: db) })
            #expect(saved.id == processing.id)
            #expect(saved.method == method)
            #expect(saved.automatic == automatic)
            #expect(saved.stage == .generating)
            #expect(saved.generationSettings == processing.generationSettings)
            #expect(saved.options.detailLevel == .max)
        }

        @Test
        func cancellationRejectsDelayedTranscriptAndSummaryWithoutDeletingAudioOrOldText() async throws {
            let fixture = try BatchAudioTestFixture(name: "ProcessingCancellation", endedAt: .now)
            defer { fixture.removeFiles() }
            try await fixture.recordMicrophoneAudio()
            let prior = TranscriptInfo(id: .v7(), startedAt: fixture.now, endedAt: .now, metadata: nil)
            var processing = Self.processing()
            processing.stage = .cancelled
            let cancelled = processing
            try await fixture.database.dbQueue.write { db in
                try cancelled.save(sessionID: fixture.session.id, in: db)
                try TranscriptRecord(meetingId: fixture.meeting.id, info: prior).insert(db)
                try TranscriptContent(
                    from: TranscriptSegment(startTime: fixture.now, text: "retained first draft", isConfirmed: true),
                    meetingId: fixture.meeting.id,
                    defaultSessionId: fixture.session.id
                ).insert(db)
            }
            #expect(throws: CancellationError.self) {
                try BatchTranscriptionPersistence.complete(
                    sessionId: fixture.session.id,
                    meetingId: fixture.meeting.id,
                    records: [],
                    completedAt: .now,
                    dbQueue: fixture.database.dbQueue
                )
            }
            let expected = SummaryGenerationExpectation(
                summaryDocument: nil,
                transcriptID: prior.id,
                recordingSessionID: fixture.session.id,
                jobID: processing.id
            )
            #expect(throws: CancellationError.self) {
                try fixture.database.dbQueue.read { db in try expected.validate(meetingID: fixture.meeting.id, in: db) }
            }
            try await fixture.database.dbQueue.read { db in
                let texts = try TranscriptSegmentBodyRecord.fetchAll(db).map(\.text)
                let audioCount = try RecordingAudioSegmentRecord.filter(Column("recordingSessionId") == fixture.session.id).fetchCount(db)
                let session = try RecordingSessionRecord.fetchOne(db, key: fixture.session.id)
                #expect(texts == ["retained first draft"])
                #expect(audioCount > 0)
                #expect(session?.batchDiscardedAt == nil)
            }
        }

        @Test
        func summarySaveRejectsEditsAndCommitsItsProcessingCheckpointAtomically() throws {
            let fixture = try BatchAudioTestFixture(name: "ProcessingSummary", endedAt: .now)
            defer { fixture.removeFiles() }
            let processing = Self.processing()
            try fixture.database.dbQueue.write { db in try processing.save(sessionID: fixture.session.id, in: db) }
            let expected = SummaryGenerationExpectation(
                summaryDocument: nil,
                transcriptID: nil,
                recordingSessionID: fixture.session.id,
                jobID: processing.id
            )
            let repository = fixture.database.dbQueue
            try MeetingWriteStore(database: repository).applyGeneratedSummary(
                toMeetingId: fixture.meeting.id,
                document: SummaryDocument(title: "Saved", sections: []),
                tags: [],
                expectation: expected
            )
            #expect(try fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)?.stage
            } == .saving)
            #expect(throws: TextContentError.changed) {
                try MeetingWriteStore(database: repository).applyGeneratedSummary(
                    toMeetingId: fixture.meeting.id,
                    document: SummaryDocument(title: "Late", sections: []),
                    tags: [],
                    expectation: expected
                )
            }
            #expect(try fixture.database.dbQueue.read { db in
                try SummaryBodyRecord.fetchOne(db, key: fixture.meeting.id)?.document.contains("Saved")
            } == true)
        }

        @Test(arguments: RecordingProcessingMethod.allCases, [false, true])
        func retranscriptionSupersedesPreviousProcessingAndHonorsOptionalSummary(
            method: RecordingProcessingMethod,
            generatesSummary: Bool
        ) async throws {
            let fixture = try BatchAudioTestFixture(name: "FreshRetranscription", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            try await fixture.recordMicrophoneAudio()
            var old = Self.processing(method: method)
            old.stage = .cancelled
            let previous = old
            try await fixture.database.dbQueue.write { db in try previous.save(sessionID: fixture.session.id, in: db) }
            let staleSessions = try await fixture.database.dbQueue.read { db in try RecordingSessionRecord.fetchAll(db) }
            var fresh = Self.processing()
            fresh.stage = .transcribing
            _ = try await BatchTranscriptionConfirmationService.confirmRetranscription(
                sessionIds: [fixture.session.id], processing: generatesSummary ? fresh : nil,
                processingSessionID: fixture.session.id, languageSelection: .manual(localeIdentifier: "en_US"),
                automaticLanguageCandidates: nil, dbQueue: fixture.database.dbQueue
            )
            let saved = try await fixture.database.dbQueue.read { db in try RecordingProcessing.load(sessionID: fixture.session.id, in: db) }
            #expect(saved?.id == (generatesSummary ? fresh.id : nil))
            #expect(saved?.summaryExpectation == nil)
            #expect(saved?.generatedSummary == nil)
            #expect(throws: CancellationError.self) {
                try BatchTranscriptionPersistence.complete(
                    sessionId: fixture.session.id, meetingId: fixture.meeting.id, records: [], completedAt: .now,
                    dbQueue: fixture.database.dbQueue, expectedSessions: staleSessions
                )
            }
            let current = try await fixture.database.dbQueue.read { db in try RecordingSessionRecord.fetchAll(db) }
            try BatchTranscriptionPersistence.complete(
                sessionId: fixture.session.id, meetingId: fixture.meeting.id, records: [], completedAt: .now,
                dbQueue: fixture.database.dbQueue, replacingMeeting: true, expectedSessions: current
            )
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingSessionRecord.fetchOne(db, key: fixture.session.id)?.isBatchRetranscriptionPending
            } == false)
            _ = try await BatchTranscriptionConfirmationService.confirmRetranscription(
                sessionIds: [fixture.session.id], processing: generatesSummary ? fresh : nil,
                processingSessionID: fixture.session.id, languageSelection: .manual(localeIdentifier: "en_US"),
                automaticLanguageCandidates: nil, dbQueue: fixture.database.dbQueue
            )
            _ = try await BatchTranscriptionConfirmationService.cancelRetranscription(
                sessionIds: [fixture.session.id], dbQueue: fixture.database.dbQueue
            )
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)
            } == nil)
        }

        @Test
        func retryIdentityRejectsThePreviousTranscriptionWithoutRejectingStageUpdates() async throws {
            let fixture = try BatchAudioTestFixture(name: "RetryIdentity", endedAt: .now)
            defer { fixture.removeFiles() }
            let original = Self.processing()
            try await fixture.database.dbQueue.write { db in try original.save(sessionID: fixture.session.id, in: db) }
            let stale = try await fixture.database.dbQueue.read { db in try RecordingSessionRecord.fetchAll(db) }
            var retry = original
            retry.id = .v7()
            let accepted = retry
            try await fixture.database.dbQueue.write { db in try accepted.save(sessionID: fixture.session.id, in: db) }
            #expect(throws: CancellationError.self) {
                try BatchTranscriptionPersistence.complete(
                    sessionId: fixture.session.id, meetingId: fixture.meeting.id, records: [], completedAt: .now,
                    dbQueue: fixture.database.dbQueue, expectedSessions: stale
                )
            }
            let current = try await fixture.database.dbQueue.read { db in try RecordingSessionRecord.fetchAll(db) }
            retry.stage = .transcribing
            let running = retry
            try await fixture.database.dbQueue.write { db in try running.save(sessionID: fixture.session.id, in: db) }
            try BatchTranscriptionPersistence.complete(
                sessionId: fixture.session.id, meetingId: fixture.meeting.id, records: [], completedAt: .now,
                dbQueue: fixture.database.dbQueue, expectedSessions: current
            )
        }

        @Test(arguments: [false, true])
        func domainSummaryCommitPreservesCapturedAndUnknownProcessingFields(cancelled: Bool) async throws {
            let fixture = try BatchAudioTestFixture(name: "SummaryDomainCommit", endedAt: .now)
            defer { fixture.removeFiles() }
            var processing = Self.processing()
            processing.stage = cancelled ? .cancelled : .failed
            processing.error = "Previous attempt"
            processing.failureDismissed = true
            let captured = processing
            try await fixture.database.dbQueue.write { db in
                try captured.save(sessionID: fixture.session.id, in: db)
                try db.execute(
                    sql: "UPDATE recording_sessions SET processingJSON = json_set(processingJSON, '$.futureSettings', json(?)) WHERE id = ?",
                    arguments: [#"{"keep":[1,2,3]}"#, fixture.session.id]
                )
            }
            let expected = SummaryGenerationExpectation(
                summaryDocument: nil, transcriptID: nil,
                recordingSessionID: fixture.session.id, jobID: captured.id
            )
            let store = MeetingWriteStore(database: fixture.database.dbQueue)
            let operation = Task.detached {
                try store.applyGeneratedSummary(
                    toMeetingId: fixture.meeting.id,
                    document: SummaryDocument(title: "Committed", sections: []),
                    tags: ["one", "one"], expectation: expected
                )
            }
            if cancelled {
                await #expect(throws: CancellationError.self) { try await operation.value }
            } else {
                try await operation.value
            }
            try await fixture.database.dbQueue.read { db in
                let restored = try #require(try RecordingProcessing.load(sessionID: fixture.session.id, in: db))
                #expect(restored.id == captured.id)
                #expect(restored.generationSettings == captured.generationSettings)
                #expect(restored.options == captured.options)
                #expect(restored.stage == (cancelled ? .cancelled : .saving))
                #expect(restored.error == (cancelled ? captured.error : nil))
                #expect(restored.summaryApplied == (cancelled ? nil : true))
                #expect(restored.failureDismissed == (cancelled ? true : nil))
                #expect(try String.fetchOne(
                    db, sql: "SELECT json_extract(processingJSON, '$.futureSettings') FROM recording_sessions WHERE id = ?",
                    arguments: [fixture.session.id]
                ) == #"{"keep":[1,2,3]}"#)
                #expect(try SummaryRecord.fetchCount(db) == (cancelled ? 0 : 1))
                #expect(try TagRecord.fetchCount(db) == (cancelled ? 0 : 1))
            }
        }

        private static func processing(
            method: RecordingProcessingMethod = .transcript,
            automatic: Bool = true,
            workspaceSettings: WorkspaceGenerationSettings? = nil
        ) -> RecordingProcessing {
            .init(
                id: .v7(),
                automatic: automatic,
                liveDraft: false,
                localeIdentifier: "ja_JP",
                method: method,
                options: .init(exportOptions: .manual, detailLevel: .max),
                generationSettings: .init(
                    modelID: "saved-model",
                    reasoningEffort: "low",
                    detailLevelInstruction: SummaryDetailLevel.max.instruction,
                    languageDisplayName: "English"
                ),
                workspaceSettings: workspaceSettings
            )
        }
    }
#endif

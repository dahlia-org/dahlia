import DahliaAI
import DahliaCapture
import DahliaFoundation
import DahliaRecordingWorkflow
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct BatchTranscriptionStallPersistenceTests {
        @Test
        func startupMarksConfirmedWorkInterruptedWithoutStartingSpeech() async throws {
            let batch = try BatchAudioTestFixture(
                name: "startup-manual-resume",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            _ = try await BatchTranscriptionConfirmationService.confirm(
                sessionId: batch.session.id,
                languageSelection: .manual(localeIdentifier: "ja_JP"),
                automaticLanguageCandidates: nil,
                dbQueue: batch.database.dbQueue
            )
            let retryProbe = BatchRecognitionCallProbe()
            let coordinator = BatchTranscriptionCoordinator(
                persistence: BatchTranscriptionPersistenceStore(database: batch.database.dbQueue),
                managedRootURL: batch.managedRootURL,
                speechRecognizer: CountingBatchSpeechRecognizer(probe: retryProbe),
                supportedLocalesProvider: { testSupportedSpeechLocales },
                onStateChange: { _ in }
            )

            try await coordinator.recoverAndEnqueue()

            let session = try await batch.database.dbQueue.read { db in
                try #require(try RecordingSessionRecord.fetchOne(db, key: batch.session.id))
            }
            #expect(await retryProbe.callCount == 0)
            #expect(session.batchFailureKind == .transcriptionInterrupted)
            #expect(BatchTranscriptionState.derive(from: session) == .interrupted(
                sessionId: batch.session.id,
                isRetranscription: false
            ))
        }

        @Test
        func shutdownCancelsRecognitionAndPersistsManualResumeState() async throws {
            let batch = try BatchAudioTestFixture(
                name: "shutdown-manual-resume",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            try await batch.database.dbQueue.write { db in
                guard var session = try RecordingSessionRecord.fetchOne(db, key: batch.session.id) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                session.batchSelectedLocaleIdentifier = "ja_JP"
                try session.update(db)
            }
            let recognizer = ShutdownSpeechRecognizer()
            let coordinator = BatchTranscriptionCoordinator(
                persistence: BatchTranscriptionPersistenceStore(database: batch.database.dbQueue),
                managedRootURL: batch.managedRootURL,
                speechRecognizer: recognizer,
                supportedLocalesProvider: { testSupportedSpeechLocales },
                onStateChange: { _ in }
            )
            await coordinator.enqueue(sessionId: batch.session.id)
            #expect(await pollUntil { await recognizer.didStart })

            try await coordinator.shutdown()

            let session = try await batch.database.dbQueue.read { db in
                try #require(try RecordingSessionRecord.fetchOne(db, key: batch.session.id))
            }
            #expect(session.batchFailureKind == .transcriptionInterrupted)
            #expect(BatchTranscriptionState.derive(from: session) == .interrupted(
                sessionId: batch.session.id,
                isRetranscription: false
            ))
        }

        @Test
        func terminationIsRejectedUntilBatchInterruptionPersists() async throws {
            let batch = try BatchAudioTestFixture(
                name: "shutdown-persistence-retry",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            try await batch.database.dbQueue.write { db in
                guard var session = try RecordingSessionRecord.fetchOne(db, key: batch.session.id) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                session.batchSelectedLocaleIdentifier = "ja_JP"
                try session.update(db)
            }
            let recognizer = ShutdownSpeechRecognizer()
            let coordinator = BatchTranscriptionCoordinator(
                persistence: BatchTranscriptionPersistenceStore(database: batch.database.dbQueue),
                managedRootURL: batch.managedRootURL,
                speechRecognizer: recognizer,
                supportedLocalesProvider: { testSupportedSpeechLocales },
                onStateChange: { _ in }
            )
            await coordinator.enqueue(sessionId: batch.session.id)
            #expect(await pollUntil { await recognizer.didStart })
            try await batch.database.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_batch_interruption_persistence
                BEFORE UPDATE OF batchLastError ON recording_sessions
                BEGIN
                    SELECT RAISE(ABORT, 'forced interruption persistence failure');
                END
                """)
            }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.setBatchTranscriptionCoordinatorForTesting(coordinator)

            #expect(await viewModel.prepareForTermination() != nil)

            try await batch.database.dbQueue.write { db in
                try db.execute(sql: "DROP TRIGGER fail_batch_interruption_persistence")
            }
            await coordinator.enqueue(sessionId: batch.session.id)
            #expect(await pollUntil { await recognizer.startCount == 2 })
            #expect(await viewModel.prepareForTermination() == nil)
            let session = try await batch.database.dbQueue.read { db in
                try #require(try RecordingSessionRecord.fetchOne(db, key: batch.session.id))
            }
            #expect(session.batchFailureKind == .transcriptionInterrupted)
        }

        @Test
        func confirmationFinishingAfterShutdownDoesNotStartSpeech() async throws {
            let batch = try BatchAudioTestFixture(
                name: "shutdown-during-confirmation",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            let recognitionProbe = BatchRecognitionCallProbe()
            let confirmationGate = BatchConfirmationGate()
            let coordinator = BatchTranscriptionCoordinator(
                persistence: BatchTranscriptionPersistenceStore(database: batch.database.dbQueue),
                managedRootURL: batch.managedRootURL,
                speechRecognizer: CountingBatchSpeechRecognizer(probe: recognitionProbe),
                supportedLocalesProvider: { testSupportedSpeechLocales },
                onStateChange: { _ in }
            )
            let confirmationTask = Task {
                try await coordinator.confirmAndEnqueue(
                    sessionId: batch.session.id,
                    languageSelection: .manual(localeIdentifier: "ja_JP"),
                    automaticLanguageCandidates: nil,
                    onConfirmed: { _ in await confirmationGate.wait() }
                )
            }
            #expect(await pollUntil { await confirmationGate.isWaiting })

            let shutdownTask = Task {
                try await coordinator.shutdown()
            }
            #expect(await pollUntil { await coordinator.isWaitingForConfirmationDrainForTesting() })
            await confirmationGate.release()
            try await confirmationTask.value
            try await shutdownTask.value

            let session = try await batch.database.dbQueue.read { db in
                try #require(try RecordingSessionRecord.fetchOne(db, key: batch.session.id))
            }
            #expect(await recognitionProbe.callCount == 0)
            #expect(session.batchFailureKind == .transcriptionInterrupted)
            #expect(BatchTranscriptionState.derive(from: session) == .interrupted(
                sessionId: batch.session.id,
                isRetranscription: false
            ))
        }

        @Test
        func stalledRecognitionPersistsManualFailureAndKeepsReadyAudio() async throws {
            let batch = try BatchAudioTestFixture(
                name: "stalled-recognition",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            try await batch.database.dbQueue.write { db in
                guard var session = try RecordingSessionRecord.fetchOne(db, key: batch.session.id) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                session.batchSelectedLocaleIdentifier = "ja_JP"
                try session.update(db)
            }
            let coordinator = BatchTranscriptionCoordinator(
                persistence: BatchTranscriptionPersistenceStore(database: batch.database.dbQueue),
                managedRootURL: batch.managedRootURL,
                speechRecognizer: StalledBatchSpeechRecognizer(),
                supportedLocalesProvider: { testSupportedSpeechLocales },
                onStateChange: { _ in }
            )

            await coordinator.enqueue(sessionId: batch.session.id)
            #expect(await pollUntil {
                (try? batch.database.dbQueue.read { db in
                    try RecordingSessionRecord.fetchOne(db, key: batch.session.id)?.batchFailureKind == .transcriptionStalled
                }) == true
            })

            let result = try await batch.database.dbQueue.read { db in
                let session = try #require(try RecordingSessionRecord.fetchOne(db, key: batch.session.id))
                let segment = try #require(try RecordingAudioSegmentRecord.fetchOne(db))
                return (session, segment)
            }
            #expect(result.0.batchLastError == L10n.batchAnalysisStalled(minutes: 1))
            #expect(result.0.batchFailureKind == .transcriptionStalled)
            #expect(result.1.state == .ready)
            #expect(result.1.purgedAt == nil)
            #expect(FileManager.default.fileExists(
                atPath: batch.managedRootURL.appending(path: result.1.finalRelativePath).path
            ))

            let retryProbe = BatchRecognitionCallProbe()
            let recoveryCoordinator = BatchTranscriptionCoordinator(
                persistence: BatchTranscriptionPersistenceStore(database: batch.database.dbQueue),
                managedRootURL: batch.managedRootURL,
                speechRecognizer: CountingBatchSpeechRecognizer(probe: retryProbe),
                supportedLocalesProvider: { testSupportedSpeechLocales },
                onStateChange: { _ in }
            )
            try await recoveryCoordinator.recoverAndEnqueue()
            #expect(await retryProbe.callCount == 0)
        }
    }

    private struct StalledBatchSpeechRecognizer: BatchSpeechRecognizing {
        func recognize(audioURL _: URL, locale _: Locale) throws -> [BatchSpeechRecognition] {
            throw BatchSpeechTranscriberError.analysisStalled(minutes: 1)
        }

        func recognize(audioSlices _: [BatchSpeechAudioSlice], locale _: Locale) throws -> [BatchSpeechRecognition] {
            throw BatchSpeechTranscriberError.analysisStalled(minutes: 1)
        }
    }

    private actor BatchRecognitionCallProbe {
        private(set) var callCount = 0

        func recordCall() {
            callCount += 1
        }
    }

    private actor BatchConfirmationGate {
        private var continuation: CheckedContinuation<Void, Never>?
        private(set) var isWaiting = false

        func wait() async {
            isWaiting = true
            await withCheckedContinuation { continuation in
                self.continuation = continuation
            }
        }

        func release() {
            continuation?.resume()
            continuation = nil
            isWaiting = false
        }
    }

    private actor ShutdownSpeechRecognizer: BatchSpeechRecognizing {
        private var continuation: CheckedContinuation<[BatchSpeechRecognition], Error>?
        private(set) var startCount = 0
        var didStart: Bool { startCount > 0 }

        func recognize(audioURL _: URL, locale _: Locale) async throws -> [BatchSpeechRecognition] {
            try await suspendUntilCancelled()
        }

        func recognize(audioSlices _: [BatchSpeechAudioSlice], locale _: Locale) async throws -> [BatchSpeechRecognition] {
            try await suspendUntilCancelled()
        }

        private func suspendUntilCancelled() async throws -> [BatchSpeechRecognition] {
            startCount += 1
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        self.continuation = continuation
                    }
                }
            } onCancel: {
                Task { await self.cancel() }
            }
        }

        private func cancel() {
            continuation?.resume(throwing: CancellationError())
            continuation = nil
        }
    }

    private struct CountingBatchSpeechRecognizer: BatchSpeechRecognizing {
        let probe: BatchRecognitionCallProbe

        func recognize(audioURL _: URL, locale _: Locale) async -> [BatchSpeechRecognition] {
            await probe.recordCall()
            return []
        }

        func recognize(audioSlices _: [BatchSpeechAudioSlice], locale _: Locale) async -> [BatchSpeechRecognition] {
            await probe.recordCall()
            return []
        }
    }
#endif

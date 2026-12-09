@preconcurrency import AVFoundation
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
    @Suite(.serialized)
    struct CaptionViewModelBatchUpdateTests {
        private let testSettingsFixture: SettingsCatalogFixture
        private var testSettings: AppSettings { testSettingsFixture.settings }

        init() throws { testSettingsFixture = try SettingsCatalogFixture() }

        private struct Fixture {
            let batch: BatchAudioTestFixture
            let recordingMeeting: MeetingRecord
            let recordingSegment: TranscriptContent
            let visibleSegment: TranscriptContent
        }

        @Test
        func completedBatchUpdateReplacesAwaitingConfirmationState() async throws {
            let prepared = try makeFixture(name: "completed-replaces-queued")
            let batch = prepared.batch
            defer { batch.removeFiles() }

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.details.loadMeeting(
                batch.meeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )

            #expect(await waitUntil {
                viewModel.batch.batchTranscriptionState == .awaitingConfirmation(sessionId: batch.session.id)
            })

            _ = try completeBatchSessionAndInsertSegment(batch: batch)
            await viewModel.batch.handleBatchTranscriptionUpdate(
                BatchTranscriptionUpdate(
                    meetingId: batch.meeting.id,
                    state: .completed(sessionId: batch.session.id)
                )
            )

            #expect(viewModel.batch.batchTranscriptionState == nil)
        }

        @Test
        func offscreenBatchUpdatesSignalProjectionChangesWithoutSignalingProgress() async {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let meetingId = UUID()
            let sessionId = UUID()
            let initialToken = viewModel.batch.offscreenBatchTranscriptionChangeToken

            await viewModel.batch.handleBatchTranscriptionUpdate(
                BatchTranscriptionUpdate(
                    meetingId: meetingId,
                    state: .running(sessionId: sessionId)
                )
            )
            #expect(viewModel.batch.offscreenBatchTranscriptionChangeToken == initialToken &+ 1)

            await viewModel.batch.handleBatchTranscriptionUpdate(
                BatchTranscriptionUpdate(
                    meetingId: meetingId,
                    state: .running(
                        sessionId: sessionId,
                        progress: BatchTranscriptionProgress(completedFileCount: 1, totalFileCount: 2)
                    )
                )
            )
            #expect(viewModel.batch.offscreenBatchTranscriptionChangeToken == initialToken &+ 1)

            await viewModel.batch.handleBatchTranscriptionUpdate(
                BatchTranscriptionUpdate(
                    meetingId: meetingId,
                    state: .completed(sessionId: sessionId)
                )
            )
            #expect(viewModel.batch.offscreenBatchTranscriptionChangeToken == initialToken &+ 2)
        }

        @Test
        func completedBatchReloadsVisibleMeetingWhileAnotherMeetingIsRecording() async throws {
            let prepared = try makeFixture(name: "visible-batch")
            let batch = prepared.batch
            defer { batch.removeFiles() }

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.details.loadMeeting(
                prepared.recordingMeeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )
            #expect(await waitUntil {
                viewModel.details.store.segments.contains(where: { $0.id == prepared.recordingSegment.id })
            })

            viewModel.isListening = true
            viewModel.details.loadMeeting(
                batch.meeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )
            #expect(await waitUntil {
                viewModel.details.store.segments.contains(where: { $0.id == prepared.visibleSegment.id })
            })
            #expect(viewModel.recordingMeetingId == prepared.recordingMeeting.id)
            #expect(viewModel.isViewingOtherWhileRecording)

            let completedSegment = try completeBatchSessionAndInsertSegment(batch: batch)
            await viewModel.batch.handleBatchTranscriptionUpdate(
                BatchTranscriptionUpdate(
                    meetingId: batch.meeting.id,
                    state: .completed(sessionId: batch.session.id)
                )
            )

            #expect(viewModel.details.store.segments.contains(where: { $0.id == completedSegment.id }))
            #expect(viewModel.details.currentMeetingId == batch.meeting.id)
            #expect(viewModel.recordingMeetingId == prepared.recordingMeeting.id)
        }

        @Test
        // This regression test exercises the complete failed-batch recovery lifecycle.

        func discardingFailedBatchCancelsPendingSummaryGeneration() async throws {
            let previouslyGeneratesSummary = testSettings.generateSummaryAfterBatchTranscription
            testSettings.generateSummaryAfterBatchTranscription = true
            defer { testSettings.generateSummaryAfterBatchTranscription = previouslyGeneratesSummary }

            let batch = try BatchAudioTestFixture(
                name: "discard-cancels-summary",
                meetingStatus: .ready,
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            let recorder = try BatchAudioRecordingSession(
                metadata: RecordingAudioMetadataStore(database: batch.database.dbQueue),
                managedRootURL: batch.managedRootURL,
                meetingId: batch.meeting.id,
                recordingSessionId: batch.session.id,
                recordingStartTime: batch.now,
                sampleRate: 16000,
                configuration: RecordingAudioStore.Configuration(
                    targetSegmentDuration: .seconds(60),
                    maximumFinalizingSegmentCountPerSource: 2,
                    maximumActiveSegmentDuration: .seconds(600),
                    maximumActiveSegmentByteCount: 64 * 1024 * 1024,
                    minimumAvailableCapacity: 0,
                    capacityCheckInterval: .seconds(5)
                )
            )
            let writer = try await recorder.beginRange(
                source: .microphone,
                locale: Locale(identifier: "ja_JP"),
                at: batch.now
            )
            let buffer = try #require(
                AVAudioPCMBuffer(pcmFormat: recorder.targetFormat, frameCapacity: 160)
            )
            buffer.frameLength = 160
            writer.appendBuffer(buffer)
            try await recorder.finish()
            let audioSegment = try await batch.database.dbQueue.read { db in
                try #require(try RecordingAudioSegmentRecord.fetchOne(db))
            }
            let finalURL = batch.managedRootURL.appending(path: audioSegment.finalRelativePath)
            var damagedBytes = try Data(contentsOf: finalURL)
            damagedBytes[damagedBytes.index(before: damagedBytes.endIndex)] ^= 0x01
            try damagedBytes.write(to: finalURL)
            let existingSegment = TranscriptContent(
                id: .v7(),
                meetingId: batch.meeting.id,
                startTime: batch.now,
                endTime: nil,
                text: "Existing transcript",
                translatedText: nil,
                isConfirmed: true,
                audioSource: "mic"
            )
            try await batch.database.dbQueue.write { db in
                try existingSegment.insert(db)
            }

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.batch.configureBatchTranscription(
                dbQueue: batch.database.dbQueue,
                managedRootURL: batch.managedRootURL,
                recoverExistingSessions: false
            )
            viewModel.details.loadMeeting(
                batch.meeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )
            #expect(await waitUntil {
                viewModel.batch.batchTranscriptionState == .awaitingConfirmation(sessionId: batch.session.id)
            })

            viewModel.batch.pendingBatchTranscriptionConfirmation = BatchTranscriptionConfirmation(
                sessionId: batch.session.id,
                meetingId: batch.meeting.id,
                suggestedLocaleIdentifier: "ja_JP"
            )
            viewModel.batch.confirmBatchTranscription(
                languageSelection: .manual(localeIdentifier: "ja_JP"),
                generatesSummary: false,
                summaryGenerationOptions: .manual
            )
            #expect(await waitUntil {
                if case .failed = viewModel.batch.batchTranscriptionState {
                    true
                } else {
                    false
                }
            })

            viewModel.batch.discardFailedBatchTranscription()
            #expect(await waitUntil { viewModel.batch.batchTranscriptionState == nil })

            viewModel.details.loadMeeting(
                batch.meeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )
            #expect(await waitUntil {
                viewModel.details.store.segments.contains(where: { $0.id == existingSegment.id })
            })
            #expect(!viewModel.summaries.requestShowSummaryTab)
        }

        private func makeFixture(name: String) throws -> Fixture {
            let batch = try BatchAudioTestFixture(
                name: name,
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            let recordingMeeting = MeetingRecord(
                id: .v7(),
                workspaceId: batch.meeting.workspaceId,
                projectId: nil,
                name: "active-recording",
                createdAt: batch.now.addingTimeInterval(-60),
                updatedAt: batch.now.addingTimeInterval(-60)
            )
            let recordingSegment = TranscriptContent(
                id: .v7(),
                meetingId: recordingMeeting.id,
                startTime: recordingMeeting.createdAt,
                endTime: nil,
                text: "active recording transcript",
                translatedText: nil,
                isConfirmed: true,
                audioSource: "mic"
            )
            let visibleSegment = TranscriptContent(
                id: .v7(),
                meetingId: batch.meeting.id,
                startTime: batch.now,
                endTime: nil,
                text: "visible transcript before completion",
                translatedText: nil,
                isConfirmed: true,
                audioSource: "mic"
            )
            try batch.database.dbQueue.write { db in
                try recordingMeeting.insert(db)
                try recordingSegment.insert(db)
                try visibleSegment.insert(db)
            }
            return Fixture(
                batch: batch,
                recordingMeeting: recordingMeeting,
                recordingSegment: recordingSegment,
                visibleSegment: visibleSegment
            )
        }

        private func completeBatchSessionAndInsertSegment(
            batch: BatchAudioTestFixture
        ) throws -> TranscriptContent {
            let completedAt = batch.now.addingTimeInterval(2)
            let segment = TranscriptContent(
                id: .v7(),
                meetingId: batch.meeting.id,
                startTime: completedAt,
                endTime: nil,
                text: "loaded after batch completion",
                translatedText: nil,
                isConfirmed: true,
                audioSource: "mic"
            )
            try batch.database.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE recording_sessions SET batchCompletedAt = ?, updatedAt = ? WHERE id = ?",
                    arguments: [completedAt, completedAt, batch.session.id]
                )
                try segment.insert(db)
            }
            return segment
        }

        private func waitUntil(
            timeout: Duration = testPollTimeout,
            condition: () -> Bool
        ) async -> Bool {
            await pollUntil(timeout: timeout) { condition() }
        }
    }

    extension CaptionViewModelBatchUpdateTests {
        @Test
        func captureStopFailureBecomesBatchRecordingFailure() {
            let sessionID = UUID.v7()
            let captureFailure = "capture stop failed"
            let stopResult = RecordingSessionController.StopResult(
                sessionId: sessionID,
                finalMode: .batch,
                batchRecordingSucceeded: true,
                batchFailureMessage: nil,
                captureFailureMessage: captureFailure
            )

            let message = BatchTranscriptionStore.stoppedBatchRecordingFailureMessage(
                stopResult: stopResult,
                persistenceResult: .success
            )

            #expect(message == captureFailure)
        }

        @Test
        func successfulBatchStopHasNoFailureMessage() {
            let stopResult = RecordingSessionController.StopResult(
                sessionId: .v7(),
                finalMode: .batch,
                batchRecordingSucceeded: true,
                batchFailureMessage: nil,
                captureFailureMessage: nil
            )

            let message = BatchTranscriptionStore.stoppedBatchRecordingFailureMessage(
                stopResult: stopResult,
                persistenceResult: .success
            )

            #expect(message == nil)
        }
    }
#endif

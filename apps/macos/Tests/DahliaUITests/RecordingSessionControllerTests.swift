import DahliaAI
import DahliaCapture
import DahliaStorage
@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    @preconcurrency import AVFoundation
    import Combine
    import Foundation
    import GRDB
    import os
    import SwiftUI
    import Testing
    @testable import DahliaDomain
    @testable import DahliaFoundation

    struct RecordingSessionControllerTests {
        private struct PlanExpectation {
            let mode: TranscriptionMode
            let liveSubtitlesEnabled: Bool
            let recognizerCount: Int
            let recorderCount: Int
        }

        @Test
        func activityLeaseCoversPreparationCaptureAndFinalization() async throws {
            let activity = RecordingActivitySource()
            let probe = RecordingRuntimeProbe()
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(probe: probe),
                recognitionFactory: FakeRecognitionFactory(probe: probe), recordingActivity: activity
            )
            #expect(!activity.current.isActive)
            try await controller.prepare(.init(
                sessionId: .v7(), startedAt: .now,
                plan: .init(finalMode: .realtime, liveSubtitlesEnabled: true),
                locale: Locale(identifier: "ja_JP"), sources: [.init(source: .microphone)]
            ), onEvent: { _ in }, onRuntimeFailure: { _, _, _ in })
            #expect(activity.current.isActive)
            _ = try await controller.startPrepared()
            #expect(activity.current.isActive)
            _ = try await controller.stop()
            #expect(activity.current.isActive)
            await controller.completeStop()
            #expect(!activity.current.isActive)
        }

        @Test
        func lifecycleKeepsFinalModeWhileLiveSubtitlesChange() async throws {
            let runtime = try await makeRuntime(mode: .batch, liveSubtitlesEnabled: false)
            let sessionID = try #require(await runtime.controller.snapshot()?.sessionId)

            let updated = try await runtime.controller.setLiveSubtitlesEnabled(
                true,
                translateSegment: nil
            )
            #expect(updated.sessionId == sessionID)
            #expect(updated.plan.finalMode == .batch)
            #expect(updated.plan.liveSubtitlesEnabled)

            let reconfigured = try await runtime.controller.changeLocale(
                to: Locale(identifier: "en_US"),
                translateSegment: nil
            )
            #expect(reconfigured.transcriptionLocaleIdentifier == "en_US")

            _ = try await runtime.controller.stop()
            await runtime.controller.completeStop()
            #expect(await runtime.controller.snapshot() == nil)
        }

        @Test
        func overlappingSessionsAreRejectedAndAbortReturnsToIdle() async throws {
            let runtime = try await makeRuntime(mode: .realtime, liveSubtitlesEnabled: true)
            let plan = TranscriptionSessionPlan(
                finalMode: .realtime,
                liveSubtitlesEnabled: true
            )

            await #expect(throws: RecordingSessionControllerError.self) {
                try await runtime.controller.prepare(
                    RecordingSessionController.PreparationRequest(
                        sessionId: .v7(),
                        startedAt: .now,
                        plan: plan,
                        locale: Locale(identifier: "ja_JP"),
                        sources: [.init(source: .microphone)]
                    ),
                    onEvent: { _ in },
                    onRuntimeFailure: { _, _, _ in }
                )
            }

            await runtime.controller.abort()
            #expect(await runtime.controller.snapshot() == nil)
        }

        @Test
        func fourPlansCreateExactlyOneCaptureAndAtMostOneRecognizerPerSource() async throws {
            let cases = [
                PlanExpectation(mode: .realtime, liveSubtitlesEnabled: false, recognizerCount: 2, recorderCount: 0),
                PlanExpectation(mode: .realtime, liveSubtitlesEnabled: true, recognizerCount: 2, recorderCount: 0),
                PlanExpectation(mode: .batch, liveSubtitlesEnabled: false, recognizerCount: 0, recorderCount: 2),
                PlanExpectation(mode: .batch, liveSubtitlesEnabled: true, recognizerCount: 2, recorderCount: 2),
            ]

            for testCase in cases {
                let runtime = try await makeRuntime(
                    mode: testCase.mode,
                    liveSubtitlesEnabled: testCase.liveSubtitlesEnabled,
                    forcesExternalMicrophoneEchoCancellation: true
                )
                let counts = await runtime.controller.resourceCounts()
                let actions = await runtime.probe.actions

                #expect(counts.captures == 2)
                #expect(counts.recognizers == testCase.recognizerCount)
                #expect(counts.batchRecorders == testCase.recorderCount)
                #expect(counts.batchSchedulers == (testCase.mode == .batch ? 1 : 0))
                #expect(actions.contains(.captureConfiguration(.microphone, forcesEchoCancellation: true)))

                _ = try await runtime.controller.stop()
                await runtime.controller.completeStop()
            }
        }

        @Test
        func liveDraftKeepsOneRecognizerPerSourceAcrossSubtitleAndChatToggles() async throws {
            let runtime = try await makeRuntime(mode: .batch, liveSubtitlesEnabled: false, liveTranscriptDraftEnabled: true)
            #expect(await runtime.controller.resourceCounts().recognizers == 2)
            _ = try await runtime.controller.setLiveSubtitlesEnabled(true, translateSegment: nil)
            _ = try await runtime.controller.setLiveSubtitlesEnabled(false, translateSegment: nil)
            let snapshot = try await runtime.controller.setLiveSubtitlesEnabled(false, translateSegment: nil)
            #expect(snapshot.plan.persistsRealtimeTranscript)
            #expect(snapshot.plan.recordsBatchAudio)
            #expect(await runtime.controller.resourceCounts().recognizers == 2)
            let result = try await runtime.controller.stop()
            #expect(result.batchRecordingSucceeded)
            await runtime.controller.completeStop()
            #expect(await runtime.controller.resourceCounts().recognizers == 0)
        }

        @Test
        func liveToggleAttachesOnlyBatchRecognizerAndNeverDuplicatesRealtimeRecognizer() async throws {
            let batch = try await makeRuntime(mode: .batch, liveSubtitlesEnabled: false)
            var counts = await batch.controller.resourceCounts()
            #expect(counts.recognizers == 0)

            _ = try await batch.controller.setLiveSubtitlesEnabled(true, translateSegment: nil)
            counts = await batch.controller.resourceCounts()
            #expect(counts.recognizers == 2)

            _ = try await batch.controller.setLiveSubtitlesEnabled(false, translateSegment: nil)
            counts = await batch.controller.resourceCounts()
            #expect(counts.recognizers == 0)
            _ = try await batch.controller.stop()
            await batch.controller.completeStop()

            let realtime = try await makeRuntime(mode: .realtime, liveSubtitlesEnabled: false)
            #expect(await realtime.controller.resourceCounts().recognizers == 2)
            _ = try await realtime.controller.setLiveSubtitlesEnabled(true, translateSegment: nil)
            #expect(await realtime.controller.resourceCounts().recognizers == 2)
            _ = try await realtime.controller.stop()
            await realtime.controller.completeStop()
        }

        @Test
        func failedBatchLiveToggleDoesNotCommitEnabledPlan() async throws {
            let runtime = try await makeRuntime(
                mode: .batch,
                liveSubtitlesEnabled: false,
                recognitionFailureMode: .modelPreparation
            )

            await #expect(throws: FakeRuntimeError.self) {
                try await runtime.controller.setLiveSubtitlesEnabled(true, translateSegment: nil)
            }

            let snapshot = try #require(await runtime.controller.snapshot())
            #expect(!snapshot.plan.liveSubtitlesEnabled)
            #expect(await runtime.controller.resourceCounts().recognizers == 0)
            _ = try await runtime.controller.stop()
            await runtime.controller.completeStop()
        }

        @Test
        func batchRecognitionFailureDoesNotWaitForItsOwnEventDelivery() async throws {
            let probe = RecordingRuntimeProbe()
            let control = SelfWaitingRecognitionControl()
            let failures = RuntimeFailureRecorder()
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(probe: probe),
                recognitionFactory: SelfWaitingRecognitionFactory(probe: probe, control: control),
                batchRecordingFactory: FakeBatchFactory(probe: probe)
            )
            let sessionID = UUID.v7()
            try await controller.prepare(
                RecordingSessionController.PreparationRequest(
                    sessionId: sessionID,
                    startedAt: .now,
                    plan: TranscriptionSessionPlan(
                        finalMode: .batch,
                        liveSubtitlesEnabled: true
                    ),
                    locale: Locale(identifier: "ja_JP"),
                    sources: [.init(source: .microphone)],

                    batchSampleRate: 16000
                ),
                onEvent: { _ in },
                onRuntimeFailure: { source, message, isFatal in
                    failures.append(source: source, message: message, isFatal: isFatal)
                }
            )
            _ = try await controller.startPrepared()

            await control.emitFailure()

            #expect(await controller.resourceCounts().recognizers == 0)
            let entries = await failures.entries
            #expect(entries.contains { $0.source == .microphone && !$0.isFatal })
            let result = try await controller.stop()
            #expect(result.batchRecordingSucceeded)
            await controller.completeStop()
        }

        @Test
        func retiredRecognitionCannotClearReplacementPreview() async throws {
            let probe = RecordingRuntimeProbe()
            let control = SelfWaitingRecognitionControl()
            let events = TranscriptionEventRecorder()
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(probe: probe),
                recognitionFactory: SelfWaitingRecognitionFactory(probe: probe, control: control),
                batchRecordingFactory: FakeBatchFactory(probe: probe)
            )
            let sessionID = UUID.v7()
            try await controller.prepare(
                RecordingSessionController.PreparationRequest(
                    sessionId: sessionID,
                    startedAt: .now,
                    plan: TranscriptionSessionPlan(
                        finalMode: .realtime,
                        liveSubtitlesEnabled: true
                    ),
                    locale: Locale(identifier: "ja_JP"),
                    sources: [.init(source: .microphone)]
                ),
                onEvent: { event in await events.append(event) },
                onRuntimeFailure: { _, _, _ in }
            )
            _ = try await controller.startPrepared()

            _ = try await controller.changeLocale(
                to: Locale(identifier: "en_US"),
                translateSegment: nil
            )

            let deliveredEvents = await events.events
            #expect(deliveredEvents.contains { event in
                guard case let .preview(segment) = event else { return false }
                return segment.text == "replacement preview"
            })
            #expect(!deliveredEvents.contains { event in
                if case .clearPreview = event { return true }
                return false
            })
            _ = try await controller.stop()
            await controller.completeStop()
        }

        @Test
        func stopOrdersCaptureBeforeRecognitionBeforeBatchAndWaitsForConfirmation() async throws {
            let runtime = try await makeRuntime(mode: .batch, liveSubtitlesEnabled: true)
            await runtime.probe.clear()

            let result = try await runtime.controller.stop()
            #expect(result.batchRecordingSucceeded)
            var actions = await runtime.probe.actions
            let lastCaptureStop = try #require(actions.lastIndex(where: { $0.isCaptureStop }))
            let firstRecognitionFinish = try #require(actions.firstIndex(where: { $0.isRecognitionFinish }))
            let batchFinish = try #require(actions.firstIndex(of: .batchFinish))
            #expect(lastCaptureStop < firstRecognitionFinish)
            #expect(firstRecognitionFinish < batchFinish)
            #expect(!actions.contains(.batchEnqueue))

            await runtime.controller.completeStop()
            actions = await runtime.probe.actions
            #expect(!actions.contains(.batchEnqueue))
        }
    }

    extension RecordingSessionControllerTests {
        @Test
        func captureStopFailureIsReturnedAfterRemainingWorkDrains() async throws {
            let runtime = try await makeRuntime(
                mode: .batch,
                liveSubtitlesEnabled: true,
                failingCaptureStopSource: .microphone
            )
            let result = try await runtime.controller.stop()
            let actions = await runtime.probe.actions
            let lastCaptureStop = try #require(actions.lastIndex(where: { $0.isCaptureStop }))
            let firstRecognitionFinish = try #require(actions.firstIndex(where: { $0.isRecognitionFinish }))
            let batchFinish = try #require(actions.firstIndex(of: .batchFinish))

            #expect(result.captureFailureMessage == FakeRuntimeError.captureStop.localizedDescription)
            #expect(result.batchRecordingSucceeded
                && actions.contains(.batchRecordingFailure(FakeRuntimeError.captureStop.localizedDescription)))
            #expect(lastCaptureStop < firstRecognitionFinish)
            #expect(firstRecognitionFinish < batchFinish)
            await runtime.controller.completeStop()
        }

        @Test
        func realtimeCaptureStopFailureThrowsAfterRecognitionDrains() async throws {
            let runtime = try await makeRuntime(
                mode: .realtime,
                liveSubtitlesEnabled: true,
                failingCaptureStopSource: .microphone
            )
            await #expect(throws: FakeRuntimeError.self) {
                try await runtime.controller.stop()
            }

            let actions = await runtime.probe.actions
            let lastCaptureStop = try #require(actions.lastIndex(where: { $0.isCaptureStop }))
            let firstRecognitionFinish = try #require(actions.firstIndex(where: { $0.isRecognitionFinish }))
            #expect(lastCaptureStop < firstRecognitionFinish)
            await runtime.controller.completeStop()
        }

        @Test
        func localeChangeKeepsCaptureAndSourceChangeTouchesOnlyRequestedSource() async throws {
            let runtime = try await makeRuntime(mode: .realtime, liveSubtitlesEnabled: true)
            await runtime.probe.clear()

            let removed = try await runtime.controller.setSource(
                .init(source: .microphone),
                enabled: false,
                translateSegment: nil
            )
            #expect(removed.enabledSources == [.system])
            #expect(await runtime.controller.resourceCounts().captures == 1)
            #expect(await runtime.controller.resourceCounts().recognizers == 1)

            await runtime.probe.clear()
            _ = try await runtime.controller.changeLocale(
                to: Locale(identifier: "en_US"),
                translateSegment: nil
            )
            let localeActions = await runtime.probe.actions
            let restartedCapture = localeActions.contains(where: \.isCaptureStartOrStop)
            #expect(!restartedCapture)

            let restored = try await runtime.controller.setSource(
                .init(source: .microphone),
                enabled: true,
                translateSegment: nil
            )
            #expect(restored.enabledSources == [.microphone, .system])
            #expect(await runtime.controller.resourceCounts().captures == 2)
            _ = try await runtime.controller.stop()
            await runtime.controller.completeStop()
        }

        @Test
        func startFailureRollsBackAllPreparedResourcesAndBatchAudio() async throws {
            let probe = RecordingRuntimeProbe()
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(probe: probe, failingSource: .system),
                recognitionFactory: FakeRecognitionFactory(probe: probe),
                batchRecordingFactory: FakeBatchFactory(probe: probe)
            )
            try await controller.prepare(
                RecordingSessionController.PreparationRequest(
                    sessionId: .v7(),
                    startedAt: .now,
                    plan: TranscriptionSessionPlan(
                        finalMode: .batch,
                        liveSubtitlesEnabled: true
                    ),
                    locale: Locale(identifier: "ja_JP"),
                    sources: [.init(source: .microphone), .init(source: .system)],

                    batchSampleRate: 16000
                ),
                onEvent: { _ in },
                onRuntimeFailure: { _, _, _ in }
            )

            await #expect(throws: FakeRuntimeError.self) {
                try await controller.startPrepared()
            }
            #expect(await controller.snapshot() == nil)
            #expect(await controller.resourceCounts().captures == 0)
            #expect(await probe.actions.contains(.batchCancel))
        }

        @Test
        func batchLiveRecognitionFailuresKeepCaptureAndBatchRecordingRunning() async throws {
            let failureModes: [FakeRecognitionFailureMode] = [
                .modelPreparation,
                .sessionPreparation,
                .start,
                .eventDuringStart,
            ]

            for failureMode in failureModes {
                let failures = RuntimeFailureRecorder()
                let runtime = try await makeRuntime(
                    mode: .batch,
                    liveSubtitlesEnabled: true,
                    recognitionFailureMode: failureMode,
                    failureRecorder: failures
                )

                let counts = await runtime.controller.resourceCounts()
                #expect(counts.captures == 2)
                #expect(counts.recognizers == 0)
                #expect(counts.batchRecorders == 2)

                let warnings = await failures.entries
                #expect(!warnings.isEmpty)
                #expect(warnings.allSatisfy { !$0.isFatal })

                let actionsBeforeStop = await runtime.probe.actions
                #expect(!actionsBeforeStop.contains(.batchCancel))
                let result = try await runtime.controller.stop()
                #expect(result.batchRecordingSucceeded)
                await runtime.controller.completeStop()

                let finalActions = await runtime.probe.actions
                #expect(finalActions.contains(.batchFinish))
                #expect(!finalActions.contains(.batchEnqueue))
            }
        }

        @Test
        func recognitionFinishFailureIsFatalOnlyForRealtime() async throws {
            let realtimeFailures = RuntimeFailureRecorder()
            let realtime = try await makeRuntime(
                mode: .realtime,
                liveSubtitlesEnabled: true,
                failingRecognitionFinishSource: .microphone,
                failureRecorder: realtimeFailures
            )

            await #expect(throws: FakeRuntimeError.self) {
                try await realtime.controller.stop()
            }
            #expect(await realtimeFailures.entries.contains { $0.source == .microphone && $0.isFatal })
            #expect(await realtime.controller.resourceCounts().captures == 2)
            await realtime.controller.abort()
            #expect(await realtime.controller.resourceCounts().captures == 0)

            let batchFailures = RuntimeFailureRecorder()
            let batch = try await makeRuntime(
                mode: .batch,
                liveSubtitlesEnabled: true,
                failingRecognitionFinishSource: .microphone,
                failureRecorder: batchFailures
            )

            let batchResult = try await batch.controller.stop()
            #expect(batchResult.batchRecordingSucceeded)
            await batch.controller.completeStop()

            #expect(await batchFailures.entries.contains { $0.source == .microphone && !$0.isFatal })
            let batchActions = await batch.probe.actions
            #expect(batchActions.contains(.batchFinish))
            #expect(!batchActions.contains(.batchEnqueue))
        }

        @Test
        func sourceReplacementCaptureStartFailureRestoresPreviousRuntimeOnly() async throws {
            let replacementDeviceID = AudioDeviceID(42)
            let runtime = try await makeRuntime(
                mode: .realtime,
                liveSubtitlesEnabled: true,
                failingCaptureDeviceID: replacementDeviceID
            )
            await runtime.probe.clear()

            await #expect(throws: FakeRuntimeError.self) {
                try await runtime.controller.setSource(
                    .init(source: .microphone, captureDeviceID: replacementDeviceID),
                    enabled: true,
                    translateSegment: nil
                )
            }

            let snapshot = try #require(await runtime.controller.snapshot())
            let counts = await runtime.controller.resourceCounts()
            #expect(snapshot.enabledSources == [.microphone, .system])
            #expect(counts.captures == 2)
            #expect(counts.recognizers == 2)

            let replacementActions = await runtime.probe.actions
            let microphoneStarts = replacementActions.count(where: { $0 == .captureStart(.microphone) })
            #expect(microphoneStarts == 2)
            #expect(!replacementActions.contains(.captureStart(.system)))
            #expect(!replacementActions.contains(.captureStop(.system)))

            await runtime.probe.clear()
            _ = try await runtime.controller.setSource(
                .init(source: .microphone),
                enabled: true,
                translateSegment: nil
            )
            let unchangedActions = await runtime.probe.actions
            #expect(unchangedActions.isEmpty)

            _ = try await runtime.controller.stop()
            await runtime.controller.completeStop()
        }

        @Test
        func changingExternalMicrophoneEchoCancellationRebuildsOnlyMicrophoneCapture() async throws {
            let runtime = try await makeRuntime(mode: .realtime, liveSubtitlesEnabled: true)
            await runtime.probe.clear()

            _ = try await runtime.controller.setSource(
                .init(source: .microphone, forcesEchoCancellationForExternalMicrophone: true),
                enabled: true,
                translateSegment: nil
            )

            let actions = await runtime.probe.actions
            #expect(actions.contains(.captureConfiguration(.microphone, forcesEchoCancellation: true)))
            #expect(!actions.contains { action in
                if case .captureConfiguration(.system, _) = action { return true }
                return false
            })
            #expect(!actions.contains(.captureStart(.system)))
            #expect(!actions.contains(.captureStop(.system)))

            _ = try await runtime.controller.stop()
            await runtime.controller.completeStop()
        }

        @Test
        func sourceReplacementIgnoresWarningFromRetiredCapture() async throws {
            let warningStore = FakeCaptureWarningStore()
            let failures = RuntimeFailureRecorder()
            let runtime = try await makeRuntime(
                mode: .realtime,
                liveSubtitlesEnabled: true,
                failureRecorder: failures,
                warningStore: warningStore
            )
            let retiredWarning = try #require(warningStore.handlers(for: .microphone).first)

            _ = try await runtime.controller.setSource(
                .init(source: .microphone, forcesEchoCancellationForExternalMicrophone: true),
                enabled: true,
                translateSegment: nil
            )
            let currentWarning = try #require(warningStore.handlers(for: .microphone).last)

            retiredWarning(FakeWarning.retired)
            currentWarning(FakeWarning.current)
            await failures.waitUntilCount(1)
            let entries = await failures.entries

            #expect(entries == [
                .init(source: .microphone, message: "current warning", isFatal: false),
            ])

            _ = try await runtime.controller.stop()
            await runtime.controller.completeStop()
        }

        @Test(arguments: [TranscriptionMode.realtime, .batch])
        func deniedMicrophonePermissionRecordsTheOtherSources(mode: TranscriptionMode) async throws {
            let probe = RecordingRuntimeProbe()
            let failures = RuntimeFailureRecorder()
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(probe: probe, deniedPermissionSource: .microphone),
                recognitionFactory: FakeRecognitionFactory(probe: probe),
                batchRecordingFactory: FakeBatchFactory(probe: probe)
            )
            let request: ([RecordingAudioSource]) throws -> RecordingSessionController.PreparationRequest = { sources in
                RecordingSessionController.PreparationRequest(
                    sessionId: .v7(),
                    startedAt: .now,
                    plan: TranscriptionSessionPlan(finalMode: mode, liveSubtitlesEnabled: true),
                    locale: Locale(identifier: "ja_JP"),
                    sources: sources.map { .init(source: $0) },
                    batchSampleRate: mode == .batch ? 16000 : nil
                )
            }

            try await controller.prepare(
                request([.microphone, .system]),
                onEvent: { _ in },
                onRuntimeFailure: { source, message, isFatal in
                    failures.append(source: source, message: message, isFatal: isFatal)
                }
            )
            let snapshot = try await controller.startPrepared()

            #expect(snapshot.enabledSources == [.system])
            #expect(await controller.resourceCounts().captures == 1)
            #expect(await !probe.actions.contains(.captureStart(.microphone)))
            #expect(await failures.entries == [
                .init(source: .microphone, message: L10n.recordingWithoutMicrophonePermission, isFatal: false),
            ])
            _ = try await controller.stop()
            await controller.completeStop()

            // Without another source, the denial still stops the start.
            let microphoneOnly = try request([.microphone])
            await #expect(throws: AudioCaptureError.self) {
                try await controller.prepare(microphoneOnly, onEvent: { _ in }, onRuntimeFailure: { _, _, _ in })
            }
            #expect(await controller.snapshot() == nil)
        }

        func makeRuntime(
            mode: TranscriptionMode,
            liveSubtitlesEnabled: Bool,
            liveTranscriptDraftEnabled: Bool = false,
            recognitionFailureMode: FakeRecognitionFailureMode = .none,
            failingRecognitionFinishSource: RecordingAudioSource? = nil,
            failingCaptureDeviceID: AudioDeviceID? = nil,
            failingCaptureStopSource: RecordingAudioSource? = nil,
            forcesExternalMicrophoneEchoCancellation: Bool = false,
            failureRecorder: RuntimeFailureRecorder? = nil,
            warningStore: FakeCaptureWarningStore? = nil
        ) async throws -> (controller: RecordingSessionController, probe: RecordingRuntimeProbe) {
            let probe = RecordingRuntimeProbe()
            let scheduler = FakeBatchScheduler(probe: probe)
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(
                    probe: probe,
                    failingDeviceID: failingCaptureDeviceID,
                    failingStopSource: failingCaptureStopSource,
                    warningStore: warningStore
                ),
                recognitionFactory: FakeRecognitionFactory(
                    probe: probe,
                    failureMode: recognitionFailureMode,
                    failingFinishSource: failingRecognitionFinishSource
                ),
                batchRecordingFactory: FakeBatchFactory(probe: probe)
            )
            let plan = TranscriptionSessionPlan(
                finalMode: mode,
                liveSubtitlesEnabled: liveSubtitlesEnabled,
                liveTranscriptDraftEnabled: liveTranscriptDraftEnabled
            )
            try await controller.prepare(
                RecordingSessionController.PreparationRequest(
                    sessionId: .v7(),
                    startedAt: .now,
                    plan: plan,
                    locale: Locale(identifier: "ja_JP"),
                    sources: [
                        .init(source: .microphone, forcesEchoCancellationForExternalMicrophone: forcesExternalMicrophoneEchoCancellation),
                        .init(source: .system),
                    ],
                    batchSampleRate: mode == .batch ? 16000 : nil,
                    batchScheduler: mode == .batch ? scheduler : nil
                ),
                onEvent: { _ in },
                onRuntimeFailure: { source, message, isFatal in
                    failureRecorder?.append(source: source, message: message, isFatal: isFatal)
                }
            )
            _ = try await controller.startPrepared()
            return (controller, probe)
        }
    }

    @MainActor
    struct RecordingMeetingSyncObservationTests {}

    @MainActor
    struct RecordingStartWarningTests {
        @Test(arguments: [true, false], [true, false])
        func meetingListNavigationIsAtomicAcrossFailedPreflight(hasDraft: Bool, showsSchedule: Bool) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now)
            let savedID = UUID.v7()
            let otherID = UUID.v7()
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                for id in [savedID, otherID] {
                    try MeetingRecord(
                        id: id, workspaceId: workspace.id, projectId: nil,
                        name: "Existing", createdAt: .now, updatedAt: .now
                    ).insert(db)
                }
            }
            let probe = RecordingRuntimeProbe()
            let preflight = RecordingPreflightGate()
            defer { preflight.release.signal() }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                recordingSessionController: RecordingSessionController(
                    captureFactory: FakeAudioCaptureFactory(probe: probe, failingSource: .system),
                    recognitionFactory: FakeRecognitionFactory(probe: probe),
                    batchRecordingFactory: FakeBatchFactory(probe: probe)
                ),
                audioHardwareQueryService: preflight.service(),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                usageTelemetryReporter: { _ in }
            )
            viewModel.microphoneSelection = .none
            viewModel.isSystemAudioEnabled = true
            let settings = AppSettings()
            settings.currentWorkspace = workspace
            let sidebar = SidebarViewModel(settings: settings)
            sidebar.setAppDatabase(database)
            defer { sidebar.setAppDatabase(nil) }
            let navigation = MainWindowNavigation(openMainWindow: {})
            let origin: MainWindowLocation
            if hasDraft {
                viewModel.details.beginDraftMeeting(dbQueue: database.dataStore, workspaceURL: nil)
                viewModel.details.updateDraftMeetingTitle("Keep this draft")
                origin = try .meetingDraft(#require(viewModel.details.draftMeeting), noteText: "")
            } else {
                viewModel.details.currentMeetingId = savedID
                sidebar.selectMeeting(savedID)
                origin = .meeting(savedID)
            }
            navigation.resetNavigationHistory(to: .chat)
            navigation.recordNavigation(to: origin)
            let coordinator = MeetingLaunchCoordinator(
                viewModel: viewModel, sidebarViewModel: sidebar, mainWindowNavigation: navigation,
                onRecordingDidStart: {}, onRecordingDidStop: {}
            )
            let originalDraft = viewModel.details.draftMeeting
            let originalSelection = sidebar.selectedMeetingIds
            let showList = {
                if showsSchedule {
                    ContentView.returnToCalendarSchedule(viewModel: viewModel, sidebarViewModel: sidebar, navigation: navigation)
                } else {
                    ContentView.showUnprocessedRecordings(viewModel: viewModel, sidebarViewModel: sidebar, navigation: navigation)
                }
            }
            let startTask = Task {
                await viewModel.startListening(
                    dbQueue: database.dataStore, projectURL: nil, workspaceId: workspace.id,
                    projectId: nil, workspaceURL: nil, appendingTo: hasDraft ? nil : savedID
                )
            }
            var iterator = preflight.started.stream.makeAsyncIterator()
            _ = await iterator.next()
            #expect(viewModel.isRecordingStartPending)
            coordinator.openCalendarEvent(CalendarEvent(
                id: "primary::other", calendarID: "primary", calendarName: "Primary",
                calendarColorHex: nil, platformId: "other", title: "Other event", description: "",
                icalUid: "other@google.com", startDate: .now, endDate: .now.addingTimeInterval(3600),
                isAllDay: false, conferenceURI: nil
            ))
            let item = BackupPreflightItem(
                sessionId: .v7(), meetingId: otherID, workspaceId: workspace.id, meetingName: "Other",
                startedAt: .now, state: .failed, failureMessage: "Retry", canTranscribe: true
            )
            UnprocessedRecordingsView(items: [item], captionViewModel: viewModel, sidebarViewModel: sidebar)
                .beginTranscription(item)
            #expect(!showList())
            #expect(navigation.currentLocation == origin)
            #expect(sidebar.selectedMeetingIds == originalSelection)
            #expect(viewModel.details.draftMeeting == originalDraft)
            #expect(viewModel.details.currentMeetingId == (hasDraft ? nil : savedID))
            preflight.release.signal()
            await startTask.value
            #expect(!viewModel.isRecordingLifecycleBusy)
            #expect(!viewModel.isListening)
            #expect(viewModel.recordingStartFailures[originalDraft?.id ?? savedID] != nil)
            #expect(navigation.currentLocation == origin)
            #expect(sidebar.selectedMeetingIds == originalSelection)
            #expect(viewModel.details.draftMeeting == originalDraft)
            await navigation.goBack(validatingWith: { _ in true }, restoringWith: { _ in })
            #expect(navigation.currentLocation == .chat)
            #expect(!navigation.canGoBack)
            await navigation.goForward(validatingWith: { _ in true }, restoringWith: { _ in })
            #expect(navigation.currentLocation == origin)
            #expect(showList())
            #expect(navigation.currentLocation == (showsSchedule ? .upcomingSchedule : .unprocessedRecordings))
            #expect(sidebar.selectedMeetingIds.isEmpty)
            #expect(viewModel.details.currentMeetingId == nil)
            #expect(!viewModel.details.hasDraftMeeting)
        }

        @Test(arguments: [true, false])
        func newRecordingClearsPreviousMeetingBeforeReservingStart(quick: Bool) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now)
            try await database.dbQueue.write { try workspace.insert($0) }
            let settings = AppSettings()
            settings.currentWorkspace = workspace
            let sidebar = SidebarViewModel(settings: settings)
            sidebar.setAppDatabase(database)
            defer { sidebar.setAppDatabase(nil) }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [] },
                defaultInputDeviceIDProvider: { nil }
            )
            viewModel.microphoneSelection = .none
            viewModel.isSystemAudioEnabled = true
            viewModel.details.currentMeetingId = .v7()
            try sidebar.selectMeeting(#require(viewModel.details.currentMeetingId))
            let coordinator = MeetingLaunchCoordinator(
                viewModel: viewModel, sidebarViewModel: sidebar,
                mainWindowNavigation: MainWindowNavigation(openMainWindow: {}, openMainWindowWithoutActivation: {}),
                onRecordingDidStart: {}, onRecordingDidStop: {}
            )
            if quick {
                coordinator.startQuickRecording()
            } else {
                coordinator.startNewMeeting()
            }
            #expect(viewModel.isRecordingStartPending)
            #expect(viewModel.details.currentMeetingId == nil)
            #expect(sidebar.selectedMeetingIds.isEmpty)
            // Stop at preflight rather than opening live capture in this coordinator setup test.
            viewModel.isSystemAudioEnabled = false
            #expect(await pollUntil { !viewModel.isRecordingStartPending })
            #expect(viewModel.recordingStartFailures[nil] == L10n.noAudioSourceSelected)
        }

        @Test(arguments: ["rename", "schedule", "meeting", "draft-history"])
        func recordingStartPersistsDraftRenameCommittedDuringPreflight(navigation: String) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now)
            try await database.dbQueue.write { try workspace.insert($0) }
            let probe = RecordingRuntimeProbe()
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(probe: probe),
                recognitionFactory: FakeRecognitionFactory(probe: probe),
                batchRecordingFactory: FakeBatchFactory(probe: probe)
            )
            let preflight = RecordingPreflightGate()
            defer { preflight.release.signal() }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                recordingSessionController: controller,
                audioHardwareQueryService: preflight.service(),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                usageTelemetryReporter: { _ in }
            )
            viewModel.microphoneSelection = .none
            viewModel.isSystemAudioEnabled = true
            let event = CalendarEvent(
                id: "primary::event-1", calendarID: "primary", calendarName: "Primary",
                calendarColorHex: "#4285F4", platformId: "event-1", title: "Scheduled review",
                description: "", icalUid: "event-1@google.com",
                startDate: Date(timeIntervalSince1970: 1_776_384_000),
                endDate: Date(timeIntervalSince1970: 1_776_387_600),
                isAllDay: false, conferenceURI: nil
            )
            viewModel.details.beginDraftMeeting(from: event, dbQueue: database.dataStore, workspaceURL: nil)
            viewModel.details.updateDraftMeetingTitle("Before preflight")
            let originalDraft = try #require(viewModel.details.draftMeeting)
            let startTask = Task {
                await viewModel.startListening(
                    dbQueue: database.dataStore, projectURL: nil, workspaceId: workspace.id,
                    projectId: nil, workspaceURL: nil
                )
            }
            var preflightIterator = preflight.started.stream.makeAsyncIterator()
            _ = await preflightIterator.next()
            #expect(viewModel.isRecordingStartPending)
            viewModel.details.updateDraftMeetingTitle("Renamed during preflight")
            #expect(await viewModel.details.materializeDraftMeeting() == nil)
            switch navigation {
            case "schedule":
                viewModel.details.clearCurrentMeeting()
            case "meeting":
                viewModel.details.loadMeeting(
                    .v7(), dbQueue: database.dataStore, projectURL: nil, projectId: nil, workspaceURL: nil
                )
            case "draft-history":
                viewModel.details.restoreDraftMeeting(originalDraft, noteText: "", dbQueue: database.dataStore, workspaceURL: nil)
            default:
                break
            }
            #expect(viewModel.details.draftMeeting?.id == originalDraft.id)
            #expect(viewModel.details.draftMeetingTitle == "Renamed during preflight")
            preflight.release.signal()
            await startTask.value

            #expect(viewModel.isListening)
            let meetingID = try #require(viewModel.details.currentMeetingId)
            let meeting = try await database.dbQueue.read { try MeetingRecord.fetchOne($0, key: meetingID) }
            #expect(meeting?.name == "Renamed during preflight")
            #expect(meeting?.calendarEventIcalUid == event.icalUid)
            viewModel.stopListening()
            #expect(await pollUntil { !viewModel.isRecordingLifecycleBusy })
        }

        @Test(arguments: [true, false], [true, false])
        func recordingStartFailureRemainsVisibleAfterRollback(usesDraft: Bool, hasDraft: Bool) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now)
            try await database.dbQueue.write { try workspace.insert($0) }
            let probe = RecordingRuntimeProbe()
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(probe: probe, failingSource: .system),
                recognitionFactory: FakeRecognitionFactory(probe: probe),
                batchRecordingFactory: FakeBatchFactory(probe: probe)
            )
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                recordingSessionController: controller,
                audioHardwareQueryService: AudioHardwareQueryService(
                    availableInputDevicesProvider: { [] }, defaultInputDeviceIDProvider: { nil },
                    inputVolumeStateProvider: { _ in nil }, inputVolumeSetter: { _, _ in false }
                ),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                usageTelemetryReporter: { _ in }
            )
            viewModel.microphoneSelection = .none
            viewModel.isSystemAudioEnabled = true
            if hasDraft {
                viewModel.details.beginDraftMeeting(dbQueue: database.dataStore, workspaceURL: nil)
            }
            let draftID = viewModel.details.draftMeeting?.id
            await viewModel.startListening(
                dbQueue: database.dataStore, projectURL: nil, workspaceId: workspace.id,
                projectId: nil, workspaceURL: nil, usesDraftMeeting: usesDraft
            )

            #expect(await probe.actions.contains(.captureStart(.system)))
            #expect(!viewModel.isRecordingLifecycleBusy)
            #expect(viewModel.activeRecordingSessionId == nil)
            #expect(viewModel.activeTranscriptionMode == nil)
            #expect(viewModel.details.currentMeetingId == nil)
            #expect(viewModel.details.draftMeeting?.id == draftID)
            #expect(try await database.dbQueue.read { try MeetingRecord.fetchCount($0) } == 0)
            let errorMeetingID = usesDraft ? draftID : nil
            #expect(viewModel.recordingStartFailures[errorMeetingID] == FakeRuntimeError.captureStart.localizedDescription)
            #expect(viewModel.errorMessage == nil)
            // This same root-pane banner is mounted on the schedule, without a Meeting detail view.
            let host = NSHostingView(rootView: RecordingStartBannerFixture(viewModel: viewModel, meetingID: errorMeetingID))
            host.frame = NSRect(x: 0, y: 0, width: 720, height: 100)
            #expect(await pollUntil { host.fittingSize.height > 0 })
            viewModel.dismissRecordingStartFailure(meetingId: errorMeetingID)
            #expect(viewModel.recordingStartFailures[errorMeetingID] == nil)
            #expect(await pollUntil { host.fittingSize.height == 0 })
        }

        @Test(arguments: [true, false])
        func appendFailuresStayWithTheirRequestAcrossNavigationAndOtherStarts(failsDuringCapture: Bool) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now)
            let firstID = UUID.v7()
            let secondID = UUID.v7()
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                for id in [firstID, secondID] {
                    try MeetingRecord(
                        id: id, workspaceId: workspace.id, projectId: nil,
                        name: "Existing", createdAt: .now, updatedAt: .now
                    ).insert(db)
                }
            }
            let probe = RecordingRuntimeProbe()
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(probe: probe, failingDeviceID: 42),
                recognitionFactory: FakeRecognitionFactory(probe: probe),
                batchRecordingFactory: FakeBatchFactory(probe: probe)
            )
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                recordingSessionController: controller,
                audioHardwareQueryService: AudioHardwareQueryService(
                    availableInputDevicesProvider: { [] }, defaultInputDeviceIDProvider: { nil },
                    inputVolumeStateProvider: { _ in nil }, inputVolumeSetter: { _, _ in false }
                ),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                usageTelemetryReporter: { _ in }
            )
            viewModel.microphoneSelection = failsDuringCapture ? .device(42) : .none
            viewModel.isSystemAudioEnabled = false
            viewModel.details.currentMeetingId = firstID
            await viewModel.startListening(
                dbQueue: database.dataStore, projectURL: nil, workspaceId: workspace.id,
                projectId: nil, workspaceURL: nil, appendingTo: firstID
            )
            let firstFailure = try #require(viewModel.recordingStartFailure)
            viewModel.details.clearCurrentMeeting()
            viewModel.details.currentMeetingId = secondID
            #expect(viewModel.recordingStartFailure == nil)
            #expect(viewModel.recordingStartFailures[nil] == nil)
            viewModel.dismissRecordingStartFailure()
            #expect(viewModel.recordingStartFailures[firstID] == firstFailure)
            await viewModel.startListening(
                dbQueue: database.dataStore, projectURL: nil, workspaceId: workspace.id,
                projectId: nil, workspaceURL: nil, appendingTo: secondID
            )
            #expect(viewModel.recordingStartFailure != nil)
            #expect(viewModel.recordingStartFailures.count == 2)
            viewModel.dismissRecordingStartFailure()
            #expect(viewModel.recordingStartFailure == nil)
            #expect(viewModel.recordingStartFailures[firstID] == firstFailure)

            viewModel.microphoneSelection = .none
            viewModel.isSystemAudioEnabled = true
            await viewModel.startListening(
                dbQueue: database.dataStore, projectURL: nil, workspaceId: workspace.id,
                projectId: nil, workspaceURL: nil, appendingTo: secondID
            )
            #expect(viewModel.isListening)
            #expect(viewModel.recordingStartFailures[firstID] == firstFailure)
            viewModel.stopListening()
            #expect(await pollUntil { !viewModel.isRecordingLifecycleBusy })
            viewModel.details.clearCurrentMeeting()
            viewModel.details.currentMeetingId = firstID
            #expect(viewModel.recordingStartFailure == firstFailure)
            await viewModel.startListening(
                dbQueue: database.dataStore, projectURL: nil, workspaceId: workspace.id,
                projectId: nil, workspaceURL: nil, appendingTo: firstID
            )
            #expect(viewModel.isListening)
            #expect(viewModel.recordingStartFailures.isEmpty)
            viewModel.stopListening()
            #expect(await pollUntil { !viewModel.isRecordingLifecycleBusy })
        }

        @Test(arguments: [true, false], [true, false])
        func successfulRetryRetiresStartFailureWithoutClearingOtherWarnings(failsDuringCapture: Bool, hasDraft: Bool) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now)
            try await database.dbQueue.write { try workspace.insert($0) }
            let probe = RecordingRuntimeProbe()
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(probe: probe, failingDeviceID: 42),
                recognitionFactory: FakeRecognitionFactory(probe: probe),
                batchRecordingFactory: FakeBatchFactory(probe: probe)
            )
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                recordingSessionController: controller,
                audioHardwareQueryService: AudioHardwareQueryService(
                    availableInputDevicesProvider: { [] }, defaultInputDeviceIDProvider: { nil },
                    inputVolumeStateProvider: { _ in nil }, inputVolumeSetter: { _, _ in false }
                ),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                usageTelemetryReporter: { _ in }
            )
            viewModel.microphoneSelection = failsDuringCapture ? .device(42) : .none
            viewModel.isSystemAudioEnabled = false
            if hasDraft {
                viewModel.details.beginDraftMeeting(dbQueue: database.dataStore, workspaceURL: nil)
            }
            await viewModel.startListening(
                dbQueue: database.dataStore, projectURL: nil, workspaceId: workspace.id,
                projectId: nil, workspaceURL: nil
            )
            #expect(viewModel.details.currentMeetingId == nil)
            #expect(viewModel.recordingStartFailure != nil)

            viewModel.microphoneSelection = .none
            viewModel.isSystemAudioEnabled = true
            viewModel.setErrorMessage("unrelated warning", meetingId: nil)
            await viewModel.startListening(
                dbQueue: database.dataStore, projectURL: nil, workspaceId: workspace.id,
                projectId: nil, workspaceURL: nil
            )
            #expect(viewModel.isListening)
            #expect(viewModel.recordingStartFailure == nil)
            #expect(viewModel.recordingStartFailures.isEmpty)
            #expect(viewModel.errorMessage == "unrelated warning")
            viewModel.stopListening()
            #expect(await pollUntil { !viewModel.isRecordingLifecycleBusy })
        }

        @Test(arguments: ["manual", "fatal", "start-failure"])
        func backgroundActivityFollowsActualRecordingLifecycle(stop: String) async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now)
            try await database.dbQueue.write { try workspace.insert($0) }
            let agent = AgentRecord(
                id: UUID.v7().uuidString, name: "Test", directory: "test", avatar: "mascot:E1", color: "#b3dbf4", createdAt: .now, updatedAt: .now
            )
            try await AgentDirectoryStore(database: database.dataStore).insert(agent, sources: [.meetings(start: true, end: true)])
            let probe = RecordingRuntimeProbe()
            let callbacks = FakeCaptureWarningStore()
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(
                    probe: probe,
                    failingSource: stop == "start-failure" ? .system : nil,
                    warningStore: callbacks
                ),
                recognitionFactory: FakeRecognitionFactory(probe: probe),
                batchRecordingFactory: FakeBatchFactory(probe: probe)
            )
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                recordingSessionController: controller,
                audioHardwareQueryService: AudioHardwareQueryService(
                    availableInputDevicesProvider: { [] }, defaultInputDeviceIDProvider: { nil },
                    inputVolumeStateProvider: { _ in nil }, inputVolumeSetter: { _, _ in false }
                ),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                usageTelemetryReporter: { _ in }
            )
            viewModel.microphoneSelection = .none
            viewModel.isSystemAudioEnabled = true
            var activity = viewModel.recordingActivity.updates().makeAsyncIterator()
            #expect(await activity.next() == .idle)
            let reservation = try #require(viewModel.reserveRecordingStart())
            #expect(viewModel.recordingActivity.current == .active)
            #expect(await activity.next() == .active)
            await viewModel.startListening(
                dbQueue: database.dataStore,
                projectURL: nil,
                workspaceId: workspace.id,
                projectId: nil,
                workspaceURL: nil,
                reservation: reservation
            )
            if stop != "start-failure" {
                #expect(viewModel.isListening)
                #expect(viewModel.recordingActivity.current == .active)
                await viewModel.meetingEvents.pending?.value
                let start = try await database.dbQueue.read { try AgentEventRecord.fetchOne($0) }
                #expect(start?.key?.hasPrefix("meeting.started:") == true)
                #expect(start?.agentID == agent.id)
                if stop == "fatal" {
                    let fail = try #require(callbacks.unexpectedStops(for: .system).last)
                    fail(FakeRuntimeError.captureStop)
                } else {
                    viewModel.stopListening()
                    #expect(viewModel.isFinalizingRecording)
                    #expect(viewModel.recordingActivity.current == .active)
                }
                #expect(await pollUntil { !viewModel.isRecordingLifecycleBusy })
            }
            #expect(!viewModel.isListening)
            #expect(viewModel.recordingActivity.current == .idle)
            #expect(await activity.next() == .idle)
            #expect(await controller.snapshot() == nil)
            await viewModel.meetingEvents.pending?.value
            let keys = try await database.dbQueue.read { try String.fetchAll($0, sql: "SELECT key FROM agent_event_inbox ORDER BY occurredAt, id") }
            #expect(keys.map { String($0.prefix(while: { $0 != ":" })) } == (stop == "start-failure" ? [] : ["meeting.started", "meeting.ended"]))
        }

        @Test
        func recordingStartShowsEveryWarningRaisedWhileStarting() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace: WorkspaceRecord = {
                var value = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now)
                // The live transcript draft prepares a recognition model, whose failure is a second non-fatal warning.
                value.generationSettings.liveTranscriptDraft = true
                return value
            }()
            try await database.dbQueue.write { db in try workspace.insert(db) }
            let probe = RecordingRuntimeProbe()
            let controller = RecordingSessionController(
                captureFactory: FakeAudioCaptureFactory(probe: probe, deniedPermissionSource: .microphone),
                recognitionFactory: FakeRecognitionFactory(probe: probe, failureMode: .modelPreparation),
                batchRecordingFactory: FakeBatchFactory(probe: probe)
            )
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                recordingSessionController: controller,
                audioHardwareQueryService: AudioHardwareQueryService(
                    availableInputDevicesProvider: { [] }, defaultInputDeviceIDProvider: { nil },
                    inputVolumeStateProvider: { _ in nil }, inputVolumeSetter: { _, _ in false }
                ),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                usageTelemetryReporter: { _ in }
            )
            viewModel.microphoneSelection = .device(42)
            viewModel.isSystemAudioEnabled = true
            viewModel.details.beginDraftMeeting(dbQueue: database.dataStore, workspaceURL: nil)
            await viewModel.startListening(dbQueue: database.dataStore, projectURL: nil, workspaceId: workspace.id, projectId: nil, workspaceURL: nil)

            #expect(viewModel.isListening)
            #expect(viewModel.activeTranscriptionMode == .batch)
            #expect(viewModel.activeRecordingSessionId != nil)
            #expect(!viewModel.isRecordingAudioSourceActive(.microphone))
            #expect(viewModel.errorMessage == [
                L10n.recordingWithoutMicrophonePermission,
                FakeRuntimeError.recognitionModelPreparation.localizedDescription,
            ].joined(separator: "\n"))
            viewModel.stopListening()
            #expect(await pollUntil { !viewModel.isRecordingLifecycleBusy })
            #expect(viewModel.activeRecordingSessionId == nil)
            #expect(viewModel.activeTranscriptionMode == nil)
        }
    }

    private struct RecordingPreflightGate: Sendable {
        let started = AsyncStream<Void>.makeStream()
        let release = DispatchSemaphore(value: 0)
        private let queryingSnapshot = OSAllocatedUnfairLock(initialState: false)

        func service() -> AudioHardwareQueryService {
            AudioHardwareQueryService(
                availableInputDevicesProvider: {
                    queryingSnapshot.withLock { $0 = true }
                    return []
                },
                defaultInputDeviceIDProvider: {
                    // Initialization's snapshot must pass; pause only the standalone preflight query.
                    let isSnapshot = queryingSnapshot.withLock { value in
                        let previous = value
                        value = false
                        return previous
                    }
                    if !isSnapshot {
                        started.continuation.yield()
                        release.wait()
                    }
                    return nil
                },
                inputVolumeStateProvider: { _ in nil }, inputVolumeSetter: { _, _ in false }
            )
        }
    }

    private struct RecordingStartBannerFixture: View {
        @Bindable var viewModel: RecordingStore
        let meetingID: UUID?

        var body: some View {
            RecordingStartFailureBanner(message: viewModel.recordingStartFailures[meetingID]) {
                viewModel.dismissRecordingStartFailure(meetingId: meetingID)
            }
        }
    }

    actor RecordingRuntimeProbe {
        enum Action: Equatable {
            case captureConfiguration(RecordingAudioSource, forcesEchoCancellation: Bool)
            case captureStart(RecordingAudioSource)
            case captureStop(RecordingAudioSource)
            case recognitionStart(RecordingAudioSource)
            case recognitionFinish(RecordingAudioSource)
            case recognitionCancel(RecordingAudioSource)
            case batchFinish
            case batchCancel, batchEnqueue, batchRecordingFailure(String)

            var isCaptureStop: Bool {
                if case .captureStop = self { return true }
                return false
            }

            var isRecognitionFinish: Bool {
                if case .recognitionFinish = self { return true }
                return false
            }

            var isCaptureStartOrStop: Bool {
                switch self {
                case .captureStart, .captureStop:
                    true
                default:
                    false
                }
            }
        }

        private(set) var actions: [Action] = []

        func append(_ action: Action) {
            actions.append(action)
        }

        func clear() {
            actions.removeAll()
        }
    }

    @MainActor
    final class RuntimeFailureRecorder {
        struct Entry: Equatable {
            let source: RecordingAudioSource?
            let message: String
            let isFatal: Bool
        }

        private(set) var entries: [Entry] = []
        private var countWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

        func append(source: RecordingAudioSource?, message: String, isFatal: Bool) {
            entries.append(Entry(source: source, message: message, isFatal: isFatal))
            let ready = countWaiters.filter { entries.count >= $0.count }
            countWaiters.removeAll { entries.count >= $0.count }
            ready.forEach { $0.continuation.resume() }
        }

        func waitUntilCount(_ count: Int) async {
            guard entries.count < count else { return }
            await withCheckedContinuation { continuation in
                countWaiters.append((count, continuation))
            }
        }
    }

    private enum FakeWarning: LocalizedError {
        case retired
        case current

        var errorDescription: String? {
            switch self {
            case .retired: "retired warning"
            case .current: "current warning"
            }
        }
    }

    final class FakeCaptureWarningStore: @unchecked Sendable {
        private struct State {
            var handlers: [RecordingAudioSource: [AudioCaptureWarningHandler]] = [:]
            var unexpectedStops: [RecordingAudioSource: [AudioCaptureUnexpectedStopHandler]] = [:]
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        func append(_ handler: @escaping AudioCaptureWarningHandler, for source: RecordingAudioSource) {
            state.withLock { $0.handlers[source, default: []].append(handler) }
        }

        func appendUnexpectedStop(_ handler: @escaping AudioCaptureUnexpectedStopHandler, for source: RecordingAudioSource) {
            state.withLock { $0.unexpectedStops[source, default: []].append(handler) }
        }

        func unexpectedStops(for source: RecordingAudioSource) -> [AudioCaptureUnexpectedStopHandler] {
            state.withLock { $0.unexpectedStops[source] ?? [] }
        }

        func handlers(for source: RecordingAudioSource) -> [AudioCaptureWarningHandler] {
            state.withLock { $0.handlers[source] ?? [] }
        }
    }

    private actor TranscriptionEventRecorder {
        private(set) var events: [TranscriptionEvent] = []

        func append(_ event: TranscriptionEvent) {
            events.append(event)
        }
    }

    private struct FakeAudioCaptureFactory: AudioCaptureSessionFactory {
        let probe: RecordingRuntimeProbe
        let failingSource: RecordingAudioSource?
        let failingDeviceID: AudioDeviceID?
        let failingStopSource: RecordingAudioSource?
        let warningStore: FakeCaptureWarningStore?
        let deniedPermissionSource: RecordingAudioSource?

        init(
            probe: RecordingRuntimeProbe,
            failingSource: RecordingAudioSource? = nil,
            failingDeviceID: AudioDeviceID? = nil,
            failingStopSource: RecordingAudioSource? = nil,
            warningStore: FakeCaptureWarningStore? = nil,
            deniedPermissionSource: RecordingAudioSource? = nil
        ) {
            self.probe = probe
            self.failingSource = failingSource
            self.failingDeviceID = failingDeviceID
            self.failingStopSource = failingStopSource
            self.warningStore = warningStore
            self.deniedPermissionSource = deniedPermissionSource
        }

        func requestPermission(for source: RecordingAudioSource) async throws {
            if source == deniedPermissionSource {
                throw AudioCaptureError.microphonePermissionDenied
            }
        }

        func makeSession(
            for pipeline: AudioSourcePipeline,
            onWarning: @escaping AudioCaptureWarningHandler,
            onUnexpectedStop: @escaping AudioCaptureUnexpectedStopHandler
        ) -> any AudioCaptureSession {
            warningStore?.append(onWarning, for: pipeline.source)
            warningStore?.appendUnexpectedStop(onUnexpectedStop, for: pipeline.source)
            let deviceShouldFail = failingDeviceID.map { pipeline.captureDeviceID == $0 } ?? false
            return FakeAudioCaptureSession(
                source: pipeline.source,
                probe: probe,
                forcesEchoCancellation: pipeline.forcesEchoCancellationForExternalMicrophone,
                shouldFailStart: pipeline.source == failingSource || deviceShouldFail,
                shouldFailStop: pipeline.source == failingStopSource
            )
        }
    }

    private actor FakeAudioCaptureSession: AudioCaptureSession {
        let source: RecordingAudioSource
        let probe: RecordingRuntimeProbe
        let forcesEchoCancellation: Bool
        let shouldFailStart: Bool
        let shouldFailStop: Bool

        init(
            source: RecordingAudioSource,
            probe: RecordingRuntimeProbe,
            forcesEchoCancellation: Bool,
            shouldFailStart: Bool,
            shouldFailStop: Bool
        ) {
            self.source = source
            self.probe = probe
            self.forcesEchoCancellation = forcesEchoCancellation
            self.shouldFailStart = shouldFailStart
            self.shouldFailStop = shouldFailStop
        }

        func start() async throws {
            await probe.append(.captureConfiguration(
                source,
                forcesEchoCancellation: forcesEchoCancellation
            ))
            await probe.append(.captureStart(source))
            if shouldFailStart {
                throw FakeRuntimeError.captureStart
            }
        }

        func stop() async throws {
            await probe.append(.captureStop(source))
            if shouldFailStop {
                throw FakeRuntimeError.captureStop
            }
        }
    }

    private struct FakeRecognitionFactory: ProgressiveRecognitionSessionFactory {
        let probe: RecordingRuntimeProbe
        let failureMode: FakeRecognitionFailureMode
        let failingFinishSource: RecordingAudioSource?
        private let sessionPreparationCount = OSAllocatedUnfairLock(initialState: 0)

        init(
            probe: RecordingRuntimeProbe,
            failureMode: FakeRecognitionFailureMode = .none,
            failingFinishSource: RecordingAudioSource? = nil
        ) {
            self.probe = probe
            self.failureMode = failureMode
            self.failingFinishSource = failingFinishSource
        }

        func prepareModel(locale _: Locale) async throws {
            if failureMode == .modelPreparation {
                throw FakeRuntimeError.recognitionModelPreparation
            }
        }

        func prepareSession(
            locale _: Locale,
            source: RecordingAudioSource,
            sourceFormat _: AVAudioFormat?,
            bufferingMode _: AudioBufferBridge.BufferingMode,
            translateSegment _: ProgressiveSegmentTranslationHandler?
        ) async throws -> PreparedProgressiveRecognitionSession {
            let preparationIndex = sessionPreparationCount.withLock { count in defer { count += 1 }
                return count
            }
            if failureMode == .sessionPreparation || (failureMode == .sessionPreparationAfterInitial && preparationIndex >= 2) {
                throw FakeRuntimeError.recognitionSessionPreparation
            }
            let format = try #require(AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 16000,
                channels: 1,
                interleaved: false
            ))
            return PreparedProgressiveRecognitionSession(
                analyzerFormat: format,
                session: FakeRecognitionSession(
                    source: source,
                    probe: probe,
                    shouldFailStart: failureMode == .start,
                    shouldEmitFailureDuringStart: failureMode == .eventDuringStart,
                    shouldFailFinish: source == failingFinishSource
                )
            )
        }
    }

    private actor FakeRecognitionSession: ProgressiveRecognitionSession {
        nonisolated let pipelineID = UUID.v7()
        nonisolated let liveConsumer: AudioFrameRouter.LiveConsumer = { _ in true }

        private let source: RecordingAudioSource
        private let probe: RecordingRuntimeProbe
        private let shouldFailStart: Bool
        private let shouldEmitFailureDuringStart: Bool
        private let shouldFailFinish: Bool

        init(
            source: RecordingAudioSource,
            probe: RecordingRuntimeProbe,
            shouldFailStart: Bool,
            shouldEmitFailureDuringStart: Bool,
            shouldFailFinish: Bool
        ) {
            self.source = source
            self.probe = probe
            self.shouldFailStart = shouldFailStart
            self.shouldEmitFailureDuringStart = shouldEmitFailureDuringStart
            self.shouldFailFinish = shouldFailFinish
        }

        func start(
            recordingStartTime _: Date,
            recordingSessionId: UUID,
            onEvent: @escaping ProgressiveTranscriptionEventHandler
        ) async throws {
            await probe.append(.recognitionStart(source))
            if shouldFailStart {
                throw FakeRuntimeError.recognitionStart
            }
            if shouldEmitFailureDuringStart {
                await onEvent(.failure(
                    sessionId: recordingSessionId,
                    pipelineID: pipelineID,
                    sourceLabel: source.audioSource,
                    message: "recognition failed during start"
                ))
            }
        }

        func finish() async throws {
            await probe.append(.recognitionFinish(source))
            if shouldFailFinish {
                throw FakeRuntimeError.recognitionFinish
            }
        }

        func cancel() async {
            await probe.append(.recognitionCancel(source))
        }
    }

    private struct FakeBatchFactory: BatchRecordingSessionFactory {
        let probe: RecordingRuntimeProbe

        func makeSession(
            recordingSessionId _: UUID,
            recordingStartTime _: Date,
            sampleRate _: Double
        ) throws -> any BatchRecordingSession {
            try FakeBatchSession(probe: probe)
        }
    }

    private final class FakeBatchSession: BatchRecordingSession {
        let targetFormat: AVAudioFormat
        private let probe: RecordingRuntimeProbe

        init(probe: RecordingRuntimeProbe) throws {
            self.probe = probe
            targetFormat = try #require(AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: 16000,
                channels: 1,
                interleaved: false
            ))
        }

        func beginRangeConsumer(
            source: RecordingAudioSource,
            locale _: Locale,
            at _: Date,
            continuingFromActiveRange _: Bool
        ) async throws -> BatchRecordingConsumerAttachment {
            BatchRecordingConsumerAttachment(
                consumer: { _ in },
                origin: BatchRecordingRangeOrigin(
                    source: source,
                    startFrame: 0,
                    sessionRelativeOriginSeconds: 0
                )
            )
        }

        func rotateRanges(
            _ origins: [BatchRecordingRangeOrigin],
            locale _: Locale
        ) async throws -> [RecordingAudioSource: BatchRecordingRangeOrigin] {
            Dictionary(uniqueKeysWithValues: origins.map { ($0.source, $0) })
        }

        func endRangeForReconfiguration(source _: RecordingAudioSource) async throws {}

        func finish() async throws {
            await probe.append(.batchFinish)
        }

        func cancelPreservingAudio() async {
            await probe.append(.batchCancel)
        }
    }

    private actor FakeBatchScheduler: BatchTranscriptionScheduling {
        let probe: RecordingRuntimeProbe

        init(probe: RecordingRuntimeProbe) {
            self.probe = probe
        }

        func recoverAndEnqueue() async {}

        func enqueue(sessionId _: UUID) async {
            await probe.append(.batchEnqueue)
        }

        func isRunning(sessionId _: UUID) async -> Bool { false }
        func recordRecordingFailure(sessionId _: UUID, message: String) async { await probe.append(.batchRecordingFailure(message)) }
    }

    private enum FakeRuntimeError: Error {
        case captureStart
        case captureStop
        case recognitionModelPreparation
        case recognitionSessionPreparation
        case recognitionStart
        case recognitionFinish
    }
#endif

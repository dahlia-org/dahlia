import DahliaAI
import DahliaFoundation
import Foundation

#if canImport(Testing)
    import Testing
    @testable import DahliaUI

    @MainActor
    @Suite(.serialized)
    struct LiveSubtitleOverlayCoordinatorTests {
        @Test
        func overlayReadsEphemeralCaptionStoreInsteadOfAuthoritativeTranscript() throws {
            let fixture = try makeSettings()
            defer { fixture.cleanup() }
            let settings = fixture.settings
            settings.liveSubtitleOverlayEnabled = true

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: settings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [] },
                defaultInputDeviceIDProvider: { nil }
            )
            let sessionID = UUID.v7()
            viewModel.isListening = true
            viewModel.details.store.addSegment(
                TranscriptSegment(
                    sessionId: sessionID,
                    startTime: .now,
                    text: "Historical transcript",
                    isConfirmed: true,
                    audioSource: "system"
                )
            )
            viewModel.liveCaptionStore.start(sessionId: sessionID)
            viewModel.liveCaptionStore.apply(event: .finalized(
                TranscriptSegment(
                    sessionId: sessionID,
                    startTime: .now,
                    text: "Ephemeral live caption",
                    isConfirmed: true,
                    audioSource: "system"
                )
            ))
            let presenter = FakeLiveSubtitlePresenter()

            _ = LiveSubtitleOverlayCoordinator(
                viewModel: viewModel,
                liveSubtitleOverlayService: presenter
            )

            let payload = try #require(presenter.lastPayload)
            #expect(payload.entries.map(\.primaryText) == ["Ephemeral live caption"])
        }

        @Test
        func availableUpdateSlotConsumesStoreChangeSynchronously() throws {
            let fixture = try makeSettings()
            defer { fixture.cleanup() }
            let settings = fixture.settings
            settings.liveSubtitleOverlayEnabled = true

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: settings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [] },
                defaultInputDeviceIDProvider: { nil }
            )
            let sessionID = UUID.v7()
            viewModel.isListening = true
            viewModel.liveCaptionStore.start(sessionId: sessionID)
            let presenter = FakeLiveSubtitlePresenter()
            let coordinator = LiveSubtitleOverlayCoordinator(viewModel: viewModel, liveSubtitleOverlayService: presenter)

            viewModel.liveCaptionStore.apply(event: .preview(TranscriptSegment(
                sessionId: sessionID,
                startTime: .now,
                text: "Immediate preview",
                audioSource: "system"
            )))

            #expect(presenter.lastPayload?.entries.map(\.primaryText) == ["Immediate preview"])
            withExtendedLifetime(coordinator) {}
        }

        @Test
        func clearImmediatelyFollowedByFinalizedDoesNotHideOverlay() async throws {
            let fixture = try makeSettings()
            defer { fixture.cleanup() }
            let settings = fixture.settings
            settings.liveSubtitleOverlayEnabled = true

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: settings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [] },
                defaultInputDeviceIDProvider: { nil }
            )
            let sessionID = UUID.v7()
            let segmentID = UUID.v7()
            viewModel.isListening = true
            viewModel.liveCaptionStore.start(sessionId: sessionID)
            viewModel.liveCaptionStore.apply(event: .preview(TranscriptSegment(
                id: segmentID,
                sessionId: sessionID,
                startTime: .now,
                text: "Preview",
                audioSource: "system"
            )))
            let presenter = FakeLiveSubtitlePresenter()
            let coordinator = LiveSubtitleOverlayCoordinator(viewModel: viewModel, liveSubtitleOverlayService: presenter)
            let initialUpdateCount = presenter.updateCount

            viewModel.liveCaptionStore.apply(event: .clearPreview(sessionId: sessionID, sourceLabel: "system"))
            viewModel.liveCaptionStore.apply(event: .finalized(TranscriptSegment(
                id: segmentID,
                sessionId: sessionID,
                startTime: .now,
                text: "Final",
                isConfirmed: true,
                audioSource: "system"
            )))

            #expect(presenter.lastPayload?.entries.map(\.primaryText) == ["Preview"])
            #expect(presenter.updateCount == initialUpdateCount)
            let showedFinal = await waitUntil {
                presenter.lastPayload?.entries.map(\.primaryText) == ["Final"]
            }
            #expect(showedFinal)
            withExtendedLifetime(coordinator) {}
        }

        @Test
        func continuouslyChangingPreviewPublishesLatestAtBoundedCadence() async throws {
            let fixture = try makeSettings()
            defer { fixture.cleanup() }
            let settings = fixture.settings
            settings.liveSubtitleOverlayEnabled = true

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: settings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [] },
                defaultInputDeviceIDProvider: { nil }
            )
            let sessionID = UUID.v7()
            viewModel.isListening = true
            viewModel.liveCaptionStore.start(sessionId: sessionID)
            let presenter = FakeLiveSubtitlePresenter()
            let coordinator = LiveSubtitleOverlayCoordinator(
                viewModel: viewModel,
                liveSubtitleOverlayService: presenter
            )
            let clock = ContinuousClock()
            let end = clock.now.advanced(by: .seconds(1))
            var index = 0

            while clock.now < end {
                // Settings unrelated to captions must not bypass their publish cadence.
                settings.exportBatchSummaryToWorkspace = index.isMultiple(of: 2)
                viewModel.liveCaptionStore.apply(event: .preview(
                    TranscriptSegment(
                        sessionId: sessionID,
                        startTime: .now,
                        text: "Preview \(index)",
                        audioSource: "system"
                    )
                ))
                index += 1
                try await Task.sleep(for: .milliseconds(20))
            }

            let latestPreview = "Preview \(index - 1)"
            let showedLatestPreview = await waitUntil {
                presenter.lastPayload?.entries.map(\.primaryText) == [latestPreview]
            }
            #expect(showedLatestPreview)

            let payload = try #require(presenter.lastPayload)
            #expect(payload.entries.map(\.primaryText) == [latestPreview])
            let publishedPreviews = Set(presenter.payloadTextUpdates.compactMap(\.first).filter {
                $0.hasPrefix("Preview ")
            })
            #expect(publishedPreviews.count <= 7)
            withExtendedLifetime(coordinator) {}
        }

        @Test
        func microphoneSettingUpdatesVisibleCaptionsWhileRecording() async throws {
            let fixture = try makeSettings()
            defer { fixture.cleanup() }
            let settings = fixture.settings
            settings.liveSubtitleOverlayEnabled = true
            settings.liveSubtitleOverlaySegmentCount = 2
            settings.liveSubtitleSourceMode = .includeMicrophone

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: settings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [] },
                defaultInputDeviceIDProvider: { nil }
            )
            let sessionID = UUID.v7()
            viewModel.isListening = true
            viewModel.liveCaptionStore.start(sessionId: sessionID)
            viewModel.liveCaptionStore.apply(event: .finalized(
                TranscriptSegment(
                    sessionId: sessionID,
                    startTime: .now,
                    text: "Microphone",
                    isConfirmed: true,
                    audioSource: "mic"
                )
            ))
            viewModel.liveCaptionStore.apply(event: .finalized(
                TranscriptSegment(
                    sessionId: sessionID,
                    startTime: .now,
                    text: "System",
                    isConfirmed: true,
                    audioSource: "system"
                )
            ))
            let presenter = FakeLiveSubtitlePresenter()
            let coordinator = LiveSubtitleOverlayCoordinator(
                viewModel: viewModel,
                liveSubtitleOverlayService: presenter
            )

            #expect(presenter.lastPayload?.entries.map(\.primaryText) == ["Microphone", "System"])

            settings.includesMicrophoneInLiveSubtitles = false
            let hidMicrophone = await waitUntil {
                presenter.lastPayload?.entries.map(\.primaryText) == ["System"]
            }
            #expect(hidMicrophone)

            settings.includesMicrophoneInLiveSubtitles = true
            let restoredMicrophone = await waitUntil {
                presenter.lastPayload?.entries.map(\.primaryText) == ["Microphone", "System"]
            }
            #expect(restoredMicrophone)
            withExtendedLifetime(coordinator) {}
        }

        private func makeSettings() throws -> (settings: AppSettings, cleanup: () -> Void) {
            let suite = "LiveSubtitleOverlayCoordinatorTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            return (
                AppSettings(appearanceDefaults: defaults, generalDefaults: defaults),
                { defaults.removePersistentDomain(forName: suite) }
            )
        }

        private func waitUntil(_ predicate: @MainActor () -> Bool) async -> Bool {
            await pollUntil { predicate() }
        }
    }

#endif

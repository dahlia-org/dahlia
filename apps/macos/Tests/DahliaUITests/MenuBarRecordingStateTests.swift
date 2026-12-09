import DahliaAI
import DahliaCapture
import DahliaFoundation
@testable import DahliaUI
#if canImport(Testing)
    import CoreAudio
    import Foundation
    import os
    import Testing

    @MainActor
    struct MenuBarRecordingStateTests {
        private let testSettingsFixture: SettingsCatalogFixture
        private var testSettings: AppSettings { testSettingsFixture.settings }

        init() throws { testSettingsFixture = try SettingsCatalogFixture() }

        @Test
        func forwardsMenuSelections() {
            let viewModel = makeViewModel()
            let state = MenuBarRecordingState(viewModel: viewModel)

            state.selectMicrophone(.none)
            state.setSystemAudioEnabled(false)
            state.selectScreenshotSource(.entireDesktop)

            #expect(state.microphoneSelection == .none)
            #expect(viewModel.microphoneSelection == .none)
            #expect(!state.isSystemAudioEnabled)
            #expect(!viewModel.isSystemAudioEnabled)
            #expect(state.screenshotCaptureSource == .entireDesktop)
            #expect(viewModel.screenshotCapture.screenshotCaptureSource == .entireDesktop)
        }

        @Test
        func liveSubtitleLocaleIsIndependentOfFinalTranscription() {
            let settings = testSettings
            let previousValues = (
                settings.transcriptionLocale,
                settings.liveSubtitleLocale
            )
            defer {
                settings.transcriptionLocale = previousValues.0
                settings.liveSubtitleLocale = previousValues.1
            }
            settings.transcriptionLocale = "ja_JP"
            settings.liveSubtitleLocale = "de_DE"

            let viewModel = makeViewModel()
            let state = MenuBarRecordingState(viewModel: viewModel)

            state.selectLiveSubtitleLocale("en_US")
            #expect(state.transcriptionLocale == "ja_JP")
            #expect(state.liveSubtitleLocale == "en_US")

            state.selectLiveSubtitleLocale("fr_FR")
            #expect(state.transcriptionLocale == "ja_JP")
            #expect(state.liveSubtitleLocale == "fr_FR")
        }

        @Test
        func reflectsRelevantChangesFromCaptionViewModel() async {
            let microphone = MicrophoneDevice(id: 42, name: "Test Microphone")
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [microphone] },
                defaultInputDeviceIDProvider: { nil }
            )
            let state = MenuBarRecordingState(viewModel: viewModel)
            let window = ScreenshotWindowOption(
                id: 7,
                appName: "Test App",
                title: "Test Window",
                isOnScreen: true
            )

            await state.refreshAvailableMicrophones()
            viewModel.filteredLocales = [Locale(identifier: "en-US")]
            viewModel.screenshotCapture.availableWindows = [window]

            #expect(state.availableMicrophones == [microphone])
            #expect(state.filteredLocales.map(\.identifier) == ["en-US"])
            #expect(state.availableWindows == [window])
        }

        @Test
        func updatesSystemDefaultMicrophoneTitleFromPublishedValues() async {
            let input = OSAllocatedUnfairLock(
                initialState: MicrophoneInputSnapshot(
                    devices: [MicrophoneDevice(id: 1, name: "First Microphone")],
                    defaultDeviceID: 1
                )
            )
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { input.withLock(\.devices) },
                defaultInputDeviceIDProvider: { input.withLock(\.defaultDeviceID) }
            )
            let state = MenuBarRecordingState(viewModel: viewModel)
            await state.refreshAvailableMicrophones()

            input.withLock {
                $0.devices = [MicrophoneDevice(id: 2, name: "Second Microphone")]
                $0.defaultDeviceID = 2
            }
            await state.refreshAvailableMicrophones()

            #expect(state.systemDefaultMicrophoneTitle == L10n.sameAsSystem("Second Microphone"))
        }

        @Test
        func updatesRecordingAvailabilityFromRelevantAudioSelections() {
            let viewModel = makeViewModel()
            let state = MenuBarRecordingState(viewModel: viewModel)

            state.selectMicrophone(.none)
            state.setSystemAudioEnabled(false)
            #expect(!state.canBeginRecording)

            state.setSystemAudioEnabled(true)
            #expect(state.canBeginRecording)
        }

        private func makeViewModel() -> RecordingStore {
            RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: testSettings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                availableInputDevicesProvider: { [] },
                defaultInputDeviceIDProvider: { nil }
            )
        }
    }

    private struct MicrophoneInputSnapshot {
        var devices: [MicrophoneDevice]
        var defaultDeviceID: AudioDeviceID?
    }
#endif

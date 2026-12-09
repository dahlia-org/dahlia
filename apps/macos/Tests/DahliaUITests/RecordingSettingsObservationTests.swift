import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaCapture
    import Foundation
    import Testing
    @testable import DahliaUI

    @MainActor
    struct RecordingSettingsObservationTests {
        @Test
        func restorePreparationBlocksRecordingReservationUntilCancelled() throws {
            let fixture = try SettingsCatalogFixture()
            let settings = fixture.settings
            let runtime = TestPiRuntime { _ in TestPiTransport() }.service
            let model = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: settings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: runtime)),
                audioHardwareQueryService: AudioHardwareQueryService(
                    availableInputDevicesProvider: { [] }, defaultInputDeviceIDProvider: { nil }
                ),
                summaryGenerationRunner: SummaryService.runner(runtime: runtime)
            )
            #expect(settings.restoreState.beginPreparation())
            #expect(model.reserveRecordingStart() == nil)
            settings.restoreState.cancelPreparation()
            #expect(model.reserveRecordingStart() != nil)
        }

        @Test
        func composedFeaturesDoNotRetainRecordingAfterRelease() throws {
            let fixture = try SettingsCatalogFixture()
            var model: RecordingStore? = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: fixture.settings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                audioHardwareQueryService: AudioHardwareQueryService(
                    availableInputDevicesProvider: { [] }, defaultInputDeviceIDProvider: { nil }
                ),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            weak var recording = model
            let details = try #require(model?.details)
            let notes = try #require(model?.notes)
            #expect(model?.transcriptionLocale == fixture.settings.transcriptionLocale)
            model = nil
            #expect(recording == nil)
            // A panel can outlive the recording owner; its callbacks remain safe after that owner is gone.
            _ = notes
            #expect(details.currentMeetingId == nil)
        }

        @Test
        func injectedPreferencesDriveRecordingLocalesWithoutChangingOtherInstances() async throws {
            let suite = "RecordingSettingsObservationTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set("en-US", forKey: AppPreferences.transcriptionLocaleUserDefaultsKey)
            defaults.set("en-US", forKey: AppPreferences.liveSubtitleLocaleUserDefaultsKey)
            let settings = AppSettings(appearanceDefaults: defaults, generalDefaults: defaults)
            let model = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                settings: settings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                audioHardwareQueryService: AudioHardwareQueryService(
                    availableInputDevicesProvider: { [] }, defaultInputDeviceIDProvider: { nil }
                ),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            #expect(model.transcriptionLocale == "en-US")
            #expect(model.liveSubtitleLocale == "en-US")
            settings.transcriptionLocale = "ja-JP"
            settings.liveSubtitleLocale = "ja-JP"
            #expect(await pollUntil { model.transcriptionLocale == "ja-JP" && model.liveSubtitleLocale == "ja-JP" })
            #expect(defaults.string(forKey: AppPreferences.transcriptionLocaleUserDefaultsKey) == "ja-JP")
        }
    }
#endif

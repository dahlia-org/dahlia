import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaCapture
    import Foundation
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    @MainActor
    struct RecordingSettingsObservationTests {
        @Test
        func restorePreparationBlocksRecordingReservationUntilCancelled() throws {
            let fixture = try SettingsCatalogFixture()
            let settings = fixture.settings
            let runtime = PiRuntimeService()
            let model = RecordingStore(
                resources: .application,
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
        func injectedPreferencesDriveRecordingLocalesWithoutChangingOtherInstances() async throws {
            let suite = "RecordingSettingsObservationTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set("en-US", forKey: AppPreferences.transcriptionLocaleUserDefaultsKey)
            defaults.set("en-US", forKey: AppPreferences.liveSubtitleLocaleUserDefaultsKey)
            let settings = AppSettings(appearanceDefaults: defaults, generalDefaults: defaults)
            let model = RecordingStore(
                resources: .application,
                settings: settings,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: PiRuntimeService())),
                audioHardwareQueryService: AudioHardwareQueryService(
                    availableInputDevicesProvider: { [] }, defaultInputDeviceIDProvider: { nil }
                ),
                summaryGenerationRunner: SummaryService.runner(runtime: PiRuntimeService())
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

import DahliaFoundation
@testable import DahliaCapture
#if canImport(Testing)
    import Testing

    struct RecordingSessionPlannerTests {
        @Test(arguments: [TranscriptionMode.realtime, .batch], [(false, false), (false, true), (true, false), (true, true)])
        func recognitionChangesPreserveTheDurableLane(mode: TranscriptionMode, live: (Bool, Bool)) {
            let (subtitles, draft) = live
            let original = TranscriptionSessionPlan(finalMode: mode, liveSubtitlesEnabled: subtitles, liveTranscriptDraftEnabled: draft)
            var updated = original
            updated.liveSubtitlesEnabled.toggle()
            let planner = RecordingSessionPlanner(original)
            if mode == .realtime || draft {
                #expect(planner.recognitionChange(to: updated) == .keep)
            } else {
                #expect(planner.recognitionChange(to: updated) == (subtitles ? .detach : .attach))
            }
            #expect(planner.inputBuffering == (mode == .batch ? .lowLatency(maximumInputCount: 64) : .lossless))
            #expect(planner.frameBuffering == (mode == .batch ? .lowLatency(maximumFrameCount: 8) : .lossless))
        }

        @Test func sourceChangesKeepTheLastSourceAndDetectDeviceAndEchoChanges() throws {
            let original = RecordingSessionController.SourceConfiguration(source: .microphone, captureDeviceID: 10)
            let replacement = RecordingSessionController.SourceConfiguration(source: .microphone, captureDeviceID: 20)
            let echo = RecordingSessionController.SourceConfiguration(
                source: .microphone,
                captureDeviceID: 10,
                forcesEchoCancellationForExternalMicrophone: true
            )
            #expect(try RecordingSessionPlanner.sourceChange(enabled: true, current: nil, requested: original, activeSourceCount: 1) == .add)
            #expect(try RecordingSessionPlanner.sourceChange(enabled: true, current: original, requested: original, activeSourceCount: 1) == .keep)
            for changed in [replacement, echo] {
                #expect(try RecordingSessionPlanner
                    .sourceChange(enabled: true, current: original, requested: changed, activeSourceCount: 1) == .replace)
            }
            #expect(try RecordingSessionPlanner.sourceChange(enabled: false, current: nil, requested: original, activeSourceCount: 1) == .keep)
            #expect(try RecordingSessionPlanner.sourceChange(enabled: false, current: original, requested: original, activeSourceCount: 2) == .remove)
            #expect(throws: RecordingSessionControllerError.self) {
                try RecordingSessionPlanner.sourceChange(enabled: false, current: original, requested: original, activeSourceCount: 1)
            }
        }

        @Test func preparationKeepsTheFirstConfigurationForEachSourceInStableOrder() {
            let first = RecordingSessionController.SourceConfiguration(source: .microphone, captureDeviceID: 10)
            let duplicate = RecordingSessionController.SourceConfiguration(source: .microphone, captureDeviceID: 20)
            let system = RecordingSessionController.SourceConfiguration(source: .system)
            let result = RecordingSessionPlanner.configurations([system, first, duplicate])
            #expect(result == [first, system].sorted { $0.source.rawValue < $1.source.rawValue })
        }
    }
#endif

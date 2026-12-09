import DahliaFoundation

/// Pure policy for preparation and reconfiguration; runtime resources stay with the controller.
package struct RecordingSessionPlanner {
    package enum RecognitionChange: Equatable { case keep, attach, detach }
    package enum SourceChange: Equatable { case keep, add, replace, remove }

    package let plan: TranscriptionSessionPlan

    package init(_ plan: TranscriptionSessionPlan) { self.plan = plan }

    package var inputBuffering: AudioBufferBridge.BufferingMode {
        plan.recordsBatchAudio ? .lowLatency(maximumInputCount: 64) : .lossless
    }

    package var frameBuffering: LiveAudioFrameWorker.BufferingMode {
        plan.recordsBatchAudio ? .lowLatency(maximumFrameCount: 8) : .lossless
    }

    package func recognitionChange(to updated: TranscriptionSessionPlan) -> RecognitionChange {
        guard plan.finalMode == .batch else { return .keep }
        if !plan.requiresLiveRecognition, updated.requiresLiveRecognition { return .attach }
        if plan.requiresLiveRecognition, !updated.requiresLiveRecognition { return .detach }
        return .keep
    }

    package static func sourceChange(
        enabled: Bool,
        current: RecordingSessionController.SourceConfiguration?,
        requested: RecordingSessionController.SourceConfiguration,
        activeSourceCount: Int
    ) throws -> SourceChange {
        if enabled {
            guard let current else { return .add }
            return current == requested ? .keep : .replace
        }
        guard current != nil else { return .keep }
        guard activeSourceCount > 1 else { throw RecordingSessionControllerError.noAudioSource }
        return .remove
    }

    package static func configurations(
        _ configurations: [RecordingSessionController.SourceConfiguration]
    ) -> [RecordingSessionController.SourceConfiguration] {
        var seen: Set<RecordingAudioSource> = []
        return configurations
            .sorted { $0.source.rawValue < $1.source.rawValue }
            .filter { seen.insert($0.source).inserted }
    }

    package static func sortedSources(_ sources: some Sequence<RecordingAudioSource>) -> [RecordingAudioSource] {
        sources.sorted { $0.rawValue < $1.rawValue }
    }
}

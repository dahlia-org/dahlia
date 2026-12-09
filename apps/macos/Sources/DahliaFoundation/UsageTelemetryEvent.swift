import Foundation

package enum UsageTelemetryEvent: Equatable, Sendable {
    package enum Lifecycle<FailureStage: RawRepresentable & Equatable & Sendable>: Equatable, Sendable
        where FailureStage.RawValue == String {
        case started
        case completed
        case failed(FailureStage)

        fileprivate var signalSuffix: String {
            switch self {
            case .started: "started"
            case .completed: "completed"
            case .failed: "failed"
            }
        }

        fileprivate var failureStage: String? {
            guard case let .failed(stage) = self else { return nil }
            return stage.rawValue
        }
    }

    package enum TranscriptionModeValue: String, CaseIterable, Sendable {
        case realtime
        case batch
    }

    package enum AudioSources: String, CaseIterable, Sendable {
        case microphone
        case systemAudio
        case microphoneAndSystemAudio
    }

    package enum RecordingFailureStage: String, CaseIterable, Sendable {
        case start
        case capture
        case stop
        case persistence
    }

    package enum MeetingScope: String, CaseIterable, Sendable {
        case new
        case continued
    }

    package enum RecordingTrigger: String, CaseIterable, Sendable {
        case quick
        case scheduled
    }

    package enum TranscriptionFailureStage: String, CaseIterable, Sendable {
        case start
        case persistence
        case transcription
    }

    package enum SummaryFailureStage: String, CaseIterable, Sendable {
        case generation
    }

    package enum ExportFailureStage: String, CaseIterable, Sendable {
        case export
    }

    package enum SummaryTrigger: String, CaseIterable, Sendable {
        case manual
        case automaticAfterBatch
    }

    package enum ExportTrigger: String, CaseIterable, Sendable {
        case manual
        case summaryGeneration
    }

    package enum ExportDestination: String, CaseIterable, Sendable {
        case workspace = "vault" // Published telemetry allowlist value.
        case localFiles
    }

    // swiftlint:disable:next enum_case_associated_values_count
    case recording(
        Lifecycle<RecordingFailureStage>,
        mode: TranscriptionModeValue,
        sources: AudioSources,
        meetingScope: MeetingScope,
        duration: TimeInterval?,
        trigger: RecordingTrigger? = nil
    )
    case transcription(Lifecycle<TranscriptionFailureStage>, mode: TranscriptionModeValue)
    case summary(Lifecycle<SummaryFailureStage>, trigger: SummaryTrigger)
    case export(Lifecycle<ExportFailureStage>, destination: ExportDestination, trigger: ExportTrigger)
    case aiChatPromptSubmitted

    package var signalName: String {
        switch self {
        case let .recording(lifecycle, _, _, _, _, _):
            "Dahlia.Recording.\(lifecycle.signalSuffix)"
        case let .transcription(lifecycle, _):
            "Dahlia.Transcription.\(lifecycle.signalSuffix)"
        case let .summary(lifecycle, _):
            "Dahlia.Summary.\(lifecycle.signalSuffix)"
        case let .export(lifecycle, _, _):
            "Dahlia.Export.\(lifecycle.signalSuffix)"
        case .aiChatPromptSubmitted:
            "Dahlia.AIChat.promptSubmitted"
        }
    }

    package var parameters: [String: String] {
        switch self {
        case let .recording(lifecycle, mode, sources, meetingScope, _, trigger):
            parameters(
                [
                    "transcriptionMode": mode.rawValue,
                    "audioSources": sources.rawValue,
                    "meetingScope": meetingScope.rawValue,
                    "trigger": trigger?.rawValue,
                ].compactMapValues { $0 },
                failureStage: lifecycle.failureStage
            )
        case let .transcription(lifecycle, mode):
            parameters(["transcriptionMode": mode.rawValue], failureStage: lifecycle.failureStage)
        case let .summary(lifecycle, trigger):
            parameters(["trigger": trigger.rawValue], failureStage: lifecycle.failureStage)
        case let .export(lifecycle, destination, trigger):
            parameters(
                ["destination": destination.rawValue, "trigger": trigger.rawValue],
                failureStage: lifecycle.failureStage
            )
        case .aiChatPromptSubmitted:
            [:]
        }
    }

    package var floatValue: Double? {
        guard case let .recording(.completed, _, _, _, duration?, _) = self else { return nil }
        return min(360, max(0, (duration / 60).rounded()))
    }

    private func parameters(
        _ base: [String: String],
        failureStage: String?
    ) -> [String: String] {
        var result = base
        result["stage"] = failureStage
        return result
    }
}

package extension UsageTelemetryEvent.TranscriptionModeValue {
    init(_ mode: TranscriptionMode) {
        self = mode == .realtime ? .realtime : .batch
    }
}

package extension UsageTelemetryEvent.AudioSources {
    init?(sources: Set<RecordingAudioSource>) {
        let hasMicrophone = sources.contains(.microphone)
        let hasSystemAudio = sources.contains(.system)
        switch (hasMicrophone, hasSystemAudio) {
        case (true, true): self = .microphoneAndSystemAudio
        case (true, false): self = .microphone
        case (false, true): self = .systemAudio
        case (false, false): return nil
        }
    }
}

/// Best-effort diagnostics never take part in recording or persistence drain.
package protocol UsageTelemetryRecording: Sendable {
    @MainActor func record(_ event: UsageTelemetryEvent)
}

package typealias UsageTelemetryReporter = @MainActor (UsageTelemetryEvent) -> Void

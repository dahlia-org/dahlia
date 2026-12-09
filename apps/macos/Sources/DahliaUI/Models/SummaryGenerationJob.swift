import DahliaFoundation
import Foundation

/// A single meeting-scoped summary generation and its optional exports.
@MainActor @Observable
package final class SummaryGenerationJob: Identifiable {
    package let id: UUID
    package var recordingSessionID: UUID?
    package var stageLabel: String?
    package var task: Task<Void, Never>?
    package var cancel: (() -> Void)?
    package var retry: (() -> Void)?
    package var persistFailureDismissal: (() async throws -> Void)?
    package var isCancelled = false
    package let meetingId: UUID
    package let meetingName: String
    package let startedAt: Date
    package let transcriptionOnly: Bool
    package let progress = SummaryProgressState()

    package init(
        id: UUID = .v7(),
        meetingId: UUID,
        meetingName: String,
        includesTranscription: Bool = false,
        transcriptionOnly: Bool = false,
        startedAt: Date = .now
    ) {
        self.id = id
        self.meetingId = meetingId
        self.meetingName = meetingName
        self.startedAt = startedAt
        self.transcriptionOnly = transcriptionOnly
        if includesTranscription {
            progress.transcription = .running
        }
    }

    package func showStage(_ stage: String) {
        stageLabel = switch stage {
        case "uploading": L10n.processingUploading
        case "transcribing": L10n.processingTranscribing
        case "summarizing": L10n.processingSummarizing
        case "generating": L10n.processingGenerating
        case "saving": L10n.processingSaving
        default: L10n.waiting
        }
        progress.transcriptionProgress = nil
        if stage == "summarizing" { progress.transcription = .completed }
    }

    package var hasFailure: Bool {
        stepStatuses.contains(where: \.isFailed)
    }

    package var isFinished: Bool {
        isCancelled || stepStatuses.allSatisfy(\.isTerminal)
    }

    package func configureExports(_ options: SummaryExportOptions) {
        progress.workspaceExport = options.exportsToWorkspace ? .pending : .skipped
    }

    private var stepStatuses: [SummaryProgressState.StepStatus] {
        [progress.transcription, progress.summaryGeneration, progress.workspaceExport]
    }
}

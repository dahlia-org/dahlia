import DahliaFoundation
import Foundation

package struct SummaryGenerationRunnerInput: Sendable {
    package let promptContext: SummaryPromptContext
    package let transcriptText: String
    package let noteText: String?
    package let screenshots: [MeetingScreenshotRecord]
    package let recordingSessions: [RecordingSessionTimeline]
    package let generationSettings: SummaryGenerationSettings

    package init(
        promptContext: SummaryPromptContext,
        transcriptText: String,
        noteText: String? = nil,
        screenshots: [MeetingScreenshotRecord],
        recordingSessions: [RecordingSessionTimeline],
        generationSettings: SummaryGenerationSettings
    ) {
        self.promptContext = promptContext
        self.transcriptText = transcriptText
        self.noteText = noteText
        self.screenshots = screenshots
        self.recordingSessions = recordingSessions
        self.generationSettings = generationSettings
    }
}

package typealias SummaryGenerationRunner = @isolated(any) @Sendable (SummaryGenerationRunnerInput) async throws -> SummaryService.GeneratedSummary

import Foundation

/// Accepts persisted work without depending on a window, selection, or an AI implementation.
package protocol PostRecordingSummaryTrigger: Sendable {
    func triggerSummary(_ request: PostRecordingSummaryRequest) async throws
}

package struct PostRecordingSummaryRequest: Sendable {
    package let jobID: UUID
    package let sessionID: UUID
    package let meetingID: UUID
    package let workspaceURL: URL?
    package let options: SummaryGenerationOptions
    package let generationSettings: SummaryGenerationSettings

    package init(
        jobID: UUID,
        sessionID: UUID,
        meetingID: UUID,
        workspaceURL: URL?,
        options: SummaryGenerationOptions,
        generationSettings: SummaryGenerationSettings
    ) {
        self.jobID = jobID
        self.sessionID = sessionID
        self.meetingID = meetingID
        self.workspaceURL = workspaceURL
        self.options = options
        self.generationSettings = generationSettings
    }
}

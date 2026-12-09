import AppKit
import DahliaFoundation
import Foundation

extension SummaryWorkflowStore {
    package func copyCurrentSummary(for destination: SummaryShareRenderer.Destination) {
        guard let document = currentSummaryDocument, canShareCurrentSummary else { return }
        let meetingId = currentMeetingId
        let changeCount = NSPasteboard.general.changeCount
        let screenshots = (context()?.screenshots ?? []).filter { document.referencedScreenshotIds.contains($0.id) }
        let dbQueue = currentDbQueue
        let heading = L10n.actionItems
        let contentProvider = self.contentProvider
        Task { [weak self] in
            do {
                let resolved = destination == .googleDocs
                    ? try await contentProvider.resolved(screenshots, dbQueue: dbQueue) : screenshots
                let content = await Self.renderForSharing(document, heading: heading, destination: destination, screenshots: resolved)
                guard let self, self.currentMeetingId == meetingId,
                      NSPasteboard.general.changeCount == changeCount,
                      content.markdown.nilIfBlank != nil else { return }
                SummaryPasteboardWriter.write(content)
            } catch {
                self?.setErrorMessage(L10n.screenshotDownloadFailed(error.localizedDescription), meetingId: meetingId)
            }
        }
    }

    @concurrent private nonisolated static func renderForSharing(
        _ document: SummaryDocument,
        heading: String,
        destination: SummaryShareRenderer.Destination,
        screenshots: [MeetingScreenshotRecord]
    ) async -> SummaryShareContent {
        SummaryShareRenderer.render(document: document, actionItemsHeading: heading, for: destination, screenshots: screenshots)
    }
}

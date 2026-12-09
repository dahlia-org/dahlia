import DahliaFoundation
import Foundation

package extension WorkspaceSummaryExportService.LockedSummaryExportRequest {
    init(
        workspaceURL: URL,
        workspaceID: UUID,
        meetingID: UUID,
        dbQueue: AppDataStore,
        document: SummaryDocument,
        summaryFileName: String,
        summaryMarkdown: String,
        isAlreadyPersisted: Bool = false,
        previousWorkspaceRelativePath: String? = nil,
        previousWorkspaceID: UUID? = nil
    ) {
        self.init(
            workspaceURL: workspaceURL,
            workspaceID: workspaceID,
            meetingID: meetingID,
            dbQueue: dbQueue.writer,
            document: document,
            summaryFileName: summaryFileName,
            summaryMarkdown: summaryMarkdown,
            isAlreadyPersisted: isAlreadyPersisted,
            previousWorkspaceRelativePath: previousWorkspaceRelativePath,
            previousWorkspaceID: previousWorkspaceID
        )
    }
}

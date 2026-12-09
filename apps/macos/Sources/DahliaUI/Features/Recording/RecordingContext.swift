import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation

package struct RecordingContext {
    package let meetingId: UUID?
    package let store: TranscriptStore
    package var projectURL: URL?
    package let projectId: UUID?
    package let projectName: String?
    package var workspaceURL: URL?
    package let dbQueue: (any WriteDatabase)?
    package let batchTranscriptionState: BatchTranscriptionState?

    package init(
        meetingId: UUID? = nil,
        store: TranscriptStore,
        projectURL: URL? = nil,
        projectId: UUID? = nil,
        projectName: String? = nil,
        workspaceURL: URL? = nil,
        dbQueue: (any WriteDatabase)? = nil,
        batchTranscriptionState: BatchTranscriptionState? = nil
    ) {
        self.meetingId = meetingId
        self.store = store
        self.projectURL = projectURL
        self.projectId = projectId
        self.projectName = projectName
        self.workspaceURL = workspaceURL
        self.dbQueue = dbQueue
        self.batchTranscriptionState = batchTranscriptionState
    }
}

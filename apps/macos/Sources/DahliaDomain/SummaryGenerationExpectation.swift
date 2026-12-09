import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// The generated result may replace only the content against which it was requested.
package struct SummaryGenerationExpectation: Codable, Sendable {
    package let summaryDocument: String?
    package let transcriptID: UUID?
    package var recordingSessionID: UUID?
    package var jobID: UUID?

    package init(summaryDocument: String?, transcriptID: UUID?, recordingSessionID: UUID? = nil, jobID: UUID? = nil) {
        self.summaryDocument = summaryDocument
        self.transcriptID = transcriptID
        self.recordingSessionID = recordingSessionID
        self.jobID = jobID
    }

    package func validate(meetingID: UUID, in db: Database) throws {
        guard try SummaryBodyRecord.fetchOne(db, key: meetingID)?.document == summaryDocument,
              try TranscriptRecord.current(meetingID, in: db)?.id == transcriptID else { throw TextContentError.changed }
        if let recordingSessionID {
            guard let processing = try RecordingProcessingSummaryState.load(sessionID: recordingSessionID, in: db),
                  processing.id == jobID, processing.stage != "cancelled" else { throw CancellationError() }
        }
    }
}

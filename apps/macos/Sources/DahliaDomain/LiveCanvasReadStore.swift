import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct LiveCanvasReadStore: Sendable {
    private let database: DatabaseReadAccess
    package init(database: any DatabaseReader) { self.database = DatabaseReadAccess(reader: database) }

    package func lastPositions(meetingID: UUID) async throws -> (speech: Int64, screenshot: Int64) {
        try await database.read { try LiveCanvasTranscript.lastPositions(meetingID: meetingID, in: $0) }
    }

    package func snapshot(meetingID: UUID, after position: Int64, screenshotAfter: Int64) async throws -> LiveCanvasTranscript.Snapshot {
        try await database.read { try LiveCanvasTranscript.snapshot(meetingID: meetingID, after: position, screenshotAfter: screenshotAfter, in: $0) }
    }

    package func batch(meetingID: UUID, after position: Int64, screenshotAfter: Int64) async throws -> LiveCanvasTranscript.Snapshot {
        try await database.read { db in
            try LiveCanvasTranscript.Snapshot(
                lines: ArraySlice(LiveCanvasTranscript.lines(meetingID: meetingID, after: position, in: db)),
                screenshots: ArraySlice(LiveCanvasTranscript.screenshots(meetingID: meetingID, after: screenshotAfter, in: db))
            )
        }
    }
}

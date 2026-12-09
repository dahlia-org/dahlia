import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct MeetingCanvasPresentationStore: Sendable {
    private let database: any DatabaseWriter
    package init(database: any DatabaseWriter) { self.database = database }

    package struct Display: Sendable {
        package let canvas: MeetingCanvas?
        package let meetingName: String?
    }

    package func changes(meetingID: UUID) -> AsyncThrowingStream<Void, any Error> {
        databaseProjection(in: database, observation: ValueObservation.tracking(
            region: MeetingCanvasRecord.filter(key: meetingID),
            MeetingRecord.select(Column("name")).filter(key: meetingID),
            fetch: { _ in () }
        ))
    }

    package func display(meetingID: UUID) async throws -> Display {
        try await database.read { db in
            let canvas = try MeetingCanvasRecord.fetchOne(db, key: meetingID).map { try MeetingCanvas(data: Data($0.body.utf8)) }
            return try Display(canvas: canvas, meetingName: MeetingRecord.fetchOne(db, key: meetingID)?.name)
        }
    }

    package func delete(meetingID: UUID) async throws {
        _ = try await database.write { try MeetingCanvasRecord.deleteOne($0, key: meetingID) }
    }
}

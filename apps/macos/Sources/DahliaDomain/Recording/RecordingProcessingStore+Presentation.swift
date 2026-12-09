import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension RecordingProcessingStore {
    func load(sessionId: UUID) async throws -> RecordingProcessing? {
        try await reader.read { db in try RecordingProcessing.load(sessionID: sessionId, in: db)
        }
    }

    func saveForRecordingStart(processing: RecordingProcessing, sessionId: UUID) async throws {
        try await database.write { db in try processing.saveForRecordingStart(sessionID: sessionId, in: db)
        }
    }
}

import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Only the summary commit fields are interpreted here; JSON updates preserve the captured runtime settings.
struct RecordingProcessingSummaryState: Decodable {
    let id: UUID
    let stage: String
    let summaryApplied: Bool?

    static func load(sessionID: UUID, in db: Database) throws -> Self? {
        guard let json = try RecordingSessionRecord.fetchOne(db, key: sessionID)?.processingJSON else { return nil }
        return try JSONDecoder().decode(Self.self, from: Data(json.utf8))
    }
}

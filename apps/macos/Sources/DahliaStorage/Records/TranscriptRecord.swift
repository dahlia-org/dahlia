import DahliaFoundation
import Foundation
import GRDB

/// Latest descriptor only.
package struct TranscriptRecord: Codable, Sendable {
    package var meetingId: UUID
    package var sessionId: UUID?
    package var infoJSON: String

    package var info: TranscriptInfo {
        get throws { try StoredValueJSON.decoder.decode(TranscriptInfo.self, from: Data(infoJSON.utf8)) }
    }

    package init(meetingId: UUID, sessionId: UUID? = nil, info: TranscriptInfo) throws {
        self.meetingId = meetingId
        self.sessionId = sessionId
        let data = try StoredValueJSON.encoder.encode(info)
        var stored = try StoredValueJSON.decoder.decode([String: JSONValue].self, from: data)
        stored.removeValue(forKey: "status")
        self.infoJSON = try String(decoding: StoredValueJSON.encoder.encode(stored), as: UTF8.self)
    }
}

extension TranscriptRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "transcripts"
}

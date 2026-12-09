import DahliaFoundation
import Foundation
import GRDB

/// A retained local M4A archive and its preparation metadata.
package struct RecordingArchiveRecord: Codable, Sendable {
    package enum CodingKeys: String, CodingKey {
        case sessionId
        case meetingId
        case workspaceId = "workspace_id"
        case number
        case audioJSON
        case preparedJSON
        case state
        case retryAt
        case failureCode
        case verifiedAt
    }

    package var sessionId: UUID
    package var meetingId: UUID
    package var workspaceId: UUID
    package var number: Int?
    package var audioJSON = "{}"
    package var preparedJSON = "{}"
    package var state = "pending"
    package var retryAt: Date?
    package var failureCode: String?
    package var verifiedAt: Date?

    package var audio: [String: RecordingArchivedAudio] {
        get throws { try StoredValueJSON.decoder.decode([String: RecordingArchivedAudio].self, from: Data(audioJSON.utf8)) }
    }

    /// Whether a saved local archive is available for retranscription.
    package init(
        sessionId: UUID,
        meetingId: UUID,
        workspaceId: UUID,
        number: Int? = nil,
        audioJSON: String = "{}",
        preparedJSON: String = "{}",
        state: String = "pending",
        retryAt: Date? = nil,
        failureCode: String? = nil,
        verifiedAt: Date? = nil
    ) {
        self.sessionId = sessionId
        self.meetingId = meetingId
        self.workspaceId = workspaceId
        self.number = number
        self.audioJSON = audioJSON
        self.preparedJSON = preparedJSON
        self.state = state
        self.retryAt = retryAt
        self.failureCode = failureCode
        self.verifiedAt = verifiedAt
    }
}

extension RecordingArchiveRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "recording_archives"

    package static func isAvailable(sessionId: UUID, in db: Database) throws -> Bool {
        guard let archive = try fetchOne(db, key: sessionId) else { return false }
        return archive.state == "saved" && archive.preparedJSON != "{}"
    }
}

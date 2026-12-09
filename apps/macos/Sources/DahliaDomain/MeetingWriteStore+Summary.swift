import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension MeetingWriteStore {
    func applyGeneratedSummary(
        toMeetingId meetingId: UUID,
        document: SummaryDocument,
        tags: [String],
        expectation: SummaryGenerationExpectation? = nil
    ) throws {
        try database.write { db in
            try expectation?.validate(meetingID: meetingId, in: db)
            let processing = try expectation?.recordingSessionID.flatMap { try RecordingProcessingSummaryState.load(sessionID: $0, in: db) }
            if processing?.summaryApplied == true {
                guard try SummaryBodyRecord.fetchOne(db, key: meetingId)?.document == document.databaseJSONString() else {
                    throw TextContentError.changed
                }
                return
            }
            guard var meeting = try MeetingRecord.fetchOne(db, key: meetingId) else { return }

            let existingSummary = try SummaryContent.fetchOne(db, key: meetingId)
            let normalizedTitle = SummaryGeneratedMetadata.normalizedTitle(document.title)
            if let normalizedTitle {
                meeting.name = normalizedTitle
            }
            if let description = SummaryGeneratedMetadata.normalizedDescription(document.description) {
                meeting.description = description
            }
            meeting.updatedAt = Date()
            try meeting.update(db)

            let record = try SummaryContent(
                meetingId: meetingId,
                title: normalizedTitle ?? existingSummary?.title ?? "",
                document: document.databaseJSONString(),
                createdAt: existingSummary?.createdAt ?? Date()
            )
            try record.save(db)
            _ = try SummaryExportRecord
                .filter(Column("meetingId") == meetingId)
                .deleteAll(db)

            try Self.mergeGeneratedSummaryTags(tags, meetingId: meetingId, in: db)
            if let sessionID = expectation?.recordingSessionID, let processing {
                let expected = try SummaryGenerationExpectation(
                    summaryDocument: document.databaseJSONString(), transcriptID: expectation?.transcriptID,
                    recordingSessionID: sessionID, jobID: processing.id
                )
                let encoded = try String(decoding: JSONEncoder().encode(expected), as: UTF8.self)
                try db.execute(
                    sql: """
                    UPDATE recording_sessions SET processingJSON = json_remove(
                        json_set(processingJSON, '$.summaryApplied', json('true'), '$.summaryExpectation', json(?), '$.stage', 'saving'),
                        '$.error', '$.failureDismissed') WHERE id = ?
                    """,
                    arguments: [encoded, sessionID]
                )
            }
        }
    }

    static func mergeGeneratedSummaryTags(
        _ tags: [String], meetingId: UUID, in db: Database
    ) throws {
        let tagNames = Array(Set(tags.filter { !$0.isEmpty }))
        if !tagNames.isEmpty {
            let existingTags = try TagRecord
                .filter(tagNames.contains(Column("name")))
                .fetchAll(db)
            let existingByName = Dictionary(uniqueKeysWithValues: existingTags.compactMap { tag in
                tag.id.map { (tag.name, $0) }
            })

            for name in tagNames {
                let tagId: Int64
                if let existingId = existingByName[name] {
                    tagId = existingId
                } else {
                    let newTag = TagRecord(
                        name: name,
                        colorHex: SummaryWriteLimits.generatedTagColorHex,
                        createdAt: Date()
                    )
                    try newTag.insert(db)
                    tagId = db.lastInsertedRowID
                }

                try db.execute(
                    sql: "INSERT OR IGNORE INTO meeting_tags (meetingId, tagId) VALUES (?, ?)",
                    arguments: [meetingId, tagId]
                )
            }
        }
    }

}

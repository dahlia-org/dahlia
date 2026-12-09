import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct SummaryGenerationSourceAvailability: Equatable, Sendable {
    package var generationSettings: WorkspaceGenerationSettings?
    package var sourceCheckFailed = false
    package let meetingCount: Int
    package let transcriptCount: Int
    package let audioCount: Int
    package let supportedSources: Set<SummaryGenerationSource>

    package func isAvailable(_ source: SummaryGenerationSource) -> Bool {
        supportedSources.contains(source) && availableCount(for: source) == meetingCount
    }

    package func availableCount(for source: SummaryGenerationSource) -> Int {
        switch source {
        case .transcript: transcriptCount
        case .audio: audioCount
        }
    }

    package var preferredSource: SummaryGenerationSource? {
        if isAvailable(.transcript) { return .transcript }
        if isAvailable(.audio) { return .audio }
        return nil
    }

    package init(
        generationSettings: WorkspaceGenerationSettings? = nil,
        sourceCheckFailed: Bool = false,
        meetingCount: Int,
        transcriptCount: Int,
        audioCount: Int,
        supportedSources: Set<SummaryGenerationSource>
    ) {
        self.generationSettings = generationSettings
        self.sourceCheckFailed = sourceCheckFailed
        self.meetingCount = meetingCount
        self.transcriptCount = transcriptCount
        self.audioCount = audioCount
        self.supportedSources = supportedSources
    }
}

package extension SummaryGenerationSourceAvailability {
    static func load(
        meetingIDs: Set<UUID>,
        supportedSources: Set<SummaryGenerationSource>,
        dbQueue: any DatabaseWriter
    ) async throws -> Self {
        try await dbQueue.read { db in
            var transcriptCount = 0
            var audioCount = 0

            for meetingID in meetingIDs {
                if try hasTranscript(meetingID: meetingID, in: db) { transcriptCount += 1 }
                let hasAudio = try Self.hasAudio(meetingID: meetingID, in: db)
                if hasAudio {
                    audioCount += 1
                }
            }

            return Self(
                meetingCount: meetingIDs.count,
                transcriptCount: transcriptCount,
                audioCount: audioCount,
                supportedSources: supportedSources
            )
        }
    }

    static func hasTranscript(
        meetingID: UUID,
        in db: Database
    ) throws -> Bool {
        let texts = try String.fetchCursor(
            db,
            sql: """
            SELECT b.text
            FROM transcript_segments s
            JOIN transcript_segment_bodies b ON b.segmentId = s.id
            WHERE s.meetingId = ?
            """,
            arguments: [meetingID]
        )
        while let text = try texts.next() {
            if text.nilIfBlank != nil { return true }
        }
        return false
    }

    static func hasAudio(meetingID: UUID, in db: Database) throws -> Bool {
        let sessions = try RecordingSessionRecord
            .filter(Column("meetingId") == meetingID)
            .filter(Column("transcriptionMode") == "batch" && Column("batchDiscardedAt") == nil)
            .fetchAll(db)
        guard !sessions.isEmpty else { return false }
        return try sessions.allSatisfy {
            guard $0.endedAt != nil else { return false }
            return try RecordingArchiveRecord.isAvailable(sessionId: $0.id, in: db)
        }
    }
}

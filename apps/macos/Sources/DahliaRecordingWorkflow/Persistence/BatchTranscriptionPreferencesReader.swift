import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct BatchTranscriptionPreferencesContext: Sendable {
    package let supportedLocales: [Locale]
    package let fallbackCandidates: BatchLanguageDetectionCandidateSnapshot

    package init(supportedLocales: [Locale], fallbackCandidates: BatchLanguageDetectionCandidateSnapshot) {
        self.supportedLocales = supportedLocales
        self.fallbackCandidates = fallbackCandidates
    }
}

package struct BatchTranscriptionConfirmationPreferences: Sendable {
    package let localeIdentifier: String
    package let languageSelection: BatchTranscriptionLanguageSelection
    package let automaticLanguageCandidateSnapshot: BatchLanguageDetectionCandidateSnapshot?

    package static func fallback(localeIdentifier: String) -> Self {
        Self(
            localeIdentifier: localeIdentifier,
            languageSelection: .manual(localeIdentifier: localeIdentifier),
            automaticLanguageCandidateSnapshot: nil
        )
    }
}

package enum BatchTranscriptionPreferencesAccess {
    package static func read(
        sessionId: UUID,
        suggestedLocaleIdentifier: String,
        confirmationSessionIds: [UUID]? = nil,
        context: BatchTranscriptionPreferencesContext,
        in db: Database
    ) throws -> BatchTranscriptionConfirmationPreferences {
        let stored = try storedPreferences(sessionId: sessionId, confirmationSessionIds: confirmationSessionIds, in: db)
        guard let session = stored.0 else { return .fallback(localeIdentifier: suggestedLocaleIdentifier) }
        let captured = session.processingJSON.flatMap { try? JSONDecoder().decode(RecordingProcessing.self, from: Data($0.utf8)) }
        let legacyTranscription = captured?.workspaceSettings?.legacyTranscription
        let preservesStoredSelection = session.isBatchRetranscriptionPending
            || (session.batchLastError?.nilIfBlank != nil && session.batchAttemptCount > 0)
        let localeIdentifier = preservesStoredSelection
            ? session.batchSelectedLocaleIdentifier ?? stored.1 ?? suggestedLocaleIdentifier
            : captured?.localeIdentifier ?? stored.1 ?? suggestedLocaleIdentifier
        let languageSelection: BatchTranscriptionLanguageSelection = if preservesStoredSelection {
            if session.batchLanguageDetectionMode == .automatic {
                .automatic
            } else if session.batchSelectedLocaleIdentifier == nil, stored.2 > 1 {
                .recorded
            } else {
                .manual(localeIdentifier: localeIdentifier)
            }
        } else if confirmationSessionIds == nil,
                  (captured?.automaticLanguageDetection ?? legacyTranscription?.automaticLanguageDetection) == true {
            .automatic
        } else if stored.2 > 1 {
            .recorded
        } else {
            .manual(localeIdentifier: localeIdentifier)
        }
        let storedCandidates = preservesStoredSelection ? session.batchAutomaticLanguageCandidatesJSON
            .flatMap { try? BatchLanguageDetectionCandidateSnapshot.decode($0) } : nil
        let automaticLanguageCandidateSnapshot = storedCandidates
            ?? (confirmationSessionIds == nil ? captured?.automaticLanguageCandidates : nil)
            ?? (confirmationSessionIds == nil ? legacyTranscription.map { settings in
                BatchLanguageDetectionCandidateResolver.candidates(
                    scope: settings.languageScope,
                    enabledLocaleIdentifiers: Set(settings.languageIdentifiers),
                    supportedLocales: context.supportedLocales
                ).snapshot
            } : nil)
            ?? context.fallbackCandidates
        return BatchTranscriptionConfirmationPreferences(
            localeIdentifier: localeIdentifier, languageSelection: languageSelection,
            automaticLanguageCandidateSnapshot: automaticLanguageCandidateSnapshot
        )
    }

    private static func storedPreferences(
        sessionId: UUID, confirmationSessionIds: [UUID]?, in db: Database
    ) throws -> (RecordingSessionRecord?, String?, Int) {
        let session = try RecordingSessionRecord.fetchOne(db, key: sessionId)
        let localeIdentifier = try String.fetchOne(
            db,
            sql: """
            SELECT ranges.localeIdentifier
            FROM recording_audio_segment_ranges AS ranges
            JOIN recording_audio_segments AS segments ON segments.id = ranges.audioSegmentId
            WHERE segments.recordingSessionId = ?
            ORDER BY segments.segmentIndex, ranges.startFrame
            LIMIT 1
            """,
            arguments: [sessionId]
        )
        guard let session else { return (nil, localeIdentifier, 0) }
        let localeCount: Int
        if let confirmationSessionIds, !confirmationSessionIds.isEmpty {
            let placeholders = Array(repeating: "?", count: confirmationSessionIds.count).joined(separator: ",")
            localeCount = try Int.fetchOne(
                db,
                sql: """
                SELECT COUNT(DISTINCT ranges.localeIdentifier)
                FROM recording_audio_segment_ranges AS ranges
                JOIN recording_audio_segments AS segments ON segments.id = ranges.audioSegmentId
                WHERE segments.recordingSessionId IN (\(placeholders))
                """,
                arguments: StatementArguments(confirmationSessionIds)
            ) ?? 0
        } else {
            let confirmsOnlySelectedSession = session.batchLastError?.nilIfBlank != nil
            localeCount = try Int.fetchOne(
                db,
                sql: """
                SELECT COUNT(DISTINCT ranges.localeIdentifier)
                FROM recording_audio_segment_ranges AS ranges
                JOIN recording_audio_segments AS segments ON segments.id = ranges.audioSegmentId
                JOIN recording_sessions AS sessions ON sessions.id = segments.recordingSessionId
                WHERE segments.recordingSessionId = ?
                   OR (? = 0
                       AND sessions.meetingId = ?
                       AND sessions.transcriptionMode = ?
                       AND sessions.endedAt IS NOT NULL
                       AND sessions.batchCompletedAt IS NULL
                       AND sessions.batchDiscardedAt IS NULL
                       AND sessions.batchLastError IS NULL
                       AND sessions.batchLastAttemptAt IS NULL
                       AND sessions.batchAttemptCount = 0)
                """,
                arguments: [
                    sessionId,
                    confirmsOnlySelectedSession ? 1 : 0,
                    session.meetingId,
                    TranscriptionMode.batch.rawValue,
                ]
            ) ?? 0
        }
        return (session, localeIdentifier, localeCount)
    }

}

import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Persisted with the recording, before capture begins. Settings changes never alter this operation.
package struct RecordingProcessing: Codable, Sendable {
    package enum Stage: String, Codable { case recorded, transcribing, uploading, generating, summarizing, saving, succeeded, failed, cancelled }
    package var id: UUID
    package let automatic: Bool
    package let liveDraft: Bool
    package let localeIdentifier: String
    package var automaticLanguageDetection: Bool?
    package var automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?
    package let method: RecordingProcessingMethod
    package var options: SummaryGenerationOptions
    package var generationSettings: SummaryGenerationSettings
    package let workspaceSettings: WorkspaceGenerationSettings?
    package var summaryMode: WorkspaceGenerationSettings.SummaryMode?
    package var sessionIDs: [UUID] = []
    package var stage: Stage = .recorded {
        didSet {
            if stage != .failed { failureDismissed = nil }
        }
    }

    package var error: String?
    package var failedStage: Stage?
    package var summaryExpectation: SummaryGenerationExpectation?
    package var generatedSummary: GeneratedSummary?
    package var summaryApplied: Bool?
    package var transcriptionOnly: Bool?
    package var failureDismissed: Bool?

    /// Starts again with a new identity, so a late result of the attempt being retried is ignored.
    package mutating func prepareRetry() {
        id = .v7()
        summaryExpectation?.jobID = id
        stage = method == .transcript ? .transcribing : .uploading
        error = nil
    }

    package static func load(sessionID: UUID, in db: Database) throws -> Self? {
        guard let json = try RecordingSessionRecord.fetchOne(db, key: sessionID)?.processingJSON else { return nil }
        return try JSONDecoder().decode(Self.self, from: Data(json.utf8))
    }

    package func saveForRecordingStart(sessionID: UUID, in db: Database) throws {
        guard let session = try RecordingSessionRecord.fetchOne(db, key: sessionID) else { throw CocoaError(.fileNoSuchFile) }
        var captured = self
        captured.sessionIDs = try RecordingSessionRecord
            .filter(Column("meetingId") == session.meetingId)
            .filter(Column("transcriptionMode") == "batch" && Column("batchDiscardedAt") == nil)
            .order(Column("startedAt").asc).fetchAll(db).map(\.id)
        try captured.save(sessionID: sessionID, in: db)
    }

    package func save(sessionID: UUID, in db: Database) throws {
        let json = try String(decoding: JSONEncoder().encode(self), as: UTF8.self)
        try db.execute(sql: "UPDATE recording_sessions SET processingJSON = ? WHERE id = ?", arguments: [json, sessionID])
    }

    package init(
        id: UUID,
        automatic: Bool,
        liveDraft: Bool,
        localeIdentifier: String,
        automaticLanguageDetection: Bool? = nil,
        automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot? = nil,
        method: RecordingProcessingMethod,
        options: SummaryGenerationOptions,
        generationSettings: SummaryGenerationSettings,
        workspaceSettings: WorkspaceGenerationSettings? = nil,
        summaryMode: WorkspaceGenerationSettings.SummaryMode? = nil,
        sessionIDs: [UUID] = [],
        stage: Stage = .recorded,
        error: String? = nil,
        failedStage: Stage? = nil,
        summaryExpectation: SummaryGenerationExpectation? = nil,
        generatedSummary: GeneratedSummary? = nil,
        summaryApplied: Bool? = nil,
        transcriptionOnly: Bool? = nil,
        failureDismissed: Bool? = nil
    ) {
        self.id = id
        self.automatic = automatic
        self.liveDraft = liveDraft
        self.localeIdentifier = localeIdentifier
        self.automaticLanguageDetection = automaticLanguageDetection
        self.automaticLanguageCandidates = automaticLanguageCandidates
        self.method = method
        self.options = options
        self.generationSettings = generationSettings
        self.workspaceSettings = workspaceSettings
        self.summaryMode = summaryMode
        self.sessionIDs = sessionIDs
        self.stage = stage
        self.error = error
        self.failedStage = failedStage
        self.summaryExpectation = summaryExpectation
        self.generatedSummary = generatedSummary
        self.summaryApplied = summaryApplied
        self.transcriptionOnly = transcriptionOnly
        self.failureDismissed = failureDismissed
    }
}

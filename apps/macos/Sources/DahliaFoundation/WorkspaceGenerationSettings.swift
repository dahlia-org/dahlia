import Foundation

/// Shared generation defaults, stored with the Workspace and captured by each job.
package struct WorkspaceGenerationSettings: Codable, Equatable, Sendable {
    package enum SummaryMode: String, Codable, CaseIterable, Identifiable, Sendable {
        case local, remote
        package var id: Self { self }
    }

    package enum Workflow: String, Codable, CaseIterable, Identifiable, Sendable {
        case transcribeThenSummarize, combined
        package var id: Self { self }
    }

    package struct RemoteProcessing: Codable, Equatable, Sendable {
        package var workflow: Workflow = .combined
        package var summaryModel: String?
        package var reasoningEffort: String?
        package var transcriptSummaryModel: String?
        package var transcriptSummaryReasoningEffort: String?
        package init(
            workflow: Workflow = .combined,
            summaryModel: String? = nil,
            reasoningEffort: String? = nil,
            transcriptSummaryModel: String? = nil,
            transcriptSummaryReasoningEffort: String? = nil
        ) {
            self.workflow = workflow
            self.summaryModel = summaryModel
            self.reasoningEffort = reasoningEffort
            self.transcriptSummaryModel = transcriptSummaryModel
            self.transcriptSummaryReasoningEffort = transcriptSummaryReasoningEffort
        }
    }

    package struct Processing: Codable, Equatable, Sendable {
        /// Transcription location. Summary routing follows Workspace ownership.
        package var location: SummaryMode = .local
        package var remote = RemoteProcessing()
        package init(
            location: SummaryMode = .local,
            remote: RemoteProcessing = RemoteProcessing()
        ) {
            self.location = location
            self.remote = remote
        }
    }

    package struct Summary: Codable, Equatable, Sendable {
        package var style: SummaryStyle = .detailed
        package var detailLevel: SummaryDetailLevel { style.detailLevel }
        package init(
            style: SummaryStyle = .detailed
        ) {
            self.style = style
        }
    }

    package struct ImageAnalysis: Codable, Equatable, Sendable {
        package var enabled = true
        package var model: String?
        package var reasoningEffort: String?
        package var fallbackModel: String?
        package init(
            enabled: Bool = true,
            model: String? = nil,
            reasoningEffort: String? = nil,
            fallbackModel: String? = nil
        ) {
            self.enabled = enabled
            self.model = model
            self.reasoningEffort = reasoningEffort
            self.fallbackModel = fallbackModel
        }
    }

    /// Retained only to decode older settings with a separate screenshot selection model.
    package struct ScreenshotSelection: Codable, Equatable, Sendable {
        package var model: String?
        package var reasoningEffort: String?
        package init(
            model: String? = nil,
            reasoningEffort: String? = nil
        ) {
            self.model = model
            self.reasoningEffort = reasoningEffort
        }
    }

    package struct LocalProcessing: Codable, Equatable, Sendable {
        package var model = "gpt-5.6-luna"
        package var reasoningEffort = "high"
        package var fallbackModel: String?
        package init(
            model: String = "gpt-5.6-luna",
            reasoningEffort: String = "high",
            fallbackModel: String? = nil
        ) {
            self.model = model
            self.reasoningEffort = reasoningEffort
            self.fallbackModel = fallbackModel
        }
    }

    package struct LegacyTranscription: Codable, Equatable, Sendable {
        package var localeIdentifier: String
        package var automaticLanguageDetection: Bool
        package var languageScope: TranscriptionLanguageScope
        package var languageIdentifiers: [String]
        package var liveTranscriptDraft: Bool
        package init(
            localeIdentifier: String,
            automaticLanguageDetection: Bool,
            languageScope: TranscriptionLanguageScope,
            languageIdentifiers: [String],
            liveTranscriptDraft: Bool
        ) {
            self.localeIdentifier = localeIdentifier
            self.automaticLanguageDetection = automaticLanguageDetection
            self.languageScope = languageScope
            self.languageIdentifiers = languageIdentifiers
            self.liveTranscriptDraft = liveTranscriptDraft
        }
    }

    package var processing = Processing()
    package var summary = Summary()
    package var outputLanguage: SummaryLanguage = .ja
    package var local = LocalProcessing()
    package var imageAnalysis = ImageAnalysis()
    package var automaticProcessing = true
    package var liveTranscriptDraft = false
    package private(set) var legacyTranscription: LegacyTranscription?

    package init(
        processing: Processing = Processing(),
        summary: Summary = Summary(),
        outputLanguage: SummaryLanguage = .ja,
        local: LocalProcessing = LocalProcessing(),
        imageAnalysis: ImageAnalysis = ImageAnalysis(),
        automaticProcessing: Bool = true,
        liveTranscriptDraft: Bool = false
    ) {
        self.processing = processing
        self.summary = summary
        self.outputLanguage = outputLanguage
        self.local = local
        self.imageAnalysis = imageAnalysis
        self.automaticProcessing = automaticProcessing
        self.liveTranscriptDraft = liveTranscriptDraft
    }

    private enum CodingKeys: String, CodingKey {
        case processing, summary, outputLanguage, local, automaticProcessing, liveTranscriptDraft, transcription, imageAnalysis
        case screenshotSelection
    }

    package init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        processing = try values.decodeIfPresent(Processing.self, forKey: .processing) ?? Processing()
        summary = try values.decodeIfPresent(Summary.self, forKey: .summary) ?? Summary()
        outputLanguage = try values.decodeIfPresent(SummaryLanguage.self, forKey: .outputLanguage) ?? .ja
        local = try values.decodeIfPresent(LocalProcessing.self, forKey: .local) ?? LocalProcessing()
        imageAnalysis = try values.decodeIfPresent(ImageAnalysis.self, forKey: .imageAnalysis) ?? ImageAnalysis()
        let legacySelection = try values.decodeIfPresent(ScreenshotSelection.self, forKey: .screenshotSelection)
        if imageAnalysis.model == nil, imageAnalysis.reasoningEffort == nil {
            imageAnalysis.model = legacySelection?.model
            imageAnalysis.reasoningEffort = legacySelection?.reasoningEffort
        }
        automaticProcessing = try values.decodeIfPresent(Bool.self, forKey: .automaticProcessing) ?? true
        legacyTranscription = try values.decodeIfPresent(LegacyTranscription.self, forKey: .transcription)
        liveTranscriptDraft = try values.decodeIfPresent(Bool.self, forKey: .liveTranscriptDraft)
            ?? legacyTranscription?.liveTranscriptDraft ?? false
    }

    package func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(processing, forKey: .processing)
        try values.encode(summary, forKey: .summary)
        try values.encode(outputLanguage, forKey: .outputLanguage)
        try values.encode(local, forKey: .local)
        try values.encode(imageAnalysis, forKey: .imageAnalysis)
        try values.encode(automaticProcessing, forKey: .automaticProcessing)
        if liveTranscriptDraft {
            try values.encode(true, forKey: .liveTranscriptDraft)
        }
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.processing == rhs.processing && lhs.summary == rhs.summary && lhs.outputLanguage == rhs.outputLanguage
            && lhs.local == rhs.local && lhs.automaticProcessing == rhs.automaticProcessing
            && lhs.liveTranscriptDraft == rhs.liveTranscriptDraft && lhs.imageAnalysis == rhs.imageAnalysis
    }

    package mutating func setTranscriptSummaryModel(_ model: String?) {
        processing.remote.transcriptSummaryModel = model
        if processing.location == .local { processing.remote.summaryModel = nil }
    }

    package mutating func setTranscriptSummaryReasoningEffort(_ effort: String?) {
        processing.remote.transcriptSummaryReasoningEffort = effort
        if processing.location == .local { processing.remote.reasoningEffort = nil }
    }

}

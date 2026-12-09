package struct SummaryGenerationOptions: Codable, Equatable {
    package let exportOptions: SummaryExportOptions
    package let detailLevel: SummaryDetailLevel?
    package let source: SummaryGenerationSource?
    package var overrides: Overrides?
    package let useSavedTranscript: Bool?

    package struct Overrides: Codable, Equatable {
        package var outputLanguage: SummaryLanguage?
        package var model: String?
        package var reasoningEffort: String?

        package func isModelAvailable(defaultModel: String, modelIDs: [String], allowsAutomatic: Bool) -> Bool {
            let effectiveModel = model ?? defaultModel
            return effectiveModel.isEmpty ? allowsAutomatic : modelIDs.contains(effectiveModel)
        }

        package mutating func selectModel(_ model: String?, defaultReasoningEffort: String?) {
            guard self.model != model else { return }
            self.model = model
            reasoningEffort = model == nil ? nil : defaultReasoningEffort
        }

        package init(outputLanguage: SummaryLanguage? = nil, model: String? = nil, reasoningEffort: String? = nil) {
            self.outputLanguage = outputLanguage
            self.model = model
            self.reasoningEffort = reasoningEffort
        }
    }

    package func applying(to settings: WorkspaceGenerationSettings, usesServer: Bool) -> WorkspaceGenerationSettings {
        var settings = settings
        if let detailLevel { settings.summary.style = SummaryStyle(detailLevel: detailLevel) }
        if let language = overrides?.outputLanguage { settings.outputLanguage = language }
        if !usesServer {
            if let model = overrides?.model { settings.local.model = model }
            if let effort = overrides?.reasoningEffort { settings.local.reasoningEffort = effort }
        } else if source == .transcript {
            if let model = overrides?.model { settings.processing.remote.transcriptSummaryModel = model.nilIfBlank }
            if let effort = overrides?.reasoningEffort { settings.processing.remote.transcriptSummaryReasoningEffort = effort.nilIfBlank }
        } else {
            if let model = overrides?.model { settings.processing.remote.summaryModel = model.nilIfBlank }
            if let effort = overrides?.reasoningEffort { settings.processing.remote.reasoningEffort = effort.nilIfBlank }
        }
        return settings
    }

    package init(
        exportOptions: SummaryExportOptions,
        detailLevel: SummaryDetailLevel? = nil,
        source: SummaryGenerationSource? = nil,
        overrides: Overrides? = nil,
        useSavedTranscript: Bool? = nil
    ) {
        self.exportOptions = exportOptions
        self.detailLevel = detailLevel
        self.source = source
        self.overrides = overrides
        self.useSavedTranscript = useSavedTranscript
    }

    package static let manual = Self(exportOptions: .manual)

    package static func merging(_ options: [Self]) -> Self {
        Self(
            exportOptions: .merging(options.map(\.exportOptions)),
            detailLevel: options.compactMap(\.detailLevel).max { $0.mergePriority < $1.mergePriority },
            source: options.compactMap(\.source).first,
            overrides: options.compactMap(\.overrides).first,
            useSavedTranscript: !options.isEmpty && options.allSatisfy { $0.useSavedTranscript == true } ? true : nil
        )
    }
}

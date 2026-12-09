import DahliaAI
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class AIModelCatalog {
    package private(set) var models: [AIModel] = []
    package private(set) var isLoading = false
    package private(set) var hasAttemptedLoad = false
    package private(set) var errorMessage: String?
    @ObservationIgnored private var loadGeneration = 0

    package var modelChanges: RevisionSignal { service.modelChanges }
    private let service: PiRuntimeService

    package init(service: PiRuntimeService) {
        self.service = service
    }

    package func load(forceRefresh: Bool = false, prepare: @Sendable () async throws -> Void = {}) async {
        loadGeneration += 1
        let generation = loadGeneration
        hasAttemptedLoad = true
        isLoading = true
        errorMessage = nil
        defer {
            if loadGeneration == generation {
                isLoading = false
            }
        }

        do {
            try await prepare()
            let loadedModels = try await service.models(forceRefresh: forceRefresh)
            guard loadGeneration == generation, !Task.isCancelled else { return }
            models = loadedModels
            if models.isEmpty {
                errorMessage = L10n.piNoModels
            }
        } catch is CancellationError {
            if loadGeneration == generation {
                errorMessage = nil
            }
        } catch {
            guard loadGeneration == generation else { return }
            models = []
            errorMessage = error.localizedDescription
        }
    }

    package var canRetry: Bool {
        hasAttemptedLoad && models.isEmpty
    }

    package func matchingModel(_ saved: String) -> AIModel? {
        PiRuntimeService.matchingModel(saved, in: models, directory: service.directory)
    }

    package func imageAnalysisDefaultModel() -> String {
        ScreenshotAnalysisService.defaultModel(in: models, directory: service.directory)
    }

    package func resolvedSelection(current: String) -> String? {
        let current = current.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = AgentRequest(model: current, developerInstructions: "", inputs: [], outputSchema: Data())
        return (try? PiRuntimeService.resolvedModel(for: request, in: models, directory: service.directory))?.model
    }

    package func selectionToPersist(current: String) -> String? {
        let resolved = resolvedSelection(current: current)
        return resolved == current.trimmingCharacters(in: .whitespacesAndNewlines) ? nil : resolved
    }

    package func effortOptions(modelID: String) -> [ReasoningEffortOption] {
        guard let model = resolvedModel(modelID: modelID) else { return [] }
        if !model.supportedReasoningEfforts.isEmpty {
            return model.supportedReasoningEfforts
        }
        return [
            ReasoningEffortOption(
                reasoningEffort: model.defaultReasoningEffort,
                description: ""
            ),
        ]
    }

    package func resolvedEffort(current: String, modelID: String) -> String? {
        guard models.contains(where: { $0.model == modelID }) else { return nil }
        let options = effortOptions(modelID: modelID)
        guard !options.isEmpty else { return nil }
        let current = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if options.contains(where: { $0.reasoningEffort == current }) {
            return current
        }
        if options.contains(where: { $0.reasoningEffort == ReasoningEffortOption.defaultValue }) {
            return ReasoningEffortOption.defaultValue
        }
        if let modelDefault = resolvedModel(modelID: modelID)?.defaultReasoningEffort,
           options.contains(where: { $0.reasoningEffort == modelDefault }) {
            return modelDefault
        }
        return options.first?.reasoningEffort
    }

    private func resolvedModel(modelID: String) -> AIModel? {
        models.first(where: { $0.model == modelID })
            ?? models.first(where: \AIModel.isDefault)
            ?? PiRuntimeService.ownProvidersFirst(models, directory: service.directory, \.first)
    }
}

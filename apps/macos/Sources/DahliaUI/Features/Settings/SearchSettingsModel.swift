import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class SearchSettingsModel {
    package private(set) var phase = "pending"
    package private(set) var completedCount = 0
    package private(set) var totalCount = 0
    package private(set) var pendingJobCount = 0
    package private(set) var processingJobCount = 0
    package private(set) var lastErrorCode: String?
    package private(set) var lastImageAnalysisError: String?
    package private(set) var isRequestingRebuild = false

    @ObservationIgnored private let database: AppDatabaseManager?
    @ObservationIgnored private let searchIndexer: BackgroundJobWorker?
    @ObservationIgnored private let failureReporter: BackgroundJobWorker.FailureReporter
    @ObservationIgnored private var reportedFailures: Set<SearchFailureDiagnostic> = []

    package init(
        database: AppDatabaseManager?,
        searchIndexer: BackgroundJobWorker? = nil,
        failureReporter: @escaping BackgroundJobWorker.FailureReporter = { FeatureErrorReporter.captureSearchFailure($0) }
    ) {
        self.database = database
        self.searchIndexer = searchIndexer
        self.failureReporter = failureReporter
    }

    package var progress: Double {
        guard totalCount > 0 else { return phase == "ready" ? 1 : 0 }
        return min(1, Double(completedCount) / Double(totalCount))
    }

    package func refresh() async {
        guard let database else { return }
        do {
            let snapshot = try await database.searchIndex.settingsSnapshot()
            phase = snapshot.phase
            completedCount = snapshot.completedCount
            totalCount = snapshot.totalCount
            pendingJobCount = snapshot.pendingJobCount
            processingJobCount = snapshot.processingJobCount
            lastErrorCode = snapshot.lastErrorCode
            switch snapshot.lastImageAnalysisError {
            case "CodexAppServerError": lastImageAnalysisError = L10n.searchLegacyImageAnalysisError
            case "CodexConfigurationError": lastImageAnalysisError = L10n.aiAccountConfigurationNotReady
            case "ScreenshotAnalysisError": lastImageAnalysisError = L10n.searchInvalidImageAnalysisResponse
            case let message? where message.hasPrefix("Requested Codex model is unavailable: "):
                lastImageAnalysisError = L10n.piRequestedModelUnavailable(String(message.dropFirst("Requested Codex model is unavailable: ".count)))
            default: lastImageAnalysisError = snapshot.lastImageAnalysisError
            }
        } catch {
            recordFailure(error)
        }
    }

    package func rebuildFullTextIndex(dictionaryConfiguration: SearchDictionaryConfiguration? = nil) async {
        guard let searchIndexer, !isRequestingRebuild else { return }
        isRequestingRebuild = true
        defer { isRequestingRebuild = false }
        do {
            if let dictionaryConfiguration {
                try await searchIndexer.changeSearchDictionaries(dictionaryConfiguration)
            } else {
                try await searchIndexer.requestRebuild()
            }
            await refresh()
        } catch {
            recordFailure(error)
        }
    }

    private func recordFailure(_ error: any Error) {
        guard !Task.isCancelled, let diagnostic = SearchFailureDiagnostic(error: error, operation: .indexing) else { return }
        lastErrorCode = error.localizedDescription
        if reportedFailures.insert(diagnostic).inserted {
            failureReporter(diagnostic)
        }
    }

}

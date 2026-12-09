import DahliaDomain
import DahliaFoundation
import Foundation

package protocol ScreenshotAnalyzing: Sendable {
    func analyze(_ screenshots: [ScreenshotAnalysisInput]) async throws -> [ScreenshotAnalysis]
}

package enum ScreenshotAnalysisError: LocalizedError {
    case invalidBatchSize
    case invalidResponse

    package var errorDescription: String? {
        switch self {
        case .invalidBatchSize: L10n.searchInvalidImageAnalysisBatch
        case .invalidResponse: L10n.searchInvalidImageAnalysisResponse
        }
    }
}

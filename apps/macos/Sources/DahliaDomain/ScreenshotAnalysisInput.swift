import DahliaFoundation
import Foundation

package struct ScreenshotAnalysisInput: Sendable {
    package let id: UUID
    package let imageData: Data?
    package let mimeType: String
    package var outputLanguage: SummaryLanguage = .ja
    package var model: String?
    package var fallbackModel: String?
    package init(
        id: UUID,
        imageData: Data?,
        mimeType: String,
        outputLanguage: SummaryLanguage = .ja,
        model: String? = nil,
        fallbackModel: String? = nil
    ) {
        self.id = id
        self.imageData = imageData
        self.mimeType = mimeType
        self.outputLanguage = outputLanguage
        self.model = model
        self.fallbackModel = fallbackModel
    }
}

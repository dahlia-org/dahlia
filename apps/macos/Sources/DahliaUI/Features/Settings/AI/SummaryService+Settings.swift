import DahliaAI
import DahliaDomain

package extension SummaryService {
    @MainActor
    static func summaryGenerationInstructions(
        settings: AppSettings
    ) -> String {
        summaryGenerationInstructions(generationSettings: .current(settings))
    }

}

import Foundation

public extension L10n {
    static var reasoningEffort: String { String(localized: "Reasoning Effort", bundle: bundle) }

    static var imageAnalysisModelDescription: String { String(
        localized: "Used for searchable image text and captions, and for choosing useful screenshots before summary generation.",
        bundle: bundle
    ) }

    static var reasoningEffortDescription: String { String(
        localized: "Controls how much reasoning Pi uses for each summary.",
        bundle: bundle
    ) }
    static var reasoningEffortNone: String { String(localized: "None", bundle: bundle) }
    static var reasoningEffortMinimal: String { String(localized: "Minimal", bundle: bundle) }
    static var reasoningEffortLow: String { String(localized: "Low", bundle: bundle) }
    static var reasoningEffortMedium: String { String(localized: "Medium", bundle: bundle) }
    static var reasoningEffortHigh: String { String(localized: "High", bundle: bundle) }
    static var reasoningEffortExtraHigh: String { String(localized: "Extra High", bundle: bundle) }
    static var reasoningEffortMax: String { String(localized: "Max", bundle: bundle) }
    static var reasoningEffortUltra: String { String(localized: "Ultra", bundle: bundle) }
    static var summaryDetailLevel: String { String(localized: "Detail Level", bundle: bundle) }
    static var summaryDetailLevelDescription: String { String(
        localized: "Controls how much information is included in each summary.",
        bundle: bundle
    ) }
    static var summaryDetailConcise: String { String(localized: "Concise", bundle: bundle) }
    static var summaryDetailStandard: String { String(localized: "Standard", bundle: bundle) }
    static var summaryDetailDetailed: String { String(localized: "Detailed", bundle: bundle) }
    static var summaryDetailMax: String { String(localized: "Event Play-by-Play", bundle: bundle) }
    static var summaryDetailEventSession: String { String(localized: "Event Session", bundle: bundle) }
    static var summaryOutputLanguage: String { String(localized: "Output Language", bundle: bundle) }
    static var llmErrorEmptyResponse: String { String(localized: "Empty response from server", bundle: bundle) }
}

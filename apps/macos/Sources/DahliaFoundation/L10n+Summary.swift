import Foundation

public extension L10n {

    // MARK: - Summary

    static var runningTasks: String { String(localized: "Running Tasks", bundle: bundle) }
    static var generatingSummary: String { String(localized: "Generating summary...", bundle: bundle) }
    static var summaryGenerationFailed: String { String(localized: "Could not generate the summary.", bundle: bundle) }
    static var noSummaryYet: String { String(localized: "No summary has been generated yet.", bundle: bundle) }
    static var summaryImageUnavailable: String { String(localized: "Summary image unavailable", bundle: bundle) }
    static var openSummary: String { String(localized: "Open Summary", bundle: bundle) }
    static var generateSummary: String { String(localized: "Generate Summary", bundle: bundle) }
    static var share: String { String(localized: "Share", bundle: bundle) }
    static var shareSummary: String { String(localized: "Share Summary", bundle: bundle) }
    static var exportToGoogleDrive: String { String(localized: "share.exportToGoogleDrive", bundle: bundle) }
    static var exportToGoogleDrivePrompt: String { String(localized: "share.exportToGoogleDrivePrompt", bundle: bundle) }
    static var copySummaryForGoogleDocs: String { String(localized: "Copy for Google Docs", bundle: bundle) }
    static var copySummaryForSlack: String { String(localized: "Copy for Slack", bundle: bundle) }
}

import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

package extension BackgroundJobWorker {
    init(
        dbQueue: any WriteDatabase,
        screenshotAnalyzer: any ScreenshotAnalyzing,
        preferences: PreferencesAccess = PreferencesAccess(),
        inferenceSettingsResolver: (@Sendable (WorkspaceRecord) -> AccountInferenceSettings)? = nil,
        failureReporter: @escaping FailureReporter = { FeatureErrorReporter.captureSearchFailure($0) }
    ) {
        let resolver = inferenceSettingsResolver ?? { workspace in
            preferences.withDefaults { AccountInferenceSettings(workspace: workspace, defaults: $0) }
        }
        self.init(
            store: SearchIndexStore(database: dbQueue), screenshotAnalyzer: screenshotAnalyzer,
            imageSettingsResolver: { resolver($0).imageAnalysis }, failureReporter: failureReporter
        )
    }
}

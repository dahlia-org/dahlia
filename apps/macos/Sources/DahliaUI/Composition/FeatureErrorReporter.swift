import DahliaAI
import DahliaFoundation
import Foundation

package struct FeatureErrorReporter: ErrorReporting {
    package enum SanitizedCategory: String { case googleCalendar = "google_calendar_error" }
    package init() {}

    package func capture(_ error: any Error, source: String) { Self.capture(error, context: ["source": source]) }
    package static func capture(_ error: any Error, context: [String: String] = [:]) {
        ApplicationDiagnostics.capture(error, context: context)
    }

    package static func captureSanitized(_ category: SanitizedCategory) {
        capture(NSError(domain: "com.dahlia.app.sanitized-diagnostic", code: 1), context: ["source": category.rawValue])
    }

    package static func captureSearchFailure(_ diagnostic: SearchFailureDiagnostic) {
        capture(NSError(domain: "com.dahlia.app.sanitized-diagnostic", code: 1), context: [
            "source": diagnostic.operation.rawValue, "errorCode": diagnostic.reason.rawValue,
        ])
    }

    package static func capturePiInstallation(_ failure: PiInstallError) {
        capture(failure, context: failure.diagnosticContext)
    }

    package static func recordScreenshotCollectionState(countBucket: Int, minimumWidthBucket: Int) {
        ApplicationDiagnostics.recordScreenshotCollectionState(countBucket: countBucket, minimumWidthBucket: minimumWidthBucket)
    }
}

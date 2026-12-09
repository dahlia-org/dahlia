import Foundation

/// Contains only fixed categories and a numeric HTTP status, never the underlying error's content.
package struct PiInstallError: LocalizedError, Equatable {
    package enum Stage: String, CaseIterable {
        case release, download, verification, extraction, activation

        package var description: String {
            switch self {
            case .release: L10n.piInstallReleaseStage
            case .download: L10n.piInstallDownloadStage
            case .verification: L10n.piInstallVerificationStage
            case .extraction: L10n.piInstallExtractionStage
            case .activation: L10n.piInstallActivationStage
            }
        }
    }

    package enum Reason: String, CaseIterable {
        case http, rateLimited, invalidResponse, invalidRelease, invalidRegistry, packageInstallFailed
        case checksumMismatch, extractionFailed, executableMissing
        case networkTimeout, networkOffline, networkTLS, networkOther, fileSystem

        package var description: String {
            switch self {
            case .http: L10n.piInstallHTTPFailed
            case .rateLimited: L10n.piInstallRateLimited
            case .invalidResponse: L10n.piInstallInvalidResponse
            case .invalidRelease: L10n.piInstallInvalidRelease
            case .invalidRegistry: L10n.piInstallInvalidRegistry
            case .packageInstallFailed: L10n.piInstallPackageFailed
            case .checksumMismatch: L10n.piInstallChecksumMismatch
            case .extractionFailed: L10n.piInstallExtractionFailed
            case .executableMissing: L10n.piInstallExecutableMissing
            case .networkTimeout: L10n.piInstallNetworkTimeout
            case .networkOffline: L10n.piInstallNetworkOffline
            case .networkTLS: L10n.piInstallNetworkTLS
            case .networkOther: L10n.piInstallNetworkFailed
            case .fileSystem: L10n.piInstallFileSystemFailed
            }
        }
    }

    package let stage: Stage
    package let reason: Reason
    package var httpStatus: Int?

    package var errorDescription: String? {
        let message = L10n.piInstallFailed(stage.description, reason.description)
        return httpStatus.map { "\(message) (HTTP \($0))" } ?? message
    }

    package var diagnosticContext: [String: String] {
        var context = ["source": "piInstallation", "piInstallStage": stage.rawValue, "piInstallReason": reason.rawValue]
        if let httpStatus { context["httpStatus"] = String(httpStatus) }
        return context
    }

    package static func wrapping(_ error: Error, stage: Stage) -> Self {
        if let failure = error as? Self { return failure }
        guard let network = error as? URLError else { return Self(stage: stage, reason: .fileSystem) }
        let reason: Reason = switch network.code {
        case .cannotCreateFile, .cannotOpenFile, .cannotCloseFile, .cannotWriteToFile,
             .cannotRemoveFile, .cannotMoveFile: .fileSystem
        case .timedOut: .networkTimeout
        case .notConnectedToInternet: .networkOffline
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
             .clientCertificateRequired: .networkTLS
        default: .networkOther
        }
        return Self(stage: stage, reason: reason)
    }

    package init(stage: Stage, reason: Reason, httpStatus: Int? = nil) {
        self.stage = stage
        self.reason = reason
        self.httpStatus = httpStatus
    }
}

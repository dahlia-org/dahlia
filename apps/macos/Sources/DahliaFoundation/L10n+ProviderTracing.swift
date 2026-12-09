import Foundation

public extension L10n {
    static var databricksAuthorizationTimedOut: String { String(
        localized: "Databricks sign-in timed out. Please sign in again.",
        bundle: bundle
    ) }
    static var databricksInvalidAuthorizationResponse: String { String(
        localized: "Databricks sign-in returned an invalid response. Please sign in again.",
        bundle: bundle
    ) }
    static var databricksWorkspaceAlreadyConnected: String { String(
        localized: "Sign out before connecting to another Databricks workspace.",
        bundle: bundle
    ) }
    static var databricksCallbackUnavailable: String { String(
        localized: "Cannot listen on any of localhost ports 8020–8040. Close the other sign-ins and retry.",
        bundle: bundle
    ) }

    // MARK: Tracing

    static var agentProviderTracing: String { String(localized: "settings.agents.providerTracing", bundle: bundle) }
    static var howItWorksProvidersTracingUsage: String { String(localized: "help.howItWorks.providers.tracingUsage", bundle: bundle) }
    static var tracingDestination: String { String(localized: "settings.tracing.destination", bundle: bundle) }
    static var tracingDestinationNone: String { String(localized: "settings.tracing.destinationNone", bundle: bundle) }
    static var tracingDescription: String { String(localized: "settings.tracing.description", bundle: bundle) }
    static var tracingStatus: String { String(localized: "settings.tracing.status", bundle: bundle) }
    static var tracingUserPrompts: String { String(localized: "settings.tracing.userPrompts", bundle: bundle) }
    static var tracingUserPromptsDetail: String { String(localized: "settings.tracing.userPromptsDetail", bundle: bundle) }
    static var tracingAssistantResponses: String { String(localized: "settings.tracing.assistantResponses", bundle: bundle) }
    static var tracingAssistantResponsesDetail: String { String(localized: "settings.tracing.assistantResponsesDetail", bundle: bundle) }
    static var tracingToolDetails: String { String(localized: "settings.tracing.toolDetails", bundle: bundle) }
    static var tracingToolDetailsDetail: String { String(localized: "settings.tracing.toolDetailsDetail", bundle: bundle) }
    static var tracingToolContent: String { String(localized: "settings.tracing.toolContent", bundle: bundle) }
    static var tracingToolContentDetail: String { String(localized: "settings.tracing.toolContentDetail", bundle: bundle) }
    static var tracingTables: String { String(localized: "settings.tracing.tables", bundle: bundle) }
    static var tracingTraces: String { String(localized: "settings.tracing.traces", bundle: bundle) }
    static var tracingLogs: String { String(localized: "settings.tracing.logs", bundle: bundle) }
    static var tracingMetrics: String { String(localized: "settings.tracing.metrics", bundle: bundle) }
    static var tracingNothingSent: String { String(localized: "settings.tracing.nothingSent", bundle: bundle) }
    static var tracingWarehouseRequired: String { String(localized: "settings.tracing.warehouseRequired", bundle: bundle) }
    static var tracingUnsupportedUserID: String { String(localized: "settings.tracing.unsupportedUserID", bundle: bundle) }
    static var tracingNotSignedIn: String { String(localized: "settings.tracing.notSignedIn", bundle: bundle) }
    static var tracingPermissionDenied: String { String(localized: "settings.tracing.permissionDenied", bundle: bundle) }
    static var tracingSignalNotAccepted: String { String(localized: "settings.tracing.signalNotAccepted", bundle: bundle) }
    static var tracingPartiallyRejected: String { String(localized: "settings.tracing.partiallyRejected", bundle: bundle) }
    static var otelExporterPackageDescription: String { String(localized: "settings.agents.otelExporterPackageDescription", bundle: bundle) }
    static var tracingSettings: String { String(localized: "settings.tracing.settings", bundle: bundle) }
    static func tracingExperimentDeleted(_ name: String) -> String {
        String(format: String(localized: "settings.tracing.experimentDeleted", bundle: bundle), name)
    }

    static func tracingExperimentConflict(_ name: String) -> String {
        String(format: String(localized: "settings.tracing.experimentConflict", bundle: bundle), name)
    }

    static func tracingRequestFailed(_ statusCode: Int) -> String {
        String(format: String(localized: "settings.tracing.requestFailed", bundle: bundle), statusCode)
    }

    static func tracingLastSent(_ time: String) -> String {
        String(format: String(localized: "settings.tracing.lastSent", bundle: bundle), time)
    }

    static func tracingDropped(_ count: Int) -> String {
        String(format: String(localized: "settings.tracing.dropped", bundle: bundle), count)
    }
}

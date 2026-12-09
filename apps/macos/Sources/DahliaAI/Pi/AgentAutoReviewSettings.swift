import DahliaDomain
import DahliaFoundation
import Foundation

/// An empty selection follows the model of each chat; explicit reviewer models belong to the execution account.
package enum AgentAutoReviewSettings {
    package static let triageModelID = "system.ai.openjev-qwen35-4b"
    /// Earlier releases installed the plugin from the Plugins tab; the Plugins tab hides that leftover declaration.
    package static func isPackage(_ source: String) -> Bool {
        let repository =
            #/(?:git:)?(?:(?:https?|ssh|git)://(?:[^/@\s]+@)?github\.com/|git@github\.com:|github\.com/)mats16/pi-auto-review(?:\.git)?/?(?:[@#].+)?/#
        return source.wholeMatch(of: repository.ignoresCase()) != nil
    }

    package static func triageDefaultsKey() -> String {
        "autoReviewTriage.\(AppAccount.key)"
    }

    package static func triageEnabled(defaults: PreferencesAccess) -> Bool {
        defaults.bool(for: PreferenceKey(triageDefaultsKey()))
    }

    package static func triageConfiguration(services: [JSONValue], gateway: AgentMCPProvider) -> JSONValue? {
        guard services.contains(where: {
            $0.objectValue?["name"]?.stringValue?.split(separator: "/").last == Substring(triageModelID)
                && $0.objectValue?["supported_api_types"]?.arrayValue?.contains(.string("typesafe/v1/systemone")) == true
        }) else { return nil }
        return .object([
            "model": .string(triageModelID),
            "provider": .string(gateway.id),
            "endpoint": .string(gateway.workspaceURL.appending(path: "ai-gateway/typesafe/v1/systemone").absoluteString),
        ])
    }

    package static func defaultsKey() -> String {
        "autoReviewModel.\(AppAccount.key)"
    }

    package static func model(defaults: PreferencesAccess) -> String {
        defaults.string(for: PreferenceKey(defaultsKey())) ?? ""
    }
}

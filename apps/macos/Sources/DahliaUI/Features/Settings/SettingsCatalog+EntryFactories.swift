import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import DahliaRecordingWorkflow
import Foundation

extension SettingsCatalog {
    // swiftlint:disable:next function_parameter_count
    static func main(
        _ id: String,
        _ scope: SettingsCatalogDomain.Scope,
        _ name: String,
        _ detail: String,
        _ location: String,
        _ page: SettingsCategory,
        _ kind: SettingsCatalogDomain.Kind,
        _ defaultValue: String?,
        appearanceTab: AppearanceSettingsView.Tab? = nil,
        processingStep: MeetingProcessingFlow.Node? = nil,
        title: @escaping @MainActor @Sendable () -> String,
        read: @escaping @MainActor @Sendable () -> JSONValue,
        write: @escaping @MainActor @Sendable (JSONValue) throws -> Void
    ) -> SettingsCatalogDomain {
        SettingsCatalogDomain(
            id: id, scope: scope, name: name, detail: detail, location: location, page: page, appearanceTab: appearanceTab,
            processingStep: processingStep, kind: kind,
            defaultValue: defaultValue, rule: nil, applies: now, title: title, access: .main(read: read, write: write)
        )
    }

    func defaults(
        _ id: String,
        _ name: String,
        _ detail: String,
        _ kind: SettingsCatalogDomain.Kind,
        key: String,
        default value: JSONValue,
        title: @escaping @MainActor @Sendable () -> String
    ) -> SettingsCatalogDomain {
        Self.main(
            id, .app, name, detail, "Settings → Appearance → General", .appearance, kind, value.displayText, title: title,
            read: {
                let stored = settings.preferences.read { $0.optionalValue(for: PreferenceKey<Any>(key)) }
                if let number = stored as? Int { return .number(Double(number)) }
                if let string = stored as? String { return .string(string) }
                return value
            },
            write: { value in
                if case let .number(number) = value {
                    settings.preferences.set(Int(number), for: key)
                } else {
                    try settings.preferences.set(Self.string(value), for: key)
                }
            }
        )
    }

    package typealias Getter = @MainActor @Sendable (AppSettings) -> Bool
    package typealias Setter = @MainActor @Sendable (AppSettings, Bool) -> Void

    func toggle(
        _ id: String,
        _ name: String,
        _ value: Bool,
        get: @escaping Getter,
        set: @escaping Setter,
        location: String,
        page: SettingsCategory,
        appearanceTab: AppearanceSettingsView.Tab? = nil,
        title: @escaping @MainActor @Sendable () -> String
    ) -> SettingsCatalogDomain {
        Self.main(
            id, .app, name, name + ".", location, page, .toggle, String(value), appearanceTab: appearanceTab, title: title,
            read: { .bool(get(settings)) },
            write: { try set(settings, Self.bool($0)) }
        )
    }

    func filter(
        _ id: String,
        _ name: String,
        _ value: Bool,
        get: @escaping Getter,
        set: @escaping Setter,
        title: @escaping @MainActor @Sendable () -> String
    ) -> SettingsCatalogDomain {
        toggle(
            "calendar.\(id)", name, value, get: get, set: set, location: "Settings → Calendar → Event Display", page: .eventDisplay,
            title: title
        )
    }

    func workspaceSetting(
        _ id: String,
        _ name: String,
        _ detail: String,
        _ kind: SettingsCatalogDomain.Kind,
        _ defaultValue: String?,
        processingStep: MeetingProcessingFlow.Node = .summary,
        title: @escaping @MainActor @Sendable () -> String,
        read: @escaping @MainActor @Sendable (WorkspaceAISettingsModel) -> JSONValue,
        write: @escaping @MainActor @Sendable (WorkspaceAISettingsModel, JSONValue) throws -> Void
    ) -> SettingsCatalogDomain {
        // Written through the model Settings edits, so an open Settings page shows the change and saves on top of it.
        SettingsCatalogDomain(
            id: id, scope: .app, name: name, detail: detail,
            location: processingStep == .imageAnalysis ? "Settings → Recording & Transcription → Image Analysis" :
                "Settings → Recording & Transcription → Summary",
            page: .aiSummary, processingStep: processingStep, kind: kind, defaultValue: defaultValue, rule: nil, applies: Self.nextSummary,
            title: title,
            access: .main(read: { read(workspaceSettings) }, write: { try write(openWorkspaceModel(), $0) })
        )
    }

    static func agentSetting(
        _ id: String,
        _ name: String,
        _ detail: String,
        _ kind: SettingsCatalogDomain.Kind,
        location: String = "The agent's panel → Settings",
        title: @escaping @MainActor @Sendable () -> String,
        read: @escaping @Sendable (AgentSettings) -> JSONValue,
        write: @escaping @Sendable (inout AgentSettings, String) -> Void
    ) -> SettingsCatalogDomain {
        SettingsCatalogDomain(
            id: id, scope: .agent, name: name, detail: detail, location: location, page: nil, kind: kind,
            defaultValue: "", rule: nil, applies: nextAgentTurn, title: title,
            access: .agent(read: read, write: { settings, value in write(&settings, value.stringValue ?? "") })
        )
    }

    package static func readMain(
        _ id: String,
        _ name: String,
        _ detail: String,
        _ location: String,
        _ page: SettingsCategory,
        _ kind: SettingsCatalogDomain.Kind,
        _ rule: SettingsCatalogDomain.Rule,
        processingStep: MeetingProcessingFlow.Node? = nil,
        manualInstructions: String? = nil,
        title: @escaping @MainActor @Sendable () -> String,
        read: @escaping @MainActor @Sendable () -> JSONValue
    ) -> SettingsCatalogDomain {
        SettingsCatalogDomain(
            id: id, scope: .app, name: name, detail: detail, location: location, page: page, processingStep: processingStep,
            manualInstructions: manualInstructions, kind: kind, defaultValue: nil,
            rule: rule, applies: now, title: title, access: .main(read: read, write: nil)
        )
    }

    // MARK: Values

    package static func string(_ value: JSONValue) throws -> String {
        guard let string = value.stringValue else { throw SettingsToolError("Expected a string.") }
        return string
    }

    package static func bool(_ value: JSONValue) throws -> Bool {
        guard let bool = value.boolValue else { throw SettingsToolError("Expected true or false.") }
        return bool
    }

    @MainActor
    private func openWorkspaceModel() throws -> WorkspaceAISettingsModel {
        let model = workspaceSettings
        // Without an open Workspace the model saves nothing.
        guard model.workspaceID != nil else { throw SettingsToolError("No Workspace is open in Dahlia.") }
        return model
    }

    package static func linkTarget(_ value: JSONValue, allowsInherit: Bool) throws -> MeetingLinkOpenTarget {
        let raw = try Self.string(value)
        guard let target = MeetingLinkOpenTarget(rawValue: raw), allowsInherit || target != .inheritGlobal else {
            throw SettingsToolError("Use \(allowsInherit ? "inherit, " : "")system, or application:<bundle ID>.")
        }
        if case let .application(bundleIdentifier) = target,
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) == nil {
            throw SettingsToolError("No app with the bundle ID \(bundleIdentifier) is installed.")
        }
        return target
    }
}

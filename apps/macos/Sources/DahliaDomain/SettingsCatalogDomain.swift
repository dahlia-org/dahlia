import DahliaFoundation
import Foundation

/// A setting AI chat reads with `settings_search`. AI changes it with `settings_set` only when `rule` is nil: the write
/// stores the value and nothing else, writing the old value back restores it, a recording in progress keeps going as
/// it was, and it changes no data destination, retention, cost (model choice excepted), permission, or secret.
package struct SettingsCatalogDomain: Sendable {
    package enum Scope: String, Sendable { case app, workspace, agent, providerAccount }

    /// The first condition a setting fails, so AI leaves it to the user.
    package enum Rule: String, Sendable {
        case sideEffect, irreversible, recording, dataFlow, permission

        package var explanation: String {
            switch self {
            case .sideEffect: "Changing it starts other work (files, sync, or network), so the user changes it in Settings."
            case .irreversible: "A change can lose data that writing the old value back does not restore."
            case .recording: "It changes how recordings are captured or transcribed."
            case .dataFlow: "It changes where data goes, what is kept, or what is billed."
            case .permission: "It controls what AI may do, or holds a secret."
            }
        }
    }

    package enum Kind: Sendable {
        case toggle
        case choice([String])
        case number([Int])
        /// A model from the models this Mac can use now; `images` keeps those that read images.
        case model(images: Bool)
        /// A reasoning effort of the model the setting `model` names.
        case effort(model: String)
        /// Another model tried once when the setting `model` fails; empty for none. A change of `model` that does not
        /// name it clears it, so a fallback chosen for the old model never stays behind.
        case fallback(model: String, images: Bool)
        /// system, application:<bundle ID> of an installed app, and for a service also inherit.
        case linkTarget(allowsInherit: Bool)
        /// A value only Settings shows in full.
        case summary
    }

    package enum Access: Sendable {
        /// Read and written on the main actor without suspending, so nothing writes between the check and the write.
        case main(read: @MainActor @Sendable () -> JSONValue, write: (@MainActor @Sendable (JSONValue) throws -> Void)?)
        /// A field of `agents.settingsJSON`, checked and written in one transaction.
        case agent(read: @Sendable (AgentSettings) -> JSONValue, write: (@Sendable (inout AgentSettings, JSONValue) -> Void)?)
        /// A Workspace value whose owner confirms durable compare-and-set before reporting success.
        case workspace(
            read: @MainActor @Sendable () -> JSONValue,
            write: @MainActor @Sendable (UUID, JSONValue, JSONValue) async throws -> Bool
        )
        /// Read-only state another service loads.
        case loaded(@Sendable () async throws -> JSONValue)
    }

    package let id: String
    package let scope: Scope
    /// English, for the model and the generated `dahlia-guide` reference.
    package let name: String
    package let detail: String
    /// Where the user changes it, in English.
    package let location: String
    /// The Settings page `settings_open` shows; nil for an agent's panel.
    package let page: SettingsCategory?
    package var agentTab: AgentSettingsTab?
    package var appearanceTab: AppearanceSettingsTab?
    package var processingStep: MeetingProcessingStep?
    package var manualInstructions: String?
    package let kind: Kind
    package let defaultValue: String?
    package let rule: Rule?
    package let applies: String
    /// The label the user sees, in the app's language.
    package let title: @MainActor @Sendable () -> String
    package let access: Access

    package init(
        id: String,
        scope: Scope,
        name: String,
        detail: String,
        location: String,
        page: SettingsCategory?,
        agentTab: AgentSettingsTab? = nil,
        appearanceTab: AppearanceSettingsTab? = nil,
        processingStep: MeetingProcessingStep? = nil,
        manualInstructions: String? = nil,
        kind: Kind,
        defaultValue: String?,
        rule: Rule?,
        applies: String,
        title: @escaping @MainActor @Sendable () -> String,
        access: Access
    ) {
        self.id = id
        self.scope = scope
        self.name = name
        self.detail = detail
        self.location = location
        self.page = page
        self.agentTab = agentTab
        self.appearanceTab = appearanceTab
        self.processingStep = processingStep
        self.manualInstructions = manualInstructions
        self.kind = kind
        self.defaultValue = defaultValue
        self.rule = rule
        self.applies = applies
        self.title = title
        self.access = access
    }

    package var isChangeable: Bool {
        guard rule == nil else { return false }
        return switch access {
        case let .main(_, write): write != nil
        case let .agent(_, write): write != nil
        case .workspace: true
        case .loaded: false
        }
    }
}

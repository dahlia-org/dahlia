import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import SwiftUI

/// Agent advanced settings for the open account: Pi, chat, plugins, and security.
package struct AgentSettingsView: View {
    package typealias Tab = AgentSettingsTab
    @Environment(PiApplicationServices.self) private var pi

    package var body: some View {
        AgentSettingsTabs(preferences: pi.runtime.preferences)
    }
}

private struct AgentSettingsTabs: View {

    @Environment(MainWindowNavigation.self) private var navigation
    @State private var launch: PiLaunchSettingsModel

    package init(preferences: PreferencesAccess) {
        _launch = State(initialValue: preferences.withDefaults { PiLaunchSettingsModel(preferences: PreferencesAccess(defaults: $0)) })
    }

    @Environment(PiPackageSettingsModel.self) private var packages

    package var body: some View {
        @Bindable var navigation = navigation
        VStack(spacing: 0) {
            // In a grouped form's header, the tabs share the column of the settings title and the sections below.
            Form {
                Section {
                    EmptyView()
                } header: {
                    UnderlineTabBar(
                        tabs: AgentSettingsView.Tab.allCases,
                        selection: $navigation.agentSettingsTab,
                        label: \.label,
                        accessibilityLabel: L10n.agentAdvancedSettings
                    )
                }
            }
            .formStyle(.grouped)
            .font(.dahliaBody)
            .fixedSize(horizontal: false, vertical: true)

            switch navigation.agentSettingsTab {
            case .general:
                Form {
                    AgentRuntimeSection(launch: launch)
                    AgentEnvironmentSection(model: launch)
                    AgentChatSettingsSection()
                    AgentChatInstructionsSection()
                }
                .formStyle(.grouped)
                .font(.dahliaBody)
            case .packages:
                AgentPackageSettingsView(model: packages)
            case .security:
                AgentSecuritySettingsView(preferences: launch.preferences)
            }
        }
        .onDisappear { navigation.dismissSettingsModal() }
    }
}

/// The Models page: each provider's models, summary generation, and image analysis.
package struct AgentModelsPageView: View {
    @Environment(MainWindowNavigation.self) private var navigation
    @State private var mcp: AgentMCPSettingsModel
    /// The Local Account's subscriptions, which only it can sign in to.
    @State private var subscriptions: [PiSubscriptionController]

    package init(oauth: DatabricksOAuthService, runtime: PiRuntimeService) {
        _mcp = State(initialValue: AgentMCPSettingsModel(service: runtime, oauth: oauth))
        _subscriptions = State(initialValue: PiSubscription.allCases.map { PiSubscriptionController(subscription: $0, service: runtime) })
    }

    package var body: some View {
        AgentModelSettingsView(mcp: mcp, subscriptions: subscriptions) {
            navigation.openSettings(category: .providers)
        }
        .task {
            await mcp.refreshSignInState()
            mcp.loadAccountProviders()
        }
    }
}

/// The Connectors page: MCP servers from providers and those configured directly.
package struct AgentConnectorSettingsView: View {
    @Environment(MainWindowNavigation.self) private var navigation
    @State private var mcp: AgentMCPSettingsModel

    package init(oauth: DatabricksOAuthService, runtime: PiRuntimeService) {
        _mcp = State(initialValue: AgentMCPSettingsModel(service: runtime, oauth: oauth))
    }

    package var body: some View {
        AgentMCPSettingsView(model: mcp, onAdd: presentMCPRegistration) { server in
            navigation.presentSettingsModal(
                .mcpDirect(model: mcp, server: server)
            )
        }
        .task {
            await mcp.refreshSignInState()
            mcp.loadAccountProviders()
        }
        .onDisappear { navigation.dismissSettingsModal() }
    }

    private func presentMCPRegistration(_ provider: AgentMCPProvider) {
        navigation.presentSettingsModal(.mcpRegistration(
            model: mcp, provider: provider
        ) { service, existing in
            navigation.presentSettingsModal(.mcpServiceReplacement(
                service: service, existing: existing, model: mcp,
                enable: { try mcp.addService(service, to: provider, name: $0, replacing: $1) }
            ))
        })
    }
}

/// Each account chooses PATH discovery or the Pi installation shared by all accounts on this Mac.
private struct AgentRuntimeSection: View {
    package let launch: PiLaunchSettingsModel
    @Environment(MainWindowNavigation.self) private var navigation
    @Preference private var useManagedPi: Bool
    @State private var resolvedCommand: Result<String, PiRuntimeError>?
    /// The version of the Pi that Dahlia installed.
    @State private var installedVersion: String?
    @State private var isInstalling = false
    @State private var installResult: Result<String, Error>?

    package init(launch: PiLaunchSettingsModel) {
        self.launch = launch
        _useManagedPi = Preference(
            wrappedValue: launch.preferences.withDefaults { PiBundle.usesManagedPi(defaults: $0) },
            PreferenceKey(PiBundle.useManagedPiDefaultsKey())
        )
    }

    package var body: some View {
        Section {
            Toggle(L10n.useManagedPi, isOn: $useManagedPi)
                .toggleStyle(.dahliaSwitch)
            LabeledContent(L10n.piCommandInUse) {
                if useManagedPi {
                    Text(PiInstaller.executableURL.path).textSelection(.enabled)
                } else {
                    switch resolvedCommand {
                    case let .success(path):
                        Text(path).textSelection(.enabled)
                    case let .failure(error):
                        Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    case nil:
                        EmptyView()
                    }
                }
            }
            if useManagedPi, case let .failure(error) = resolvedCommand {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            if useManagedPi {
                if let installedVersion {
                    LabeledContent(L10n.piInstalledVersion(installedVersion)) {
                        if isInstalling {
                            ProgressView().controlSize(.small)
                        } else {
                            HStack {
                                registryButton
                                Button(L10n.updatePi) { startInstall() }
                            }
                        }
                    }
                } else {
                    LabeledContent(L10n.piNotInstalled) {
                        if isInstalling {
                            ProgressView().controlSize(.small)
                        } else {
                            HStack {
                                registryButton
                                Button(L10n.installPi) { startInstall() }
                            }
                        }
                    }
                }
            }
            switch installResult {
            case let .success(message):
                Text(message).foregroundStyle(.secondary)
            case let .failure(error):
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            case nil:
                EmptyView()
            }
        } header: {
            Text(L10n.agentRuntime)
                .font(.dahliaSectionHeader)
        }
        .task(id: [String(useManagedPi), String(launch.commandDiscoveryRevision)]) {
            await resolveCommand()
        }
    }

    /// An advanced setting: Pi installs and updates from Dahlia's default registry unless the account names another.
    private var registryButton: some View {
        Button(L10n.piRegistrySettings) {
            navigation.presentSettingsModal(.piRegistry)
        }
    }

    /// Resolving checks the disk off MainActor; each new Pi process reads the saved selection.
    private func resolveCommand() async {
        let selection = useManagedPi
        let revision = launch.commandDiscoveryRevision
        resolvedCommand = nil
        let preferences = launch.preferences
        let (resolved, version) = await PiBundle.installation(preferences: preferences)
        guard !Task.isCancelled, useManagedPi == selection, launch.commandDiscoveryRevision == revision else { return }
        resolvedCommand = resolved
        installedVersion = version
    }

    private func startInstall() {
        // Set before the task starts so a second click cannot start another install.
        isInstalling = true
        Task { await installLatestPi() }
    }

    private func installLatestPi() async {
        installResult = nil
        do {
            if let installedVersion {
                let version = try await PiInstaller.update(preferences: launch.preferences)
                installResult = .success(version == installedVersion ? L10n.piUpToDate(version) : L10n.piInstalled(version))
            } else {
                let release = try await PiInstaller.release(preferences: launch.preferences)
                try await PiInstaller.install(release, preferences: launch.preferences)
                installResult = .success(L10n.piInstalled(release.version))
            }
        } catch {
            installResult = .failure(error)
        }
        isInstalling = false
        await resolveCommand()
    }
}

/// Environment variables for every Pi process the account starts. Secret values go to the Keychain and are never shown.
private struct AgentEnvironmentSection: View {
    package let model: PiLaunchSettingsModel
    @State private var errorMessage: String?

    package var body: some View {
        Section {
            ForEach(model.settings.variables) { variable in
                AgentEnvironmentVariableRow(
                    variable: variable,
                    isStored: model.storedSecretIDs.contains(variable.id),
                    model: model,
                    onError: { errorMessage = $0 }
                )
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        } header: {
            AgentSectionHeader(title: L10n.agentEnvironment) {
                Button(L10n.agentAddVariable, systemImage: "plus") { model.addVariable() }
            }
        }
        .task {
            do {
                try await model.refreshStoredSecrets()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

}

private struct AgentEnvironmentVariableRow: View {
    package let variable: PiLaunchSettings.Variable
    package let isStored: Bool
    package let model: PiLaunchSettingsModel
    package let onError: (String?) -> Void
    /// A new secret value, saved when the field is submitted or loses focus, then cleared.
    @State private var secretValue = ""
    @FocusState private var isSecretFocused: Bool

    package var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField(
                    L10n.agentVariableName,
                    text: Binding { variable.name } set: { model.setName($0, of: variable.id) },
                    prompt: Text("VARIABLE_NAME")
                )
                .labelsHidden()
                .font(.dahliaBody.monospaced())
                if variable.isSecret {
                    SecureField(
                        L10n.agentVariableValue,
                        text: $secretValue,
                        prompt: Text(isStored ? L10n.agentSecretStored : L10n.agentVariableValue)
                    )
                    .labelsHidden()
                    .focused($isSecretFocused)
                    .onSubmit(saveSecret)
                    .onChange(of: isSecretFocused) { _, focused in
                        if !focused { saveSecret() }
                    }
                } else {
                    TextField(
                        L10n.agentVariableValue,
                        text: Binding { variable.value ?? "" } set: { model.setValue($0, of: variable.id) },
                        prompt: Text(L10n.agentVariableValue)
                    )
                    .labelsHidden()
                }
                Button(
                    variable.isSecret ? L10n.agentVariableMakePlain : L10n.agentVariableMakeSecret,
                    systemImage: variable.isSecret ? "lock.fill" : "lock.open"
                ) {
                    toggleSecret()
                }
                .labelStyle(.iconOnly)
                .help(variable.isSecret ? L10n.agentVariableMakePlain : L10n.agentVariableMakeSecret)
                Button(L10n.delete, systemImage: "xmark") {
                    Task {
                        do {
                            try await model.removeVariable(variable.id)
                            onError(nil)
                        } catch { onError(error.localizedDescription) }
                    }
                }
                .labelStyle(.iconOnly)
                .help(L10n.delete)
            }
            if !variable.name.isEmpty, !PiLaunchSettings.isValidName(variable.name) {
                Text(L10n.agentVariableNameInvalid)
                    .font(.dahliaSecondary)
                    .foregroundStyle(.red)
            }
        }
    }

    private func saveSecret() {
        let value = secretValue
        guard !value.isEmpty else { return }
        secretValue = ""
        Task {
            do {
                try await model.setSecretValue(value, of: variable.id)
                onError(nil)
            } catch {
                onError(error.localizedDescription)
            }
        }
    }

    private func toggleSecret() {
        Task {
            do {
                try await model.setSecret(!variable.isSecret, of: variable.id)
                onError(nil)
            } catch {
                onError(error.localizedDescription)
            }
        }
    }

}

/// The providers the open account's agent can use, each with a badge for what it serves: the account's own sign-in,
/// the subscriptions signed in to (Local Account), and the Databricks workspaces signed in to for MCP servers.
/// The models each provider offers, to turn on or off. Signing in and out of a provider is on the Providers page.
struct AgentProviderSection<Models: View, SubscriptionModels: View>: View {
    @Environment(\.resourceLocator) private var resources
    @Environment(WorkspaceAISettingsModel.self) private var workspaceAISettings
    package let model: AgentMCPSettingsModel
    package let subscriptions: [PiSubscriptionController]
    package let onManage: () -> Void
    package let enabledCount: (AgentMCPProvider) -> Int?
    @ViewBuilder let modelsContent: (AgentMCPProvider) -> Models
    package let subscriptionEnabledCount: (PiSubscriptionController) -> Int
    @ViewBuilder let subscriptionModelsContent: (PiSubscriptionController) -> SubscriptionModels
    @State private var expandedProviderIDs: Set<String> = []
    @State private var hoveredProviderID: String?

    private var signedInSubscriptions: [PiSubscriptionController] {
        subscriptions.filter { $0.accountStatus?.isAuthenticated == true }
    }

    /// Workspaces added before every Databricks connection was a provider account, while Pi still holds their sign-in.
    private var workspaces: [AgentMCPProvider] {
        model.settings.providers.filter { !model.isAccount($0) && model.isSignedIn($0) }
    }

    package var body: some View {
        Section {
            ForEach(model.accountProviders) { provider in
                gatewayRow(provider)
            }
            ForEach(signedInSubscriptions, id: \.subscription) { controller in
                DisclosureGroup(isExpanded: expansion(of: controller.subscription.rawValue)) {
                    subscriptionModelsContent(controller)
                } label: {
                    AgentProviderRow(
                        title: controller.subscription.displayName,
                        icon: controller.subscription.logo(resources: resources),
                        uses: [L10n.agentProviderModels]
                    ) {
                        Text(L10n.agentEnabledCount(subscriptionEnabledCount(controller))).foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                    .background(Color.primary.opacity(hoveredProviderID == controller.subscription.rawValue ? 0.06 : 0))
                    .onHover { hoveredProviderID = $0 ? controller.subscription.rawValue : nil }
                    .onTapGesture { expansion(of: controller.subscription.rawValue).wrappedValue.toggle() }
                    .accessibilityAddTraits(.isButton)
                }
            }
            ForEach(workspaces) { provider in
                gatewayRow(provider)
            }
            if signedInSubscriptions.isEmpty, workspaces.isEmpty, model.accountProviders.isEmpty {
                Text(L10n.agentProvidersEmpty).foregroundStyle(.secondary)
            }
            ForEach([model.errorMessage].compactMap(\.self), id: \.self) { message in
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        } header: {
            AgentSectionHeader(title: L10n.agentProviders) {
                Button(L10n.manageProviders, action: onManage)
            }
        }
        .task {
            for controller in subscriptions {
                await controller.activate()
            }
        }
        // A sign-in made on the Providers page or in the setup tour updates the subscriptions too.
        .onReceive(AppNotifications.publisher(PiModelsChanged.self)) { _ in
            Task {
                for controller in subscriptions where !controller.isBusy {
                    await controller.activate()
                }
            }
        }
    }

    /// The provider account behind a gateway, whose name titles it.
    private func connection(of provider: AgentMCPProvider) -> DatabricksConnection? {
        workspaceAISettings.databricksConnections.first {
            URL(string: $0.host).map(AgentMCPProvider.id(for:)) == provider.id
        }
    }

    private func gatewayRow(_ provider: AgentMCPProvider) -> some View {
        DisclosureGroup(isExpanded: expansion(of: provider.id)) {
            modelsContent(provider)
        } label: {
            AgentProviderRow(
                title: connection(of: provider)?.displayName ?? L10n.unityGatewayHost(provider.host),
                icon: .databricksLogo(resources: resources),
                uses: [L10n.agentProviderModels, L10n.mcp]
            ) {
                if let count = enabledCount(provider) {
                    Text(L10n.agentEnabledCount(count)).foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
            .background(Color.primary.opacity(hoveredProviderID == provider.id ? 0.06 : 0))
            .onHover { hoveredProviderID = $0 ? provider.id : nil }
            .onTapGesture { expansion(of: provider.id).wrappedValue.toggle() }
            .accessibilityAddTraits(.isButton)
        }
    }

    private func expansion(of providerID: String) -> Binding<Bool> {
        Binding {
            expandedProviderIDs.contains(providerID)
        } set: { expanded in
            if expanded { expandedProviderIDs.insert(providerID) } else { expandedProviderIDs.remove(providerID) }
        }
    }
}

/// A section title with the section's add button beside it.
package struct AgentSectionHeader<Action: View>: View {
    package let title: String
    @ViewBuilder let action: Action

    package var body: some View {
        HStack {
            Text(title)
                .font(.dahliaSectionHeader)
            Spacer()
            action
                .font(.dahliaBody)
        }
    }

}

/// One provider: its logo and name with a badge for each use (models, MCP), and its status and actions.
package struct AgentProviderRow<Trailing: View>: View {
    package let title: String
    package let icon: Image
    package let uses: [String]
    @ViewBuilder let trailing: Trailing

    package var body: some View {
        LabeledContent {
            HStack { trailing }
        } label: {
            Label {
                HStack(spacing: 6) {
                    Text(title)
                    ForEach(uses, id: \.self) { use in
                        Text(use)
                            .font(.dahliaSecondary)
                            .foregroundStyle(.secondary)
                            .dahliaChipSurface()
                    }
                }
            } icon: {
                icon.resizable().scaledToFit().frame(width: 16, height: 16)
            }
        }
    }

}

/// A row's less frequent actions, as the workspace settings show them.
package struct AgentProviderActions<Content: View>: View {
    @ViewBuilder let content: Content

    package var body: some View {
        Menu(L10n.actions, systemImage: "ellipsis.circle") { content }
            .labelStyle(.iconOnly)
            .dahliaFixedSymbol()
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L10n.actions)
    }
}

package extension PiSubscription {
    @MainActor func logo(resources: ResourceLocator) -> Image {
        switch self {
        case .openai: .openAILogo(resources: resources)
        case .anthropic: .anthropicLogo(resources: resources)
        }
    }
}

// The account's Unity AI Gateway models, under each gateway's provider row as the Connectors page groups services: the
// Databricks account's own gateway and the workspaces added under Models. Each model turns on or off with a switch;
// only those turned on go to the account's `models.json`, so Pi, and with it the chat, summary, and image analysis model
// pickers, knows only them.

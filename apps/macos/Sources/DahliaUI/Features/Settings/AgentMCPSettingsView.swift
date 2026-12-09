import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// The account's MCP catalog, grouped by provider.
package struct AgentMCPSettingsView: View {
    @Environment(\.resourceLocator) private var resources
    package let model: AgentMCPSettingsModel
    package let onAdd: (AgentMCPProvider) -> Void
    /// Opens the direct server modal: nil adds one, a server edits it.
    package let onEditDirect: (AgentMCPServer?) -> Void
    /// Direct servers open on first show; provider lists stay closed until opened.
    @State private var expandedSectionIDs: Set<String> = [Self.directSectionID]
    @State private var query = ""
    @State private var serviceSignIn: (service: String, task: Task<Void, Never>)?
    /// Each provider's listing in progress, cancelled when the tab goes away.
    @State private var listings: [String: Task<Void, Never>] = [:]
    /// Optional so the catalog renders outside the main window, as in tests.
    @Environment(MainWindowNavigation.self) private var navigation: MainWindowNavigation?
    @Environment(WorkspaceAISettingsModel.self) private var aiSettings

    package var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                TextField(L10n.mcpSearchPrompt, text: $query, prompt: Text(L10n.mcpSearchPrompt))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(L10n.mcpSearchPrompt)
                DisclosureGroup(isExpanded: expansion(ofID: Self.directSectionID)) {
                    directServers.padding(.top, 12)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "terminal").frame(width: 16, height: 16).accessibilityHidden(true)
                        Text(L10n.mcpDirectSection).font(.dahliaHeadline)
                        Spacer()
                        Text(L10n.agentEnabledCount(model.directServers.count { $0.direct?.isEnabled == true }))
                            .font(.dahliaSecondary)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                    .onTapGesture { expansion(ofID: Self.directSectionID).wrappedValue.toggle() }
                    .accessibilityAddTraits(.isButton)
                }
                ForEach(model.selectableProviders) { provider in
                    DisclosureGroup(isExpanded: expansion(of: provider)) {
                        services(of: provider)
                            .padding(.top, 12)
                    } label: {
                        HStack(spacing: 8) {
                            Image.databricksLogo(resources: resources).resizable().scaledToFit().frame(width: 16, height: 16)
                                .accessibilityHidden(true)
                            Text(L10n.unityGatewayHost(provider.host)).font(.dahliaHeadline)
                            Spacer()
                            Text(L10n.agentEnabledCount(model.servers(of: provider).count + (isOmnigentOn(for: provider) ? 1 : 0)))
                                .font(.dahliaSecondary)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                        .onTapGesture { expansion(of: provider).wrappedValue.toggle() }
                        .accessibilityAddTraits(.isButton)
                    }
                }
                if model.selectableProviders.isEmpty {
                    Text(L10n.mcpNoProviders).foregroundStyle(.secondary)
                }
                if let errorMessage = model.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: 700)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .font(.dahliaBody)
        // The account's own workspace is found after the tab opens.
        .task(id: model.selectableProviders) {
            model.selectableProviders.forEach(list)
        }
        .onChange(of: model.settings.servers) { model.selectableProviders.forEach(list) }
        .onDisappear {
            serviceSignIn?.task.cancel()
            listings.values.forEach { $0.cancel() }
        }
    }

    private static let directSectionID = "direct"

    private var directServers: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(model.directServers.filter { matchesQuery($0.name, comment: $0.direct?.endpoint) }) { server in
                AgentMCPServiceCard(
                    name: server.name, comment: server.direct?.endpoint ?? "",
                    icon: AgentMCPServiceLogo.image(for: server.name, resources: resources),
                    isEnabled: Binding { server.direct?.isEnabled == true } set: { model.setDirectServer(server, enabled: $0) }
                ) {
                    Button(L10n.edit, systemImage: "pencil") { onEditDirect(server) }
                        .labelStyle(.iconOnly)
                        .help(L10n.edit)
                        .buttonStyle(AgentMCPIconButtonStyle())
                }
                .help(server.direct?.endpoint ?? server.name)
            }
            Button { onEditDirect(nil) } label: {
                VStack(alignment: .leading, spacing: 12) {
                    Label(L10n.mcpAddService, systemImage: "plus").font(.dahliaHeadline)
                    Text(L10n.mcpDirectAddHelp).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .contentShape(.rect)
            }
            .buttonStyle(.dahlia(cornerRadius: DahliaDesign.Card.regularCornerRadius))
        }
    }

    @ViewBuilder
    private func services(of provider: AgentMCPProvider) -> some View {
        let services = model.listedServices(of: provider).sorted { lhs, rhs in
            if lhs.hasPrefix("system.ai.") != rhs.hasPrefix("system.ai.") { return lhs.hasPrefix("system.ai.") }
            return lhs < rhs
        }
        if model.listingProviderIDs.contains(provider.id), services.isEmpty {
            HStack {
                ProgressView().controlSize(.small)
                Text(L10n.mcpLoadingServices).foregroundStyle(.secondary)
            }
        }
        if let error = model.listingErrors[provider.id] {
            HStack {
                Label(listingMessage(error, provider: provider), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L10n.retry) { list(provider) }
            }
        } else if !model.listingProviderIDs.contains(provider.id), services.isEmpty {
            Text(L10n.mcpNoServices).foregroundStyle(.secondary)
        }
        let filtered = services.filter { matchesQuery($0, comment: model.comment(for: $0, of: provider)) }
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(filtered, id: \.self) { service in
                serviceCard(service, of: provider)
            }
            if let connectionID = omnigentConnection(of: provider), matchesQuery(L10n.omnigent, comment: L10n.omnigentEnabledHelp) {
                AgentMCPServiceCard(
                    name: L10n.omnigent, comment: L10n.omnigentEnabledHelp,
                    icon: AgentMCPServiceLogo.image(for: L10n.omnigent, resources: resources), isEnabled: omnigentEnabled(connectionID)
                ) {
                    EmptyView()
                }
                .help(L10n.omnigentEnabledHelp)
            }
            Button { onAdd(provider) } label: {
                VStack(alignment: .leading, spacing: 12) {
                    Label(L10n.mcpAddService, systemImage: "plus").font(.dahliaHeadline)
                    Text(L10n.mcpServiceNameHelp).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .contentShape(.rect)
            }
            .buttonStyle(.dahlia(cornerRadius: DahliaDesign.Card.regularCornerRadius))
        }
    }

    private func serviceCard(_ service: String, of provider: AgentMCPProvider) -> some View {
        let server = model.servers(of: provider).first { $0.service == service }
        let signInState = model.signInState(for: service, of: provider)
        return AgentMCPServiceCard(
            name: AgentMCPServer.displayName(for: service),
            comment: model.comment(for: service, of: provider) ?? service,
            icon: AgentMCPServiceLogo.image(for: service, resources: resources), isEnabled: enabled(service, of: provider),
            // Another server took the plain name, so this one is told apart by its own.
            alias: server.flatMap { $0.name == AgentMCPSettings.baseName(for: service) ? nil : $0.name }
        ) {
            if server == nil || !AgentMCPService.requiresUserSignIn(service) {
                EmptyView()
            } else if serviceSignIn?.service == serviceKey(service, of: provider) {
                ProgressView().controlSize(.small)
                Button(L10n.cancel, systemImage: "xmark") { serviceSignIn?.task.cancel() }
                    .labelStyle(.iconOnly)
                    .help(L10n.cancel)
                    .buttonStyle(AgentMCPIconButtonStyle())
            } else if signInState == .signedIn {
                Image(systemName: "checkmark")
                    .font(.dahliaSecondary)
                    .foregroundStyle(.green)
                    .frame(width: 24, height: 24)
                    .background(.green.opacity(0.08), in: .circle)
                    .overlay { Circle().strokeBorder(.green.opacity(0.18)) }
                    .accessibilityLabel(L10n.mcpServiceSignedIn)
                    .help(L10n.mcpServiceSignedIn)
            } else {
                Button(signInHelp(signInState), systemImage: "arrow.right.to.line") {
                    signIn(to: service, of: provider)
                }
                .labelStyle(.iconOnly)
                .help(signInHelp(signInState))
                .buttonStyle(AgentMCPIconButtonStyle())
                .disabled(serviceSignIn != nil || model.isBusy || model.listingProviderIDs.contains(provider.id))
            }
        }
        .help(server.map { L10n.mcpServiceWithServerName(service, $0.name) } ?? service)
    }

    /// The Databricks connection behind a provider account, which Omnigent can be on for.
    private func omnigentConnection(of provider: AgentMCPProvider) -> UUID? {
        aiSettings.databricksConnections.first { URL(string: $0.host).map(AgentMCPProvider.id(for:)) == provider.id }?.id
    }

    private func isOmnigentOn(for provider: AgentMCPProvider) -> Bool {
        omnigentConnection(of: provider).map { $0 == aiSettings.omnigentConnectionID } ?? false
    }

    /// Omnigent is on for one connection at most, so turning it on for another asks to replace, with no alias.
    private func omnigentEnabled(_ connectionID: UUID) -> Binding<Bool> {
        Binding {
            aiSettings.omnigentConnectionID == connectionID
        } set: { isOn in
            guard isOn else { return aiSettings.setOmnigentConnectionID(nil) }
            guard let current = aiSettings.omnigentConnectionID, current != connectionID, let navigation else {
                return aiSettings.setOmnigentConnectionID(connectionID)
            }
            let host = aiSettings.databricksConnections.first { $0.id == current }.flatMap { URL(string: $0.host)?.host() } ?? ""
            navigation.presentSettingsModal(.mcpReplacement(
                message: L10n.omnigentConflictMessage(L10n.unityGatewayHost(host)),
                suggestedAlias: nil,
                onReplace: { aiSettings.setOmnigentConnectionID(connectionID) },
                onAlias: { _ in }
            ))
        }
    }

    private var columns: [GridItem] {
        [GridItem(.flexible(), alignment: .top), GridItem(.flexible(), alignment: .top)]
    }

    private func matchesQuery(_ service: String, comment: String?) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || service.localizedCaseInsensitiveContains(query)
            || AgentMCPServer.displayName(for: service).localizedCaseInsensitiveContains(query)
            || comment?.localizedCaseInsensitiveContains(query) == true
    }

    private func expansion(of provider: AgentMCPProvider) -> Binding<Bool> {
        expansion(ofID: provider.id)
    }

    private func expansion(ofID id: String) -> Binding<Bool> {
        Binding {
            expandedSectionIDs.contains(id)
        } set: { isExpanded in
            if isExpanded { expandedSectionIDs.insert(id) } else { expandedSectionIDs.remove(id) }
        }
    }

    /// One listing per provider at a time; a listing already running serves this request too.
    private func list(_ provider: AgentMCPProvider) {
        guard listings[provider.id] == nil else { return }
        listings[provider.id] = Task {
            let servers = model.servers(of: provider)
            await model.refreshServices(of: provider)
            listings[provider.id] = nil
            if !Task.isCancelled, servers != model.servers(of: provider) { list(provider) }
        }
    }

    private func enabled(_ service: String, of provider: AgentMCPProvider) -> Binding<Bool> {
        Binding {
            model.servers(of: provider).contains { $0.service == service }
        } set: { isOn in
            if isOn, let navigation, let existing = model.conflictingServer(for: service, of: provider) {
                return navigation.presentSettingsModal(.mcpServiceReplacement(
                    service: service, existing: existing, model: model,
                    enable: { try model.enableService(service, of: provider, name: $0, replacing: $1) }
                ))
            }
            do {
                try model.setService(service, enabled: isOn, of: provider)
                model.errorMessage = nil
                if !isOn, serviceSignIn?.service == serviceKey(service, of: provider) { serviceSignIn?.task.cancel() }
                if isOn { list(provider) }
            } catch {
                model.errorMessage = error.localizedDescription
            }
        }
    }

    private func listingMessage(_ error: any Error, provider: AgentMCPProvider) -> String {
        guard case .notLoggedIn = error as? PiRuntimeError else { return error.localizedDescription }
        // Both sign in again under Settings > Providers.
        return model.isAccount(provider) ? L10n.mcpAccountSignInRequired : L10n.mcpProviderSignInRequired
    }

    private func signInHelp(_ state: AgentMCPService.SignInState) -> String {
        switch state {
        case .signedIn: L10n.mcpServiceSignedIn
        case .signInRequired: L10n.mcpServiceSignInRequired
        case .unknown: L10n.mcpServiceSignInUnknown
        }
    }

    private func serviceKey(_ service: String, of provider: AgentMCPProvider) -> String {
        "\(provider.id)/\(service)"
    }

    private func signIn(to service: String, of provider: AgentMCPProvider) {
        model.errorMessage = nil
        serviceSignIn = (serviceKey(service, of: provider), Task {
            do {
                try await model.signInToService(service, of: provider)
            } catch is CancellationError {
                // Cancel, or leaving the tab, stops the browser sign-in.
            } catch {
                model.errorMessage = error.localizedDescription
            }
            serviceSignIn = nil
        })
    }
}

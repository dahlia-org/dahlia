import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import SwiftUI

struct AgentModelSettingsView: View {
    @Environment(PiApplicationServices.self) private var pi
    package let mcp: AgentMCPSettingsModel
    package let subscriptions: [PiSubscriptionController]
    package let onManage: () -> Void
    private var service: PiRuntimeService { pi.runtime }
    /// Each provider's models by provider ID, as last listed.
    @State private var models: [String: [PiProviderConfiguration.DatabricksModel]] = [:]
    @State private var choices: [String: Bool] = [:]
    @State private var loadingProviderIDs: Set<String> = []
    @State private var errors: [String: String] = [:]

    /// Models on in a provider account's gateway, which keeps at least one.
    private func onCount(_ providerID: String) -> Int {
        (models[providerID] ?? []).count(where: { $0.isOn(shownChoices(providerID)) })
    }

    /// The switches as `models.json` applies them: an own gateway that lost the model kept on shows its default on.
    private func shownChoices(_ providerID: String) -> [String: Bool] {
        PiProviderConfiguration.effectiveChoices(choices, for: models[providerID] ?? [])
    }

    package var body: some View {
        Form {
            AgentProviderSection(
                model: mcp, subscriptions: subscriptions, onManage: onManage,
                enabledCount: { provider in
                    models[provider.id].map { $0.count(where: { $0.isOn(shownChoices(provider.id)) }) }
                },
                modelsContent: modelRows,
                subscriptionEnabledCount: { controller in
                    controller.models.count { AgentModelSettings.isSubscriptionModelOn($0.model, choices: choices) }
                },
                subscriptionModelsContent: subscriptionModelRows
            )
        }
        .formStyle(.grouped)
        .font(.dahliaBody)
        // The account's own workspace is found after the tab opens.
        .task(id: mcp.selectableProviders) {
            choices = pi.runtime.preferences.withDefaults { AgentModelSettings.choices(defaults: $0) }
            await withTaskGroup { group in
                for provider in mcp.selectableProviders where models[provider.id] == nil {
                    group.addTask { await load(provider, forceRefresh: false) }
                }
            }
        }
        // A background listing saved a gateway's new answer; the saved lists read with no network.
        .onReceive(AppNotifications.publisher(PiModelsChanged.self)) { _ in
            Task {
                for provider in mcp.selectableProviders where models[provider.id] != nil {
                    await load(provider, forceRefresh: false)
                }
            }
        }
    }

    private func subscriptionModelRows(_ controller: PiSubscriptionController) -> some View {
        ForEach(controller.models) { model in
            Toggle(model.displayName, isOn: Binding {
                AgentModelSettings.isSubscriptionModelOn(model.model, choices: choices)
            } set: { isOn in
                choices[model.model] = isOn
                pi.runtime.preferences.withDefaults { AgentModelSettings.setModel(model.model, on: isOn, defaults: $0) }
                Task { await service.subscriptionModelChoicesDidChange() }
            })
            .toggleStyle(.dahliaSwitch)
            .foregroundStyle(AgentModelSettings.isSubscriptionModelOn(model.model, choices: choices) ? .primary : .secondary)
        }
    }

    @ViewBuilder
    private func modelRows(_ provider: AgentMCPProvider) -> some View {
        let providerModels = models[provider.id] ?? []
        if loadingProviderIDs.contains(provider.id), providerModels.isEmpty {
            HStack {
                ProgressView().controlSize(.small)
                Text(L10n.chatModelLoading).foregroundStyle(.secondary)
            }
        }
        if let error = errors[provider.id] {
            HStack {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L10n.retry) { Task { await load(provider, forceRefresh: true) } }
                    .disabled(loadingProviderIDs.contains(provider.id))
            }
        } else if !loadingProviderIDs.contains(provider.id), providerModels.isEmpty {
            Text(L10n.piNoModels).foregroundStyle(.secondary)
        }
        ForEach(providerModels, id: \.reference) { model in
            let isOn = model.isOn(shownChoices(provider.id))
            LabeledContent {
                Toggle(model.name, isOn: on(model, of: provider))
                    .labelsHidden()
                    .toggleStyle(.dahliaSwitch)
                    // A chat needs a model, so a Databricks account keeps one on in its own gateway:
                    // its other models come from workspaces that can be removed.
                    .disabled(isOn && mcp.isAccount(provider) && onCount(provider.id) == 1)
            } label: {
                HStack(spacing: 4) {
                    // A model turned off reads fainter.
                    Text(model.name).foregroundStyle(isOn ? .primary : .secondary)
                    AgentModelDetailsButton(model: model)
                }
            }
        }
    }

    /// Lists the gateway's models; the last list serves until `forceRefresh`.
    private func load(_ provider: AgentMCPProvider, forceRefresh: Bool) async {
        loadingProviderIDs.insert(provider.id)
        defer { loadingProviderIDs.remove(provider.id) }
        do {
            models[provider.id] = try await service.gatewayModels(provider: provider, forceRefresh: forceRefresh)
            errors[provider.id] = nil
        } catch is CancellationError {
            // Leaving the tab stops the listing.
        } catch {
            errors[provider.id] = message(error, provider: provider)
        }
    }

    private func message(_ error: any Error, provider: AgentMCPProvider) -> String {
        guard case .notLoggedIn = error as? PiRuntimeError else { return error.localizedDescription }
        // Both sign in again under Settings > Providers.
        return mcp.isAccount(provider) ? L10n.mcpAccountSignInRequired : L10n.mcpProviderSignInRequired
    }

    private func on(_ model: PiProviderConfiguration.DatabricksModel, of provider: AgentMCPProvider) -> Binding<Bool> {
        Binding {
            model.isOn(shownChoices(provider.id))
        } set: { isOn in
            choices[model.reference] = isOn
            pi.runtime.preferences.withDefaults { AgentModelSettings.setModel(model.reference, on: isOn, defaults: $0) }
            Task {
                do {
                    try await service.applyGatewayModelChoices()
                    errors[provider.id] = nil
                } catch {
                    errors[provider.id] = message(error, provider: provider)
                }
            }
        }
    }
}

/// An info mark that shows, on hover, what `models.json` gives Pi for the model: its ID, API, endpoint, limits, and price.
private struct AgentModelDetailsButton: View {
    package let model: PiProviderConfiguration.DatabricksModel
    @State private var isPresented = false

    package var body: some View {
        // Hovering shows it; a click, the keyboard, or VoiceOver opens it too.
        Button { isPresented.toggle() } label: {
            Image(systemName: "info.circle")
                .dahliaFixedSymbol()
                .imageScale(.small)
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isPresented = $0 }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(rows, id: \.label) { row in
                    GridRow {
                        Text(row.label).foregroundStyle(.secondary)
                        Text(row.value)
                    }
                }
            }
            .padding(12)
        }
        .accessibilityLabel(L10n.agentModelDetails)
    }

    private var rows: [(label: String, value: String)] {
        let definition = model.definition
        let cost = definition["cost"]?.objectValue ?? [:]
        let efforts = PiProviderConfiguration.reasoningEfforts(model: definition)
        var rows: [(label: String, value: String)] = [
            (L10n.agentModelID, model.id),
            (L10n.agentModelAPI, definition["api"]?.stringValue ?? ""),
            (L10n.agentModelEndpoint, definition["baseUrl"]?.stringValue ?? ""),
            (L10n.agentModelContextWindow, tokens(definition["contextWindow"])),
            (L10n.agentModelMaxOutput, tokens(definition["maxTokens"])),
            (L10n.agentModelInput, (definition["input"]?.arrayValue ?? []).compactMap(\.stringValue).joined(separator: ", ")),
            (L10n.agentModelReasoning, efforts.isEmpty ? L10n.agentModelReasoningNone : efforts.joined(separator: ", ")),
            (L10n.agentModelPrice, price(cost)),
        ]
        for tier in cost["tiers"]?.arrayValue?.compactMap(\.objectValue) ?? [] {
            rows.append((L10n.agentModelPriceTier(tokenCount(tier["inputTokensAbove"])), price(tier)))
        }
        return rows
    }

    private func tokenCount(_ value: JSONValue?) -> String {
        value?.intValue?.formatted() ?? "-"
    }

    private func tokens(_ value: JSONValue?) -> String {
        L10n.agentModelTokens(tokenCount(value))
    }

    private func price(_ cost: [String: JSONValue]) -> String {
        let value = { (key: String) in cost[key].flatMap { if case let .number(number) = $0 { number.formatted() } else { nil } } ?? "-" }
        return L10n.agentModelPriceValue(value("input"), value("output"), value("cacheRead"), value("cacheWrite"))
    }
}

import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

extension DahliaBotPanelView {
    @ViewBuilder
    var settings: some View {
        let agent = agents.summaries.first { $0.id == model.agentID }?.agent
        let sourceSettings = agent?.settings
        // As Orca's: the agent's picture and name head its settings, changed where they are shown.
        if let agent {
            Section {
                AgentIdentityRow(agent: agent, identity: agents.identity(for: agent)).id("identity-\(agent.id)")
                LabeledContent(L10n.workspace) {
                    if let scope = agent.settings.workspaceScope {
                        VStack(alignment: .trailing) {
                            Text(agents.workspaces.first { $0.id == scope.workspaceID }?
                                .name ?? (scope.workspaceID == nil ? L10n.mcpAllWorkspaces : scope.workspaceFolder))
                        }
                    } else {
                        Text(L10n.mcpAllWorkspaces)
                    }
                }
                AgentPackageExportButton(service: pi.chat, agent: agent).id("export-\(agent.id)")
                if let definition = agent.settings.definition {
                    LabeledContent(L10n.agentTemplates) {
                        Text(verbatim: definition.id + " · " + definition.version + " · " + (agent.settings.packageOrigin ?? ""))
                            .textSelection(.enabled)
                    }
                    AgentPackageConnectionsView(
                        connectors: definition.connectors,
                        connections: Dictionary(
                            model.connections.map { ($0.value, model.choiceName($0.key)) },
                            uniquingKeysWith: { first, _ in first }
                        ),
                        bindings: agent.settings.connectorBindings,
                        choose: { key, connection in
                            Task {
                                do {
                                    try await pi.chat.orchestrator.bindPackageConnector(
                                        agent.id, key: key, connection: connection, expected: agent.settings.connectorBindings[key]
                                    )
                                    await agents.refresh()
                                    await model.refresh()
                                } catch { model.error = error.localizedDescription }
                            }
                        }
                    )
                }
                LabeledContent(L10n.agentWorkingDirectory) {
                    Text(verbatim: pi.chat.agentLocator.agentHomeURL(agent.directory).path).textSelection(.enabled)
                }
                LabeledContent {
                    AgentLanguagePicker(language: Binding(get: { model.language }, set: { model.setLanguage($0) })).fixedSize()
                } label: {
                    AgentLanguagePicker.label
                }
                .disabled(!model.areSettingsLoaded)
                modelPicker(
                    L10n.agentBotUnattendedModel, help: L10n.agentBotUnattendedModelHelp, fallback: L10n.agentBotModelConversation,
                    selection: Binding(get: { model.unattendedModel }, set: { model.setUnattendedModel($0) }),
                    effort: Binding(get: { model.unattendedEffort }, set: { model.setUnattendedEffort($0) })
                )
                .disabled(!model.areSettingsLoaded)
            }
        }
        // One group, with a row per source.
        Section {
            ForEach(model.sources) { source in sourceCard(source, inactive: sourceSettings?.isPackageSourceInactive(source) ?? false) }
            if model.servers.isEmpty { Text(L10n.agentAlwaysOnNoServers).foregroundStyle(.secondary) }
            if let error = model.error, model.draft == nil { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            modelPicker(
                L10n.agentBotIntakeModel, help: L10n.agentBotIntakeModelHelp, fallback: L10n.agentBotModelDefault,
                selection: Binding(get: { model.intakeModel }, set: { model.setIntakeModel($0) }),
                effort: Binding(get: { model.intakeEffort }, set: { model.setIntakeEffort($0) })
            )
            .disabled(!model.areSettingsLoaded)
        } header: {
            HStack {
                Text(L10n.agentAlwaysOnSources).font(.dahliaSectionHeader)
                SettingsInfoButton(help: L10n.agentAlwaysOnHelp)
                Spacer()
                Button(L10n.add, systemImage: "plus") { model.edit(nil) }.font(.dahliaBody)
            }
        }
        Section {
            Toggle(isOn: Binding(get: { model.smartRouting }, set: { model.setSmartRouting($0) })) {
                HStack {
                    Text(L10n.agentBotSmartRouting)
                    SettingsInfoButton(help: L10n.agentBotSmartRoutingHelp)
                }
            }
            .toggleStyle(.dahliaSwitch)
            LabeledContent {
                Picker(L10n.agentBotWorkerApproval, selection: Binding(
                    get: { model.workerApprovalMethod }, set: { model.setWorkerApprovalMethod($0) }
                )) {
                    ForEach(ChatApprovalMethod.allCases) { Label($0.title, systemImage: $0.systemImage).font(.dahliaBody).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            } label: {
                HStack {
                    Text(L10n.agentBotWorkerApproval)
                    SettingsInfoButton(help: L10n.agentBotWorkerApprovalHelp)
                }
            }
            // Only a summary here: the switches and patterns are too long for the panel, so they open as a card.
            LabeledContent {
                Button(L10n.edit, action: editWorkerTools)
                    .focusable()
                    .focused($isWorkerToolsEditFocused)
            } label: {
                Text(L10n.agentWorkerTools)
                Text(AgentWorkerToolsList.summary(model.workerDeniedTools, servers: model.workerToolServers, locale: locale))
                    .lineLimit(2)
            }
        } header: {
            AgentSectionHeader(title: L10n.agentBotWorkers) { EmptyView() }
        }
        .disabled(!model.areSettingsLoaded)
        .onChange(of: model.agentID) {
            if isEditingWorkerTools { closeWorkerTools(restoreFocus: false) }
        }
        .onDisappear {
            if isEditingWorkerTools { closeWorkerTools(restoreFocus: false) }
        }
        timersSection
        soulSection(deleting: agent)
    }

    private var timersSection: some View {
        Section {
            if model.timers.isEmpty { Text(L10n.agentTimersEmpty).foregroundStyle(.secondary) }
            ForEach(model.timers) { timer in timerRow(timer) }
        } header: {
            HStack {
                Text(L10n.agentTimers).font(.dahliaSectionHeader)
                SettingsInfoButton(help: L10n.agentTimersHelp)
            }
        }
        .confirmationDialog(
            L10n.agentTimerDeleteConfirmation(deletingTimer?.name ?? ""),
            isPresented: Binding(get: { deletingTimer != nil }, set: { if !$0 { deletingTimer = nil } })
        ) {
            if let timer = deletingTimer {
                Button(L10n.delete, role: .destructive) { Task { await model.delete(timer) } }
            }
        }
    }

    private func timerRow(_ timer: AgentTimerRecord) -> some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "clock").frame(width: 24, height: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(timer.name).font(.dahliaHeadline)
                    if model.editingTimer?.id != timer.id { Text(timer.note).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                Spacer(minLength: 8)
                Toggle(timer.name, isOn: Binding(get: { timer.enabled }, set: { on in Task { await model.setEnabled(timer, enabled: on) } }))
                    .labelsHidden()
            }
            HStack(alignment: .firstTextBaseline) {
                Text(([timer.schedule] + [AgentInboxService.nextFire(timer).map {
                    L10n.agentTimerNext($0.formatted(date: .abbreviated, time: .shortened))
                } ?? L10n.agentTimerPaused]).joined(separator: " · "))
                    .font(.dahliaSecondary).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.edit) { model.editingTimer = .init(timer) }.disabled(model.editingTimer != nil)
                Button(L10n.agentTimerRun) { Task { await model.run(timer) } }
                Button(L10n.delete, role: .destructive) { deletingTimer = timer }
            }
            .disabled(model.editingTimer?.id == timer.id)
            if let draft = Binding($model.editingTimer), draft.wrappedValue.id == timer.id {
                if !draft.wrappedValue.original.note.utf8.elementsEqual(timer.note.utf8) {
                    Text(L10n.agentSettingsChanged).foregroundStyle(.orange)
                    Text(timer.note).textSelection(.enabled)
                }
                AgentTimerPrompt(prompt: draft.note)
                HStack {
                    Button(L10n.cancel) { model.editingTimer = nil }
                    Button(L10n.save) {
                        let value = draft.wrappedValue
                        Task { await model.savePrompt(value.original, prompt: value.note) }
                    }
                    .disabled(!AgentTimerPrompt.valid(draft.wrappedValue.note))
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func editWorkerTools() {
        isEditingWorkerTools = true
        let close = { closeWorkerTools() }
        // The window-owned modal excludes all background controls from keyboard and accessibility navigation.
        navigation.presentSettingsModal(.workerTools(
            model: model, agentID: model.agentID, onClose: close,
            onDisappear: { isEditingWorkerTools = false }
        ))
    }

    private func closeWorkerTools(restoreFocus: Bool = true) {
        isEditingWorkerTools = false
        navigation.dismissSettingsModal()
        if restoreFocus { isWorkerToolsEditFocused = true }
    }

    /// `SOUL.md` and what the agent learned, one row each; the footer holds deleting the agent, outside a group as Orca's.
    @ViewBuilder
    private func soulSection(deleting agent: AgentRecord?) -> some View {
        Section {
            LabeledContent {
                Button(L10n.agentFileRead, systemImage: "chevron.right") { model.editSoul() }
            } label: {
                Label(L10n.agentBotSoul, systemImage: "face.smiling")
            }
            .dahliaModal {
                if model.soulDraft != nil {
                    AgentMarkdownFileCard(
                        title: "SOUL.md", help: L10n.agentBotSoulHelp, isBusy: model.isSavingSoul, error: model.error, content: model.soul,
                        onShowInFinder: { Task { await model.showSoulInFinder() } },
                        onClose: { model.soulDraft = nil }
                    ) { text in
                        model.soulDraft = text
                        Task { await model.saveSoul() }
                    }
                }
            }
            if let agent {
                AgentMemoryRow(agentID: agent.id, service: pi.chat).id(agent.id)
            }
        } header: {
            Text(L10n.agentSoulAndMemory).font(.dahliaSectionHeader)
        }
        if let agent {
            DeleteAgentButton { agents.pendingDeletion = agent }
        }
    }

    /// A model and its reasoning effort, as one choice on one row. With no model, both follow `fallback` and the effort
    /// is not shown; a saved model or effort no longer listed stays selectable instead of silently changing.
    private func modelPicker(_ title: String, help: String, fallback: String, selection: Binding<String>, effort: Binding<String>)
        -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                Picker(title, selection: selection) {
                    Text(fallback).font(.dahliaBody).tag("")
                    if !selection.wrappedValue.isEmpty, !model.models.contains(where: { $0.model == selection.wrappedValue }) {
                        Text(selection.wrappedValue).font(.dahliaBody).tag(selection.wrappedValue)
                    }
                    ForEach(model.models) { Text($0.displayName).font(.dahliaBody).tag($0.model) }
                }
                .labelsHidden()
                .fixedSize()
                if !selection.wrappedValue.isEmpty {
                    Picker(L10n.agentBotEffort, selection: effort) {
                        ForEach(model.models.reasoningEfforts(for: selection.wrappedValue, keeping: effort.wrappedValue)) { option in
                            Text(option.displayName).font(.dahliaBody).tag(option.reasoningEffort)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help(L10n.agentBotEffort)
                }
            }
        } label: {
            HStack {
                Text(title)
                SettingsInfoButton(help: help)
            }
        }
    }

    /// Only for a bot stopped with the switch earlier versions had: each event source now turns on and off by itself.
    var pausedSection: some View {
        Section {
            HStack {
                Text(L10n.agentBotPaused)
                Spacer()
                Button(L10n.agentBotResume) { Task { await model.setEnabled(true) } }
            }
        }
    }

}

struct AgentTimerPrompt: View {
    @Binding var prompt: String

    static func valid(_ prompt: String) -> Bool {
        (try? AgentInboxService.timerNote(prompt)) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.agentTimerPrompt).font(.dahliaSecondary)
            TextField(L10n.agentTimerPrompt, text: $prompt, axis: .vertical)
                .labelsHidden().lineLimit(2 ... 6)
            if !Self.valid(prompt) { Text("\(prompt.count) / 500").foregroundStyle(.red) }
        }
    }
}

/// A saved value outside the preset list stays selectable.
struct AgentLanguagePicker: View {
    @Binding var language: String

    var body: some View {
        let names = SummaryLanguage.allCases.map { ($0.displayName, $0.englishName) }
        return Picker(L10n.language, selection: $language) {
            Text(L10n.auto).font(.dahliaBody).tag("")
            if !language.isEmpty, !names.contains(where: { $0.1 == language }) {
                Text(language).font(.dahliaBody).tag(language)
            }
            ForEach(names, id: \.1) { Text($0.0).font(.dahliaBody).tag($0.1) }
        }
        .labelsHidden()
    }

    static var label: some View {
        HStack {
            Text(L10n.language)
            SettingsInfoButton(help: L10n.agentBotLanguageHelp)
        }
    }
}

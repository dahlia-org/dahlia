import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// What an agent learned in its role, in its panel's settings: the same list, editor, and history as Settings → Memory,
/// which keeps what every chat shares. Its footer holds deleting the agent, the last thing in the settings.
package struct AgentMemorySection<Footer: View>: View {
    @Environment(MainWindowNavigation.self) private var navigation
    @State private var model: AgentLearningSettingsModel
    /// The entry being edited, or a new one (`.some(nil)`); nil when the editor is closed.
    @State private var editing: AgentMemoryRecord??
    @Preference private var memoryEnabled: Bool
    private let footer: Footer

    package init(agentID: String, service: ChatSessionEngine, @ViewBuilder footer: @escaping () -> Footer) {
        _model = State(initialValue: AgentLearningSettingsModel(agentID: agentID, service: service))
        _memoryEnabled = Preference(wrappedValue: true, PreferenceKey(AgentLearningSettings.memoryKey(AppAccount.key)))
        self.footer = footer()
    }

    package var body: some View {
        Section {
            if !memoryEnabled { Text(L10n.agentNotesDisabled).foregroundStyle(.secondary) }
            if model.memories.isEmpty { Text(L10n.agentNotesEmpty).foregroundStyle(.secondary) }
            ForEach(model.memories) { entry in
                HStack {
                    Text(entry.content).textSelection(.enabled)
                    Spacer()
                    Text(entry.createdBy == "user" ? L10n.agentMemoryByUser : L10n.agentMemoryByAgent).foregroundStyle(.secondary)
                    Button(L10n.edit) { editing = .some(entry) }
                    Button(L10n.delete, role: .destructive) { Task { await model.remove([entry]) } }
                }
            }
            HStack {
                Text(AgentMemoryService.usage(model.memories, target: "memory")).font(.dahliaSecondary).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.agentNotesOpenSharedMemory) { navigation.openSettings(category: .memory) }
                Button(L10n.add) { editing = .some(nil) }
            }
            AgentLearningChangesView(model: model, kind: "memory")
            if let error = model.error, editing == nil { Text(error).foregroundStyle(.red).textSelection(.enabled) }
        } header: {
            Text(L10n.agentMemory).font(.dahliaSectionHeader)
        } footer: {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.agentNotesHelp).font(.dahliaSecondary).foregroundStyle(.secondary)
                footer
            }
        }
        .disabled(model.isBusy)
        // As the rest of the panel: what the agent learns in a conversation shows without reopening it.
        .task {
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .dahliaModal {
            if let entry = editing {
                AgentMemoryEditor(model: model, target: "memory", content: entry?.content ?? "", onClose: { editing = nil }) { content in
                    Task {
                        await model.saveMemory(target: "memory", content: content, replacing: entry)
                        if model.error == nil { editing = nil }
                    }
                }
            }
        }
    }
}

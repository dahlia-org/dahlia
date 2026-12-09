import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// Settings → Memory for the open account: Hermes memory, its review after conversations, and its change history.
package struct MemorySettingsView: View {
    @Environment(PiApplicationServices.self) private var pi
    package var body: some View {
        AgentMemorySettingsView(pi: pi)
    }
}

package struct AgentMemorySettingsView: View {
    private let pi: PiApplicationServices
    @Environment(MainWindowNavigation.self) private var navigation
    @State private var model: AgentLearningSettingsModel
    @State private var history: AgentOptimizationSettingsModel
    @Preference private var memoryEnabled: Bool
    @Preference private var memoryReview: Bool
    @Preference private var memoryInterval: Int
    @State private var confirmClear = false
    @State private var models: [AIModel] = []

    package init(pi: PiApplicationServices) {
        self.pi = pi
        _model = State(initialValue: AgentLearningSettingsModel(service: pi.chat))
        _history = State(initialValue: AgentOptimizationSettingsModel(tasks: ["memoryReview", "review"], service: pi.chat))
        let key = AppAccount.key
        _memoryEnabled = Preference(wrappedValue: true, PreferenceKey(AgentLearningSettings.memoryKey(key)))
        // Starts from the single review switch that skill and memory organization replaced.
        _memoryReview = Preference(
            wrappedValue: pi.runtime.preferences.withDefaults { AgentLearningSettings.legacyReviewEnabled(key, defaults: $0) },
            PreferenceKey(AgentLearningSettings.memoryReviewKey(key))
        )
        _memoryInterval = Preference(
            wrappedValue: pi.runtime.preferences.withDefaults { AgentLearningSettings.memoryInterval(key, defaults: $0) },
            PreferenceKey(AgentLearningSettings.memoryIntervalKey(key))
        )
    }

    package var body: some View {
        Form {
            Section {
                SettingsInfoToggle(title: L10n.agentMemoryEnabled, help: L10n.agentLearningDefaultHelp, isOn: $memoryEnabled)
                SettingsInfoToggle(title: L10n.agentMemoryReviewEnabled, help: L10n.agentMemoryReviewHelp, isOn: $memoryReview)
                    .disabled(!memoryEnabled)
                Group {
                    Picker(L10n.agentReviewInterval, selection: $memoryInterval) {
                        ForEach(AgentLearningSettings.reviewIntervalChoices, id: \.self) { count in
                            Text(L10n.agentMemoryReviewEvery(count)).font(.dahliaBody).tag(count)
                        }
                    }
                    AgentReviewModelRows(kind: .memory, models: models, preferences: pi.runtime.preferences)
                }
                .disabled(!memoryEnabled || !memoryReview)
                AgentSystemRunRows(model: history, task: "memoryReview", title: L10n.agentReviewRuns)
                Text(L10n.agentMemoryAgentNotesNote).foregroundStyle(.secondary)
            }
            ForEach(["user", "memory"], id: \.self) { target in
                Section {
                    LabeledContent(target == "user" ? L10n.agentMemoryUser : L10n.agentMemoryEnvironment) {
                        Text(AgentMemoryService.usage(model.memories.filter { $0.target == target }, target: target))
                    }
                    ForEach(model.memories.filter { $0.target == target }) { entry in
                        HStack {
                            Text(entry.content).textSelection(.enabled)
                            Spacer()
                            Text(entry.createdBy == "user" ? L10n.agentMemoryByUser : L10n.agentMemoryByAgent).foregroundStyle(.secondary)
                            Button(L10n.edit) { edit(target: target, entry: entry) }
                            Button(L10n.delete, role: .destructive) { Task { await model.remove([entry]) } }
                        }
                    }
                    Button(L10n.add) { edit(target: target, entry: nil) }
                }
            }
            Section {
                AgentLearningChangesView(model: model, kind: "memory")
                Button(L10n.agentMemoryClear, role: .destructive) { confirmClear = true }.disabled(model.memories.isEmpty)
            }
            if history.runs["review"]?.isEmpty == false {
                Section {
                    AgentSystemRunRows(model: history, task: "review", title: L10n.agentLegacyReviewRuns)
                }
            }
            if let error = history.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
        }
        .formStyle(.grouped).toggleStyle(.dahliaSwitch)
        .font(.dahliaBody)
        .disabled(model.isBusy)
        .task {
            await model.refresh()
            await history.refresh()
            models = await (try? pi.runtime.models(forceRefresh: false))?.filter { !$0.hidden } ?? []
        }
        .onChange(of: memoryEnabled) { Task { await pi.chat.drainLearningWork() } }
        .onChange(of: memoryReview) { Task { await pi.chat.drainLearningWork() } }
        .confirmationDialog(L10n.agentMemoryClear, isPresented: $confirmClear) {
            Button(L10n.delete, role: .destructive) { Task { await model.remove(model.memories) } }
        }
    }

    private func edit(target: String, entry: AgentMemoryRecord?) {
        navigation
            .presentSettingsModal(.memory(
                model: model,
                target: target,
                content: entry?.content ?? ""
            ) { content in
                Task {
                    await model.saveMemory(target: target, content: content, replacing: entry)
                    if model.error == nil { navigation.dismissSettingsModal() }
                }
            })
    }
}

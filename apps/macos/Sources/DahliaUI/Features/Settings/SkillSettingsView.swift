import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// Settings → Skills for the open account: the skill library, and its automatic organization (Hermes Curator) and
/// optimization (hermes-agent-self-evolution) with the history of unattended runs.
package struct SkillSettingsView: View {
    @Environment(PiApplicationServices.self) private var pi
    package enum Tab: String, CaseIterable, Identifiable {
        case manage
        case readOnly
        case curation

        package var id: Self { self }

        package var label: String {
            switch self {
            case .manage: L10n.skillsTabManage
            case .readOnly: L10n.skillsTabReadOnly
            case .curation: L10n.skillsTabCuration
            }
        }
    }

    @State private var tab = Tab.manage

    package var body: some View {
        VStack(spacing: 0) {
            // In a grouped form's header, the tabs share the column of the settings title and the sections below.
            Form {
                Section {
                    EmptyView()
                } header: {
                    UnderlineTabBar(tabs: Tab.allCases, selection: $tab, label: \.label, accessibilityLabel: L10n.agentSkills)
                }
            }
            .formStyle(.grouped)
            .font(.dahliaBody)
            .fixedSize(horizontal: false, vertical: true)

            switch tab {
            case .manage: AgentSkillSettingsView(pi: pi)
            case .readOnly: AgentSkillSettingsView(pi: pi, readOnly: true)
            case .curation: SkillCurationSettingsView(pi: pi)
            }
        }
    }
}

/// Skill updates from conversations, the Hermes Curator with its archived skills, and skill optimization, each with its runs.
private struct SkillCurationSettingsView: View {
    private let pi: PiApplicationServices
    @State private var model: AgentOptimizationSettingsModel
    @State private var models: [AIModel] = []
    @Preference private var consolidationModel: String
    @Preference private var consolidationEffort: String
    @Preference private var curatorEnabled: Bool
    @Preference private var interval: Int
    @Preference private var archiveAfter: Int
    @Preference private var consolidate: Bool
    @Preference private var skillReview: Bool
    @Preference private var skillInterval: Int

    package init(pi: PiApplicationServices) {
        self.pi = pi
        let key = AppAccount.key
        _model = State(initialValue: AgentOptimizationSettingsModel(service: pi.chat))
        _consolidationModel = Preference(wrappedValue: "", PreferenceKey(SkillCuratorSettings.modelKey(key)))
        _consolidationEffort = Preference(wrappedValue: "", PreferenceKey(SkillCuratorSettings.effortKey(key)))
        _curatorEnabled = Preference(wrappedValue: true, PreferenceKey(SkillCuratorSettings.enabledKey(key)))
        _interval = Preference(
            wrappedValue: pi.runtime.preferences.withDefaults { SkillCuratorSettings.intervalHours(key, defaults: $0) },
            PreferenceKey(SkillCuratorSettings.intervalKey(key))
        )
        _archiveAfter = Preference(
            wrappedValue: pi.runtime.preferences.withDefaults { SkillCuratorSettings.archiveAfterDays(key, defaults: $0) },
            PreferenceKey(SkillCuratorSettings.archiveKey(key))
        )
        _consolidate = Preference(wrappedValue: false, PreferenceKey(SkillCuratorSettings.consolidateKey(key)))
        // Starts from the single review switch that skill and memory organization replaced.
        _skillReview = Preference(
            wrappedValue: pi.runtime.preferences.withDefaults { AgentLearningSettings.legacyReviewEnabled(key, defaults: $0) },
            PreferenceKey(AgentLearningSettings.skillReviewKey(key))
        )
        _skillInterval = Preference(
            wrappedValue: pi.runtime.preferences.withDefaults { AgentLearningSettings.skillInterval(key, defaults: $0) },
            PreferenceKey(AgentLearningSettings.skillIntervalKey(key))
        )
    }

    package var body: some View {
        Form {
            Section {
                Toggle(L10n.agentSkillReviewEnabled, isOn: $skillReview)
                Group {
                    Picker(L10n.agentReviewInterval, selection: $skillInterval) {
                        ForEach(AgentLearningSettings.reviewIntervalChoices, id: \.self) { count in
                            Text(L10n.agentSkillReviewEvery(count)).font(.dahliaBody).tag(count)
                        }
                    }
                    AgentReviewModelRows(kind: .skill, models: models, preferences: pi.runtime.preferences)
                }
                .disabled(!skillReview)
                AgentSystemRunRows(model: model, task: "skillReview", title: L10n.agentReviewRuns)
            } header: {
                AgentSectionHeader(title: L10n.agentSkillReviewSection) { EmptyView() }
            }
            Section {
                SettingsInfoToggle(title: L10n.agentCuratorEnabled, help: L10n.agentSkillCuratorHelp, isOn: $curatorEnabled)
                Picker(L10n.agentCuratorInterval, selection: $interval) {
                    ForEach(SkillCuratorSettings.intervalChoices, id: \.self) { hours in
                        Text(L10n.agentCuratorIntervalDays(hours / 24)).font(.dahliaBody).tag(hours)
                    }
                }
                .disabled(!curatorEnabled)
                Picker(L10n.agentCuratorArchiveAfter, selection: $archiveAfter) {
                    ForEach(SkillCuratorSettings.archiveChoices, id: \.self) { days in
                        Text(L10n.agentCuratorDays(days)).font(.dahliaBody).tag(days)
                    }
                }
                .disabled(!curatorEnabled)
                SettingsInfoToggle(title: L10n.agentCuratorConsolidate, help: L10n.agentCuratorConsolidateHelp, isOn: $consolidate)
                    .disabled(!curatorEnabled)
                LabeledContent {
                    Picker(L10n.agentCuratorModel, selection: $consolidationModel) {
                        Text(L10n.agentCuratorModelAuto).font(.dahliaBody).tag("")
                        if !consolidationModel.isEmpty, !models.contains(where: { $0.model == consolidationModel }) {
                            Text(consolidationModel).font(.dahliaBody).tag(consolidationModel)
                        }
                        ForEach(models) { model in
                            Text(model.displayName).font(.dahliaBody).tag(model.model)
                        }
                    }
                    .labelsHidden()
                } label: {
                    HStack {
                        Text(L10n.agentCuratorModel)
                        SettingsInfoButton(help: L10n.agentCuratorModelHelp)
                    }
                }
                .disabled(!curatorEnabled || !consolidate)
                LabeledContent {
                    Picker(L10n.agentCuratorEffort, selection: $consolidationEffort) {
                        Text(L10n.agentCuratorEffortDefault).font(.dahliaBody).tag("")
                        ForEach(models.reasoningEfforts(for: consolidationModel, keeping: consolidationEffort)) { option in
                            Text(option.displayName).font(.dahliaBody).tag(option.reasoningEffort)
                        }
                    }
                    .labelsHidden()
                } label: {
                    HStack {
                        Text(L10n.agentCuratorEffort)
                        SettingsInfoButton(help: L10n.agentCuratorEffortHelp)
                    }
                }
                .disabled(!curatorEnabled || !consolidate)
                AgentSystemRunRows(model: model, task: "curator", title: L10n.agentCuratorRuns)
                if !model.archived.isEmpty {
                    LabeledContent(L10n.agentArchivedSkills) { EmptyView() }
                    ForEach(model.archived, id: \.self) { name in
                        LabeledContent(name) {
                            Button(L10n.agentSkillRestore) { Task { await model.restore(name) } }
                                .buttonStyle(.dahlia())
                        }
                    }
                }
            } header: {
                AgentSectionHeader(title: L10n.agentSkillCurator) { EmptyView() }
            }
            SkillOptimizerSection(model: model)
            if model.runs["review"]?.isEmpty == false {
                Section {
                    AgentSystemRunRows(model: model, task: "review", title: L10n.agentLegacyReviewRuns)
                }
            }
            if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
        }
        .formStyle(.grouped).toggleStyle(.dahliaSwitch)
        .font(.dahliaBody)
        .disabled(model.isBusy)
        .task {
            await model.refresh()
            models = await (try? pi.runtime.models(forceRefresh: false))?.filter { !$0.hidden } ?? []
        }
        .onChange(of: skillReview) { Task { await pi.chat.drainLearningWork() } }
        .onChange(of: curatorEnabled) { Task { await pi.chat.drainLearningWork() } }
        .onChange(of: consolidate) { Task { await pi.chat.drainLearningWork() } }
    }
}

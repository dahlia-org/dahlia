import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct AgentAutoReviewSettingsSection: View {
    @Environment(PiApplicationServices.self) private var pi
    @Preference private var selectedModel: String
    @Preference private var triageEnabled: Bool
    @State private var isTriageUnavailable = false
    @State private var isCheckingTriage = false
    @State private var models: [AIModel] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    package init() {
        _selectedModel = Preference(wrappedValue: "", PreferenceKey(AgentAutoReviewSettings.defaultsKey()))
        _triageEnabled = Preference(wrappedValue: false, PreferenceKey(AgentAutoReviewSettings.triageDefaultsKey()))
    }

    package var body: some View {
        Section {
            LabeledContent {
                Picker(L10n.autoReviewModel, selection: $selectedModel) {
                    Text(L10n.autoReviewUseChatModel).font(.dahliaBody).tag("")
                    if !selectedModel.isEmpty, !models.contains(where: { $0.model == selectedModel }) {
                        Text(selectedModel).font(.dahliaBody).tag(selectedModel)
                    }
                    ForEach(models) { model in
                        Text(model.displayName).font(.dahliaBody).tag(model.model)
                    }
                }
                .labelsHidden()
            } label: {
                HStack {
                    Text(L10n.autoReviewModel)
                    SettingsInfoButton(help: L10n.autoReviewModelHelp)
                }
            }
            LabeledContent {
                Toggle(L10n.autoReviewTriage, isOn: triageBinding)
                    .labelsHidden()
                    .toggleStyle(.dahliaSwitch)
                    .disabled(isCheckingTriage)
            } label: {
                HStack {
                    Text(L10n.autoReviewTriage)
                    SettingsInfoButton(help: L10n.autoReviewTriageHelp)
                }
            }
            if isTriageUnavailable {
                Text(L10n.autoReviewTriageUnavailable)
                    .font(.dahliaSecondary)
                    .foregroundStyle(.secondary)
            }
            if isLoading || isCheckingTriage {
                ProgressView().controlSize(.small)
            }
            if let errorMessage {
                SettingsStatusMessage(text: errorMessage, systemImage: "exclamationmark.triangle", tint: .orange)
                Button(L10n.retry) { Task { await loadModels() } }
            }
        } header: {
            Text(L10n.autoReviewSettings).font(.dahliaSectionHeader)
        } footer: {
            Text(L10n.autoReviewSettingsDescription)
        }
        .task { await loadModels() }
        .onReceive(AppNotifications.publisher(PiModelsChanged.self)) { _ in
            Task { await loadModels() }
        }
    }

    private var triageBinding: Binding<Bool> {
        Binding(
            get: { triageEnabled },
            set: { enabled in
                if enabled {
                    Task { await enableTriage() }
                } else {
                    triageEnabled = false
                }
            }
        )
    }

    private func enableTriage() async {
        guard !isCheckingTriage else { return }
        isCheckingTriage = true
        isTriageUnavailable = false
        defer { isCheckingTriage = false }
        do {
            let configuration = try await pi.runtime.autoReviewTriage(forceRefresh: true)
            guard !Task.isCancelled else { return }
            triageEnabled = configuration != nil
            isTriageUnavailable = configuration == nil
        } catch {
            isTriageUnavailable = true
        }
    }

    private func loadModels() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let loaded = try await pi.runtime.models(forceRefresh: false)
            guard !Task.isCancelled else { return }
            models = loaded.filter { !$0.hidden }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

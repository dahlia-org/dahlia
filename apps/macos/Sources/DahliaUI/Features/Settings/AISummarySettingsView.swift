import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// Device-local defaults for the selected account.
package struct LocalSummarySettingsRows: View {
    package enum Target {
        case summary, imageAnalysis
    }

    package var canEdit = true
    /// Model and effort pairs that share one model catalog.
    package var targets: [Target] = [.summary]
    @Environment(WorkspaceAISettingsModel.self) private var workspaceSettings
    @State private var catalog: AIModelCatalog
    @State private var retryTask: Task<Void, Never>?
    @State private var isImageModelInfoPresented = false

    package init(runtime: PiRuntimeService, canEdit: Bool = true, targets: [Target] = [.summary]) {
        self.canEdit = canEdit
        self.targets = targets
        _catalog = State(initialValue: AIModelCatalog(service: runtime))
    }

    package var body: some View {
        Group {
            if catalog.isLoading {
                LabeledContent(L10n.model) { ProgressView().controlSize(.small) }
            }
            ForEach(targets, id: \.self) { target in
                Picker(selection: modelSelection(target)) {
                    let modelID = selectedModelID(target)
                    if !catalog.models.contains(where: { $0.model == modelID }) {
                        Text(modelID).font(.dahliaBody).tag(modelID)
                    }
                    ForEach(catalog.models.filter { target == .summary || $0.supportsImages }) { model in
                        Text(model.displayName).font(.dahliaBody).tag(model.model)
                    }
                } label: {
                    HStack {
                        Text(L10n.model)
                        if target == .imageAnalysis { imageModelInfo }
                    }
                }
                .pickerStyle(.menu)
                .disabled(!canEdit)

                Picker(L10n.fallbackModel, selection: fallbackModelSelection(target)) {
                    Text(L10n.none).font(.dahliaBody).tag("")
                    let saved = selectedFallbackModelID(target) ?? ""
                    let choices = catalog.models.filter { (target == .summary || $0.supportsImages) && $0.model != selectedModelID(target) }
                    if !saved.isEmpty, !choices.contains(where: { $0.model == saved }) {
                        Text(saved).font(.dahliaBody).tag(saved)
                    }
                    ForEach(choices) { model in
                        Text(model.displayName).font(.dahliaBody).tag(model.model)
                    }
                }
                .pickerStyle(.menu)
                .help(L10n.fallbackModelDescription)
                .disabled(!canEdit)

                // Image analysis always uses `ScreenshotAnalysisService.reasoningEffort`.
                if target == .summary {
                    Picker(selection: Bindable(workspaceSettings).summaryReasoningEffort) {
                        let effort = workspaceSettings.summaryReasoningEffort
                        let options = catalog.effortOptions(modelID: selectedModelID(target))
                        if !options.contains(where: { $0.reasoningEffort == effort }) {
                            Text(effort).font(.dahliaBody).tag(effort)
                        }
                        ForEach(options) { effort in
                            Text(effort.displayName).font(.dahliaBody).tag(effort.reasoningEffort)
                        }
                    } label: {
                        Text(L10n.reasoningEffort)
                        Text(L10n.reasoningEffortDescription)
                    }
                    .pickerStyle(.menu)
                    .disabled(!canEdit)
                }
            }

            if let errorMessage = catalog.errorMessage {
                SettingsStatusMessage(text: errorMessage, systemImage: "exclamationmark.triangle.fill", tint: .red)
            }
            if catalog.canRetry { Button(L10n.retry) { reload() }.disabled(catalog.isLoading) }
        }
        .task { await loadModels(forceRefresh: false) }
        // A sign-in or sign-out elsewhere already cleared Pi's cache, so a plain load lists the new models.
        .onReceive(AppNotifications.publisher(PiModelsChanged.self)) { _ in
            reload(forceRefresh: false)
        }
        .onDisappear { retryTask?.cancel() }
    }

    private var imageModelInfo: some View {
        Button { isImageModelInfoPresented.toggle() } label: {
            Label(L10n.imageAnalysisModelDescription, systemImage: "info.circle")
                .labelStyle(.iconOnly)
                .imageScale(.small)
                .foregroundStyle(DahliaDesign.secondaryTextColor)
        }
        .buttonStyle(.borderless)
        .onHover { isImageModelInfoPresented = $0 }
        .popover(isPresented: $isImageModelInfoPresented, arrowEdge: .bottom) {
            Text(L10n.imageAnalysisModelDescription)
                .font(.dahliaBody)
                .padding(12)
                .frame(idealWidth: 320)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func reload(forceRefresh: Bool = true) {
        retryTask?.cancel()
        retryTask = Task { await loadModels(forceRefresh: forceRefresh) }
    }

    private func loadModels(forceRefresh: Bool) async {
        await catalog.load(forceRefresh: forceRefresh) {
            guard await workspaceSettings.waitForRuntimeContext() else { throw AIConfigurationError.accountNotReady }
        }
    }

    /// The saved model, shown as its Pi model when a Codex-era name maps to one. A missing model keeps its saved value.
    private func selectedModelID(_ target: Target) -> String {
        let settings = workspaceSettings.generationSettings
        let saved = switch target {
        case .summary: workspaceSettings.summaryModelID
        case .imageAnalysis: settings.imageAnalysis.model ?? catalog.imageAnalysisDefaultModel()
        }
        return catalog.matchingModel(saved)?.model ?? saved
    }

    private func setModelID(_ modelID: String, for target: Target) {
        if selectedFallbackModelID(target) == modelID { setFallbackModelID(nil, for: target) }
        switch target {
        case .summary: workspaceSettings.summaryModelID = modelID
        case .imageAnalysis: workspaceSettings.generationSettings.imageAnalysis.model = modelID
        }
    }

    private func selectedFallbackModelID(_ target: Target) -> String? {
        let saved = switch target {
        case .summary: workspaceSettings.generationSettings.local.fallbackModel
        case .imageAnalysis: workspaceSettings.generationSettings.imageAnalysis.fallbackModel
        }
        return saved.map { catalog.matchingModel($0)?.model ?? $0 }
    }

    private func setFallbackModelID(_ modelID: String?, for target: Target) {
        switch target {
        case .summary: workspaceSettings.generationSettings.local.fallbackModel = modelID
        case .imageAnalysis: workspaceSettings.generationSettings.imageAnalysis.fallbackModel = modelID
        }
    }

    private func fallbackModelSelection(_ target: Target) -> Binding<String> {
        Binding(
            get: { selectedFallbackModelID(target) ?? "" },
            set: { setFallbackModelID($0.isEmpty ? nil : $0, for: target) }
        )
    }

    private func modelSelection(_ target: Target) -> Binding<String> {
        Binding(
            get: { selectedModelID(target) },
            set: { modelID in
                setModelID(modelID, for: target)
                if target == .summary,
                   let effort = catalog.resolvedEffort(current: workspaceSettings.summaryReasoningEffort, modelID: modelID) {
                    workspaceSettings.summaryReasoningEffort = effort
                }
            }
        )
    }
}

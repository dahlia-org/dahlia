import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct SummaryGenerationConfirmationView: View {
    @Environment(WorkspaceAISettingsModel.self) private var workspaceAISettings
    @State private var exportsToWorkspace = SummaryExportOptions.manual.exportsToWorkspace
    @State private var detailLevel: SummaryDetailLevel?
    @State private var selectedProjectId: UUID?
    @State private var selectedSource: SummaryGenerationSource?
    @State private var sourceAvailability: SummaryGenerationSourceAvailability?
    @State private var isSubmitting = false
    @State private var isLoadingSources = true
    @State private var sourceErrorMessage: String?
    @State private var errorMessage: String?
    @State private var overrides = SummaryGenerationOptions.Overrides()
    @State private var catalog: AIModelCatalog

    package let title: String
    package let description: String
    package let actionTitle: String
    package let projects: [FlatProjectRow]?
    package let loadSourceAvailability: () async throws -> SummaryGenerationSourceAvailability
    package let onCancel: () -> Void
    package let onGenerate: (SummaryGenerationOptions, UUID?) async -> String?

    package init(
        runtime: PiRuntimeService,
        title: String = L10n.summaryGenerationConfirmationTitle,
        description: String = L10n.summaryGenerationConfirmationDescription,
        actionTitle: String = L10n.generateSummary,
        projects: [FlatProjectRow]? = nil,
        initialProjectId: UUID? = nil,
        initialDetailLevel _: SummaryDetailLevel,
        loadSourceAvailability: @escaping () async throws -> SummaryGenerationSourceAvailability,
        onCancel: @escaping () -> Void,
        onGenerate: @escaping (SummaryGenerationOptions, UUID?) async -> String?
    ) {
        _catalog = State(initialValue: AIModelCatalog(service: runtime))
        self.title = title
        self.description = description
        self.actionTitle = actionTitle
        self.projects = projects
        self.loadSourceAvailability = loadSourceAvailability
        self.onCancel = onCancel
        self.onGenerate = onGenerate
        _detailLevel = State(initialValue: nil)
        _selectedProjectId = State(initialValue: initialProjectId)
        _errorMessage = State(initialValue: nil)
    }

    package var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.dahliaHeadline)
                Text(description)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 8)

            Form {
                Section {
                    SummaryGenerationSourceStatus(
                        availability: sourceAvailability,
                        isLoading: isLoadingSources,
                        errorMessage: sourceErrorMessage
                    )
                } header: {
                    Text(L10n.summaryGenerationSource)
                        .font(.dahliaSectionHeader)
                }

                Section {
                    LabeledContent(L10n.processingLocation, value: L10n.localProcessing)
                    Picker(L10n.summaryOutputLanguage, selection: $overrides.outputLanguage) {
                        Text(L10n.workspaceGenerationDefault).font(.dahliaBody).tag(SummaryLanguage?.none)
                        ForEach(SummaryLanguage.allCases) { Text($0.displayName).font(.dahliaBody).tag(Optional($0)) }
                    }
                    Picker(L10n.summaryModel, selection: modelSelection) {
                        Text("\(L10n.workspaceGenerationDefault) — \(modelName(defaultModel))").font(.dahliaBody).tag(String?.none)
                        if let model = overrides.model, !model.isEmpty, !modelIDs.contains(model) {
                            Text(isModelCatalogLoaded ? "\(model) — \(L10n.unavailableModelPreference)" : model).font(.dahliaBody)
                                .tag(Optional(model))
                        }
                        ForEach(modelIDs, id: \.self) { id in Text(modelName(id)).font(.dahliaBody).tag(Optional(id)) }
                    }
                    if isModelCatalogLoaded, !isModelAvailable {
                        SettingsStatusMessage(
                            text: "\(modelName(overrides.model ?? defaultModel)) — \(L10n.unavailableModelPreference)",
                            systemImage: "exclamationmark.triangle", tint: .orange
                        )
                    }
                    Picker(L10n.reasoningEffort, selection: $overrides.reasoningEffort) {
                        Text(L10n.workspaceGenerationDefault).font(.dahliaBody).tag(String?.none)
                        if let effort = overrides.reasoningEffort, !effort.isEmpty, !effortOptions.contains(effort) {
                            Text("\(effort) — \(L10n.checkModelPreference)").font(.dahliaBody).tag(Optional(effort))
                        }
                        ForEach(effortOptions, id: \.self) { Text($0).font(.dahliaBody).tag(Optional($0)) }
                    }
                    if let error = modelError {
                        SettingsStatusMessage(text: error, systemImage: "exclamationmark.triangle", tint: .orange)
                        Button(L10n.retry) { Task { await loadModels(forceRefresh: true) } }
                    }
                } header: {
                    Text(L10n.generationOverrides)
                        .font(.dahliaSectionHeader)
                }

                Section {
                    if let projects {
                        SummaryProjectPicker(projects: projects, selection: $selectedProjectId)
                    }

                    SummaryGenerationOptionsControls(
                        detailLevel: $detailLevel,
                        exportsToWorkspace: $exportsToWorkspace,
                        isEnabled: true
                    )
                } header: {
                    Text(L10n.summaryAndExport)
                        .font(.dahliaSectionHeader)
                }
            }
            .formStyle(.grouped)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.dahliaBody)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }

            Divider()

            HStack {
                Spacer()
                Button(L10n.cancel, role: .cancel, action: onCancel)
                    .disabled(isSubmitting)
                    .keyboardShortcut(.cancelAction)
                Button(actionTitle, action: generateSummary)
                    .buttonStyle(.dahlia(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isModelAvailable || hasIncompatibleEffort ||
                        isSubmitting || isLoadingSources || sourceErrorMessage != nil ||
                        (selectedSource.map { sourceAvailability?.isAvailable($0) != true } ?? true))
            }
            .padding(20)
        }
        .frame(width: 560, height: 650)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            await loadSources()
            await loadModels()
        }
    }

    private var defaultModel: String {
        let saved = sourceAvailability?.generationSettings?.local.model ?? ""
        return catalog.resolvedSelection(current: saved) ?? saved
    }

    private var modelIDs: [String] { catalog.models.map(\.model) }

    private func modelName(_ id: String) -> String {
        catalog.models.first { $0.model == id }?.displayName ?? id
    }

    private var modelSelection: Binding<String?> {
        Binding(get: { overrides.model }, set: { model in
            overrides.selectModel(
                model,
                defaultReasoningEffort: catalog.resolvedEffort(current: "", modelID: model ?? defaultModel)
            )
        })
    }

    private var isModelAvailable: Bool {
        overrides.isModelAvailable(defaultModel: defaultModel, modelIDs: modelIDs, allowsAutomatic: false)
    }

    private var isModelCatalogLoaded: Bool {
        guard !isLoadingSources, selectedSource != nil, modelError == nil else { return false }
        return catalog.hasAttemptedLoad && !catalog.isLoading
    }

    private var hasIncompatibleEffort: Bool {
        guard let effort = overrides.reasoningEffort?.nilIfBlank else { return false }
        return !effortOptions.contains(effort)
    }

    private var effortOptions: [String] {
        let id = overrides.model ?? defaultModel
        return catalog.effortOptions(modelID: id).map(\.reasoningEffort)
    }

    private var modelError: String? {
        catalog.errorMessage
    }

    private func loadModels(forceRefresh: Bool = false) async {
        guard sourceAvailability != nil else { return }
        await catalog.load(forceRefresh: forceRefresh) {
            guard await workspaceAISettings.waitForRuntimeContext() else { throw AIConfigurationError.accountNotReady }
        }
    }

    private func generateSummary() {
        guard !isSubmitting else { return }
        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            errorMessage = await onGenerate(SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: exportsToWorkspace),
                detailLevel: detailLevel,
                source: selectedSource,
                overrides: overrides
            ), selectedProjectId)
            if errorMessage == nil {
                onCancel()
            }
        }
    }

    private func loadSources() async {
        isLoadingSources = true
        sourceErrorMessage = nil
        do {
            let availability = try await loadSourceAvailability()
            try Task.checkCancellation()
            sourceAvailability = availability
            selectedSource = availability.preferredSource
            sourceErrorMessage = availability.sourceCheckFailed ? L10n.summarySourceCheckFailed : nil
        } catch is CancellationError {
            return
        } catch {
            sourceErrorMessage = L10n.summarySourceCheckFailed
        }
        isLoadingSources = false
    }
}

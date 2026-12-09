import DahliaFoundation
import DahliaRecordingWorkflow
import SwiftUI

package struct BatchTranscriptionConfirmationView: View {
    @Environment(AppSettings.self) private var settings
    @Bindable private var viewModel: RecordingStore

    package let locales: [Locale]
    package let automaticLanguageLocales: [Locale]
    package let displayLocale: Locale
    package let projects: [FlatProjectRow]
    package let processingMethod: RecordingProcessingMethod?
    package let isRetranscription: Bool
    package let allowsRecordedLanguageSelection: Bool
    package let onStart: (BatchTranscriptionLanguageSelection, Bool, SummaryGenerationOptions, UUID?) async -> String?
    package let onPostpone: () -> Void

    @State private var languageSelection: BatchTranscriptionLanguageSelection
    @State private var generateSummaryAfterBatchTranscription: Bool
    @State private var summaryDetailLevel: SummaryDetailLevel?
    @State private var exportBatchSummaryToWorkspace: Bool
    @State private var selectedProjectId: UUID?
    @State private var isStarting = false
    @State private var errorMessage: String?

    package init(
        viewModel: RecordingStore,
        locales: [Locale],
        automaticLanguageLocales: [Locale],
        displayLocale: Locale,
        projects: [FlatProjectRow],
        initialProjectId: UUID?,
        initialErrorMessage: String?,
        initialLanguageSelection: BatchTranscriptionLanguageSelection,
        allowsRecordedLanguageSelection: Bool,
        initiallyGeneratesSummary: Bool,
        summaryGenerationOptions: SummaryGenerationOptions,
        isRetranscription: Bool,
        processingMethod: RecordingProcessingMethod? = nil,
        onStart: @escaping (BatchTranscriptionLanguageSelection, Bool, SummaryGenerationOptions, UUID?) async -> String?,
        onPostpone: @escaping () -> Void
    ) {
        _viewModel = Bindable(wrappedValue: viewModel)
        self.locales = locales
        self.automaticLanguageLocales = automaticLanguageLocales
        self.displayLocale = displayLocale
        self.projects = projects
        self.onStart = onStart
        self.onPostpone = onPostpone
        self.processingMethod = processingMethod
        self.isRetranscription = isRetranscription
        self.allowsRecordedLanguageSelection = allowsRecordedLanguageSelection
        _languageSelection = State(initialValue: initialLanguageSelection)
        _generateSummaryAfterBatchTranscription = State(initialValue: initiallyGeneratesSummary)
        _summaryDetailLevel = State(initialValue: summaryGenerationOptions.detailLevel)
        _exportBatchSummaryToWorkspace = State(initialValue: summaryGenerationOptions.exportOptions.exportsToWorkspace)
        _selectedProjectId = State(initialValue: initialProjectId)
        _errorMessage = State(initialValue: initialErrorMessage)
    }

    package var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(confirmationText.title)
                    .font(.dahliaHeadline)

                Text(confirmationText.description)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 8)

            BatchTranscriptionOptionsForm(
                locales: locales,
                automaticLanguageLocales: automaticLanguageLocales,
                displayLocale: displayLocale,
                allowsRecordedLanguageSelection: allowsRecordedLanguageSelection,
                languageSelection: $languageSelection,
                generateSummaryAfterBatchTranscription: $generateSummaryAfterBatchTranscription,
                summaryDetailLevel: $summaryDetailLevel,
                exportBatchSummaryToWorkspace: $exportBatchSummaryToWorkspace,
                projects: projects,
                selectedProjectId: $selectedProjectId,
                processingMethod: processingMethod,
                isRetranscription: isRetranscription
            )
            .disabled(isStarting)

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
                Button(L10n.later, action: onPostpone)
                    .disabled(isStarting)
                    .keyboardShortcut(.cancelAction)
                if isRetranscription {
                    Button(L10n.retranscribe, action: startTranscription)
                        .buttonStyle(.dahlia(.primary))
                        .disabled(isStartDisabled)
                } else {
                    Button(processingMethod != nil ? L10n.startProcessing : L10n.startTranscription, action: startTranscription)
                        .buttonStyle(.dahlia(.primary))
                        .keyboardShortcut(.defaultAction)
                        .disabled(isStarting)
                        .disabled(isStartDisabled)
                }
            }
            .padding(20)
        }
        .dahliaAppearance()
        .frame(
            minWidth: 500,
            idealWidth: 520,
            minHeight: isRetranscription ? 300 : 440,
            idealHeight: isRetranscription ? 340 : 500
        )
        .onChange(of: generateSummaryAfterBatchTranscription) { _, _ in persistSummaryPreferencesIfNeeded() }
        .onChange(of: exportBatchSummaryToWorkspace) { _, _ in persistSummaryPreferencesIfNeeded() }
    }

    private var confirmationText: (title: String, description: String) {
        if processingMethod != nil {
            (L10n.processingConfirmationTitle, L10n.processingConfirmationDescription)
        } else if isRetranscription {
            (L10n.batchRetranscriptionConfirmationTitle, L10n.batchRetranscriptionConfirmationDescription)
        } else {
            (L10n.batchTranscriptionConfirmationTitle, L10n.batchTranscriptionConfirmationDescription)
        }
    }

    private var isStartDisabled: Bool {
        isStarting || Self.startDisabled(
            processingMethod: processingMethod,
            languageSelection: languageSelection,
            automaticLanguageLocales: automaticLanguageLocales,
            serverRetranscriptionUnavailable: false
        )
    }

    package static func startDisabled(
        processingMethod: RecordingProcessingMethod?,
        languageSelection: BatchTranscriptionLanguageSelection,
        automaticLanguageLocales: [Locale],
        serverRetranscriptionUnavailable: Bool = false
    ) -> Bool {
        serverRetranscriptionUnavailable || ((processingMethod == nil || processingMethod == .transcript)
            && languageSelection == .automatic && automaticLanguageLocales.isEmpty)
    }

    private func startTranscription() {
        let summaryOptions = SummaryGenerationOptions(
            exportOptions: SummaryExportOptions(exportsToWorkspace: exportBatchSummaryToWorkspace),
            detailLevel: summaryDetailLevel
        )
        guard !isStarting else { return }
        isStarting = true
        Task {
            defer { isStarting = false }
            errorMessage = await onStart(
                languageSelection,
                !isRetranscription && (processingMethod != nil || generateSummaryAfterBatchTranscription),
                isRetranscription ? .manual : summaryOptions,
                selectedProjectId
            )
        }
    }

    private func persistSummaryPreferencesIfNeeded() {
        guard !isRetranscription else { return }
        if processingMethod == nil { settings.generateSummaryAfterBatchTranscription = generateSummaryAfterBatchTranscription }
        settings.exportBatchSummaryToWorkspace = exportBatchSummaryToWorkspace
    }
}

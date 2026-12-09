import DahliaFoundation
import DahliaRecordingWorkflow
import SwiftUI

package struct BatchTranscriptionOptionsForm: View {
    package let locales: [Locale]
    package let automaticLanguageLocales: [Locale]
    package let displayLocale: Locale
    package let allowsRecordedLanguageSelection: Bool
    @Binding var languageSelection: BatchTranscriptionLanguageSelection
    @Binding var generateSummaryAfterBatchTranscription: Bool
    @Binding var summaryDetailLevel: SummaryDetailLevel?
    @Binding var exportBatchSummaryToWorkspace: Bool
    package let projects: [FlatProjectRow]
    @Binding var selectedProjectId: UUID?
    package var processingMethod: RecordingProcessingMethod?
    package let isRetranscription: Bool

    package var body: some View {
        Form {
            if isRetranscription {
                Section {
                    LabeledContent(
                        L10n.processingMethod,
                        value: L10n.retranscriptionAppleSpeech
                    )
                    Text(L10n.localRetranscriptionPolicyDescription)
                        .foregroundStyle(.secondary)
                    Text(L10n.retranscriptionKeepsSummary)
                        .foregroundStyle(.secondary)
                } header: {
                    Text(L10n.retranscription)
                        .font(.dahliaSectionHeader)
                }
            } else if let processingMethod {
                Section { LabeledContent(L10n.processingMethod, value: processingMethod.displayName) }
            }
            if !isRetranscription, processingMethod == nil || processingMethod == .transcript {
                Section {
                    Picker(L10n.language, selection: $languageSelection) {
                        if allowsRecordedLanguageSelection {
                            Text(L10n.recordedLanguages)
                                .font(.dahliaBody)
                                .tag(BatchTranscriptionLanguageSelection.recorded)
                        }

                        Text(L10n.auto)
                            .font(.dahliaBody)
                            .tag(BatchTranscriptionLanguageSelection.automatic)
                            .disabled(automaticLanguageLocales.isEmpty)

                        ForEach(locales, id: \.identifier) { locale in
                            Text(displayName(for: locale))
                                .font(.dahliaBody)
                                .tag(BatchTranscriptionLanguageSelection.manual(localeIdentifier: locale.identifier))
                        }
                    }
                    .pickerStyle(.menu)

                    if languageSelection == .automatic {
                        BatchAutomaticLanguageDetectionNotice(
                            locales: automaticLanguageLocales,
                            displayLocale: displayLocale
                        )
                    }

                } header: {
                    Text(L10n.transcription)
                        .font(.dahliaSectionHeader)
                }

            }
            if !isRetranscription {
                Section {
                    SummaryProjectPicker(projects: projects, selection: $selectedProjectId)

                    if processingMethod == nil {
                        Toggle(isOn: $generateSummaryAfterBatchTranscription) {
                            Text(L10n.generateSummaryAfterBatchTranscription)
                            Text(L10n.generateSummaryAfterBatchTranscriptionDescription)
                        }
                        .toggleStyle(.dahliaSwitch)
                    }

                    SummaryGenerationOptionsControls(
                        detailLevel: $summaryDetailLevel,
                        exportsToWorkspace: $exportBatchSummaryToWorkspace,
                        isEnabled: processingMethod != nil || generateSummaryAfterBatchTranscription
                    )
                } header: {
                    Text(L10n.summaryAndExport)
                        .font(.dahliaSectionHeader)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func displayName(for locale: Locale) -> String {
        displayLocale.localizedString(forIdentifier: locale.identifier)
            ?? Locale.current.localizedString(forIdentifier: locale.identifier)
            ?? locale.identifier
    }

    package init(
        locales: [Locale],
        automaticLanguageLocales: [Locale],
        displayLocale: Locale,
        allowsRecordedLanguageSelection: Bool,
        languageSelection: Binding<BatchTranscriptionLanguageSelection>,
        generateSummaryAfterBatchTranscription: Binding<Bool>,
        summaryDetailLevel: Binding<SummaryDetailLevel?>,
        exportBatchSummaryToWorkspace: Binding<Bool>,
        projects: [FlatProjectRow],
        selectedProjectId: Binding<UUID?>,
        processingMethod: RecordingProcessingMethod? = nil,
        isRetranscription: Bool
    ) {
        self.locales = locales
        self.automaticLanguageLocales = automaticLanguageLocales
        self.displayLocale = displayLocale
        self.allowsRecordedLanguageSelection = allowsRecordedLanguageSelection
        self.projects = projects
        self.processingMethod = processingMethod
        self.isRetranscription = isRetranscription
        self._languageSelection = languageSelection
        self._generateSummaryAfterBatchTranscription = generateSummaryAfterBatchTranscription
        self._summaryDetailLevel = summaryDetailLevel
        self._exportBatchSummaryToWorkspace = exportBatchSummaryToWorkspace
        self._selectedProjectId = selectedProjectId
    }
}

import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import SwiftUI

package struct DataProtectionPreferencesView: View {
    @Environment(AppSettings.self) private var settings
    @State private var pendingShorterAudioRetentionPeriod: BatchAudioRetentionPeriod?
    @State private var isShowingAudioRetentionConfirmation = false

    package var body: some View {
        Section {
            DahliaMenuPicker(
                title: L10n.batchAudioRetentionPeriod,
                description: L10n.batchAudioRetentionPeriodDescription,
                selection: audioRetentionPeriodSelection,
                options: BatchAudioRetentionPeriod.allCases,
                label: \.displayName
            )
            DahliaMenuPicker(
                title: L10n.batchTranscriptionStallTimeout,
                description: L10n.batchTranscriptionStallTimeoutDescription,
                selection: Bindable(settings).batchTranscriptionStallTimeout,
                options: BatchTranscriptionStallTimeout.allCases,
                label: \.displayName
            )
        } header: {
            Text(L10n.transcriptionRecoverySettings)
                .font(.dahliaSectionHeader)
        }
        .confirmationDialog(
            L10n.shortenBatchAudioRetentionPeriodTitle,
            isPresented: $isShowingAudioRetentionConfirmation,
            titleVisibility: .visible
        ) {
            Button(L10n.apply, role: .destructive, action: confirmShorterAudioRetentionPeriod)
            Button(L10n.cancel, role: .cancel, action: cancelShorterAudioRetentionPeriod)
        } message: {
            Text(L10n.shortenBatchAudioRetentionPeriodMessage)
        }
    }

    private var audioRetentionPeriodSelection: Binding<BatchAudioRetentionPeriod> {
        Binding(
            get: { settings.batchAudioRetentionPeriod },
            set: { applyAudioRetentionPeriodChange($0) }
        )
    }

    private func applyAudioRetentionPeriodChange(_ newValue: BatchAudioRetentionPeriod) {
        guard newValue != settings.batchAudioRetentionPeriod else { return }
        guard newValue.isShorter(than: settings.batchAudioRetentionPeriod) else {
            settings.batchAudioRetentionPeriod = newValue
            return
        }
        pendingShorterAudioRetentionPeriod = newValue
        Task { @MainActor in
            await Task.yield()
            guard pendingShorterAudioRetentionPeriod == newValue else { return }
            isShowingAudioRetentionConfirmation = true
        }
    }

    private func confirmShorterAudioRetentionPeriod() {
        guard let pendingShorterAudioRetentionPeriod else { return }
        settings.batchAudioRetentionPeriod = pendingShorterAudioRetentionPeriod
        self.pendingShorterAudioRetentionPeriod = nil
    }

    private func cancelShorterAudioRetentionPeriod() {
        pendingShorterAudioRetentionPeriod = nil
    }

}

import DahliaFoundation
import DahliaRecordingWorkflow
import SwiftUI

package struct BatchTranscriptionStatusBanner: View {
    package let state: BatchTranscriptionState
    package let canAct: Bool
    package let actionTitle: String
    package let onAction: () -> Void
    package let onDiscard: () -> Void
    package let onKeepCurrentTranscript: () -> Void

    package var body: some View {
        switch state {
        case .awaitingConfirmation:
            BatchTranscriptionInfoBanner(
                message: L10n.batchTranscriptionAwaitingConfirmation,
                systemImage: "waveform.badge.magnifyingglass",
                showsProgress: false,
                actionTitle: actionTitle,
                isActionEnabled: canAct,
                onAction: onAction
            )
        case .queued:
            BatchTranscriptionInfoBanner(
                message: L10n.batchTranscriptionQueued,
                systemImage: "clock",
                showsProgress: false,
                actionTitle: nil,
                isActionEnabled: false,
                onAction: onAction
            )
        case let .running(_, progress):
            BatchTranscriptionInfoBanner(
                message: runningMessage(progress),
                systemImage: "waveform",
                showsProgress: true,
                actionTitle: nil,
                isActionEnabled: false,
                onAction: onAction
            )
        case let .interrupted(_, isRetranscription):
            if isRetranscription {
                BatchTranscriptionFailureBanner(
                    message: L10n.batchTranscriptionInterrupted,
                    canRetry: canAct,
                    isRetranscription: true,
                    onRetry: onAction,
                    onDiscard: onDiscard,
                    onKeepCurrentTranscript: onKeepCurrentTranscript
                )
            } else {
                BatchTranscriptionInfoBanner(
                    message: L10n.batchTranscriptionInterrupted,
                    systemImage: "pause.circle",
                    showsProgress: false,
                    actionTitle: actionTitle,
                    isActionEnabled: canAct,
                    onAction: onAction
                )
            }
        case let .failed(_, message):
            BatchTranscriptionFailureBanner(
                message: message,
                canRetry: canAct,
                isRetranscription: false,
                onRetry: onAction,
                onDiscard: onDiscard,
                onKeepCurrentTranscript: onKeepCurrentTranscript
            )
        case let .retranscriptionFailed(_, message):
            BatchTranscriptionFailureBanner(
                message: message,
                canRetry: canAct,
                isRetranscription: true,
                onRetry: onAction,
                onDiscard: onDiscard,
                onKeepCurrentTranscript: onKeepCurrentTranscript
            )
        case .recording, .completed:
            EmptyView()
        }
    }

    private func runningMessage(_ progress: BatchTranscriptionProgress?) -> String {
        if progress?.isDownloadingArchive == true { return L10n.downloadingRecordingArchive }
        guard let progress else { return L10n.batchTranscriptionRunning }
        return "\(L10n.batchTranscriptionRunning) \(L10n.batchTranscriptionFileProgress(completed: progress.completedFileCount, total: progress.totalFileCount))"
    }

    package init(
        state: BatchTranscriptionState,
        canAct: Bool,
        actionTitle: String,
        onAction: @escaping () -> Void,
        onDiscard: @escaping () -> Void,
        onKeepCurrentTranscript: @escaping () -> Void
    ) {
        self.state = state
        self.canAct = canAct
        self.actionTitle = actionTitle
        self.onAction = onAction
        self.onDiscard = onDiscard
        self.onKeepCurrentTranscript = onKeepCurrentTranscript
    }
}

import DahliaFoundation
import SwiftUI

/// Chooses the Workspaces for a new backup in the destination selected on the Backups page.
package struct BackupCreationModal: View {
    @Environment(AppSettings.self) private var settings
    package let model: BackupSettingsViewModel
    package let storage: BackupStorageModel
    @Bindable var captionViewModel: RecordingStore
    package let onShowUnprocessedRecordings: (UUID) -> Void
    package let onClose: () -> Void

    package var body: some View {
        ZStack {
            DahliaModalBackdrop(action: closeCreateDialog)
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.createBackup).font(.dahliaTitle2).accessibilityAddTraits(.isHeader)
                Text(L10n.workspaceBackupDescription + "\n" + L10n.backupLocalWorkspacesOnly)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.preflightItems.isEmpty {
                    unresolvedAudioNotice
                }
                HStack {
                    Button(L10n.selectAll) { model.selectedWorkspaceIds = Set(model.workspaces.map(\.id)) }
                    Button(L10n.backupDeselectAll) { model.selectedWorkspaceIds.removeAll() }
                }
                .disabled(model.isBusy || model.workspaces.isEmpty)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(model.workspaces) { workspace in
                            Toggle(isOn: Binding(
                                get: { model.selectedWorkspaceIds.contains(workspace.id) },
                                set: { selected in
                                    if selected {
                                        model.selectedWorkspaceIds.insert(workspace.id)
                                    } else {
                                        model.selectedWorkspaceIds.remove(workspace.id)
                                    }
                                }
                            )) {
                                Text(workspace.name)
                                Text(TypeID.encode(workspace.id, as: .workspace)).font(.dahliaSecondary).foregroundStyle(.secondary)
                            }
                            .toggleStyle(.dahliaCheckbox)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 280)
                .fixedSize(horizontal: false, vertical: true)
                .disabled(model.isBusy)
                if let error = model.errorMessage ?? storage.errorMessage {
                    SettingsStatusMessage(text: error, systemImage: "exclamationmark.triangle", tint: .orange)
                }
                HStack {
                    if model.isBusy { ProgressView().controlSize(.small) }
                    Spacer()
                    Button(L10n.cancel, action: closeCreateDialog)
                        .keyboardShortcut(.cancelAction)
                        .disabled(!canCancel)
                    Button(L10n.createBackup) {
                        Task { await createBackup() }
                    }
                    .buttonStyle(.dahlia(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isBusy || model.selectedWorkspaceIds.isEmpty || storage.isBusy || !model.preflightItems.isEmpty)
                }
            }
            .font(.dahliaBody)
            .padding(24)
            .frame(width: 520)
            .dahliaModalSurface()
        }
    }

    package var canCancel: Bool {
        !model.isBusy || (storage.destination != nil && storage.isBusy)
    }

    package func createBackup() async {
        let result = await model.createBackup(using: storage)
        if result.outcome != .failed { onClose() }
    }

    package func closeCreateDialog() {
        guard canCancel else { return }
        if model.isBusy {
            // Keep the modal until creation and transfer-copy cleanup finish, so a late result cannot close another modal.
            storage.cancel()
            return
        }
        onClose()
    }

    private var unresolvedAudioNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                L10n.resolveUnprocessedRecordings(model.preflightItems.count),
                systemImage: "waveform.badge.exclamationmark"
            )
            .foregroundStyle(.orange)
            Text(L10n.unprocessedRecordingsDescription)
                .font(.dahliaSecondary)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(L10n.viewUnprocessedRecordings, systemImage: "arrow.right") {
                guard let workspaceID = unprocessedRecordingsTargetWorkspaceID else { return }
                onClose()
                onShowUnprocessedRecordings(workspaceID)
            }
            .disabled(unprocessedRecordingsTargetWorkspaceID == nil)
            .help(unprocessedRecordingsNavigationHelp)
        }
    }

    private var unprocessedRecordingsTargetWorkspaceID: UUID? {
        BackupSettingsView.unprocessedRecordingsTargetWorkspaceID(
            in: model.preflightItems,
            currentWorkspaceID: settings.currentWorkspace?.id,
            canSwitchWorkspace: captionViewModel.canSwitchWorkspace
        )
    }

    private var unprocessedRecordingsNavigationHelp: String {
        unprocessedRecordingsTargetWorkspaceID == nil
            ? L10n.finishRecordingBeforeOpeningAnotherWorkspace
            : L10n.viewUnprocessedRecordings
    }
}

import DahliaFoundation
import SwiftUI

package struct WorkspaceDeletionDialog: View {
    package let workspace: WorkspaceRecord
    package let destinations: [WorkspaceRecord]
    package let onCancel: () -> Void
    package let onConfirm: (UUID?) async -> Bool

    @State private var transfersContent = true
    @State private var destinationID: UUID?
    @State private var isDeleting = false
    @State private var deletionFailed = false

    package var body: some View {
        ZStack {
            DahliaModalBackdrop(action: cancel)

            VStack(alignment: .leading, spacing: 20) {
                ProjectEditorSheetHeader(
                    title: L10n.removeWorkspaceConfirmation(workspace.name),
                    isDisabled: isDeleting,
                    onClose: cancel
                )
                Form {
                    Section {
                        Picker(L10n.workspaceContentHandling, selection: $transfersContent) {
                            Text(L10n.transferWorkspaceContent).font(.dahliaBody).tag(true)
                            Text(L10n.deleteWorkspaceContent).font(.dahliaBody).tag(false)
                        }
                        .pickerStyle(.radioGroup)
                        if transfersContent {
                            Picker(L10n.workspaceTransferDestination, selection: $destinationID) {
                                Text(L10n.selectWorkspaceTransferDestination).font(.dahliaBody).tag(nil as UUID?)
                                ForEach(destinations) { destination in
                                    Text(destination.name).font(.dahliaBody).tag(destination.id as UUID?)
                                }
                            }
                            Text(destinations.isEmpty ? L10n.noWorkspaceTransferDestination : L10n.workspaceTransferDescription)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(L10n.removeWorkspaceConfirmationDescription)
                                .foregroundStyle(.red)
                        }
                        Text(L10n.workspaceExportFilesAreKept)
                            .foregroundStyle(.secondary)
                    }
                }
                .formStyle(.grouped)
                .disabled(isDeleting)

                if deletionFailed {
                    Text(L10n.workspaceRemoveFailed).foregroundStyle(.red)
                }

                HStack {
                    Spacer()
                    Button(L10n.cancel, role: .cancel, action: cancel)
                        .buttonStyle(.dahlia())
                        .keyboardShortcut(.cancelAction)
                        .disabled(isDeleting)
                    Button(role: .destructive, action: confirm) {
                        HStack {
                            if isDeleting { ProgressView().controlSize(.small) }
                            Text(isDeleting ? L10n.removingWorkspace : transfersContent ? L10n.transferAndDeleteWorkspace : L10n.removeWorkspace)
                        }
                    }
                    .buttonStyle(.dahlia(.destructive))
                    .disabled(isDeleting || transfersContent && !destinations.contains(where: { $0.id == destinationID }))
                }
            }
            .font(.dahliaBody)
            .padding(24)
            .frame(width: 560, height: 440)
            .dahliaModalSurface()
        }
    }

    private func cancel() {
        guard !isDeleting else { return }
        onCancel()
    }

    private func confirm() {
        isDeleting = true
        deletionFailed = false
        Task {
            if await onConfirm(transfersContent ? destinationID : nil) {
                onCancel()
            } else {
                deletionFailed = true
                isDeleting = false
            }
        }
    }

    package init(
        workspace: WorkspaceRecord,
        destinations: [WorkspaceRecord],
        onCancel: @escaping () -> Void,
        onConfirm: @escaping (UUID?) async -> Bool
    ) {
        self.workspace = workspace
        self.destinations = destinations
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }
}

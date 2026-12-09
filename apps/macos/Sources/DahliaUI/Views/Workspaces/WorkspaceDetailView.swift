import DahliaFoundation
import SwiftUI

package struct WorkspaceDetailView: View {
    package let workspace: WorkspaceRecord?
    package let hasRegisteredWorkspaces: Bool
    package let isCurrentWorkspace: Bool
    package let canSwitchWorkspace: Bool
    package let onOpen: () -> Void
    package let onAdd: () -> Void

    package var body: some View {
        if let workspace {
            Form {
                Section {
                    LabeledContent(L10n.workspaceName, value: workspace.name)
                    LabeledContent(L10n.location) {
                        Text(workspace.path ?? L10n.noLocalExportFolder)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    if isCurrentWorkspace {
                        LabeledContent {
                            Label(L10n.currentWorkspace, systemImage: "checkmark.circle.fill")
                                .foregroundStyle(DahliaDesign.secondaryTextColor)
                        } label: {
                            Text(L10n.status)
                            Text(L10n.currentWorkspaceRemoveDescription)
                        }
                    }
                } header: {
                    Text(L10n.workspaceDetails)
                        .font(.dahliaSectionHeader)
                }

                Section {
                    Button(L10n.openWorkspace, systemImage: "folder", action: onOpen)
                        .buttonStyle(.dahlia(.primary))
                        .disabled(isCurrentWorkspace || !canSwitchWorkspace)
                } footer: {
                    Text(L10n.openWorkspaceDescription)
                }
            }
            .formStyle(.grouped)
        } else if hasRegisteredWorkspaces {
            ContentUnavailableView {
                Label(L10n.noWorkspaceSelected, systemImage: ProjectIcon.workspace.systemImageName)
            } description: {
                Text(L10n.selectWorkspaceDescription)
            }
        } else {
            ContentUnavailableView {
                Label(L10n.noWorkspaces, systemImage: ProjectIcon.workspace.systemImageName)
            } description: {
                Text(L10n.noWorkspacesDescription)
            } actions: {
                Button(L10n.openFolderAsWorkspace, systemImage: "folder.badge.plus", action: onAdd)
                    .buttonStyle(.dahlia(.primary))
            }
        }
    }

    package init(
        workspace: WorkspaceRecord? = nil,
        hasRegisteredWorkspaces: Bool,
        isCurrentWorkspace: Bool,
        canSwitchWorkspace: Bool,
        onOpen: @escaping () -> Void,
        onAdd: @escaping () -> Void
    ) {
        self.workspace = workspace
        self.hasRegisteredWorkspaces = hasRegisteredWorkspaces
        self.isCurrentWorkspace = isCurrentWorkspace
        self.canSwitchWorkspace = canSwitchWorkspace
        self.onOpen = onOpen
        self.onAdd = onAdd
    }
}

import DahliaFoundation
import SwiftUI

extension View {
    func agentDeletionConfirmation(model: AgentsModel) -> some View {
        disabled(model.pendingDeletion != nil)
            .accessibilityHidden(model.pendingDeletion != nil)
            .dahliaModal {
                if let agent = model.pendingDeletion {
                    AgentDeletionDialog(model: model, agent: agent).id(agent.id)
                }
            }
    }
}

struct AgentDeletionDialog: View {
    let model: AgentsModel
    let agent: AgentRecord
    @State private var trashHome = false

    var body: some View {
        ZStack {
            DahliaModalBackdrop(action: cancel).disabled(model.isBusy)
            VStack(alignment: .leading, spacing: 16) {
                ProjectEditorSheetHeader(
                    title: L10n.agentDeleteConfirmation(agent.name), isDisabled: model.isBusy,
                    onClose: cancel, closeShortcut: .cancelAction
                )
                Text(L10n.agentDeleteMessage)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(L10n.agentTrashHome, isOn: $trashHome)
                    .toggleStyle(.dahliaCheckbox)
                    .disabled(model.isBusy)
                Text(L10n.agentTrashHomeHelp)
                    .font(.dahliaSecondary)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let error = model.error {
                    Text(error).foregroundStyle(.red).textSelection(.enabled)
                }
                HStack {
                    Spacer()
                    Button(L10n.cancel, role: .cancel, action: cancel)
                        .buttonStyle(.dahlia())
                        .keyboardShortcut(.cancelAction)
                        .disabled(model.isBusy)
                    Button(role: .destructive) {
                        Task { await model.delete(agent, trashHome: trashHome) }
                    } label: {
                        HStack {
                            if model.isBusy { ProgressView().controlSize(.small) }
                            Text(L10n.delete)
                        }
                    }
                    .buttonStyle(.dahlia(.destructive))
                    .disabled(model.isBusy)
                }
            }
            .font(.dahliaBody)
            .padding(24)
            .frame(width: 520)
            .dahliaModalSurface()
        }
        .onAppear { model.error = nil }
    }

    private func cancel() {
        guard !model.isBusy else { return }
        model.pendingDeletion = nil
        model.error = nil
    }
}

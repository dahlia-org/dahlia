import DahliaAI
import DahliaFoundation
import SwiftUI

/// The agent's `MEMORY.md` as one row; clicking opens it to read and edit.
package struct AgentMemoryRow: View {
    let agentID: String
    let service: ChatSessionEngine
    @State private var saved: String?
    /// The text the card opened with; a save checks the file still holds it.
    @State private var opened: String?
    @State private var failure: String?
    @State private var saving = false
    @Preference(PreferenceKey(AgentLearningSettings.memoryKey(AppAccount.key))) private var enabled = true

    private func refresh() async {
        guard opened == nil else { return }
        do {
            let value = try await service.agentMemoryForEditing(agentID)
            guard opened == nil else { return }
            saved = value.text
            failure = value.error
        } catch {
            guard opened == nil else { return }
            saved = nil
            failure = error.localizedDescription
        }
    }

    package var body: some View {
        AgentFileRow(title: L10n.agentMemory, systemImage: "brain") { opened = saved }
            .disabled(saved == nil || saving)
            .task {
                while !Task.isCancelled {
                    await refresh()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            .dahliaModal {
                if let opened {
                    AgentMarkdownFileCard(
                        title: "MEMORY.md", help: L10n.agentNotesHelp, isBusy: saving, error: failure, content: opened,
                        onShowInFinder: showInFinder,
                        onClose: {
                            self.opened = nil
                            failure = nil
                            Task { await refresh() }
                        }
                    ) { text in
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                try await service.saveAgentMemory(agentID, expected: opened, text: text, manual: true)
                                saved = text
                                self.opened = nil
                                failure = nil
                            } catch { failure = error.localizedDescription }
                        }
                    }
                }
            }
        if !enabled { Text(L10n.agentNotesDisabled).foregroundStyle(.secondary) }
        if let failure, opened == nil {
            Text(failure).foregroundStyle(.red).textSelection(.enabled)
            if saved == nil {
                Button(L10n.agentBotShowInFinder, action: showInFinder).disabled(saving)
            }
        }
    }

    private func showInFinder() {
        Task {
            do {
                let url = try await service.agentMemoryURL(agentID)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch { failure = error.localizedDescription }
        }
    }
}

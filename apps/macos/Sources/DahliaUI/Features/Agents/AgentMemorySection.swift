import DahliaAI
import DahliaFoundation
import SwiftUI

package struct AgentMemorySection<Footer: View>: View {
    let agentID: String
    let service: ChatSessionEngine
    @ViewBuilder let footer: () -> Footer
    @State private var saved: String?
    @State private var draft: String?
    @State private var failure: String?
    @State private var saving = false
    @Preference(PreferenceKey(AgentLearningSettings.memoryKey(AppAccount.key))) private var enabled = true

    private func refresh() async {
        guard draft == nil else { return }
        do {
            let value = try await service.agentMemoryForEditing(agentID)
            guard draft == nil else { return }
            saved = value.text
            failure = value.error
        } catch {
            guard draft == nil else { return }
            saved = nil
            failure = error.localizedDescription
        }
    }

    package var body: some View {
        Section {
            if !enabled { Text(L10n.agentNotesDisabled).foregroundStyle(.secondary) }
            if let saved {
                Text(verbatim: saved).textSelection(.enabled)
            }
            HStack {
                Button(L10n.agentBotShowInFinder) {
                    Task {
                        do {
                            let url = try await service.agentMemoryURL(agentID)
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        } catch { failure = error.localizedDescription }
                    }
                }
                Spacer()
                if let saved { Button(L10n.edit) { draft = saved } }
            }
            if let failure { Text(failure).foregroundStyle(.red).textSelection(.enabled) }
        } header: {
            HStack {
                Text(verbatim: "MEMORY.md").font(.dahliaSectionHeader)
                SettingsInfoButton(help: L10n.agentNotesHelp)
            }
        }
        .disabled(saving)
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .dahliaModal {
            if let draft {
                AgentMemoryEditor(isBusy: saving, error: failure, content: draft, onClose: {
                    self.draft = nil
                    failure = nil
                    Task { await refresh() }
                }) { text in
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            try await service.saveAgentMemory(agentID, expected: draft, text: text, manual: true)
                            saved = text
                            self.draft = nil
                            failure = nil
                        } catch { failure = error.localizedDescription }
                    }
                }
            }
        }
        footer()
    }
}

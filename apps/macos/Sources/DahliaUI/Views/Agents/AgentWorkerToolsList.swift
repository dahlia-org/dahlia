import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// Worker tool settings shared by creation and settings: common permission switches and detailed deny patterns.
package struct AgentWorkerToolsList: View {
    package let servers: [AgentMCPServer]
    @Binding var denied: [String]

    @State private var text = ""
    @State private var hasPendingText = false
    @FocusState private var isEditingText: Bool

    package var body: some View {
        Section {
            ForEach(AgentWorkerTools.options(servers: servers)) { option in
                Toggle(isOn: Binding(
                    get: { !option.patterns.allSatisfy(denied.contains) },
                    set: { allowed in
                        if isEditingText { commitText() }
                        denied = allowed
                            ? denied.filter { !option.patterns.contains($0) }
                            : denied + option.patterns.filter { !denied.contains($0) }
                        // The outside-click callback runs after the switch's action; keep its commit up to date.
                        text = denied.joined(separator: ", ")
                        isEditingText = false
                    }
                )) {
                    Label(option.title, systemImage: option.systemImage)
                }
                .toggleStyle(.dahliaSwitch)
            }
        } header: {
            AgentSectionHeader(title: L10n.agentWorkerToolsAllowed) { EmptyView() }
        } footer: {
            Text(L10n.agentWorkerToolsAllowedHelp).font(.dahliaSecondary).foregroundStyle(.secondary)
        }
        Section {
            TextField(L10n.agentWorkerToolsPatterns, text: Binding(get: { text }, set: {
                text = $0
                hasPendingText = true
            }), prompt: Text(verbatim: "mcp__slack__*, bash"), axis: .vertical)
                .font(.dahliaBody.monospaced())
                .focused($isEditingText)
                .dismissOnOutsideClick { isEditingText = false }
                .onSubmit(commitText)
                .onChange(of: isEditingText) { _, isEditing in
                    if !isEditing { commitText() }
                }
                .onDisappear(perform: commitText)
                // A switch or a saved value replaces the text, except while the user is typing it.
                .onChange(of: denied, initial: true) { _, denied in
                    if !isEditingText { text = denied.joined(separator: ", ") }
                }
        } header: {
            AgentSectionHeader(title: L10n.agentWorkerToolsDeniedSettings) { EmptyView() }
        } footer: {
            Text(L10n.agentWorkerToolsHelp).font(.dahliaSecondary).foregroundStyle(.secondary)
        }
    }

    private func commitText() {
        guard hasPendingText else { return }
        hasPendingText = false
        let patterns = AgentWorkerTools.patterns(text)
        // Navigation may already have changed what the binding reads; forward the dirty snapshot to its owner.
        denied = patterns
        text = patterns.joined(separator: ", ")
    }

    /// What the New agent card and the template gallery say about the workers' tools: the switches turned off by name,
    /// then the other patterns as written.
    package static func summary(_ denied: [String], servers: [AgentMCPServer], locale: Locale) -> String {
        let off = AgentWorkerTools.options(servers: servers).filter { $0.patterns.allSatisfy(denied.contains) }
        let covered = Set(off.flatMap(\.patterns))
        let names = off.map(\.title) + denied.filter { !covered.contains($0) }
        return names.isEmpty ? L10n.agentWorkerToolsAllAllowed : L10n.agentWorkerToolsDenied(names.formatted(.list(type: .and).locale(locale)))
    }

}

/// The workers' tools as a card over the window: the New agent card's second page, and the side panel's editor.
package struct AgentWorkerToolsCard<Content: View>: View {
    package var onBack: (() -> Void)?
    package let isDisabled: Bool
    package let onClose: () -> Void
    package let onDone: () -> Void
    @ViewBuilder let content: Content
    @FocusState private var isDoneFocused: Bool

    package var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let onBack {
                    Button(L10n.back, systemImage: "chevron.left", action: onBack)
                        .labelStyle(.iconOnly)
                        .dahliaFixedSymbol()
                        .buttonStyle(.plain)
                        .help(L10n.back)
                }
                ProjectEditorSheetHeader(title: L10n.agentWorkerTools, isDisabled: isDisabled, onClose: onClose, closeShortcut: .cancelAction)
            }
            Form { content }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .frame(height: 320)
            HStack {
                Spacer()
                Button(action: onDone) {
                    Text(L10n.done).frame(minWidth: 64).padding(.vertical, 3)
                }
                .buttonStyle(.dahlia(.primary))
                .focusable()
                .focused($isDoneFocused)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .dahliaModalSurface()
        .defaultFocus($isDoneFocused, true)
        .onExitCommand(perform: onClose)
    }

}

import DahliaFoundation
import SwiftUI

extension View {
    func agentEditor(model: AgentsModel, onCreated: @escaping (AgentRecord) -> Void) -> some View {
        let presented = model.draft != nil || model.templateGallery != nil
        return disabled(presented)
            .accessibilityHidden(presented)
            .dahliaModal {
                if presented { AgentEditorView(model: model, onCreated: onCreated) }
            }
    }
}

/// Edits the agent's name and picture, and its first `SOUL.md` during creation.
package struct AgentEditorView: View {
    let model: AgentsModel
    package let onCreated: (AgentRecord) -> Void

    @Environment(\.locale) private var locale
    @State private var timerHovered = false
    @State private var foldersLoaded = false
    @State private var isPickingAvatar = false
    @FocusState private var isNameFocused: Bool

    package var body: some View {
        let hasDraft = model.draft != nil
        ZStack {
            if model.templateGallery != nil {
                AgentTemplateGalleryView(model: model)
                    .disabled(hasDraft)
                    .allowsHitTesting(!hasDraft)
                    .accessibilityHidden(hasDraft)
            }
            if hasDraft { card }
        }
    }

    private var card: some View {
        let draft = Binding(get: { model.draft ?? .init() }, set: {
            // A disappearing text field may commit after the card was cancelled.
            if model.draft != nil { model.draft = $0 }
        })
        let isNew = model.draft?.id == nil
        return ZStack {
            DahliaModalBackdrop(action: model.cancelEditor)
                .disabled(model.isBusy)
            ViewThatFits(in: .vertical) {
                editor(draft, isNew: isNew).fixedSize(horizontal: false, vertical: true)
                ScrollView { editor(draft, isNew: isNew) }.frame(width: 520)
            }
        }
        .task {
            if isNew { await model.loadWorkspaceFolders() }
            if !Task.isCancelled { foldersLoaded = true }
        }
        .transition(.identity)
    }

    private func editor(_ draft: Binding<AgentsModel.Draft>, isNew: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ProjectEditorSheetHeader(
                title: isNew ? L10n.agentNew : L10n.agentEdit, isDisabled: model.isBusy, onClose: model.cancelEditor, closeShortcut: .cancelAction
            )
            HStack(spacing: 14) {
                Button { isPickingAvatar = true } label: {
                    AgentAvatarView(avatar: draft.wrappedValue.avatar, color: draft.wrappedValue.color, size: 72)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "pencil")
                                .dahliaFixedSymbol()
                                .padding(5)
                                .background(.background, in: .circle)
                                .overlay { Circle().strokeBorder(.separator) }
                                .offset(x: 4, y: 4)
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(L10n.agentChangeAvatar)
                .accessibilityLabel(L10n.agentChangeAvatar)
                .popover(isPresented: $isPickingAvatar, arrowEdge: .bottom) {
                    AgentAvatarPicker(avatar: draft.avatar, color: draft.color)
                }
                TextField(L10n.agentName, text: draft.name, prompt: Text(L10n.agentName))
                    .textFieldStyle(.plain)
                    .font(.dahliaTitle2)
                    .focused($isNameFocused)
            }
            if isNew {
                TextEditor(text: draft.soul)
                    .font(.dahliaBody)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(height: 140)
                    .overlay(alignment: .topLeading) {
                        if draft.wrappedValue.soul.isEmpty {
                            Text(L10n.agentSoulPlaceholder)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                    }
                    .background(DahliaDesign.contentHighlightColor, in: .rect(cornerRadius: 8))
                    .accessibilityLabel(L10n.agentSoulPlaceholder)
                creationOptions(draft)
            }
            if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Spacer()
                // The app's own button styles, in its accent, a little taller here as a dialog's main actions.
                if isNew, draft.wrappedValue.template == nil {
                    Button(action: model.browseTemplates) {
                        Label(L10n.agentTemplates, systemImage: "square.grid.2x2").padding(.vertical, 3)
                    }
                    .buttonStyle(.dahlia(.secondary))
                    .fixedSize()
                    .disabled(model.isBusy)
                }
                Button(action: save) {
                    Text(isNew ? L10n.agentCreate : L10n.save).frame(minWidth: 64).padding(.vertical, 3)
                }
                .buttonStyle(.dahlia(.primary))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(model.isBusy || (isNew && !foldersLoaded) || draft.wrappedValue.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || (draft.wrappedValue.enableTimer && !AgentTimerPrompt.valid(draft.wrappedValue.timerPrompt))
                    || (draft.wrappedValue.template == .accountAnalyst && model.workspaceScope(for: draft.wrappedValue) == nil))
            }
        }
        .padding(24)
        .frame(width: 520)
        .dahliaModalSurface()
        .onAppear { isNameFocused = true }
    }

    @ViewBuilder
    private func creationOptions(_ draft: Binding<AgentsModel.Draft>) -> some View {
        if let template = draft.wrappedValue.template { templateBadges(template, enabled: draft.enableTimer) }
        if draft.wrappedValue.enableTimer { AgentTimerPrompt(prompt: draft.timerPrompt) }
        if !model.workspaces.isEmpty || draft.wrappedValue.template == .accountAnalyst {
            Picker(L10n.workspace, selection: draft.workspaceID) {
                if draft.wrappedValue.template == .accountAnalyst {
                    Text(L10n.selectWorkspaceTransferDestination).tag(UUID?.none)
                } else {
                    Text(L10n.mcpAllWorkspaces).tag(UUID?.none)
                }
                ForEach(model.workspaces) { workspace in
                    Text(model.workspaceLabel(workspace)).tag(Optional(workspace.id))
                }
            }
            Text(model.workspaceScope(for: draft.wrappedValue)?.path ?? L10n.agentAnalysisInvalid)
                .font(.dahliaSecondary)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private func templateBadges(_ template: AgentTemplate, enabled: Binding<Bool>) -> some View {
        FlowLayout(spacing: DahliaDesign.chipSpacing, rowSpacing: DahliaDesign.chipRowSpacing) {
            if !template.sources.isEmpty {
                badge(L10n.agentAlwaysOnSources, systemImage: "bolt", value: template.sourceSummary)
            }
            if template.timer != nil {
                Toggle(isOn: enabled) {
                    Label(L10n.agentAnalysisWeekly, systemImage: enabled.wrappedValue ? "clock.fill" : "clock")
                        .font(.dahliaSecondary.weight(.medium))
                        .strikethrough(!enabled.wrappedValue)
                        .dahliaChipSurface(isHovered: timerHovered, tint: enabled.wrappedValue ? .accentColor : nil)
                        .contentShape(.capsule)
                }
                .toggleStyle(.button)
                .buttonStyle(.plain)
                .onHover { timerHovered = $0 }
                .help(L10n.agentTimersHelp)
            }
            badge(
                L10n.agentWorkerTools, systemImage: "wrench.and.screwdriver",
                value: AgentWorkerToolsList.summary(template.workerDeniedTools, servers: [], locale: locale)
            )
        }
    }

    private func badge(_ title: String, systemImage: String, value: String) -> some View {
        Label(value, systemImage: systemImage)
            .font(.dahliaSecondary.weight(.medium))
            .dahliaChipSurface()
            .help(title)
            .accessibilityLabel(title)
            .accessibilityValue(value)
    }

    private func save() {
        Task {
            if let created = await model.save() { onCreated(created) }
        }
    }
}

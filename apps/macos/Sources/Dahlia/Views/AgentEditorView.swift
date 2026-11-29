import SwiftUI

/// Makes a new agent or changes one's name and picture, as a card over the window. A new agent also takes what it is
/// and does, its first `SOUL.md`, and the tools its workers may use, and can start from a template.
struct AgentEditorView: View {
    @Bindable var model: AgentsModel
    let onCreated: (AgentRecord) -> Void

    @Environment(\.locale) private var locale
    @State private var isPickingAvatar = false
    /// Whether the card shows its second page, the workers' tools.
    @State private var isEditingWorkerTools = false
    @State private var servers: [AgentMCPServer] = []
    @FocusState private var isNameFocused: Bool

    var body: some View {
        Group {
            if model.templateGallery != nil {
                AgentTemplateGalleryView(model: model, servers: servers)
            } else {
                card
            }
        }
        // Small and in memory: the servers registered in Settings, named by the workers' tools.
        .onAppear { servers = AgentWorkerTools.listedServers(AgentMCPSettings.load()) }
    }

    private var card: some View {
        let draft = Binding(get: { model.draft ?? .init() }, set: { model.draft = $0 })
        let isNew = model.draft?.id == nil
        return ZStack {
            DahliaModalBackdrop(action: cancel)

            if isNew, isEditingWorkerTools {
                workerToolsPage(draft.workerDeniedTools)
            } else {
                editor(draft, isNew: isNew)
            }
        }
        .transition(.identity)
        .onExitCommand(perform: cancel)
    }

    private func editor(_ draft: Binding<AgentsModel.Draft>, isNew: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ProjectEditorSheetHeader(title: isNew ? L10n.agentNew : L10n.agentEdit, isDisabled: model.isBusy, onClose: cancel)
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
                Button { isEditingWorkerTools = true } label: {
                    HStack(spacing: 8) {
                        Label(L10n.agentWorkerTools, systemImage: "wrench.and.screwdriver")
                        Spacer(minLength: 12)
                        Text(AgentWorkerToolsList.summary(draft.wrappedValue.workerDeniedTools, servers: servers, locale: locale))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.dahlia(.secondary))
            }
            if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            // As Orca's: the × and the backdrop cancel, so the footer holds only the templates and the action.
            HStack {
                Spacer()
                // The app's own button styles, in its accent, a little taller here as a dialog's main actions.
                if isNew {
                    Button { model.templateGallery = .fromEditor } label: {
                        Label(L10n.agentTemplates, systemImage: "square.grid.2x2").padding(.vertical, 3)
                    }
                    .buttonStyle(.dahlia(.secondary))
                    .fixedSize()
                }
                Button(action: save) {
                    Text(isNew ? L10n.agentCreate : L10n.save).frame(minWidth: 64).padding(.vertical, 3)
                }
                .buttonStyle(.dahlia(.primary))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(model.isBusy || draft.wrappedValue.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 520)
        .dahliaModalSurface()
        .onAppear { isNameFocused = true }
    }

    /// The second page: a switch per tool group, back to the first page when done.
    private func workerToolsPage(_ denied: Binding<[String]>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button(L10n.back, systemImage: "chevron.left") { isEditingWorkerTools = false }
                    .labelStyle(.iconOnly)
                    .dahliaFixedSymbol()
                    .buttonStyle(.plain)
                    .help(L10n.back)
                ProjectEditorSheetHeader(title: L10n.agentWorkerTools, isDisabled: model.isBusy, onClose: cancel)
            }
            Form {
                Section {
                    AgentWorkerToolsList(servers: servers, denied: denied)
                } footer: {
                    Text(L10n.agentWorkerToolsHelp).font(.dahliaSecondary).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(height: 320)
            HStack {
                Spacer()
                Button { isEditingWorkerTools = false } label: {
                    Text(L10n.done).frame(minWidth: 64).padding(.vertical, 3)
                }
                .buttonStyle(.dahlia(.primary))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .dahliaModalSurface()
    }

    private func save() {
        Task {
            if let created = await model.save() { onCreated(created) }
        }
    }

    private func cancel() {
        guard !model.isBusy else { return }
        model.templateGallery = nil
        model.draft = nil
        model.error = nil
    }
}

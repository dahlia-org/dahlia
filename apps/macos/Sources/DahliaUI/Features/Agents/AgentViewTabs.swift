import DahliaAI
import DahliaFoundation
import SwiftUI

struct AgentViewTabs<Chat: View>: View {
    @Environment(PiApplicationServices.self) private var pi
    let agent: AgentRecord
    let header: (AgentViewBreadcrumb?) -> ChatHeader
    private var id: String { agent.id }
    private var hasWorkspace: Bool { agent.settings.workspaceScope != nil }
    @ViewBuilder let chat: () -> Chat
    @State private var views: [AgentViewDefinition] = []
    @State private var selection: UUID?
    @State private var draft: AgentViewDraft?
    @State private var error = false
    @State private var saving = false
    private var selected: AgentViewDefinition? { views.first { $0.id == selection } }

    var body: some View {
        VStack(spacing: 0) {
            header(AgentViewBreadcrumb(
                agentID: id, views: views, selection: $selection, draft: $draft,
                reload: { Task { await reload() } }
            ))
            .zIndex(1)
            if error { Text(AgentViewText.invalid).foregroundStyle(.red).padding(8) }
            if let draft {
                editor(draft).disabled(saving)
            } else if let selected {
                AgentViewContent(agentID: id, definition: selected, hasWorkspace: hasWorkspace)
                    .id(selected.id)
            } else { chat() }
        }
        .font(.dahliaBody)
        .task {
            while !Task.isCancelled {
                if draft == nil { await reload() }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func editor(_ model: AgentViewDraft) -> some View {
        @Bindable var model = model
        let value = $model.value
        let view = value.wrappedValue
        let existing = views.contains { $0.id == view.id }
        return Form {
            Section {
                TextField(AgentViewText.name, text: value.name, prompt: Text(AgentViewText.dashboard))
                Picker(AgentViewText.kind, selection: $model.kind) {
                    Text(AgentViewText.html).font(.dahliaBody).tag(AgentViewDefinition.Kind.html)
                    if hasWorkspace || view.kind == .workspace {
                        Text(AgentViewText.workspace).font(.dahliaBody).tag(AgentViewDefinition.Kind.workspace).disabled(!hasWorkspace)
                    }
                    Text(AgentViewText.app).font(.dahliaBody).tag(AgentViewDefinition.Kind.app)
                }
            } header: {
                Text(existing ? AgentViewText.edit : AgentViewText.add).font(.dahliaHeadline)
                Text(AgentViewText.intro).font(.dahliaBody)
            }
            Section {
                if view.kind == .workspace {
                    Text(AgentViewText.workspaceHint)
                } else {
                    Text(view.kind == .app ? AgentViewText.appHint : AgentViewText.htmlHint)
                    Text(verbatim: pi.chat.agentLocator.agentHomeURL(agent.directory).appending(path: "views").path).textSelection(.enabled)
                }
                TextField(
                    view.kind == .app ? AgentViewText.folder : AgentViewText.path,
                    text: value.path,
                    prompt: Text(verbatim: view.kind == .app ? "dashboard" : "index.html")
                )
                if view.kind == .app {
                    TextField(
                        AgentViewText.command,
                        text: Binding(get: { value.wrappedValue.command ?? "" }, set: { value.wrappedValue.command = $0 }),
                        prompt: Text(verbatim: "npm run dev")
                    )
                    TextField(
                        AgentViewText.preview,
                        text: Binding(get: { value.wrappedValue.preview ?? "/" }, set: { value.wrappedValue.preview = $0 })
                    )
                    Text(AgentViewText.warning).foregroundStyle(.secondary)
                }
            }
            HStack {
                if existing {
                    Button(AgentViewText.remove, role: .destructive) { save(view, remove: true) }
                }
                Spacer()
                Button(L10n.cancel) { draft = nil }.keyboardShortcut(.cancelAction)
                Button(L10n.save) { save(view, remove: false) }.buttonStyle(.dahlia(.primary))
                    .disabled(!view.valid || (!hasWorkspace && view.kind == .workspace))
            }
        }
        .formStyle(.grouped)
    }

    private func reload() async {
        do {
            let latest = try await pi.chat.agentViews(id)
            guard draft == nil, !Task.isCancelled else { return }
            if views != latest {
                if latest.first(where: { $0.id == selection }) != selected { selection = nil }
                views = latest
            }
            error = false
        } catch {
            if draft == nil { selection = nil
                self.error = true
            }
        }
    }

    private func save(_ view: AgentViewDefinition, remove: Bool) {
        var updated = views
        if let index = updated.firstIndex(where: { $0.id == view.id }) {
            if remove { updated.remove(at: index) } else { updated[index] = view }
        } else { updated.append(view) }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await pi.chat.saveAgentViews(id, definitions: updated, replacing: views)
                views = updated
                selection = remove ? nil : view.id
                draft = nil
                error = false
            } catch { self.error = true }
        }
    }
}

struct AgentViewContent: View {
    let agentID: String
    let definition: AgentViewDefinition
    let hasWorkspace: Bool

    var body: some View {
        if definition.kind == .workspace, !hasWorkspace {
            AgentViewPlaceholder()
        } else if definition.kind == .app {
            AgentAppView(id: agentID, definition: definition)
        } else {
            AgentHTMLView(id: agentID, definition: definition)
        }
    }
}

private struct AgentHTMLView: View {
    @Environment(PiApplicationServices.self) private var pi
    let id: String
    let definition: AgentViewDefinition
    @State private var page: String?
    @State private var html: Data?

    var body: some View {
        let path = page ?? definition.path
        VStack {
            if page != nil { Button(AgentViewText.home, systemImage: "arrow.uturn.left") { page = nil } }
            if let html {
                AgentWebPreview(content: .html(html, path)) { page = $0 }
            } else {
                AgentViewPlaceholder(path: path)
            }
        }
        .task(id: path) {
            html = nil
            while !Task.isCancelled {
                let data = try? await pi.chat.viewHTML(id, view: definition, path: path)
                guard !Task.isCancelled else { return }
                if data != html { html = data }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

struct AgentViewPlaceholder: View {
    var path: String?

    var body: some View {
        ContentUnavailableView(
            path == nil ? AgentViewText.invalid : AgentViewText.wait,
            systemImage: path == nil ? "folder.badge.questionmark" : "doc",
            description: path.map { Text(verbatim: $0) }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

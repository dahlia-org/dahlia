import DahliaAI
import DahliaFoundation
import SwiftUI

struct AgentViewTabs<Chat: View>: View {
    @Environment(PiApplicationServices.self) private var pi
    @Environment(MainWindowNavigation.self) private var navigation
    let agent: AgentRecord
    let header: (AgentViewBreadcrumb?) -> ChatHeader
    private var id: String { agent.id }
    @ViewBuilder let chat: () -> Chat
    @State private var views: [AgentViewDefinition] = []
    @State private var selection: String?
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
                AgentViewContent(agent: agent, definition: selected)
                    .id(selected.id)
            } else { chat() }
        }
        .font(.dahliaBody)
        .onChange(of: navigation.agentChatRevision) { selection = nil
            draft = nil
        }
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
        let existing = model.originalPath != nil
        return Form {
            Section {
                TextField(AgentViewText.name, text: value.name, prompt: Text(AgentViewText.dashboard))
            } header: {
                Text(existing ? AgentViewText.edit : AgentViewText.add).font(.dahliaHeadline)
                Text(AgentViewText.intro).font(.dahliaBody)
            }
            Section {
                Text(AgentViewText.htmlHint)
                TextField(AgentViewText.path, text: value.path, prompt: Text(verbatim: "work/Accounts/dashboard.html"))
                TextField(
                    AgentViewText.command,
                    text: Binding(get: { value.wrappedValue.command ?? "" }, set: { value.wrappedValue.command = $0.nilIfBlank }),
                    prompt: Text(verbatim: "npm run dev")
                )
                if view.isApp {
                    TextField(
                        AgentViewText.preview,
                        text: Binding(get: { value.wrappedValue.preview ?? "/" }, set: { value.wrappedValue.preview = $0 })
                    )
                    Text(AgentViewText.warning).foregroundStyle(.secondary)
                }
            }
            HStack {
                if existing {
                    Button(AgentViewText.remove, role: .destructive) { save(model, remove: true) }
                }
                Spacer()
                Button(L10n.cancel) { draft = nil }.keyboardShortcut(.cancelAction)
                Button(L10n.save) { save(model, remove: false) }.buttonStyle(.dahlia(.primary))
                    .disabled(!view.valid || views.contains { $0.path == view.path && $0.path != model.originalPath })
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

    private func save(_ model: AgentViewDraft, remove: Bool) {
        let view = model.value
        var updated = views
        if let index = updated.firstIndex(where: { $0.path == model.originalPath }) {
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
    let agent: AgentRecord
    let definition: AgentViewDefinition

    var body: some View {
        if definition.isApp {
            AgentAppView(id: agent.id, definition: definition)
        } else {
            AgentHTMLView(agent: agent, definition: definition)
        }
    }
}

private struct AgentHTMLView: View {
    @Environment(PiApplicationServices.self) private var pi
    let agent: AgentRecord
    let definition: AgentViewDefinition
    @Environment(\.resourceLocator) private var resources
    @State private var page: String?
    @State private var html: Data?

    var body: some View {
        let path = page ?? definition.path
        VStack {
            if page != nil { Button(AgentViewText.home, systemImage: "arrow.uturn.left") { page = nil } }
            if let html, let link = AgentLink(directory: agent.directory, filePath: path) {
                if path.lowercased().hasSuffix(".html") {
                    AgentWebPreview(content: .html(html, link.url)) { page = $0 }
                } else {
                    ChatWebSurface(
                        resourceLocator: resources, contentID: path,
                        rows: [.assistant(.init(id: "file", markdown: String(decoding: html, as: UTF8.self), reasoningTitle: "", tools: []))],
                        linkBaseURL: link.url, scrollToTopOnReset: true,
                        onOpenLink: { url in
                            guard let path = AgentLink(url)?.path(inSameRootAs: link) else { return false }
                            page = path
                            return true
                        }
                    )
                }
            } else {
                AgentViewPlaceholder(path: path)
            }
        }
        .task(id: path) {
            html = nil
            while !Task.isCancelled {
                let data = try? await pi.chat.viewHTML(agent.id, view: definition, path: path)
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

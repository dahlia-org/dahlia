import DahliaAI
import DahliaFoundation
import SwiftUI

/// SwiftUI can still read field bindings while the editor disappears.
@MainActor
@Observable
final class AgentViewDraft {
    var value: AgentViewDefinition

    private var alternatePath: String

    var kind: AgentViewDefinition.Kind {
        get { value.kind }
        set {
            if (value.kind == .app) != (newValue == .app) {
                let previous = value.path
                value.path = alternatePath
                alternatePath = previous
            }
            value.kind = newValue
        }
    }

    init(_ value: AgentViewDefinition = .init(name: "")) {
        self.value = value
        alternatePath = value.kind == .app ? "index.html" : ""
    }
}

struct AgentViewBreadcrumb: View {
    let agentID: String
    let views: [AgentViewDefinition]
    @Binding var selection: UUID?
    @Binding var draft: AgentViewDraft?
    let reload: () -> Void
    @Environment(\.openWindow) private var openWindow
    @Environment(BreadcrumbHoverSession.self) private var hoverSession

    private var selected: AgentViewDefinition? { views.first { $0.id == selection } }
    var title: String { selected?.name ?? L10n.chat }
    var systemImage: String { icon(for: selected) }

    private func icon(for view: AgentViewDefinition?) -> String {
        guard let view else { return "message" }
        return view.kind == .app ? "macwindow" : "globe"
    }

    var body: some View {
        if let draft {
            Text(views.contains { $0.id == draft.value.id } ? AgentViewText.edit : AgentViewText.add)
                .font(.dahliaBody).foregroundStyle(.secondary).lineLimit(1)
        } else {
            BreadcrumbSwitcher(title: title, systemImage: systemImage, action: {}) {
                row(L10n.chat, icon: "message", id: nil)
                ForEach(views) { view in
                    HStack(spacing: 2) {
                        row(view.name, icon: icon(for: view), id: view.id)
                        Button(L10n.openCanvasWindow, systemImage: "arrow.up.forward.app") {
                            hoverSession.dismissAll()
                            openWindow(id: WindowID.agentView, value: AgentViewWindowID(agentID: agentID, viewID: view.id))
                        }
                        .labelStyle(.iconOnly).help(L10n.openCanvasWindow)
                        .accessibilityLabel("\(L10n.openCanvasWindow) \(view.name)")
                        Button(L10n.edit, systemImage: "pencil") {
                            hoverSession.dismissAll()
                            draft = AgentViewDraft(view)
                        }
                        .labelStyle(.iconOnly).help(AgentViewText.edit)
                        .accessibilityLabel("\(L10n.edit) \(view.name)")
                    }
                    .buttonStyle(.dahlia(.borderless))
                }
                Divider()
                MainSidebarAccountMenuRow(title: AgentViewText.add, image: Image(systemName: "plus"), showsHelp: false) {
                    hoverSession.dismissAll()
                    draft = AgentViewDraft()
                }
                MainSidebarAccountMenuRow(title: AgentViewText.reload, image: Image(systemName: "arrow.clockwise"), showsHelp: false) {
                    hoverSession.dismissAll()
                    reload()
                }
            }
        }
    }

    private func row(_ title: String, icon: String, id: UUID?) -> some View {
        MainSidebarAccountMenuRow(title: title, image: Image(systemName: icon), selectionState: selection == id, showsHelp: false) {
            hoverSession.dismissAll()
            selection = id
        }
    }
}

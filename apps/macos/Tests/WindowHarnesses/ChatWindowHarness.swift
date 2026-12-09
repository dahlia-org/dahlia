import AppKit
import SwiftUI

// Compile with the production ChatWindowView.swift. Only its surrounding models
// and inner ChatView are fakes; WindowGroup/openWindow/dismiss are real SwiftUI.
package struct ChatSessionID: Codable, Hashable { var rawValue = UUID() }
package struct ChatThreadSummary { let id: String }
struct Workspace { let id = UUID() }
struct ContentWidth: RawRepresentable {
    var rawValue: String
    static let chatUserDefaultsKey = "ChatWindowHarness.contentWidth"
    static let chatDefault = Self(rawValue: "default")
    var maxWidth: CGFloat? { nil }
}

enum UIPreferenceKeys {
    static let chatContentWidth = ContentWidth.chatUserDefaultsKey
}

@propertyWrapper
struct Preference<Value>: DynamicProperty {
    var wrappedValue: Value
    init(wrappedValue: Value, _: String) { self.wrappedValue = wrappedValue }
}

struct DahliaWindowHeader<Content: View>: View {
    let reservesWindowControls: Bool
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

@MainActor @Observable final class Session {
    let id: ChatSessionID
    var draft = ""
    init(_ id: ChatSessionID) { self.id = id }
}

@MainActor @Observable package final class ChatCoordinator {
    var detachedSessionIDs: Set<ChatSessionID> = []
    var sessions: [ChatSessionID: Session] = [:]
    func session(for id: ChatSessionID) -> Session? { sessions[id] }
    func ensureDetachedSession(id: ChatSessionID) { add(id) }
    func add(_ id: ChatSessionID) {
        if sessions[id] == nil { sessions[id] = Session(id) }
        detachedSessionIDs.insert(id)
    }

    func detachedWindowClosed(sessionID: ChatSessionID) { detachedSessionIDs.remove(sessionID) }
    func newDetachedChat() -> ChatSessionID {
        let next = ChatSessionID()
        add(next)
        return next
    }

    func selectHistoryThreadInDetachedWindow(_ thread: ChatThreadSummary) -> ChatSessionID {
        let id = ChatSessionID(rawValue: UUID(uuidString: thread.id)!)
        add(id)
        return id
    }
}

@MainActor @Observable package final class SidebarViewModel {
    var meetingReferences: [String] = []
    var currentWorkspace: Workspace?
    var isMeetingCatalogLoaded = false
    func loadMeetingReferencesIfNeeded() {}
}

struct ChatView: View {
    let session: Session
    let coordinator: ChatCoordinator
    let sidebarViewModel: SidebarViewModel
    let meetingReferences: [String]
    let meetingCatalogWorkspaceID: UUID?
    let isMeetingCatalogLoaded: Bool
    @Binding var showsHistory: Bool
    let configurationPresentation: Binding<Bool>?
    let onNewChat: () -> Void
    let onOpenHistory: (ChatThreadSummary) -> Void
    let onShowFullScreen: (() -> Void)?
    let reservesSidebarToggle: Bool
    let reservesWindowControls: Bool
    let headerLeadingInset: CGFloat
    let contentMaxWidth: CGFloat?
    var body: some View {
        Probe(id: session.id, draft: session.draft, newChat: onNewChat, history: onOpenHistory)
            .overlay { Text(session.draft) }
    }
}

@MainActor final class ProbeView: NSView {
    var id = ChatSessionID()
    var draft = ""
    var newChat: (() -> Void)?
    var history: ((ChatThreadSummary) -> Void)?
}

struct Probe: NSViewRepresentable {
    let id: ChatSessionID
    let draft: String
    let newChat: () -> Void
    let history: (ChatThreadSummary) -> Void
    func makeNSView(context _: Context) -> ProbeView {
        let view = ProbeView()
        HarnessDriver.shared.probes.append(view)
        return view
    }

    func updateNSView(_ view: ProbeView, context _: Context) {
        view.id = id
        view.draft = draft
        view.newChat = newChat
        view.history = history
    }
}

@MainActor final class HarnessDriver {
    static let shared = HarnessDriver()
    let coordinator = ChatCoordinator()
    let sidebar = SidebarViewModel()
    var probes: [ProbeView] = []
    func visible(_ id: ChatSessionID) -> [ProbeView] {
        probes.filter { $0.id == id && $0.window?.isVisible == true }
    }

    func wait(_ message: String, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        guard condition() else { fail(message) }
    }

    func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        fflush(stdout)
        exit(1)
    }

    func run(open: OpenWindowAction) async {
        // Test value-based reuse independently of changes to an existing scene's binding.
        let reuseID = ChatSessionID()
        coordinator.add(reuseID)
        open(id: "chat", value: reuseID)
        await wait("reuse scene visible initially") { self.visible(reuseID).count == 1 }
        let reuseWindow = visible(reuseID)[0].window!
        reuseWindow.orderOut(nil)
        open(id: "chat", value: reuseID)
        await wait("same-value reopen reuses the existing actual window") {
            self.visible(reuseID).count == 1 && self.visible(reuseID)[0].window === reuseWindow
        }
        coordinator.detachedSessionIDs.remove(reuseID)
        await wait("reuse scene closes through existing detach lifecycle") { !reuseWindow.isVisible }
        print("PASS same-value reopen: existing actual window reused")

        for useHistory in [true, false] {
            let originID = ChatSessionID()
            coordinator.add(originID)
            open(id: "chat", value: originID)
            await wait("A visible initially") { self.visible(originID).count == 1 }
            let original = visible(originID)[0]
            let originalWindow = original.window!
            let selectedID: ChatSessionID
            if useHistory {
                selectedID = ChatSessionID()
                original.history!(ChatThreadSummary(id: selectedID.rawValue.uuidString))
            } else {
                original.newChat!()
                selectedID = coordinator.detachedSessionIDs.first { $0 != originID }!
            }
            await wait("same actual window displays selected session") {
                self.visible(selectedID).contains { $0.window === originalWindow }
            }
            // A is reopened in main with unfinished work; Settings for B then
            // reattaches B and asks the host to expose displaced A.
            coordinator.sessions[originID]!.draft = "Displaced A draft"
            coordinator.detachedSessionIDs.insert(originID)
            open(id: "chat", value: originID)
            await wait("A and B are displayed in separate actual windows") {
                self.visible(originID).count == 1 && self.visible(selectedID).count == 1
                    && self.visible(originID)[0].window !== originalWindow
            }
            coordinator.detachedSessionIDs.remove(selectedID)
            await wait("B closes and a distinct A window keeps the draft visible") {
                self.visible(selectedID).isEmpty && !originalWindow.isVisible
                    && self.visible(originID).count == 1
                    && self.visible(originID)[0].window !== originalWindow
            }
            guard visible(originID)[0].draft == "Displaced A draft" else { fail("A draft not displayed") }
            print(
                "PASS \(useHistory ? "history" : "new-chat"): distinct A window visible with draft after B reattaches"
            )
            let aWindow = visible(originID)[0].window!
            coordinator.detachedSessionIDs.remove(originID)
            await wait("A closes through existing detach lifecycle") { !aWindow.isVisible }
        }
        print("PASS 3 native WindowGroup scenarios")
        fflush(stdout)
        exit(0)
    }
}

struct ControllerView: View {
    @Environment(\.openWindow) private var open
    var body: some View {
        Text("Dahlia isolated window regression")
            .task { await HarnessDriver.shared.run(open: open) }
    }
}

@main struct HarnessApp: App {
    var body: some Scene {
        Window("Regression controller", id: "controller") { ControllerView() }
        WindowGroup("Chat regression", id: "chat", for: ChatSessionID.self) { $sessionID in
            if let binding = Binding($sessionID) {
                ChatWindowView(
                    coordinator: HarnessDriver.shared.coordinator,
                    sidebarViewModel: HarnessDriver.shared.sidebar,
                    sessionID: binding
                )
            }
        }
        .defaultSize(width: 420, height: 360)
        .restorationBehavior(.disabled)
    }
}

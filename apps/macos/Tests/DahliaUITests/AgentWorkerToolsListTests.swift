import DahliaFoundation
import DahliaStorage
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import AppKit
    import GRDB
    import SwiftUI
    import Testing
    @testable import DahliaUI

    extension NativeUIInteractionTests {
        @MainActor
        struct AgentWorkerToolsListTests {
            @Test
            func keyboardOpenedCardOwnsEscape() async throws {
                let state = CardPresentation()
                let host = NSHostingView(rootView: KeyboardCardHost(state: state))
                host.frame = CGRect(x: 0, y: 0, width: 720, height: 640)
                let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer { window.close() }
                window.makeKeyAndOrderFront(nil)
                host.layoutSubtreeIfNeeded()
                let backgroundInput = try #require(descendants(of: host).compactMap { $0 as? NSTextField }.first { $0.isEditable })
                window.makeFirstResponder(backgroundInput)
                try #require(await pollUntil { window.firstResponder is NSTextView })
                let open = try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "e", charactersIgnoringModifiers: "e",
                    isARepeat: false, keyCode: 14
                ))
                #expect(window.performKeyEquivalent(with: open))
                try #require(await pollUntil { state.cardAppeared })
                let escape = try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false, keyCode: 53
                ))
                // AppKit dispatches key equivalents before forwarding a key to its current responder.
                if !window.performKeyEquivalent(with: escape) { window.sendEvent(escape) }
                #expect(await pollUntil { !state.isPresented })
            }

            @Observable
            final class CardPresentation {
                var isPresented = false
                var cardAppeared = false
            }

            private struct KeyboardCardHost: View {
                let state: CardPresentation
                var body: some View {
                    VStack {
                        TextField("Background", text: .constant(""))
                        Button("Edit") { state.isPresented = true }
                            .keyboardShortcut("e", modifiers: .command)
                    }
                    .dahliaModal {
                        if state.isPresented {
                            AgentWorkerToolsCard(onClose: close) {
                                AgentWorkerToolsList(servers: [], denied: .constant([]))
                            }
                            .onAppear { state.cardAppeared = true }
                            .onExitCommand(perform: close)
                        }
                    }
                    .dahliaModalHost()
                }

                private func close() { state.isPresented = false }
            }

            @Test(arguments: [false, true], [false, true])
            func pendingPatternsStayWithTheDepartingAgent(detach: Bool, clear: Bool) async throws {
                let (store, first, second) = try await Task.detached {
                    let store = try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dbQueue)
                    let agents = try store.dbQueue.write { db in
                        try (AgentRecord.insertForTest(name: "A", in: db), AgentRecord.insertForTest(name: "B", in: db))
                    }
                    return (store, agents.0, agents.1)
                }.value
                let pi = TestPiRuntime { _ in TestPiTransport { _ in [] } }
                defer { try? FileManager.default.removeItem(at: pi.rootURL) }
                let service = ChatSessionEngine(runtime: pi.service, historyStore: store)
                let patterns = ["mcp__slack__*", "bash"]
                if clear { try await service.orchestrator.setAgentWorkerDeniedTools(first.id, patterns) }
                let saveGate = SaveGate()
                defer { Task { await saveGate.release() } }
                let model = DahliaBotPanelModel(
                    service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                    runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                    loadAgent: { try await service.agent($0) },
                    saveWorkerDeniedTools: {
                        await saveGate.wait()
                        try await service.orchestrator.setAgentWorkerDeniedTools($0, $1)
                    }
                )
                model.agentID = first.id
                try await model.refreshSettings()
                let host = NSHostingView(rootView: WorkerSettings(
                    model: model,
                    agents: AgentsModel(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service))
                ))
                host.frame = CGRect(x: 0, y: 0, width: 520, height: 640)
                let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer { window.close() }
                window.makeKeyAndOrderFront(nil)
                host.layoutSubtreeIfNeeded()
                let input = try #require(descendants(of: host).compactMap { $0 as? NSTextField }.first { $0.isEditable })
                window.makeFirstResponder(input)
                try #require(await pollUntil { window.firstResponder is NSTextView })
                let editor = try #require(window.firstResponder as? NSTextView)
                editor.insertText(clear ? "" : "mcp__slack__*, bash", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                #expect(model.workerDeniedTools == (clear ? patterns : []))

                // ContentView applies keyboard/back navigation by updating this selection before the old field disappears.
                model.agentID = detach ? nil : second.id
                host.layoutSubtreeIfNeeded()
                try #require(await pollUntil { await saveGate.isWaiting })
                if !detach {
                    try await model.refreshSettings()
                    // Saving A must neither block loading B nor publish A's policy into B.
                    #expect(model.areSettingsLoaded)
                    #expect(model.workerDeniedTools.isEmpty)
                }
                await saveGate.release()
                try #require(await pollUntil { await (try? service.agent(first.id).settings.workerDeniedTools) == (clear ? [] : patterns) })
                #expect(try await service.agent(second.id).settings.workerDeniedTools.isEmpty)
                #expect(model.workerDeniedTools.isEmpty)
                #expect(model.error == nil)
            }

            private actor SaveGate {
                private var continuation: CheckedContinuation<Void, Never>?
                private var released = false
                var isWaiting: Bool { continuation != nil }

                func wait() async {
                    if !released { await withCheckedContinuation { continuation = $0 } }
                }

                func release() {
                    released = true
                    continuation?.resume()
                    continuation = nil
                }
            }

            private struct WorkerSettings: View {
                let model: DahliaBotPanelModel
                let agents: AgentsModel

                var body: some View {
                    Form { AgentWorkerToolsSettings(model: model, agentID: model.agentID) }
                        .formStyle(.grouped)
                }
            }

            @Test(arguments: [false, true])
            func leavingTheInputCommitsPatterns(leavePage: Bool) async throws {
                var denied: [String] = []
                let host = NSHostingView(rootView: AnyView(VStack {
                    Form {
                        AgentWorkerToolsList(servers: [], denied: Binding(get: { denied }, set: { denied = $0 }))
                    }
                    .formStyle(.grouped)
                    Color.clear.frame(height: 60)
                }))
                host.frame = CGRect(x: 0, y: 0, width: 520, height: 640)
                let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer { window.close() }
                window.makeKeyAndOrderFront(nil)
                host.layoutSubtreeIfNeeded()

                let input = try #require(descendants(of: host).compactMap { $0 as? NSTextField }.first { $0.isEditable })
                window.makeFirstResponder(input)
                try #require(await pollUntil { window.firstResponder is NSTextView })
                let editor = try #require(window.firstResponder as? NSTextView)
                editor.insertText("mcp__slack__*, bash, bash", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                #expect(denied.isEmpty)

                if leavePage {
                    // Done, Back, and settings-tab changes remove the field before its outside-click callback.
                    host.rootView = AnyView(Color.clear)
                    host.layoutSubtreeIfNeeded()
                    try #require(await pollUntil { denied == ["mcp__slack__*", "bash"] })
                } else {
                    host.layoutSubtreeIfNeeded()
                    try #require(input.currentEditor() === editor)
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        let event = try #require(NSEvent.mouseEvent(
                            with: type, location: CGPoint(x: 20, y: 20), modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
                        ))
                        NSApplication.shared.sendEvent(event)
                    }
                    let committed = await pollUntil {
                        denied == ["mcp__slack__*", "bash"] && !(window.firstResponder is NSTextView)
                            && input.stringValue == "mcp__slack__*, bash"
                    }
                    #expect(committed, "Denied \(denied), field \(input.stringValue), responder \(String(describing: window.firstResponder))")
                }
            }

            private func descendants(of view: NSView) -> [NSView] {
                view.subviews.flatMap { [$0] + descendants(of: $0) }
            }
        }
    }
#endif

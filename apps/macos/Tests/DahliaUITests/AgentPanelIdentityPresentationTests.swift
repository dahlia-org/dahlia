import DahliaFoundation
import DahliaStorage
@testable import DahliaDomain
#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing
    @testable import DahliaAI
    @testable import DahliaUI

    extension NativeUIInteractionTests {
        @MainActor
        struct AgentPanelIdentityPresentationTests {
            @Test
            func settingsIdentityDoesNotReuseTheExportButtonsRow() async throws {
                let suite = "AgentPanelIdentityPresentationTests.\(UUID())"
                let defaults = try #require(UserDefaults(suiteName: suite))
                defer { defaults.removePersistentDomain(forName: suite) }
                let runtime = TestPiRuntime(preferences: PreferencesAccess(defaults: defaults)) { _ in TestPiTransport() }
                defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
                let (queue, agent) = try await Task.detached {
                    let queue = try AppDatabaseManager(path: ":memory:").dbQueue
                    let definition = try #require(try AgentPackage.bundled().first { $0.definition.id == "account-analyst" }).definition
                    let agent = try queue.write { db in
                        var agent = try AgentRecord.insertForTest(name: "Research Assistant", in: db)
                        agent.settings.definition = definition
                        agent.settings.packageOrigin = "bundled"
                        try agent.update(db)
                        return agent
                    }
                    return (queue, agent)
                }.value
                let service = ChatSessionEngine(
                    runtime: runtime.service,
                    agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL)
                )
                await service.orchestrator.configureHistory(AgentDirectoryStore(database: queue))
                let agents = AgentsModel(service: service)
                await agents.refresh()
                try #require(agents.summaries.count == 1)
                let model = DahliaBotPanelModel(service: service, runtime: runtime.service)
                model.open(agentID: agent.id, tab: .settings)
                let navigation = MainWindowNavigation(openMainWindow: {}, settingsDefaults: defaults)
                let host = NSHostingView(rootView: DahliaBotPanelView(model: model, agents: agents)
                    .dahliaAppearance()
                    .environment(PiApplicationServices(runtime: runtime.service, chat: service))
                    .environment(navigation)
                    .environment(PreferencesStore(defaults: defaults))
                    .environment(\.resourceLocator, .testApplication))
                host.frame = CGRect(x: 0, y: 0, width: 520, height: 800)
                let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer { window.close() }
                window.makeKeyAndOrderFront(nil)
                host.layoutSubtreeIfNeeded()
                if let directory = ProcessInfo.processInfo.environment["DAHLIA_INBOX_SNAPSHOTS"] {
                    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let png = try #require(bitmap.representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: directory).appending(path: "agent-settings.png"))
                }
                // The first settings row is the editable identity; a reused export row opens no name editor.
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = try #require(NSEvent.mouseEvent(
                        with: type, location: CGPoint(x: 140, y: 720), modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                        clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
                    ))
                    window.sendEvent(event)
                }
                #expect(await pollUntil { (window.firstResponder as? NSTextView)?.string == agent.name })
            }
        }
    }
#endif

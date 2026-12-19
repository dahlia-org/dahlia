#if canImport(Testing)
    import AppKit
    import DahliaAI
    import DahliaFoundation
    import SwiftUI
    import Testing
    @testable import DahliaUI

    @MainActor
    struct AgentViewLayoutTests {
        @Test
        func windowIdentityFollowsRegistrationAcrossRenamesAndSeparatesAgents() {
            var view = AgentViewDefinition(name: "Report")
            let target = AgentViewWindowID(agentID: "first", viewPath: view.id)
            view.name = "Renamed"
            #expect(target == AgentViewWindowID(agentID: "first", viewPath: view.id))
            #expect(target != AgentViewWindowID(agentID: "other", viewPath: view.id))
        }

        @Test(arguments: ["work/Accounts/evidence/meeting.md", "views/daily/index.html"])
        func fileLinksStayStaticAndDoNotDependOnRegisteredApps(path: String) async {
            let agent = AgentRecord(id: "test", name: "Renamed", directory: "analyst", avatar: "", color: "", createdAt: .now, updatedAt: .now)
            let app = AgentViewDefinition(name: "App", path: "views/daily", command: "npm run dev")
            let state = AgentViewWindowState()
            await state.observe(viewPath: nil, filePath: path, load: { agent }, loadViews: { [app] }, pause: { throw CancellationError() })
            #expect(state.definition?.isApp == false)
            #expect(state.definition?.path == path)
            #expect(state.definition?.command == nil)
            #expect(!state.unavailable)
            let encoded = try? JSONEncoder().encode(AgentViewWindowID(agentID: agent.id, filePath: path))
            #expect(encoded.flatMap { try? JSONDecoder().decode(AgentViewWindowID.self, from: $0) }?.filePath == path)
        }

        @Test
        func directFilesIgnoreRegistryFailuresAndRejectInvalidPaths() async {
            let agent = AgentRecord(id: "test", name: "Agent", directory: "test", avatar: "", color: "", createdAt: .now, updatedAt: .now)
            for path in ["work/evidence.md", "views/index.html", "work/../private.md"] {
                let state = AgentViewWindowState()
                var reads = 0
                await state.observe(viewPath: nil, filePath: path, load: { agent }, loadViews: {
                    reads += 1
                    throw CancellationError()
                }, pause: { throw CancellationError() })
                #expect(reads == 0)
                #expect(state.unavailable == !AgentLink.validFilePath(path))
                #expect(state.definition?.path == (AgentLink.validFilePath(path) ? path : nil))
            }
        }

        @Test
        func breadcrumbShowsChatOrTheSelectedView() {
            let view = AgentViewDefinition(name: "Report")
            let app = AgentViewDefinition(name: "App", path: "views/app", command: "npm run dev")
            let workspace = AgentViewDefinition(name: "Workspace", path: "work/index.html")
            func breadcrumb(_ selection: String?) -> AgentViewBreadcrumb {
                AgentViewBreadcrumb(
                    agentID: "test",
                    views: [view, app, workspace],
                    selection: .constant(selection),
                    draft: .constant(nil),
                    reload: {}
                )
            }
            #expect(breadcrumb(nil).title == L10n.chat)
            #expect(breadcrumb(nil).systemImage == "message")
            #expect(breadcrumb(view.id).title == view.name)
            #expect(breadcrumb(view.id).systemImage == "globe")
            #expect(breadcrumb(workspace.id).systemImage == "globe")
            #expect(breadcrumb(app.id).systemImage == "macwindow")
            #expect(breadcrumb("missing/path.html").title == L10n.chat)
            #expect(breadcrumb("missing/path.html").systemImage == "message")
        }

        @Test
        func detachedWindowRecoversFromReadErrorsAndMissingDefinitions() async {
            let agent = AgentRecord(id: "test", name: "Supervisor", directory: "test", avatar: "", color: "#abcdef", createdAt: .now, updatedAt: .now)
            let view = AgentViewDefinition(name: "Report")
            let state = AgentViewWindowState()
            var attempt = 0
            var pauses = 0
            await state.observe(viewPath: view.id, load: { agent }) {
                attempt += 1
                switch attempt {
                case 2: throw CancellationError()
                case 4: return []
                default: return [view]
                }
            } pause: {
                pauses += 1
                if pauses == 2 || pauses == 4 {
                    #expect(state.unavailable)
                    #expect(state.definition == nil)
                } else {
                    #expect(!state.unavailable)
                    #expect(state.definition == view)
                }
                if pauses == 5 { throw CancellationError() }
            }
            #expect(attempt == 5)
            #expect(state.definition == view)
        }

        @Test
        func detachedAppRenamePreservesPreviewWhileContentChangesReplaceIt() async {
            let agent = AgentRecord(id: "test", name: "Supervisor", directory: "test", avatar: "", color: "#abcdef", createdAt: .now, updatedAt: .now)
            var view = AgentViewDefinition(name: "App", path: "views/dashboard", command: "npm run dev")
            let state = AgentViewWindowState()
            var attempt = 0
            var initialRevision: UUID?
            await state.observe(viewPath: view.id, load: { agent }) {
                attempt += 1
                if attempt == 2 { view.name = "Renamed" }
                if attempt == 3 { view.command = "npm start" }
                return [view]
            } pause: {
                switch attempt {
                case 1: initialRevision = state.revision
                case 2:
                    #expect(state.definition?.name == "Renamed")
                    #expect(state.revision == initialRevision)
                default:
                    #expect(state.revision != initialRevision)
                    throw CancellationError()
                }
            }
            #expect(attempt == 3)
        }

        @Test
        func detachedWindowRejectsAResultAfterCancellation() async {
            let agent = AgentRecord(id: "test", name: "Supervisor", directory: "test", avatar: "", color: "#abcdef", createdAt: .now, updatedAt: .now)
            let view = AgentViewDefinition(name: "Report")
            let state = AgentViewWindowState()
            let task = Task {
                await state.observe(viewPath: view.id) {
                    withUnsafeCurrentTask { $0?.cancel() }
                    return agent
                } loadViews: {
                    [view]
                } pause: {
                    Issue.record("Cancelled observation must not wait or retry")
                }
            }
            await task.value
            #expect(state.agent == nil)
            #expect(state.definition == nil)
        }

        @Test(arguments: [CGSize(width: 800, height: 940), CGSize(width: 360, height: 420)])
        func waitingForHTMLKeepsHeaderAtTop(size: CGSize) async throws {
            let agent = AgentRecord(id: "test", name: "Supervisor", directory: "test", avatar: "", color: "#abcdef", createdAt: .now, updatedAt: .now)
            let view = AgentViewDefinition(name: "ww")
            let breadcrumb = AgentViewBreadcrumb(agentID: agent.id, views: [view], selection: .constant(view.id), draft: .constant(nil), reload: {})
            var headerFrame: CGRect?
            let host = NSHostingView(rootView: VStack(spacing: 0) {
                ChatHeader(
                    title: "", showsHistory: false, hasConversation: false, onBack: {}, onNewChat: {},
                    onShowFullScreen: nil, reservesSidebarToggle: false, reservesWindowControls: false,
                    leadingInset: 0, agent: agent, agentViews: breadcrumb
                )
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("pane")) } action: { headerFrame = $0 }
                AgentViewPlaceholder(path: view.path)
            }
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .coordinateSpace(name: "pane"))
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try #require(await pollUntil { headerFrame != nil })
            #expect(headerFrame?.minY == 0)
            #expect(headerFrame?.height == DahliaDesign.windowHeaderHeight)
        }
    }
#endif

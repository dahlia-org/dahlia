@testable import DahliaAI
#if canImport(Testing)
    import AppKit
    import DahliaFoundation
    import SwiftUI
    import Testing
    @testable import DahliaUI

    @MainActor
    struct AgentTemplateGalleryLayoutTests {
        @Test(arguments: [CGSize(width: 720, height: 520), CGSize(width: 1120, height: 740)])
        func templatePanesStayInsideTheWindow(size: CGSize) async throws {
            let model = AgentsModel(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service))
            await model.loadTemplates()
            try #require(!model.templates.isEmpty)
            let host = NSHostingView(rootView: AgentTemplateGalleryView(model: model))
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()

            let panes = scrollViews(in: host)
            #expect(panes.count == 2)
            for pane in panes {
                let frame = host.convert(pane.contentView.bounds, from: pane.contentView)
                #expect(frame.width > 100)
                #expect(frame.height > 100)
                #expect(host.bounds.contains(frame))
            }
        }
    }

    extension NativeUIInteractionTests {
        @MainActor
        @Test(arguments: ["escape", "outside"])
        func templateEditorKeepsTheGalleryUnderneath(exit: String) async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Default", createdAt: .now, lastOpenedAt: .now)
            let model = AgentsModel(service: ChatSessionEngine(runtime: runtime.service), workspaces: { [workspace] })
            await model.loadTemplates()
            try #require(!model.templates.isEmpty)
            model.browseTemplates()
            let host = NSHostingView(rootView: Color.clear.agentEditor(model: model) { _ in }.dahliaModalHost())
            host.frame = CGRect(x: 0, y: 0, width: 960, height: 680)
            let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            window.makeKeyAndOrderFront(nil)
            host.layoutSubtreeIfNeeded()

            func press(_ characters: String, keyCode: UInt16) throws {
                let event = try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: false, keyCode: keyCode
                ))
                #expect(window.performKeyEquivalent(with: event))
            }
            func click(at location: CGPoint) throws {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let click = try #require(NSEvent.mouseEvent(
                        with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
                    ))
                    window.sendEvent(click)
                }
            }

            try #require(await pollUntil { scrollViews(in: host).count == 2 })
            let initial = scrollViews(in: host)
            try click(at: CGPoint(x: 216, y: 370)) // Meeting Follow-up in the left pane.
            try #require(await pollUntil { scrollViews(in: host).count == 2 && scrollViews(in: host) != initial })
            let panes = scrollViews(in: host)
            try press("\r", keyCode: 36)
            try #require(await pollUntil { model.draft?.template == .meetingFollowUp })
            host.layoutSubtreeIfNeeded()
            let editorPanes = scrollViews(in: host)
            #expect(editorPanes.filter { panes.contains($0) } == panes)
            let preview = try #require(editorPanes.first { !panes.contains($0) })
            #expect(preview.documentView?.bounds.height ?? 0 > preview.contentView.bounds.height)
            #expect(!(preview.documentView is NSTextView))
            if exit == "escape" {
                try press("\u{1b}", keyCode: 53)
            } else {
                try click(at: CGPoint(x: 12, y: 12))
            }
            try #require(await pollUntil { model.draft == nil && scrollViews(in: host).count == 2 })
            #expect(model.templateGallery != nil)
            #expect(scrollViews(in: host) == panes)
            try press("\u{1b}", keyCode: 53)
            #expect(await pollUntil { model.draft == nil && model.templateGallery == nil })
        }
    }

    @MainActor
    private func scrollViews(in view: NSView) -> [NSScrollView] {
        if let scroll = view as? NSScrollView { return [scroll] }
        return view.subviews.flatMap { scrollViews(in: $0) }
    }
#endif

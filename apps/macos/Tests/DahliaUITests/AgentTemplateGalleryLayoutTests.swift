@testable import DahliaAI
#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing
    @testable import DahliaUI

    @MainActor
    struct AgentTemplateGalleryLayoutTests {
        @Test(arguments: [CGSize(width: 720, height: 520), CGSize(width: 1120, height: 740)])
        func templatePanesStayInsideTheWindow(size: CGSize) {
            let host = NSHostingView(rootView: AgentTemplateGalleryView(
                model: AgentsModel(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                servers: []
            ))
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()

            func scrollViews(in view: NSView) -> [NSScrollView] {
                if let scroll = view as? NSScrollView { return [scroll] }
                return view.subviews.flatMap { scrollViews(in: $0) }
            }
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
#endif

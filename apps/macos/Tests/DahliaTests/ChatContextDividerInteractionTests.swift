#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing
    @testable import Dahlia

    @MainActor
    struct ChatContextDividerInteractionTests {
        @Test
        func activatingTheLabelLoadsMeetingDetails() async throws {
            let id = UUID.v7()
            var didLoad = false
            var isLaidOut = false
            let host = NSHostingView(rootView: ChatContextDivider(
                context: .meeting(id: id, name: "Planning", calendarEvent: nil),
                meetingHoverCard: { meetingID in
                    #expect(meetingID == id)
                    didLoad = true
                    return nil
                }
            ).onGeometryChange(for: CGSize.self) { $0.size } action: { isLaidOut = $0.width > 0 })
            host.frame = CGRect(x: 0, y: 0, width: 600, height: 200)
            let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            window.makeKeyAndOrderFront(nil)
            host.layoutSubtreeIfNeeded()
            try #require(await pollUntil { isLaidOut })

            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: 300, y: 100), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
                ))
                NSApplication.shared.sendEvent(event)
            }
            #expect(await pollUntil { didLoad })
        }
    }
#endif

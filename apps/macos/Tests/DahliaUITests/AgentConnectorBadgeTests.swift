import DahliaFoundation
@testable import DahliaUI

#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing

    extension NativeUIInteractionTests {
        @MainActor
        struct AgentConnectorBadgeTests {
            @Test
            func clickingBadgeOpensExplanationAndEscapeDismissesIt() async throws {
                let connector = AgentDefinition.Connector(
                    id: "crm", name: "CRM", kind: .mcp, required: false,
                    purpose: .init(en: "Read customer opportunities.")
                )
                let host = NSHostingView(rootView: AgentConnectorBadge(connector: connector))
                host.frame = CGRect(x: 0, y: 0, width: 240, height: 60)
                let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer { window.close() }
                window.makeKeyAndOrderFront(nil)
                host.layoutSubtreeIfNeeded()

                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = try #require(NSEvent.mouseEvent(
                        with: type, location: CGPoint(x: 120, y: 30), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                        clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
                    ))
                    window.sendEvent(event)
                }
                try #require(await pollUntil { window.childWindows?.contains(where: \.isVisible) == true })
                let popover = try #require(window.childWindows?.first(where: { $0.isVisible }))
                let escape = try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: popover.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false, keyCode: 53
                ))
                popover.sendEvent(escape)
                #expect(await pollUntil { !popover.isVisible })
            }

            @Test
            func longExplanationKeepsABoundedSize() throws {
                let connector = AgentDefinition.Connector(
                    id: "crm", name: "CRM", kind: .mcp, required: true,
                    purpose: .init(en: String(repeating: "Read customer opportunities. ", count: 200))
                )
                let image = try #require(ImageRenderer(content: AgentConnectorExplanation(
                    connector: connector, connectionStatus: "Sales team"
                )).nsImage)
                #expect(image.size.width == 340)
                #expect(image.size.height < 300)
            }
        }
    }
#endif

#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing
    @testable import Dahlia

    @MainActor
    @Suite(.serialized)
    struct AgentWorkerToolsListTests {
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
                let event = try #require(NSEvent.mouseEvent(
                    with: .leftMouseUp, location: CGPoint(x: 20, y: 20), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 0
                ))
                NSApplication.shared.sendEvent(event)
                try #require(await pollUntil {
                    denied == ["mcp__slack__*", "bash"] && !(window.firstResponder is NSTextView)
                        && input.stringValue == "mcp__slack__*, bash"
                })
            }
        }

        private func descendants(of view: NSView) -> [NSView] {
            view.subviews.flatMap { [$0] + descendants(of: $0) }
        }
    }
#endif

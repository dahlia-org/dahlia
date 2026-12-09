import DahliaFoundation
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing
    @testable import Dahlia

    @MainActor
    struct HelpModalViewTests {
        @Test
        func proseFitsTheMinimumWindowWidth() async throws {
            let host = try NSHostingView(rootView: HelpModalView(onClose: {}, onOpenSettings: { _ in })
                .environment(preferences()))
            host.frame = CGRect(x: 0, y: 0, width: 720, height: 520)
            let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            window.makeKeyAndOrderFront(nil)
            host.layoutSubtreeIfNeeded()

            var topicScroll: NSScrollView?
            try #require(await pollUntil {
                topicScroll = scrollViews(in: host).max { $0.bounds.width < $1.bounds.width }
                return topicScroll != nil
            })
            let topic = try #require(topicScroll)
            #expect(topic.bounds.width <= 451)
            #expect(!topic.hasHorizontalScroller)
            #expect(scrollViews(in: host).contains { $0.hasHorizontalScroller })
        }

        @Test(arguments: ["ja", "en"])
        func chatAndAgentDifferencesAreLocalized(language: String) throws {
            let path = try #require(Bundle.dahliaFoundation.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            let keys = [
                "topic", "lead", "map.external", "map.externalCaption", "map.dahliaCaption", "map.read", "map.readOne",
                "map.readWrite", "map.event", "map.task", "map.result", "map.same", "map.differences",
                "map.intakeCaption", "map.agentCaption", "map.worker", "map.workerCaption",
                "map.chat", "map.chatCaption", "map.body", "matrix.title", "row.chat", "row.chatCaption", "row.agentCaption",
                "row.intakeCaption", "column.agent", "column.intake", "row.files", "row.dahlia", "row.connectors", "row.web", "row.skills",
                "row.memory",
                "row.threads", "row.approval", "access.full", "access.partial", "access.none", "other.title",
                "other.body", "note",
            ]
            for key in keys {
                let fullKey = "help.howItWorks.modes." + key
                #expect(bundle.localizedString(forKey: fullKey, value: nil, table: nil) != fullKey, "\(language): \(key)")
            }
            #expect(HelpModesMatrix.rows.allSatisfy { $0.access.count == HelpModesMatrix.capabilities.count })
        }

        private func scrollViews(in view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrollViews(in: $0) }
        }

        @Test
        func recordingNoticesOwnEscapeUntilHelpIsRestored() async throws {
            let feedback = MeetingNotificationFeedback()
            let meetings = ["B", "C"].map {
                DetectedMeeting(title: $0, appName: "Example", bundleIdentifier: "example", calendarEvent: nil)
            }
            var closeCount = 0
            var renderedMeetingIDs: [UUID?] = []
            let host = try NSHostingView(rootView: RecordingNoticeHelpHost(
                feedback: feedback,
                onCloseHelp: { closeCount += 1 },
                onRender: { renderedMeetingIDs.append($0) }
            ).environment(preferences()))
            host.frame = CGRect(x: 0, y: 0, width: 1100, height: 850)
            let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            window.makeKeyAndOrderFront(nil)
            host.layoutSubtreeIfNeeded()

            try #require(await pollUntil { !renderedMeetingIDs.isEmpty })
            feedback.enqueue(meetings[0])
            feedback.enqueue(meetings[1])
            for meeting in meetings {
                try #require(await pollUntil { renderedMeetingIDs.last == meeting.id })
                host.layoutSubtreeIfNeeded()
                let escape = try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false, keyCode: 53
                ))
                #expect(window.performKeyEquivalent(with: escape))
                try #require(
                    await pollUntil { feedback.current?.id != meeting.id },
                    "Notice: \(meeting.title), Help closes: \(closeCount)"
                )
                #expect(closeCount == 0)
            }
            try #require(await pollUntil { renderedMeetingIDs.last == .some(nil) })
            host.layoutSubtreeIfNeeded()
            let escape = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false, keyCode: 53
            ))
            #expect(window.performKeyEquivalent(with: escape))
            #expect(await pollUntil { closeCount == 1 })
        }

        private struct RecordingNoticeHelpHost: View {
            let feedback: MeetingNotificationFeedback
            let onCloseHelp: () -> Void
            let onRender: (UUID?) -> Void

            var body: some View {
                HelpModalView(onClose: onCloseHelp, onOpenSettings: { _ in })
                    .modifier(MeetingNotificationFeedbackPresentation(feedback: feedback))
                    .dahliaModalHost()
                    .onChange(of: feedback.current?.id, initial: true) { _, id in onRender(id) }
            }
        }

        private func preferences() throws -> PreferencesStore {
            try PreferencesStore(defaults: #require(UserDefaults(suiteName: "HelpModalViewTests.\(UUID())")))
        }

        @Test(arguments: ["outside", "close", "escape"])
        func dismissesThroughEveryExit(exit: String) async throws {
            var closeCount = 0
            var isLaidOut = false
            let host = try NSHostingView(rootView: HelpModalView(onClose: { closeCount += 1 }, onOpenSettings: { _ in })
                .onGeometryChange(for: CGSize.self) { $0.size } action: { isLaidOut = $0.width > 0 }
                .environment(preferences()))
            host.frame = CGRect(x: 0, y: 0, width: 1100, height: 850)
            let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            window.makeKeyAndOrderFront(nil)
            host.layoutSubtreeIfNeeded()
            try #require(await pollUntil { isLaidOut })

            // Blank space in the header belongs to the card, not its dismissing backdrop.
            try click(CGPoint(x: 550, y: 790), in: window)
            #expect(closeCount == 0)

            switch exit {
            case "outside":
                try click(CGPoint(x: 12, y: 12), in: window)
            case "close":
                let point = CGPoint(
                    x: 1040 - DahliaDesign.windowHeaderHorizontalPadding - DahliaDesign.windowHeaderControlSize / 2,
                    y: 805 - DahliaDesign.windowHeaderHeight / 2
                )
                try click(point, in: window)
            default:
                let escape = try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false, keyCode: 53
                ))
                NSApplication.shared.sendEvent(escape)
            }
            #expect(await pollUntil { closeCount == 1 })
        }

        private func click(_ point: CGPoint, in window: NSWindow) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                    pressure: type == .leftMouseDown ? 1 : 0
                ))
                NSApplication.shared.sendEvent(event)
            }
        }
    }
#endif

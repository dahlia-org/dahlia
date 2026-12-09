import DahliaAI
import DahliaFoundation
@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing
    @testable import DahliaDomain

    @MainActor
    struct ChatWelcomeLayoutTests {
        @Test(arguments: [true, false])
        func sidePanelKeepsTheNewChatComposerAtTheBottom(isSidePanel: Bool) throws {
            let fixture = try SettingsCatalogFixture()
            let coordinator = ChatCoordinator(service: TestChatService(mode: .complete), settings: fixture.settings)
            let view = ChatView(
                session: coordinator.dockedSession,
                coordinator: coordinator,
                sidebarViewModel: SidebarViewModel(settings: fixture.settings),
                meetingReferences: [],
                meetingCatalogWorkspaceID: nil,
                isMeetingCatalogLoaded: true,
                showsHistory: .constant(false),
                onNewChat: {}, onOpenHistory: { _ in }, onShowFullScreen: nil,
                reservesSidebarToggle: false, reservesWindowControls: false, headerLeadingInset: 0,
                contentMaxWidth: nil,
                isSidePanel: isSidePanel
            )
            .environment(LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)))
            .environment(MainWindowOpener())
            .environment(fixture.settings)
            .environment(fixture.settings.preferences)
            .environment(MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general))
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(x: 0, y: 0, width: 420, height: 800)
            host.layoutSubtreeIfNeeded()

            func textEditor(in view: NSView) -> NSTextView? {
                (view as? NSTextView) ?? view.subviews.lazy.compactMap(textEditor(in:)).first
            }
            let editor = try #require(textEditor(in: host))
            let frame = host.convert(editor.bounds, from: editor)
            // AppKit's origin is at the bottom of a non-flipped host.
            let distanceFromBottom = host.isFlipped ? host.bounds.maxY - frame.maxY : frame.minY
            #expect((distanceFromBottom < 120) == isSidePanel)
        }

        @Test(arguments: [CGSize(width: 1400, height: 760), CGSize(width: 420, height: 360), CGSize(width: 320, height: 600)].flatMap { size in
            ContentWidth.allCases.map { (size, $0) }
        }, [false, true])
        func newChatKeepsTheComposerInsideItsViewport(layout: (CGSize, ContentWidth), hasLongDraft: Bool) throws {
            let (size, contentWidth) = layout
            let suite = "CodexChatWelcomeLayoutTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let fixture = try SettingsCatalogFixture()
            let coordinator = ChatCoordinator(service: TestChatService(mode: .complete), settings: fixture.settings)
            if hasLongDraft {
                coordinator.dockedSession.composer.draft = Array(repeating: "A draft with many lines", count: 15).joined(separator: "\n")
            }
            let view = ChatView(
                session: coordinator.dockedSession,
                coordinator: coordinator,
                sidebarViewModel: SidebarViewModel(settings: fixture.settings),
                meetingReferences: [],
                meetingCatalogWorkspaceID: nil,
                isMeetingCatalogLoaded: true,
                showsHistory: .constant(false),
                onNewChat: {}, onOpenHistory: { _ in }, onShowFullScreen: nil,
                reservesSidebarToggle: false, reservesWindowControls: false, headerLeadingInset: 0,
                contentMaxWidth: contentWidth.maxWidth
            )
            .environment(LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)))
            .environment(MainWindowOpener())
            .environment(fixture.settings)
            .environment(fixture.settings.preferences)
            .environment(MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general))
            .environment(PreferencesStore(defaults: defaults))
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()

            func textEditor(in view: NSView) -> NSTextView? {
                (view as? NSTextView) ?? view.subviews.lazy.compactMap(textEditor(in:)).first
            }
            let editor = try #require(textEditor(in: host))
            // The scrolling document can extend beyond the window; its visible viewport must remain inside it.
            let viewport = try #require(editor.enclosingScrollView?.contentView)
            let frame = host.convert(viewport.bounds, from: viewport)
            #expect(frame.width > min(size.width, contentWidth.maxWidth) - 150)
            #expect(frame.height > 10)
            #expect(host.bounds.contains(frame))
            #expect(editor.font?.pointSize == 14)

            if let directory = ProcessInfo.processInfo.environment["DAHLIA_CHAT_WELCOME_SNAPSHOTS"] {
                let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data
                    .write(to: URL(fileURLWithPath: directory)
                        .appending(path: "chat-\(Int(size.width))x\(Int(size.height))-\(contentWidth.rawValue)-\(hasLongDraft).png"))
            }
        }
    }
#endif

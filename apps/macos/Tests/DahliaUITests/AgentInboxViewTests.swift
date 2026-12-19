import DahliaFoundation
import DahliaStorage
@testable import DahliaDomain
#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing
    @testable import DahliaAI
    @testable import DahliaUI

    @MainActor
    struct AgentInboxViewTests {
        @Test(arguments: [560.0, 960.0], [false, true])
        func notificationsRenderAtNarrowAndWideSizes(width: Double, empty: Bool) async throws {
            let queue = try await Task.detached {
                let queue = try AppDatabaseManager(path: ":memory:").dbQueue
                let first = try queue.write { try AgentRecord.insertForTest(name: "ミーティング準備", in: $0) }
                let second = try queue.write { db in
                    var agent = try AgentRecord.insertForTest(name: "リサーチアシスタント", in: db)
                    agent.avatar = AgentAvatar.mascot("H1")
                    agent.color = "#c9b8e8"
                    try agent.update(db)
                    return agent
                }
                if !empty {
                    try AgentInboxService(dbQueue: queue, agentID: first.id).createItem(
                        kind: "report", title: "明日の打ち合わせの準備ができました",
                        body: "前回の決定事項と、明日確認したいポイントをまとめました。\n先方からの質問と、未完了のアクションも確認できます。"
                    )
                    try AgentInboxService(dbQueue: queue, agentID: second.id).createItem(
                        kind: "question", title: "競合調査では、どの観点を優先しますか？",
                        body: "調査を進める前に、重視する観点を教えてください。",
                        options: ["製品の機能と使い勝手を中心に調べる", "価格と導入事例を中心に調べる"], recommended: 0
                    )
                }
                return queue
            }.value
            let model = AgentInboxModel(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service))
            let observation = Task { await model.observe(in: AgentInboxService(dbQueue: queue)) }
            defer { observation.cancel() }
            try #require(await pollUntil { model.hasLoaded && model.items.count == (empty ? 0 : 2) })
            let suite = "AgentInboxViewTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let navigation = MainWindowNavigation(openMainWindow: {}, settingsDefaults: defaults)
            let host = NSHostingView(rootView: AgentInboxView(model: model, inbox: nil, onOpenAgent: { _ in })
                .mainDetailPane()
                .dahliaAppearance()
                .environment(navigation)
                .environment(PreferencesStore(defaults: defaults))
                .environment(\.resourceLocator, .testApplication)
                .environment(\.locale, Locale(identifier: "ja_JP")))
            host.frame = CGRect(x: 0, y: 0, width: width, height: 900)
            let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            window.orderFront(nil)
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            #expect(host.fittingSize.width <= width)
            if let directory = ProcessInfo.processInfo.environment["DAHLIA_INBOX_SNAPSHOTS"] {
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: directory).appending(path: "inbox-\(Int(width))\(empty ? "-empty" : "").png"))
            }
        }
    }
#endif

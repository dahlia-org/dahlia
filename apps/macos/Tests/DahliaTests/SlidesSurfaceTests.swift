@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import DahliaFoundation
    import Testing
    import WebKit
    @testable import Dahlia
    @testable import DahliaDomain

    extension NativeUIInteractionTests {
        @MainActor
        @Suite(.serialized)
        struct SlidesSurfaceTests {
            @Test(arguments: ["switch", "reload", "stop"])
            func payloadPreparationCoalescesAndRejectsStaleResults(action: String) async {
                let harness = Harness()
                defer { harness.stop() }
                #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                #expect(await pollUntil { harness.pageCount == 0 && harness.coordinator.preparation == nil })
                let gate = PreparationGate()
                harness.coordinator.prepare = { try await gate.encode($0) }
                var counts: [Int] = []
                func show(_ title: String, count: Int) {
                    let pages = (0 ..< count).map { _ in
                        SlidesDeck.Page(id: UUID.v7(), revision: 1, body: .object(["title": .string(title)]))
                    }
                    harness.coordinator.parent = SlidesWebSurface(
                        resources: .application,
                        contentID: UUID.v7(),
                        deck: SlidesDeck(
                            title: title,
                            header: .object([:]),
                            pages: pages
                        ),
                        onPage: { _, count in counts.append(count) }
                    )
                    harness.coordinator.send()
                }
                show("Stale", count: 200)
                #expect(await pollUntil { await gate.calls == 1 })
                // These MainActor updates complete while the first preparation is held off the UI executor.
                show("Superseded", count: 2)
                show("Latest", count: 1)
                #expect(await gate.calls == 1)
                if action == "reload" {
                    harness.coordinator.load()
                    #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                } else if action == "stop" {
                    harness.coordinator.stop()
                }
                let preparation = harness.coordinator.preparation
                await gate.release()
                await preparation?.value
                if action == "stop" {
                    #expect(await gate.calls == 1)
                    #expect(counts.isEmpty)
                } else {
                    #expect(await harness.waitFor("document.getElementById('deck').textContent.includes('Latest')"))
                    #expect(await pollUntil { counts == [1] })
                    #expect(await gate.calls == 2)
                }
                #expect(!counts.contains(200))
            }

            @Test
            func payloadEncodesEveryPageWithoutOmittingBodies() async throws {
                let body = JSONValue.object(["text": .string(String(repeating: "あ", count: 20000))])
                let update = SlidesSurfaceUpdate(
                    reset: true, title: "Large", header: .object([:]), order: (0 ..< 200).map(String.init),
                    pages: (0 ..< 200).map { .init(id: String($0), body: body) }
                )
                let encoded = try await update.encoded()
                let decoded = try await Task.detached { try JSONDecoder().decode(JSONValue.self, from: Data(encoded.utf8)) }.value
                #expect(decoded.objectValue?["pages"]?.arrayValue?.count == 200)
                #expect(decoded.objectValue?["pages"]?.arrayValue?.last?.objectValue?["body"] == body)
            }

            @Test
            func pagesDrawAsKumuSVGWithTheBundledFonts() async throws {
                let harness = Harness()
                defer { harness.stop() }
                #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                let row: [String: Any] = ["type": "row", "arrows": true, "items": [
                    ["type": "card", "num": 1, "title": "取り込む", "text": "届いたまま残す", "fill": "PANEL"],
                    ["type": "card", "num": 2, "title": "整える", "text": "- 型をそろえる\n- 重複を外す"],
                ]]
                let body: [String: Any] = ["kicker": "これから", "title": "流れを 1 本にする", "body": [row, ["type": "code", "code": "swift build"]]]
                try await harness.apply(order: ["one"], pages: [["id": "one", "body": body]], reset: true)
                #expect(await harness.waitFor("""
                (() => {
                    const svg = document.querySelector('#deck svg[data-kumu-id]');
                    const loaded = [...document.fonts].filter((face) => face.status === 'loaded').map((face) => face.family + ':' + face.weight);
                    return !!svg && svg.textContent.includes('取り込む')
                        && ['Noto Sans JP:400', 'Noto Sans JP:700', 'Cascadia Mono:400'].every((font) => loaded.includes(font));
                })()
                """))
            }

            @Test
            func iconsDrawFromTheBundleAndClicksAndHoverWorkTheViewer() async throws {
                let harness = Harness()
                defer { harness.stop() }
                #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                let first: [String: Any] = ["title": "One", "body": [["type": "card", "icon": "tabler:database", "title": "a", "text": "b"]]]
                try await harness.apply(
                    order: ["one", "two"],
                    pages: [["id": "one", "body": first], ["id": "two", "body": ["title": "Two"]]],
                    reset: true
                )
                #expect(try await harness.evaluate("""
                [...document.querySelectorAll('#deck svg[data-kumu-id] image')].some((image) => image.getAttribute('href').startsWith('data:image/svg+xml,'))
                """) as? Bool == true)
                // The panel at the bottom left shows while the mouse is over it.
                #expect(try await harness.evaluate("""
                (() => {
                    const pill = document.querySelector('#deck input').closest('div[style*="opacity"]');
                    const box = pill.getBoundingClientRect(), stage = pill.parentElement;
                    stage.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, pointerType: 'mouse', clientX: box.left + 4, clientY: box.top + 4 }));
                    return pill.style.opacity === '1';
                })()
                """) as? Bool == true)
                // A click on the right 30% turns to the next page.
                _ = try await harness.evaluate("""
                (() => {
                    const stage = document.querySelector('#deck svg[data-kumu-id]').closest('div[style*="container-type"]');
                    const box = stage.getBoundingClientRect(), at = { bubbles: true, pointerId: 1, pointerType: 'mouse', button: 0, clientX: box.right - 10, clientY: box.top + box.height / 2 };
                    stage.dispatchEvent(new PointerEvent('pointerdown', at));
                    stage.dispatchEvent(new PointerEvent('pointerup', at));
                    return true;
                })()
                """)
                #expect(await pollUntil { harness.pageIndex == 1 })
                // The viewer's fullscreen button and F key need element fullscreen.
                #expect(try await harness
                    .evaluate("document.fullscreenEnabled && typeof document.getElementById('deck').requestFullscreen === 'function'") as? Bool ==
                    true)
            }

            @Test
            func pageLinksTurnPagesAndBrokenLinksStayText() async throws {
                let target = TypeID.encode(.v7(), as: .page), missing = TypeID.encode(.v7(), as: .page)
                let body: [String: Any] = ["title": "Links", "body": [["type": "text", "text": "[next](#\(target)) [gone](#\(missing))"]]]
                let harness = Harness()
                defer { harness.stop() }
                #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                try await harness.apply(
                    order: ["one", target], pages: [["id": "one", "body": body], ["id": target, "body": ["title": "Destination"]]], reset: true
                )
                #expect(try await harness.evaluate("document.querySelectorAll('#deck svg[data-kumu-id] a').length") as? Int == 1)
                _ = try await harness
                    .evaluate(
                        "document.querySelector('#deck svg[data-kumu-id] a[href=\"#p2\"]')?.dispatchEvent(new MouseEvent('click', { bubbles: true })); true"
                    )
                #expect(try await harness.evaluate("document.getElementById('deck').textContent.includes('Destination')") as? Bool == true)
                #expect(harness.pageIndex == 1)
            }

            @Test
            func aPageThatCannotBeBuiltShowsItsErrorAndTheOthersStillDraw() async throws {
                let harness = Harness()
                defer { harness.stop() }
                #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                try await harness.apply(order: ["page_01kbn0000000000000000000a0", "page_01kbn0000000000000000000b0"], pages: [
                    ["id": "page_01kbn0000000000000000000a0", "body": ["title": "Broken", "body": [["type": "nope"]]]],
                    ["id": "page_01kbn0000000000000000000b0", "body": ["title": "Fine"]],
                ], reset: true, validate: false)
                #expect(try await harness.evaluate("document.getElementById('deck').textContent.includes('このページを描けません')") as? Bool == true)
                _ = try await harness
                    .evaluate(
                        "document.getElementById('deck').dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true })); true"
                    )
                #expect(try await harness.evaluate("document.getElementById('deck').textContent.includes('Fine')") as? Bool == true)
            }

            @Test
            func aPageSavedByDahlia203ShowsWhichKeyChanged() async throws {
                let harness = Harness()
                defer { harness.stop() }
                #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                let body: [String: Any] = ["title": "v1", "body": [["type": "card", "head": "Saved", "text": "x"]]]
                let id = "page_01kbn0000000000000000000a0"
                try await harness.apply(order: [id], pages: [["id": id, "body": body]], reset: true, header: ["theme": "navy"], validate: false)
                let shown = try await harness.evaluate("document.getElementById('deck').textContent") as? String
                #expect(shown?.contains("このページを描けません") == true && shown?.contains("head: title に変わった") == true)
            }

            private actor PreparationGate {
                private var continuation: CheckedContinuation<Void, Never>?
                private(set) var calls = 0

                func encode(_ update: SlidesSurfaceUpdate) async throws -> String {
                    calls += 1
                    if calls == 1 { await withCheckedContinuation { continuation = $0 } }
                    return try await update.encoded()
                }

                func release() {
                    continuation?.resume()
                    continuation = nil
                }
            }

            @MainActor private final class Harness {
                let webView: WKWebView
                let coordinator = SlidesWebSurface(
                    resources: .application,
                    contentID: UUID(),
                    deck: SlidesDeck(title: "", header: .object([:]), pages: [])
                ).makeCoordinator()
                var pageCount = -1
                var pageIndex = -1

                init() {
                    // DOM geometry needs a viewport, not an app window or its shared focus state.
                    webView = WKWebView(
                        frame: NSRect(x: 0, y: 0, width: 960, height: 540), configuration: SlidesWebSurface.configuration(coordinator: coordinator)
                    )
                    webView.navigationDelegate = coordinator
                    coordinator.host.view = webView
                    coordinator.parent.onPage = { [weak self] index, count in
                        self?.pageIndex = index
                        self?.pageCount = count
                    }
                    coordinator.load()
                }

                func apply(
                    order: [String],
                    pages: [[String: Any]] = [],
                    reset: Bool = false,
                    header: [String: Any] = [:],
                    validate: Bool = true
                ) async throws {
                    // Direct test updates follow the coordinator's initial asynchronous reset.
                    try #require(await pollUntil { pageCount >= 0 && coordinator.preparation == nil })
                    if validate {
                        let check = try SlidesBuildCheck()
                        let decoded = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: header))
                        for page in pages {
                            let data = try JSONSerialization.data(withJSONObject: page["body"] as Any)
                            try SlidesNotation.validatePage(
                                JSONDecoder().decode(JSONValue.self, from: data), header: decoded, check: check, at: "page"
                            )
                        }
                    }
                    let update: [String: Any] = [
                        "reset": reset, "title": "Deck", "header": header, "order": order, "pages": pages,
                    ]
                    _ = try await webView.callAsyncJavaScript(
                        "await window.dahliaSlides.apply(update); return true", arguments: ["update": update], in: nil, contentWorld: .page
                    )
                }

                func evaluate(_ script: String) async throws -> Any? {
                    try await webView.evaluateJavaScript(script)
                }

                func waitFor(_ condition: String) async -> Bool {
                    await pollUntil { await (try? self.evaluate(condition)) as? Bool == true }
                }

                func stop() {
                    coordinator.stop()
                    webView.configuration.userContentController.removeScriptMessageHandler(forName: "slides")
                    webView.stopLoading()
                }
            }
        }
    }
#endif

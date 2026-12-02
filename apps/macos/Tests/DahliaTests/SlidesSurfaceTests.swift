#if canImport(Testing)
    import AppKit
    import DahliaRuntimeSupport
    import Testing
    import WebKit
    @testable import Dahlia

    @MainActor
    @Suite(.serialized)
    struct SlidesSurfaceTests {
        @Test(arguments: ["navy", "blue", "white"])
        func lightFillsRestoreReadableInkOnDarkPages(theme: String) async throws {
            let body: [String: Any] = ["type": "slide", "bg": "NAVY", "body": [
                ["type": "card", "text": "Saved ***content***"],
                ["type": "text", "id": "panel", "fill": "PANEL", "text": "Panel ***content***"],
                ["type": "text", "id": "transparent", "text": "Inherited"],
                ["type": "text", "id": "dark", "fill": "NAVY", "text": "Dark"],
                ["type": "table", "rows": [
                    ["Header", "Header"], ["Key", "Body ***content***"],
                    [["text": "Dark key", "fill": "NAVY"], ["text": "Dark body", "fill": "NAVY"]],
                ]],
                ["type": "stat", "value": "40", "unit": "%", "label": "Stat", "fill": "PANEL"],
            ]]
            let harness = Harness()
            defer { harness.stop() }
            #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
            try await harness.apply(order: ["one"], pages: [["id": "one", "body": body]], reset: true, theme: theme)
            #expect(try await harness.evaluate("""
            (() => {
                const page = document.getElementById('page');
                const color = name => {
                    const probe = document.createElement('span');
                    probe.style.color = getComputedStyle(page).getPropertyValue('--' + name);
                    page.append(probe);
                    const result = getComputedStyle(probe).color;
                    probe.remove();
                    return result;
                };
                const ink = selector => getComputedStyle(document.querySelector(selector)).color;
                return ink('.card-body p') === color('TEXT')
                    && ink('.card-body p span') === color('RED_TEXT')
                    && ink('[data-id=panel] p') === color('TEXT')
                    && ink('[data-id=panel] p span') === color('RED_TEXT')
                    && ink('[data-id=transparent] p') === color('WHITE')
                    && ink('[data-id=dark] p') === color('WHITE')
                    && ink('table td:last-child p') === color('TEXT')
                    && ink('table td:last-child p span') === color('RED_TEXT')
                    && ink('table tr:last-child td:first-child p') === color('WHITE')
                    && ink('table tr:last-child td:last-child p') === color('WHITE')
                    && ink('.stat-label') === color('TEXT');
            })()
            """) as? Bool == true)
            #expect(try await harness.evaluate("""
            document.querySelector('.stat-value span').textContent === '%'
                && parseFloat(getComputedStyle(document.querySelector('.stat-value span')).fontSize)
                    === parseFloat(getComputedStyle(document.querySelector('.stat-value')).fontSize) / 2
            """) as? Bool == true)
        }

        @Test
        func richArrowLabelsNavigateThroughTheCommonPageLinks() async throws {
            let target = TypeID.encode(.v7(), as: .page)
            let body: [String: Any] = ["title": "Links", "body": [["type": "frame", "h": 1, "items": [
                ["type": "label", "id": "a", "text": "A", "x": 0, "y": 0, "w": 1, "h": 0.5],
                ["type": "label", "id": "b", "text": "B", "x": 4, "y": 0, "w": 1, "h": 0.5],
                ["type": "arrow", "from": "a", "to": "b", "label": "**[next](#\(target))**"],
            ]]]]
            let harness = Harness()
            defer { harness.stop() }
            #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
            try await harness.apply(order: ["one", target], pages: [["id": "one", "body": body], ["id": target, "body": ["title": "Destination"]]], reset: true)
            #expect(try await harness.evaluate("""
            (() => {
                const link = document.querySelector('.arrow-label a[data-page]');
                if (!link || link.textContent !== 'next' || getComputedStyle(link.parentElement).fontWeight !== '700') return false;
                const rect = link.getBoundingClientRect();
                return document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2)?.closest('a') === link;
            })()
            """) as? Bool == true)
            _ = try await harness.evaluate("document.querySelector('.arrow-label a[data-page]')?.click(); true")
            #expect(try await harness.evaluate("document.getElementById('page').textContent.includes('Destination')") as? Bool == true)
        }

        @Test(arguments: [false, true])
        func dottedIDsTakePrecedenceOverArrowSides(baseExists: Bool) async throws {
            var items: [[String: Any]] = []
            for side in ["top", "right", "bottom", "left"] {
                items += [
                    ["type": "box", "id": "stage.\(side)", "x": 2, "y": 0, "w": 1, "h": 0.5],
                    ["type": "box", "id": "target.\(side)", "x": 5, "y": 0, "w": 1, "h": 0.5],
                    ["type": "arrow", "from": "stage.\(side)", "to": "target.\(side)"],
                ]
            }
            if baseExists {
                items += [
                    ["type": "box", "id": "stage", "x": 0, "y": 0, "w": 1, "h": 0.5],
                    ["type": "box", "id": "target", "x": 7, "y": 0, "w": 1, "h": 0.5],
                ]
            }
            items.append(["type": "arrow", "from": "stage.top.right", "to": "target.top.left"])
            let body: [String: Any] = ["title": "IDs", "body": [["type": "frame", "h": 1, "items": items]]]
            let harness = Harness()
            defer { harness.stop() }
            #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
            try await harness.apply(order: ["one"], pages: [["id": "one", "body": body]], reset: true)
            #expect(try await harness.evaluate("""
            (() => {
                const arrows = [...document.querySelectorAll('svg.arrows polyline')];
                const page = document.getElementById('page').getBoundingClientRect();
                const from = document.querySelector('[data-id="stage.right"]').getBoundingClientRect();
                const to = document.querySelector('[data-id="target.right"]').getBoundingClientRect();
                return arrows.length === 5 && arrows.every(arrow => {
                    const first = arrow.points.getItem(0), last = arrow.points.getItem(arrow.points.numberOfItems - 1);
                    return Math.abs(first.x - (from.right - page.left)) < 1 && Math.abs(last.x - (to.left - page.left)) < 1;
                });
            })()
            """) as? Bool == true)
        }

        @Test
        func customListMarksCountTowardAutomaticNumbers() async throws {
            let body: [String: Any] = ["title": "Steps", "body": [["type": "list", "start": 3, "items": [
                ["num": "A", "text": "First"], "Second", ["icon": "check", "text": "Third"],
                "Fourth", ["image": "https://example.com/mark.png", "text": "Fifth"], "Sixth",
            ]]]]
            let harness = Harness()
            defer { harness.stop() }
            #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
            try await harness.apply(order: ["one"], pages: [["id": "one", "body": body]], reset: true)
            #expect(try await harness.evaluate("[...document.querySelectorAll('.list .num')].map(node => node.textContent).join(',')") as? String == "A,4,6,8")
        }

        @Test
        func acceptedArrowsAndBoxesRenderInEverySupportedContainer() async throws {
            let body: [String: Any] = ["title": "Layout", "body": [
                ["type": "row", "items": [
                    ["type": "box", "id": "row-box", "fill": "RED"],
                    ["type": "text", "id": "row-text", "text": "Row\ncontent"],
                ]],
                ["type": "grid", "cols": 2, "items": [
                    ["type": "box", "id": "grid-box", "fill": "RED"],
                    ["type": "text", "id": "grid-text", "text": "Grid\ncontent"],
                ]],
                ["type": "stack", "items": [
                    ["type": "box", "id": "stack-box", "fill": "RED", "h": 0.25],
                    ["type": "arrow", "from": "grid-box", "to": "stack-box", "label": "stack"],
                ]],
                ["type": "frame", "h": 1, "items": [
                    ["type": "box", "id": "frame-box", "fill": "RED", "x": 1, "y": 0.2, "w": 1, "h": 0.4],
                    ["type": "arrow", "from": [0, 0.1], "to": [1, 0.1], "label": "frame"],
                ]],
                ["type": "arrow", "from": "row-box", "to": "frame-box", "label": "body"],
            ]]
            let harness = Harness()
            defer { harness.stop() }
            #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
            try await harness.apply(order: ["one"], pages: [["id": "one", "body": body]], reset: true)
            #expect(try await harness.evaluate("document.querySelectorAll('svg.arrows polyline').length") as? Int == 3)
            #expect(try await harness.evaluate("Array.from(document.querySelectorAll('.arrow-label')).map(n => n.textContent).sort().join(',')") as? String == "body,frame,stack")
            #expect(try await harness.evaluate("""
            ['row', 'grid'].every(kind => {
                const box = document.querySelector(`[data-id="${kind}-box"]`);
                const text = document.querySelector(`[data-id="${kind}-text"]`);
                const rect = box.getBoundingClientRect(), other = text.getBoundingClientRect();
                return getComputedStyle(box).position !== 'absolute' && rect.width > 0 && rect.height > 0
                    && Math.abs(rect.top - other.top) < 1 && Math.abs(rect.height - other.height) < 1;
            })
            """) as? Bool == true)
            #expect(try await harness.evaluate("getComputedStyle(document.querySelector('[data-id=stack-box]')).position !== 'absolute'") as? Bool == true)
            #expect(try await harness.evaluate("getComputedStyle(document.querySelector('[data-id=frame-box]')).position === 'absolute'") as? Bool == true)
        }

        @Test
        func hiddenUpdatesKeepTheCurrentDOMButVisibleChangesRedraw() async throws {
            let harness = Harness()
            defer { harness.stop() }
            #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
            let first: [String: Any] = ["title": "First", "body": [["type": "text", "id": "visible", "text": "Keep selection"]]]
            let second: [String: Any] = ["title": "Second"]
            let third: [String: Any] = ["title": "Third"]
            try await harness.apply(order: ["one", "two"], pages: [["id": "one", "body": first], ["id": "two", "body": second]], reset: true)
            _ = try await harness.evaluate("window.kept = document.querySelector('[data-id=visible]'); true")
            try await harness.apply(order: ["one", "two"], pages: [["id": "two", "body": ["title": "Second changed"]]])
            #expect(try await harness.evaluate("window.kept === document.querySelector('[data-id=visible]')") as? Bool == true)
            try await harness.apply(order: ["one", "two", "three"], pages: [["id": "three", "body": third]])
            #expect(await pollUntil { harness.count == 3 })
            #expect(try await harness.evaluate("window.kept === document.querySelector('[data-id=visible]')") as? Bool == true)
            try await harness.apply(order: ["one", "two", "three"], theme: "blue")
            #expect(try await harness.evaluate("window.kept !== document.querySelector('[data-id=visible]')") as? Bool == true)
            #expect(try await harness.evaluate("getComputedStyle(document.getElementById('page')).backgroundColor") as? String == "rgb(255, 255, 255)")
            _ = try await harness.evaluate("window.kept = document.querySelector('[data-id=visible]'); true")
            try await harness.apply(order: ["two", "one", "three"], theme: "blue")
            #expect(try await harness.evaluate("""
            window.kept !== document.querySelector('[data-id=visible]')
                && document.querySelector('#page > .chrome:last-child').textContent === '2'
            """) as? Bool == true)
            try await harness.apply(order: ["two", "three"], theme: "blue")
            #expect(try await harness.evaluate("document.getElementById('page').textContent.includes('Third')") as? Bool == true)
            try await harness.apply(order: ["two", "three"], pages: [["id": "two", "body": second], ["id": "three", "body": third]], reset: true)
            #expect(try await harness.evaluate("document.getElementById('page').textContent.includes('Second')") as? Bool == true)
        }

        @MainActor private final class Harness {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540), styleMask: [.borderless], backing: .buffered, defer: false)
            let webView: WKWebView
            let coordinator = SlidesWebSurface(contentID: UUID(), deck: SlidesDeck(title: "", theme: nil, pages: [])).makeCoordinator()
            var count = 0

            init() {
                window.isReleasedWhenClosed = false
                let configuration = WKWebViewConfiguration()
                configuration.userContentController.add(coordinator, name: "slides")
                webView = SlidesWebSurface.WebView(frame: window.contentLayoutRect, configuration: configuration)
                webView.navigationDelegate = coordinator
                window.contentView = webView
                coordinator.view = webView
                coordinator.parent.onPage = { [weak self] _, count in self?.count = count }
                coordinator.load()
            }

            func apply(order: [String], pages: [[String: Any]] = [], reset: Bool = false, theme: String? = nil) async throws {
                for page in pages {
                    let data = try JSONSerialization.data(withJSONObject: page["body"] as Any)
                    try SlidesNotation.validatePage(JSONDecoder().decode(JSONValue.self, from: data), at: "page")
                }
                let update: [String: Any] = ["reset": reset, "title": "Deck", "theme": theme as Any? ?? NSNull(), "order": order, "pages": pages]
                let json = try String(decoding: JSONSerialization.data(withJSONObject: update), as: UTF8.self)
                _ = try await evaluate("window.dahliaSlides.apply(\(json)); true")
            }

            func evaluate(_ script: String) async throws -> Any? {
                try await webView.evaluateJavaScript(script)
            }

            func waitFor(_ condition: String) async -> Bool {
                await pollUntil { await (try? self.evaluate(condition)) as? Bool == true }
            }

            func stop() {
                webView.configuration.userContentController.removeScriptMessageHandler(forName: "slides")
                webView.stopLoading()
                window.contentView = nil
                window.close()
            }
        }
    }
#endif

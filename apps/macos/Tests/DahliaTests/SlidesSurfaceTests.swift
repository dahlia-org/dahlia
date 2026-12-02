#if canImport(Testing)
    import AppKit
    import DahliaRuntimeSupport
    import Testing
    import WebKit
    @testable import Dahlia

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
                        contentID: UUID.v7(), deck: SlidesDeck(title: title, theme: nil, pages: pages), onPage: { _, count in counts.append(count) }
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
                    #expect(await harness.waitFor("document.getElementById('page').textContent.includes('Latest')"))
                    #expect(await pollUntil { counts == [1] })
                    #expect(await gate.calls == 2)
                }
                #expect(!counts.contains(200))
            }

            @Test
            func payloadEncodesEveryPageWithoutOmittingBodies() async throws {
                let body = JSONValue.object(["text": .string(String(repeating: "あ", count: 20000))])
                let update = SlidesSurfaceUpdate(
                    reset: true, title: "Large", theme: .null, order: (0 ..< 200).map(String.init),
                    pages: (0 ..< 200).map { .init(id: String($0), body: body) }
                )
                let encoded = try await update.encoded()
                let decoded = try await Task.detached { try JSONDecoder().decode(JSONValue.self, from: Data(encoded.utf8)) }.value
                #expect(decoded.objectValue?["pages"]?.arrayValue?.count == 200)
                #expect(decoded.objectValue?["pages"]?.arrayValue?.last?.objectValue?["body"] == body)
                #expect(decoded.objectValue?["theme"] == .null)
            }

            @Test(arguments: [false, true], [1.5, 3.0])
            func verticalChartsFitTheirAuthoredHeight(combo: Bool, height: Double) async throws {
                var chart: [String: Any] = [
                    "type": "bars",
                    "label": "Chart label",
                    "h": height,
                    "items": [["A", [3, 4]], ["B", [5, 2]]],
                    "series": ["First", "Second"],
                    "ticks": true,
                ]
                if combo {
                    chart["line"] = ["label": "Trend", "values": [2, 5]]
                    chart["tentative"] = [2]
                }
                let body: [String: Any] = ["title": "Chart", "body": [chart, ["type": "text", "text": "Following caption"]]]
                let harness = Harness()
                defer { harness.stop() }
                #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                try await harness.apply(order: ["one"], pages: [["id": "one", "body": body]], reset: true)
                #expect(try await harness.evaluate("""
                (() => {
                    const chart = document.querySelector('.bars');
                    const bounds = chart.getBoundingClientRect();
                    const caption = (chart.closest('.chart-viewport') ?? chart).nextElementSibling.getBoundingClientRect();
                    const contents = [...chart.querySelectorAll('.bars-label, .legend, .plot, .names, .line-band, .dot-value')];
                    const inside = contents.every(node => { const r = node.getBoundingClientRect(); return r.top >= bounds.top - 1 && r.bottom <= bounds.bottom + 1; });
                    const bars = [...chart.querySelectorAll('.group > .bar')];
                    const edge = chart.querySelector('.edge');
                    const area = chart.querySelector('.line-area');
                    const dots = [...chart.querySelectorAll('.line-area .dot')];
                    const drawable = \(combo) ? area && dots.length === 2 && edge
                        && area.getBoundingClientRect().height >= 8
                        && dots[0].getBoundingClientRect().y - dots[1].getBoundingClientRect().y >= 8 : !area;
                    return Math.abs(bounds.height - \(height * 72)) < 1 && inside && bounds.bottom <= caption.top
                        && bars.length === 4 && bars.every(bar => bar.getBoundingClientRect().height > 0) && drawable
                        && (!edge || (getComputedStyle(edge).stroke !== 'none' && getComputedStyle(edge).strokeDasharray !== 'none'));
                })()
                """) as? Bool == true)
            }

            @Test(arguments: ["heading", "legend", "both", "wrapped"], [0.625, 2.0])
            func compactChartLabelsPreserveBars(labels: String, height: Double) async throws {
                var chart: [String: Any] = ["type": "bars", "id": "revenue", "h": height, "w": 3, "items": [["A", [3, 2]], ["B", [5, 4]]]]
                if labels != "legend" { chart["label"] = "Revenue" }
                if labels != "heading" { chart["series"] = ["First series", "Second series"] }
                if labels == "wrapped" {
                    chart["series"] = ["First series with a longer description", "Second series with a longer description"]
                    chart["line"] = ["label": "Trend", "values": [2, 5]]
                }
                let harness = Harness()
                defer { harness.stop() }
                #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                for framed in [false, true] {
                    chart["x"] = framed ? 1 : nil
                    chart["y"] = framed ? 0.5 : nil
                    let body: [String: Any] = [
                        "title": "Revenue",
                        "body": framed
                            ? [["type": "frame", "h": 3, "items": [chart]]]
                            : [["type": "stack", "gap": 0, "items": [chart, ["type": "text", "text": "Caption"]]]],
                    ]
                    try await harness.apply(order: ["one"], pages: [["id": "one", "body": body]], reset: true)
                    #expect(try await harness.evaluate("""
                    (() => {
                        const chart = document.querySelector('.bars');
                        const viewport = chart.closest('.chart-viewport') ?? chart;
                        const bounds = viewport.getBoundingClientRect();
                        const bars = [...chart.querySelectorAll('.group > .bar')].map(node => node.getBoundingClientRect());
                        const contents = [...chart.querySelectorAll('.bars-label, .legend, .name, .value, .bar, .line-band, .dot-value')].map(node => node.getBoundingClientRect());
                        const dots = [...chart.querySelectorAll('.line-area .dot')].map(node => node.getBoundingClientRect());
                        const frame = viewport.closest('.frame')?.getBoundingClientRect();
                        return bars.length === 4 && bars.every(r => r.height > 0)
                            && Math.abs(bars[0].height / bars[2].height - 3 / 5) < 0.05
                            && Math.abs(bounds.height - \(height * 72)) < 1 && Math.abs(bounds.width - 216) < 1
                            && document.querySelector('[data-id="revenue"]') === viewport
                            && (!dots.length || dots[0].y > dots[1].y)
                            && contents.every(r => r.top >= bounds.top - 1 && r.bottom <= bounds.bottom + 1
                                && r.left >= bounds.left - 1 && r.right <= bounds.right + 1)
                            && (frame ? Math.abs(bounds.left - frame.left - 72) < 1 && Math.abs(bounds.top - frame.top - 36) < 1
                                : bounds.bottom <= viewport.nextElementSibling.getBoundingClientRect().top);
                    })()
                    """) as? Bool == true)
                }
            }

            @Test(arguments: [0.5, 1.0])
            func compactBarOnlyChartsStayAboveTheirCaption(height: Double) async throws {
                let body: [String: Any] = ["title": "Compact bars", "body": [["type": "stack", "gap": 0, "items": [
                    ["type": "bars", "h": height, "items": [["A", 3]]],
                    ["type": "text", "text": "Caption", "align": "center"],
                ]]]]
                let harness = Harness()
                defer { harness.stop() }
                #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                try await harness.apply(order: ["one"], pages: [["id": "one", "body": body]], reset: true)
                #expect(try await harness.evaluate("""
                (() => {
                    const chart = document.querySelector('.bars');
                    const bounds = chart.getBoundingClientRect();
                    const caption = (chart.closest('.chart-viewport') ?? chart).nextElementSibling.getBoundingClientRect();
                    const content = [...chart.querySelectorAll('.bar, .name, .value')].map(node => node.getBoundingClientRect());
                    return Math.abs(bounds.height - \(height * 72)) < 1 && !chart.querySelector('.line-band')
                        && chart.querySelector('.bar').getBoundingClientRect().height > 0
                        && content.every(r => r.top >= bounds.top - 1 && r.bottom <= bounds.bottom + 1 && r.bottom <= caption.top + 1);
                })()
                """) as? Bool == true)
            }

            @Test(arguments: [1.0, 1.25, 1.5], [false, true])
            func compactComboChartsPreserveBothDataSeries(height: Double, labelled: Bool) async throws {
                var trend: [String: Any] = ["values": [2, 5]]
                if labelled { trend["label"] = "Trend" }
                let body: [String: Any] = ["title": "Compact", "body": [
                    ["type": "bars", "h": height, "items": [["A", 3], ["B", 5]], "line": trend],
                    ["type": "text", "text": "Following caption"],
                ]]
                let harness = Harness()
                defer { harness.stop() }
                #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                try await harness.apply(order: ["one"], pages: [["id": "one", "body": body]], reset: true)
                #expect(try await harness.evaluate("""
                (() => {
                    const chart = document.querySelector('.bars');
                    const bounds = chart.getBoundingClientRect();
                    const bars = [...chart.querySelectorAll('.group > .bar')].map(node => node.getBoundingClientRect());
                    const dots = [...chart.querySelectorAll('.line-area .dot')].map(node => node.getBoundingClientRect());
                    const line = chart.querySelector('.line-area').getBoundingClientRect();
                    const content = [...chart.querySelectorAll('.line-band, .names, .value, .dot-value')];
                    return bars.length === 2 && bars[0].height > 0 && bars[1].height > bars[0].height
                        && Math.abs(bars[0].height / bars[1].height - 3 / 5) < 0.05
                        && dots.length === 2 && dots[0].y > dots[1].y && line.height > 0
                        && Math.abs(bounds.height - \(height * 72)) < 1
                        && content.every(node => { const r = node.getBoundingClientRect(); return r.top >= bounds.top - 1 && r.bottom <= bounds.bottom + 1; })
                        && bounds.bottom <= (chart.closest('.chart-viewport') ?? chart).nextElementSibling.getBoundingClientRect().top;
                })()
                """) as? Bool == true)
            }

            @Test(arguments: ["top", "right", "bottom", "left"])
            func sameSideArrowDepthUsesAuthoredInches(side: String) async throws {
                let items: [[String: Any]] = [
                    ["type": "box", "id": "a", "x": 2, "y": 1, "w": 1, "h": 0.5],
                    ["type": "box", "id": "b", "x": 4, "y": 1.5, "w": 1, "h": 0.5],
                    ["type": "arrow", "from": "a.\(side)", "to": "b.\(side)", "depth": 0.3],
                    ["type": "arrow", "from": "a.\(side)", "to": "b.\(side)", "depth": 1.2],
                ]
                let body: [String: Any] = ["title": "Depth", "body": [["type": "frame", "h": 3.5, "items": items]]]
                let harness = Harness()
                defer { harness.stop() }
                #expect(await harness.waitFor("typeof window.dahliaSlides === 'object'"))
                try await harness.apply(order: ["one"], pages: [["id": "one", "body": body]], reset: true)
                #expect(try await harness.evaluate("""
                (() => {
                    const horizontal = ['left', 'right'].includes('\(side)');
                    const positive = ['right', 'bottom'].includes('\(side)');
                    const coordinate = point => horizontal ? point.x : point.y;
                    const arrows = [...document.querySelectorAll('svg.arrows polyline')];
                    return arrows.length === 2 && arrows.every((arrow, index) => {
                        const points = [...arrow.points];
                        const base = (positive ? Math.max : Math.min)(coordinate(points[0]), coordinate(points.at(-1)));
                        return Math.abs((coordinate(points[1]) - base) * (positive ? 1 : -1) - [0.3, 1.2][index] * 72) < 0.1;
                    });
                })()
                """) as? Bool == true)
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
                try await harness.apply(
                    order: ["one", target],
                    pages: [["id": "one", "body": body], ["id": target, "body": ["title": "Destination"]]],
                    reset: true
                )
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
                #expect(try await harness
                    .evaluate("[...document.querySelectorAll('.list .num')].map(node => node.textContent).join(',')") as? String == "A,4,6,8")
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
                #expect(try await harness
                    .evaluate("Array.from(document.querySelectorAll('.arrow-label')).map(n => n.textContent).sort().join(',')") as? String ==
                    "body,frame,stack")
                #expect(try await harness.evaluate("""
                ['row', 'grid'].every(kind => {
                    const box = document.querySelector(`[data-id="${kind}-box"]`);
                    const text = document.querySelector(`[data-id="${kind}-text"]`);
                    const rect = box.getBoundingClientRect(), other = text.getBoundingClientRect();
                    return getComputedStyle(box).position !== 'absolute' && rect.width > 0 && rect.height > 0
                        && Math.abs(rect.top - other.top) < 1 && Math.abs(rect.height - other.height) < 1;
                })
                """) as? Bool == true)
                #expect(try await harness
                    .evaluate("getComputedStyle(document.querySelector('[data-id=stack-box]')).position !== 'absolute'") as? Bool == true)
                #expect(try await harness
                    .evaluate("getComputedStyle(document.querySelector('[data-id=frame-box]')).position === 'absolute'") as? Bool == true)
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
                #expect(await pollUntil { harness.pageCount == 3 })
                #expect(try await harness.evaluate("window.kept === document.querySelector('[data-id=visible]')") as? Bool == true)
                try await harness.apply(order: ["one", "two", "three"], theme: "blue")
                #expect(try await harness.evaluate("window.kept !== document.querySelector('[data-id=visible]')") as? Bool == true)
                #expect(try await harness
                    .evaluate("getComputedStyle(document.getElementById('page')).backgroundColor") as? String == "rgb(255, 255, 255)")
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
                let webView: WKWebView
                let coordinator = SlidesWebSurface(contentID: UUID(), deck: SlidesDeck(title: "", theme: nil, pages: [])).makeCoordinator()
                var pageCount = -1

                init() {
                    let configuration = WKWebViewConfiguration()
                    configuration.userContentController.add(coordinator, name: "slides")
                    // DOM geometry needs a viewport, not an app window or its shared focus state.
                    webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 540), configuration: configuration)
                    webView.navigationDelegate = coordinator
                    coordinator.view = webView
                    coordinator.parent.onPage = { [weak self] _, count in self?.pageCount = count }
                    coordinator.load()
                }

                func apply(order: [String], pages: [[String: Any]] = [], reset: Bool = false, theme: String? = nil) async throws {
                    // Direct test updates follow the coordinator's initial asynchronous reset.
                    try #require(await pollUntil { pageCount >= 0 && coordinator.preparation == nil })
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
                    coordinator.stop()
                    webView.configuration.userContentController.removeScriptMessageHandler(forName: "slides")
                    webView.stopLoading()
                }
            }
        }
    }
#endif

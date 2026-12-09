import AppKit
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
import SwiftUI
import WebKit
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaMCPServerLib
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct MeetingCanvasTests {
        @Test
        func deepLinksRoundTripPublicIDsAndAcceptUUIDs() throws {
            let meetingID = UUID.v7()
            let url = MeetingCanvasLink.url(meetingID: meetingID)
            #expect(url.absoluteString == "dahlia://meetings/\(TypeID.encode(meetingID, as: .meeting))/canvas")
            #expect(MeetingCanvasLink.meetingID(from: url) == meetingID)
            #expect(try MeetingCanvasLink.meetingID(from: #require(URL(string: "dahlia://meetings/\(meetingID)/canvas"))) == meetingID)
            for invalid in [
                "https://meetings/\(meetingID)/canvas", "dahlia://meetings/no-id/canvas",
                "dahlia://meetings/\(TypeID.encode(meetingID, as: .workspace))/canvas",
                "dahlia://meetings/\(meetingID)/notes", "dahlia://meetings/\(meetingID)/canvas/extra",
            ] {
                #expect(try MeetingCanvasLink.meetingID(from: #require(URL(string: invalid))) == nil)
            }
        }

        /// Every component and key of `canvas/v1`.
        static var allComponents: [[String: Any]] { [
            [
                "id": "intro", "type": "text", "text": "***Goal***: ship [the plan](https://example.com)<br>`uv`\n- one\n- two", "tone": "muted",
                "bold": false, "mono": false, "align": "center", "valign": "middle",
            ],
            ["id": "tag", "type": "label", "text": "Draft", "tone": "accent", "bold": true, "mono": true, "align": "left"],
            [
                "id": "now", "type": "card", "head": "Now", "text": "Deadline", "items": [["Owner", "Sato"]], "tone": "caution", "num": 2,
                "shape": "round_rectangle", "corner": "pill",
            ],
            [
                "id": "decisions",
                "type": "list",
                "items": [
                    "A", ["head": "B", "text": "b", "num": "B"], ["text": "C", "image": "data:image/png;base64,AA=="],
                    ["text": "D", "icon": "lucide:check"],
                ],
                "icon": "lucide:circle-check",
                "start": 3,
                "digits": 2,
                "size": "small",
                "shape": "ellipse",
                "tone": "positive",
            ],
            ["id": "open", "type": "stat", "value": "3", "unit": "items", "label": "Open", "sub": "today", "tone": "critical", "align": "center"],
            [
                "id": "terms",
                "type": "table",
                "rows": [
                    [["text": "Term", "rowspan": 2], ["text": "Meaning", "colspan": 2, "tone": "accent", "align": "center", "valign": "bottom"]],
                    ["Short", "Long"], ["UC", "Unity", "Unity Catalog"],
                ],
                "header": 2,
                "widths": [1, 1, 2],
                "first_col": true,
                "zebra": true,
                "align": ["left", "left", "right"],
                "valign": "middle",
                "borders": "grid",
                "mono_cols": [1],
            ],
            ["id": "cmd", "type": "code", "text": "$ uv run\nok", "title": "Terminal", "hot": [2]],
            ["id": "kpi", "type": "row", "widths": [2, 1], "items": [
                ["type": "stack", "items": [["type": "stat", "value": "1"], ["type": "image", "src": "data:image/png;base64,AA==", "alt": "logo"]]],
                ["type": "num", "n": 4, "size": "large", "shape": "round_rectangle", "tone": "accent"],
                ["type": "icon", "name": "lucide:cloud-upload", "tone": "muted"],
            ]],
            ["id": "cards", "type": "grid", "cols": 2, "items": [["type": "label", "text": "x"], ["type": "text", "text": "y"]]],
            ["id": "plan", "type": "gantt", "cols": ["Oct", "Nov", "Dec"], "today": 2.5, "rows": [
                [
                    "head": "Design",
                    "bars": [["from": 1, "to": 2, "text": "Draft\nreview", "status": "tbd"]],
                    "marks": [["at": 3, "text": "Go"]],
                    "note": "n",
                ],
                ["head": "Build"],
            ]],
            [
                "id": "chart",
                "type": "bars",
                "items": [["Q1", 1.5], ["Q2", 3]],
                "unit": "%",
                "label": "Rate",
                "max": 100,
                "ticks": true,
                "horizontal": false,
                "hot": [2],
                "tentative": [1],
                "line": ["values": [1, 2], "unit": "%", "label": "Line"],
                "threshold": ["value": 2, "label": "Goal"],
            ],
            ["id": "series", "type": "bars", "series": ["Plan", "Actual"], "stack": true, "items": [["Q1", [1, 2]]], "tentative": [[1, 2], 1]],
            ["id": "raw", "type": "html", "html": "<b>raw</b>", "height": 120],
            ["id": "flow", "type": "row", "arrows": true, "items": [
                ["type": "card", "id": "in", "head": "In", "num": 1, "align": "center"],
                ["type": "card", "head": "Out", "image": "data:image/png;base64,AA==", "valign": "middle"],
                ["type": "card", "head": "Store", "icon": "lucide:database"],
            ]],
            ["id": "arch", "type": "frame", "items": [
                ["type": "box", "id": "aws", "head": "AWS", "col": 1, "row": 1, "colspan": 2, "rowspan": 2, "tone": "muted", "dash": true],
                ["type": "box", "col": 2, "row": 1, "rowspan": 2],
                ["type": "card", "id": "app", "head": "App", "text": "Signed URL", "col": 1, "row": 1, "tone": "accent", "num": "01"],
                ["type": "label", "id": "db", "text": "DB", "col": 2, "row": 1, "rowspan": 2],
                ["type": "text", "id": "log", "text": "Logs", "col": 1, "row": 2, "colspan": 1],
                ["type": "arrow", "from": "app", "to": "db", "label": "query", "tone": "accent", "dash": true, "route": "bent"],
                ["type": "arrow", "from": "log.right", "to": "aws.bottom", "head": false],
                ["type": "arrow", "from": "db", "to": "app", "route": "straight"],
            ]],
        ] }

        static func values(_ objects: [[String: Any]]) throws -> [JSONValue] {
            try JSONDecoder().decode([DahliaFoundation.JSONValue].self, from: JSONSerialization.data(withJSONObject: objects))
        }

        static func error(_ operations: [[String: Any]], on canvas: MeetingCanvas = MeetingCanvas()) throws -> String? {
            var canvas = canvas
            do {
                try canvas.apply(values(operations))
                return nil
            } catch let error as MeetingCanvasError {
                return error.message
            }
        }

        @Test
        func everyComponentValidatesAndRoundTrips() throws {
            var canvas = MeetingCanvas()
            try canvas.apply(Self.values(Self.allComponents.map { ["upsert": $0] } + [["title": "Weekly"]]))
            let decoded = try MeetingCanvas(data: canvas.data())
            #expect(decoded == canvas)
            #expect(decoded.title == "Weekly")
            #expect(decoded.blockIDs == Self.allComponents.compactMap { $0["id"] as? String })
            func types(_ objects: [[String: Any]]) -> [String] {
                objects.flatMap { [$0["type"] as? String ?? ""] + types($0["items"] as? [[String: Any]] ?? []) }
            }
            #expect(Set(types(Self.allComponents)) == Set(MeetingCanvas.types))
        }

        @Test
        func savedListsWithRetiredKeysRemainReadableAndEditable() throws {
            let old: [String: Any] = [
                "apiVersion": "canvas/v1", "title": "Saved", "blocks": [
                    ["id": "decisions", "type": "list", "head": "Decisions", "ordered": true, "items": ["**A**", "B"]],
                    ["id": "row", "type": "row", "items": [
                        ["type": "list", "head": "Notes", "ordered": false, "items": ["C"], "tone": "muted"],
                    ]],
                ],
            ]
            var canvas = try MeetingCanvas(data: JSONSerialization.data(withJSONObject: old))
            let decisions = try #require(canvas.displayBlocks.first?.objectValue)
            #expect(decisions["head"]?.stringValue == "Decisions")
            #expect(decisions["text"]?.stringValue == "1. **A**\n2. B")
            let notes = try #require(canvas.displayBlocks[1].objectValue?["items"]?.arrayValue?.first?.objectValue)
            #expect(notes["text"]?.stringValue == "- C")
            #expect(notes["tone"]?.stringValue == "muted")
            try canvas.apply(Self.values([["title": "Updated"]]))
            #expect(try MeetingCanvas(data: canvas.data()) == canvas)
            #expect(try Self.error([["upsert": ["id": "new", "type": "list", "head": "Old key", "items": ["A"]]]]) != nil)
        }

        @Test
        func existingLongListsAndTablesStillRoundTrip() throws {
            var canvas = MeetingCanvas()
            try canvas.apply(Self.values([
                ["upsert": ["id": "list", "type": "list", "items": Array(repeating: "A", count: 51)]],
                ["upsert": ["id": "table", "type": "table", "rows": Array(repeating: ["A"], count: 101)]],
            ]))
            #expect(try MeetingCanvas(data: canvas.data()) == canvas)
        }

        @Test
        func invalidBlocksAreRejectedWithTheirLocation() throws {
            func upsert(_ block: [String: Any]) throws -> String? { try Self.error([["title": "t"], ["upsert": block]]) }
            #expect(try upsert(["id": "a", "type": "chart"])?.hasPrefix("operations[1].upsert: type must be one of") == true)
            #expect(try upsert(["id": "a", "type": "text", "text": "x", "color": "#ff0000"])
                == #"operations[1].upsert (text): unknown key "color"; colors are tone on the Canvas"#)
            #expect(try upsert(["id": "a", "type": "stat"]) == #"operations[1].upsert (stat): missing "value""#)
            #expect(try upsert(["type": "text", "text": "x"]) == "operations[1].upsert (text): id must be 1 to 64 letters, digits, - or _")
            #expect(try upsert(["id": "a", "type": "row", "items": [["id": "b c", "type": "text", "text": "x"]]])
                == "operations[1].upsert.items[0] (text): id must be 1 to 64 letters, digits, - or _")
            #expect(try upsert(["id": "a", "type": "grid", "items": [["type": "html", "html": "x"]]])?
                .hasPrefix("operations[1].upsert.items[0] (html): a grid holds only") == true)
            #expect(try upsert(["id": "a", "type": "table", "rows": [["a", "b"], ["c"]]])?
                .hasPrefix("operations[1].upsert (table): rows[1] has 1 columns, but rows[0] has 2") == true)
            #expect(try upsert(["id": "a", "type": "stat", "value": 3]) == "operations[1].upsert (stat): value must be a string")
            #expect(try upsert(["id": "a", "type": "card", "tone": "accent"]) == "operations[1].upsert (card): needs head, text, or items")
            #expect(try upsert(["id": "a", "type": "text", "text": "x", "tone": "red"])?.contains("tone must be one of") == true)
        }

        @Test
        func invalidSlidesComponentsAreRejectedWithTheirLocation() throws {
            func upsert(_ block: [String: Any]) throws -> String? { try Self.error([["upsert": ["id": "a"].merging(block) { $1 }]]) }
            #expect(try upsert(["type": "text", "text": "x", "fill": "PANEL"])
                == #"operations[0].upsert (text): unknown key "fill"; colors are tone on the Canvas"#)
            #expect(try upsert(["type": "card", "head": "x", "size": 12])
                == #"operations[0].upsert (card): unknown key "size"; the Canvas decides sizes and positions itself"#)
            #expect(try upsert(["type": "card", "head": "x", "icon": "tabler:cloud"])
                == "operations[0].upsert (card): icon must be lucide:<name>; the Canvas bundles Lucide icons only (lucide.dev/icons)")
            #expect(try upsert(["type": "icon", "name": "lucide:no-such-icon"]) ==
                #"operations[0].upsert (icon): name: Lucide has no icon named "no-such-icon""#)
            #expect(try upsert(["type": "card", "head": "x", "icon": "lucide:database", "num": 1])
                == "operations[0].upsert (card): takes one mark: num, icon, or image")
            #expect(try upsert(["type": "list", "items": [["text": "x", "icon": "lucide:x"]]]) == nil)
            #expect(try upsert(["type": "icon", "name": "lucide:database", "size": 1])?
                .hasSuffix("the Canvas decides sizes and positions itself") == true)
            #expect(try upsert(["type": "card", "items": [["only heading"]]]) ==
                #"operations[0].upsert (card): items must be [["heading", "description"], …]"#)
            #expect(try upsert(["type": "list", "items": [["head": "x", "num": 1, "image": "data:image/png;base64,AA=="]]])
                == "operations[0].upsert (list): items[0]: takes one mark: num, icon, or image")
            #expect(try upsert(["type": "list", "items": [["note": "x"]]]) == #"operations[0].upsert (list): items[0]: unknown key "note""#)
            #expect(try upsert(["type": "table", "rows": [["a", "b"], [["text": "c", "colspan": 3]]]])?
                .hasPrefix("operations[0].upsert (table): rows[1] has 3 columns, but rows[0] has 2") == true)
            #expect(try upsert(["type": "table", "rows": [[["text": "a", "rowspan": 2], "b"], ["c"]]]) == nil)
            #expect(try upsert(["type": "table", "rows": [["A", ["text": "B", "rowspan": 2], "C"], [["text": "D", "colspan": 2], "E"]]])?
                .hasSuffix("rows[1][0]: colspan overlaps a rowspan above") == true)
            #expect(try upsert(["type": "table", "rows": [[["text": "a", "rowspan": 3], "b"], ["c"]]])
                == "operations[0].upsert (table): a rowspan runs past the last row")
            #expect(try upsert(["type": "table", "rows": [["a", "b"]], "widths": [1]])
                == "operations[0].upsert (table): widths has 1 entries, but the table has 2 columns")
            #expect(try upsert(["type": "code", "text": "a", "hot": [2]]) == "operations[0].upsert (code): hot has line 2, but the code has 1 lines")
            #expect(try upsert(["type": "gantt", "cols": ["a", "b"], "rows": [["head": "x", "bars": [["from": 2, "to": 1]]]]])
                == "operations[0].upsert (gantt): rows[0].bars[0]: from must not be after to")
            #expect(try upsert(["type": "gantt", "cols": ["a"], "rows": [["head": "x", "bars": [["from": 1, "to": 2]]]]])
                == "operations[0].upsert (gantt): rows[0].bars[0].to must be an integer from 1 to 1")
            #expect(try upsert(["type": "gantt", "cols": ["a"], "rows": [["head": "x"]], "today": 3])
                == "operations[0].upsert (gantt): today must be a position from 1 to 2")
            #expect(try upsert(["type": "bars", "items": [["a", 1], ["b", 2]], "hot": [1, 2]]) == "operations[0].upsert (bars): hot marks one bar")
            #expect(try upsert(["type": "bars", "items": [["a", 120]], "max": 100])?.hasPrefix("operations[0].upsert (bars): max is 100") == true)
            #expect(try upsert(["type": "bars", "items": [["a", 1]], "series": ["x", "y"]])
                == "operations[0].upsert (bars): items[0] must be [name, [2 numbers of 0 or more]]")
            #expect(try upsert(["type": "bars", "items": [["a", [1, 2]]], "series": ["x", "y"], "hot": [1]])
                == "operations[0].upsert (bars): hot cannot be written with series")
            #expect(try upsert(["type": "bars", "items": [["a", 1]], "line": ["values": [1, 2]]])
                == "operations[0].upsert (bars): line.values must be 1 numbers of 0 or more, one per bar in the order of items")
            #expect(try upsert(["type": "bars", "items": [["a", 1]], "hot": [1], "tentative": [1]])
                == "operations[0].upsert (bars): bar 1 cannot be both hot and tentative")
            #expect(try upsert(["type": "stack", "items": [["type": "row", "items": [["type": "text", "text": "x"]]]]])?
                .hasPrefix("operations[0].upsert.items[0] (row): a stack holds only") == true)
        }

        @Test
        func stackedDecimalTotalsAndTentativePairsKeepTheirNumericMeaning() throws {
            func chart(_ fields: [String: Any]) throws -> String? {
                try Self.error([["upsert": ["id": "a", "type": "bars"].merging(fields) { $1 }]])
            }
            #expect(try chart(["series": ["A", "B"], "stack": true, "items": [["x", [0.1, 0.2]]], "max": 0.3]) == nil)
            #expect(try chart(["series": ["A", "B", "C", "D"], "stack": true, "items": [["x", [0.1, 0.1, 0.1, 0.3]]], "max": 0.6]) == nil)
            #expect(try chart(["series": ["A", "B"], "stack": true, "items": [["x", [0, 0]]], "max": 0]) == nil)
            #expect(try chart(["series": ["A", "B"], "stack": true, "items": [["x", [0.1, 0.21]]], "max": 0.3])?
                .hasPrefix("operations[0].upsert (bars): max is") == true)
            #expect(try chart(["items": [["x", 0.31]], "max": 0.3]) != nil)
            #expect(try chart(["items": [["x", 0.1]], "threshold": ["value": 0.31], "max": 0.3]) != nil)
            let invalidPairs: [[Any]] = [[1, "2", 2], [1, 1.5, 2], [1, "2"], ["1", 2], [1, 2, 3], [1], [1, NSNull()]]
            for pair in invalidPairs {
                #expect(try chart(["series": ["A", "B"], "items": [["x", [1, 2]]], "tentative": [pair]])?
                    .contains("tentative must list bar numbers, or [bar, series] pairs") == true)
            }
            #expect(try chart(["series": ["A", "B"], "items": [["x", [1, 2]]], "tentative": [[1, 2]]]) == nil)
        }

        @Test
        func invalidFramesAreRejectedWithTheirLocation() throws {
            func frame(_ items: [[String: Any]]) throws -> String? {
                try Self.error([["upsert": ["id": "d", "type": "frame", "items": items]]])
            }
            let nodeA: [String: Any] = ["type": "card", "id": "a", "head": "A", "col": 1, "row": 1]
            let nodeB: [String: Any] = ["type": "label", "id": "b", "text": "B", "col": 2, "row": 1]
            func arrow(_ from: String, _ to: String, _ extra: [String: Any] = [:]) -> [String: Any] {
                ["type": "arrow", "from": from, "to": to].merging(extra) { $1 }
            }
            let at = "operations[0].upsert.items"
            #expect(try frame([]) == "operations[0].upsert (frame): items must be an array of 1 to 160 components")
            #expect(try frame([["type": "card", "head": "A", "col": 1]]) == at + #"[0] (card): missing "row""#)
            #expect(try frame([nodeA.merging(["x": 1]) { $1 }])
                == at + #"[0] (card): unknown key "x"; place frame items with col, row, colspan, and rowspan"#)
            #expect(try frame([nodeA.merging(["col": 7]) { $1 }]) == at + "[0] (card): col must be an integer from 1 to 6")
            #expect(try frame([nodeA.merging(["col": 5, "colspan": 3]) { $1 }]) == at + "[0] (card): must end within 6 columns and 12 rows")
            #expect(try frame([nodeA, nodeB.merging(["col": 1]) { $1 }]) == at + "[1] (label): shares a cell with items[0]")
            #expect(try frame([
                nodeA, nodeB,
                ["type": "box", "col": 1, "row": 1, "colspan": 2],
                ["type": "box", "col": 2, "row": 1, "rowspan": 2],
            ]) == at + "[3] (box): partly overlaps items[2]; boxes must nest or stay apart")
            #expect(try frame([nodeA.merging(["colspan": 2]) { $1 }, ["type": "box", "col": 2, "row": 1]])
                == at + "[1] (box): covers part of items[0]; an item is wholly inside or outside a box")
            #expect(try frame([["type": "box", "col": 2, "row": 1], nodeA.merging(["colspan": 2]) { $1 }])
                == at + "[1] (card): is partly covered by items[0]; an item is wholly inside or outside a box")
            #expect(try frame([nodeA, nodeB.merging(["id": "a"]) { $1 }]) ==
                #"operations[0].upsert (frame): ids inside a block must be unique; "a" repeats"#)
            #expect(try frame([nodeA, nodeB, arrow("a.middle", "b")])?.hasPrefix(at + "[2] (arrow): from must be the id of another item") == true)
            for invalid in ["a.", ".a", "a..right", "a.right.", ""] {
                #expect(try frame([nodeA, nodeB, arrow(invalid, "b")])?.contains("from must be the id") == true)
                #expect(try frame([nodeA, nodeB, arrow("b", invalid)])?.contains("to must be the id") == true)
            }
            #expect(try frame([nodeA, nodeB, arrow("a", "c")])?.hasPrefix(at + "[2] (arrow): to must be the id") == true)
            #expect(try frame([nodeA, arrow("a.top", "a.bottom")]) == at + "[1] (arrow): from and to must be different items")
            #expect(try frame([nodeA, nodeB, arrow("a.right", "b")]) == at + "[2] (arrow): write a side on both ends or on neither")
            #expect(try frame([nodeA, nodeB, arrow("a.right", "b.left", ["route": "bent"])]) == at +
                "[2] (arrow): route cannot be written with sides")
            #expect(try frame([nodeA, nodeB, arrow("a", "b", ["head": "end"])])
                == at + "[2] (arrow): head must be a boolean")
            #expect(try frame([nodeA, nodeB, arrow("a", "b", ["col": 1])]) == at + #"[2] (arrow): unknown key "col""#)
            #expect(try frame([nodeA.merging(["num": 1, "image": "data:image/png;base64,AA=="]) { $1 }])
                == at + "[0] (card): takes one mark: num, icon, or image")
            #expect(try frame([nodeA.merging(["image": "https://example.com/a.png"]) { $1 }])?
                .hasPrefix(at + "[0] (card): image must be a data:image/ URL") == true)
            #expect(try Self.error([["upsert": ["id": "r", "type": "row", "items": [["type": "frame", "items": [nodeA]]]]]])?
                .hasPrefix("operations[0].upsert.items[0] (frame): a row holds only") == true)
            #expect(try Self.error([["upsert": ["id": "r", "type": "row", "items": [arrow("a", "b")]]]])?
                .hasPrefix("operations[0].upsert.items[0] (arrow): a row holds only") == true)
            #expect(try Self
                .error([["upsert": ["id": "r", "type": "box"]]]) == "operations[0].upsert (box): box and arrow go only in the items of a frame")
        }

        /// The validator reads the names the Canvas page bundles; both come from the same Lucide release.
        @Test
        func bundledIconNamesMatchTheIconData() throws {
            #expect(MeetingCanvas.iconNames.count > 1000)
            #expect(MeetingCanvas.iconNames.isSuperset(of: ["database", "cloud-upload", "circle-check", "server", "arrow-down-0-1"]))
            let icons = try #require(ResourceLocator.application.url(forResource: "canvas-icons.global", withExtension: "js"))
            #expect(try String(contentsOf: icons, encoding: .utf8).contains("dahliaCanvasIcons"))
        }

        @Test
        func operationsReplaceInPlaceMoveAndDelete() throws {
            var canvas = MeetingCanvas()
            func text(_ id: String, _ text: String = "x") -> [String: Any] { ["id": id, "type": "text", "text": text] }
            try canvas.apply(Self.values([["upsert": text("a")], ["upsert": text("b")], ["upsert": text("c")]]))
            try canvas.apply(Self.values([["upsert": text("b", "changed")]]))
            #expect(canvas.blockIDs == ["a", "b", "c"])
            #expect(canvas.blocks[1].objectValue?["text"]?.stringValue == "changed")
            try canvas.apply(Self.values([["upsert": text("c"), "before": "a"], ["upsert": text("d"), "after": "c"]]))
            #expect(canvas.blockIDs == ["c", "d", "a", "b"])
            try canvas.apply(Self.values([["upsert": text("b"), "after": "c"], ["delete": "d"], ["delete": "missing"]]))
            #expect(canvas.blockIDs == ["c", "b", "a"])

            #expect(try Self.error([["upsert": text("x"), "after": "missing"]], on: canvas) == "operations[0].after: no other block has this id")
            #expect(try Self.error([["upsert": text("a"), "after": "a"]], on: canvas) == "operations[0].after: no other block has this id")
            #expect(try Self.error([["upsert": text("x"), "after": "a", "before": "b"]], on: canvas) == "operations[0]: use either after or before")
            #expect(try Self.error([["delete": "a", "title": "t"]], on: canvas)?.hasPrefix("operations[0]: delete takes") == true)
            #expect(try Self.error([["move": "a"]], on: canvas) == "operations[0]: each operation needs upsert, delete, or title")
            #expect(try Self.error([]) == "operations must contain 1 to 50 items")
        }

        /// The bundled skill's worked examples are what agents copy, so each must be a valid first call.
        @Test
        func bundledSkillExamplesAreValidCalls() throws {
            let skill = try #require(DahliaBundledSkills.url(named: "meeting-canvas"))
            var count = 0
            for path in ["SKILL.md", "references/patterns.md", "references/html-recipes.md", "references/diagrams.md", "references/charts.md"] {
                let content = try String(contentsOf: skill.appending(path: path), encoding: .utf8)
                for match in content.matches(of: /```json\n([\s\S]*?)```/) {
                    let call = try #require(JSONDecoder().decode(JSONValue.self, from: Data(match.1.utf8)).objectValue)
                    var canvas = MeetingCanvas()
                    try canvas.apply(#require(call["operations"]?.arrayValue))
                    count += 1
                }
            }
            #expect(count == 16)
        }

        @Test
        func canvasLimitsBlocksAndBytes() throws {
            var canvas = MeetingCanvas()
            for start in stride(from: 0, to: 200, by: 50) {
                try canvas.apply(Self.values((start ..< start + 50).map { ["upsert": ["id": "b\($0)", "type": "label", "text": "x"]] }))
            }
            #expect(try Self.error([["upsert": ["id": "extra", "type": "label", "text": "x"]]], on: canvas)
                == "The Canvas would have more than 200 blocks")
            var large = MeetingCanvas()
            try large.apply(Self.values([["upsert": [
                "id": "big",
                "type": "text",
                "text": String(repeating: "x", count: MeetingCanvas.maximumBytes),
            ]]]))
            #expect(throws: MeetingCanvasError.self) { try large.data() }
        }
    }

    struct MeetingCanvasMCPTests {
        struct Fixture {
            let databaseURL = URL.temporaryDirectory.appending(path: "dahlia-canvas-\(UUID.v7().uuidString).sqlite")
            let manager: AppDatabaseManager
            let workspaceA = UUID.v7()
            let workspaceB = UUID.v7()
            let meetingA = UUID.v7()
            let meetingB = UUID.v7()

            init() throws {
                manager = try AppDatabaseManager.migratedFile(path: databaseURL.path, usesDatabasePool: true)
                let now = Date.now
                try manager.dbQueue.write { [self] db in
                    for (workspace, meeting) in [(workspaceA, meetingA), (workspaceB, meetingB)] {
                        try WorkspaceRecord(id: workspace, path: nil, name: "W", createdAt: now, lastOpenedAt: now).insert(db)
                        try MeetingRecord(
                            id: meeting, workspaceId: workspace, projectId: nil, name: "M", status: .ready,
                            duration: nil, createdAt: now, updatedAt: now
                        ).insert(db)
                    }
                }
            }

            func server(allowsWrites: Bool = true, workspaceID: UUID? = nil) throws -> DahliaMCPServer {
                let server = try DahliaMCPServer(databaseURL: databaseURL, workspaceID: workspaceID, allowsWrites: allowsWrites)
                _ = server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
                return server
            }
        }

        /// The `result` of a tools/call, or the JSON-RPC `error`.
        static func call(_ server: DahliaMCPServer, _ name: String, _ arguments: [String: Any]) throws -> [String: Any] {
            let request = try JSONSerialization.data(withJSONObject: [
                "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": name, "arguments": arguments],
            ])
            let line = try #require(server.handleLine(String(decoding: request, as: UTF8.self)))
            let response = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            return try #require((response["result"] ?? response["error"]) as? [String: Any])
        }

        static func update(_ server: DahliaMCPServer, _ meetingID: UUID, _ operations: [[String: Any]]) throws -> [String: Any] {
            try call(server, "update_meeting_canvas", ["meeting_id": TypeID.encode(meetingID, as: .meeting), "operations": operations])
        }

        static func label(_ id: String) -> [String: Any] { ["upsert": ["id": id, "type": "label", "text": id]] }

        static func toolNames(_ server: DahliaMCPServer) throws -> Set<String> {
            let line = try #require(server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
            let response = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
            let tools = (response?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
            return Set(tools.compactMap { $0["name"] as? String })
        }

        @Test
        func legacyListsAtTheStorageLimitRemainAccessibleThroughMCP() throws {
            let fixture = try Fixture()
            func encoded(_ padding: Int) throws -> Data {
                try JSONSerialization.data(withJSONObject: [
                    "apiVersion": "canvas/v1", "title": "Saved", "blocks": [
                        ["id": "list", "type": "list", "ordered": true, "items": Array(repeating: "Item", count: 100)],
                        ["id": "padding", "type": "text", "text": String(repeating: "x", count: padding)],
                    ],
                ], options: [.sortedKeys, .withoutEscapingSlashes])
            }
            let body = try encoded(MeetingCanvas.maximumBytes - encoded(0).count)
            #expect(body.count == MeetingCanvas.maximumBytes)
            let now = Date.now
            try fixture.manager.dbQueue.write { db in
                try MeetingCanvasRecord(
                    meetingId: fixture.meetingA, body: String(decoding: body, as: UTF8.self), revision: 1,
                    createdAt: now, updatedAt: now
                ).insert(db)
            }
            let server = try fixture.server()
            let arguments = ["meeting_id": TypeID.encode(fixture.meetingA, as: .meeting)]
            let fetched = try #require(Self.call(server, "get_meeting_canvas", arguments)["structuredContent"] as? [String: Any])
            #expect((fetched["canvas"] as? [String: Any])?["title"] as? String == "Saved")
            let updated = try Self.update(server, fixture.meetingA, [["title": "Other"]])
            #expect(updated["isError"] as? Bool != true)
            let saved = try #require(fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchOne(db, key: fixture.meetingA) })
            #expect(saved.body.utf8.count == MeetingCanvas.maximumBytes)
            let canvas = try MeetingCanvas(data: Data(saved.body.utf8))
            #expect(canvas.title == "Other")
            #expect(canvas.blocks[0].objectValue?["ordered"]?.boolValue == true)
            #expect(canvas.displayBlocks[0].objectValue?["text"]?.stringValue?.hasSuffix("100. Item") == true)
            let tooLarge = try Self.update(server, fixture.meetingA, [["title": "Longer"]])
            #expect(tooLarge["isError"] as? Bool == true)
            let shortened = try Self.update(server, fixture.meetingA, [["delete": "padding"]])
            #expect(shortened["isError"] as? Bool != true)
        }

        @Test
        func updatesCreateTheCanvasAndGetReturnsIt() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            let meetingID = TypeID.encode(fixture.meetingA, as: .meeting)
            let empty = try #require(Self.call(server, "get_meeting_canvas", ["meeting_id": meetingID])["structuredContent"] as? [String: Any])
            #expect(empty["revision"] as? Int == 0 && (empty["block_ids"] as? [String])?.isEmpty == true)

            let first = try #require(Self.update(server, fixture.meetingA, [
                Self.label("a"),
                ["title": "Weekly"],
            ])["structuredContent"] as? [String: Any])
            #expect(first["meeting_id"] as? String == meetingID)
            #expect(first["canvas_url"] as? String == MeetingCanvasLink.url(meetingID: fixture.meetingA).absoluteString)
            #expect(first["revision"] as? Int == 1 && first["block_ids"] as? [String] == ["a"])
            #expect(first["canvas"] == nil)
            let second = try #require(Self.update(server, fixture.meetingA, [Self.label("b")])["structuredContent"] as? [String: Any])
            #expect(second["revision"] as? Int == 2 && second["block_ids"] as? [String] == ["a", "b"])

            let stored = try #require(Self.call(server, "get_meeting_canvas", ["meeting_id": meetingID])["structuredContent"] as? [String: Any])
            let canvas = try #require(stored["canvas"] as? [String: Any])
            #expect(stored["canvas_url"] as? String == first["canvas_url"] as? String)
            #expect(canvas["apiVersion"] as? String == "canvas/v1" && canvas["title"] as? String == "Weekly")
            #expect((canvas["blocks"] as? [[String: Any]])?.compactMap { $0["id"] as? String } == ["a", "b"])
        }

        @Test
        func invalidOperationRejectsTheWholeCall() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            _ = try Self.update(server, fixture.meetingA, [Self.label("a")])
            let failed = try Self.update(server, fixture.meetingA, [Self.label("b"), ["upsert": ["id": "c", "type": "chart"]]])
            #expect(failed["isError"] as? Bool == true)
            let error = (failed["structuredContent"] as? [String: Any])?["error"] as? [String: Any]
            #expect(error?["code"] as? String == "invalid_input")
            #expect((error?["message"] as? String)?.hasPrefix("operations[1].upsert: type must be one of") == true)
            let body = try fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchOne(db, key: fixture.meetingA) }
            #expect(body?.revision == 1)
            #expect(try MeetingCanvas(data: Data(#require(body).body.utf8)).blockIDs == ["a"])
        }

        @Test
        func callSizeIsBoundedBeforeTheWrite() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            let tooMany = try Self.update(server, fixture.meetingA, (0 ... 50).map { Self.label("b\($0)") })
            #expect((tooMany["message"] as? String)?.contains("1 to 50 operations") == true)
            let big = String(repeating: "x", count: MeetingCanvas.maximumBytes)
            let tooLarge = try Self.update(server, fixture.meetingA, [["upsert": ["id": "a", "type": "text", "text": big]]])
            #expect((tooLarge["message"] as? String)?.contains("at most 1048576 bytes") == true)
            #expect(try fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchCount(db) } == 0)
        }

        @Test
        func writesNeedWriteAccessAndStayInScope() throws {
            let fixture = try Fixture()
            let readOnly = try fixture.server(allowsWrites: false)
            #expect(try Self.toolNames(readOnly).isSuperset(of: ["get_meeting_canvas", "get_meeting_canvas_image"]))
            #expect(try !Self.toolNames(readOnly).contains("update_meeting_canvas"))
            #expect(try Self.toolNames(fixture.server()).isSuperset(of: ["get_meeting_canvas", "update_meeting_canvas"]))

            let scoped = try fixture.server(workspaceID: fixture.workspaceB)
            let outside = try Self.update(scoped, fixture.meetingA, [Self.label("a")])
            #expect(((outside["structuredContent"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String == "not_found")
            let read = try Self.call(scoped, "get_meeting_canvas", ["meeting_id": TypeID.encode(fixture.meetingA, as: .meeting)])
            #expect(read["isError"] as? Bool == true)
            #expect(try fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchCount(db) } == 0)
        }

        @Test
        func updateAfterTheUserDeletesStartsAFreshCanvas() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            _ = try Self.update(server, fixture.meetingA, [Self.label("a"), Self.label("b")])
            _ = try fixture.manager.dbQueue.write { db in try MeetingCanvasRecord.deleteOne(db, key: fixture.meetingA) }
            let next = try #require(Self.update(server, fixture.meetingA, [Self.label("c")])["structuredContent"] as? [String: Any])
            #expect(next["revision"] as? Int == 1 && next["block_ids"] as? [String] == ["c"])
        }

        @Test
        func migrationKeepsMeetingsAndCanvasFollowsMeetingDeletion() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v70_schemaScaling")
            let workspace = UUID.v7()
            let meeting = UUID.v7()
            let now = Date.now
            try queue.write { db in
                try WorkspaceRecord(id: workspace, path: nil, name: "W", createdAt: now, lastOpenedAt: now).insert(db)
                try MeetingRecord(
                    id: meeting, workspaceId: workspace, projectId: nil, name: "Kept", status: .ready,
                    duration: nil, createdAt: now, updatedAt: now
                ).insert(db)
            }
            try AppDatabaseManager.migrator.migrate(queue)
            try queue.write { db in
                #expect(try MeetingRecord.fetchOne(db, key: meeting)?.name == "Kept")
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
                try MeetingCanvasRecord(meetingId: meeting, body: "{}", revision: 1, createdAt: now, updatedAt: now).insert(db)
                _ = try MeetingRecord.deleteOne(db, key: meeting)
                #expect(try MeetingCanvasRecord.fetchCount(db) == 0)
            }
        }
    }

    @MainActor
    @Suite(.serialized)
    struct MeetingCanvasNotificationTests {
        @Test(.timeLimit(.minutes(1)))
        func helperUpdatePostsTheMeetingNotification() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let server = try fixture.server()
            let center = DistributedNotificationCenter.default()
            let (notifications, continuation) = AsyncStream<Void>.makeStream()
            let observer = center.addObserver(
                forName: DahliaMeetingCanvasChangeNotification.name(meetingID: fixture.meetingA), object: nil, queue: nil
            ) { _ in continuation.yield() }
            defer {
                center.removeObserver(observer)
                continuation.finish()
            }
            var iterator = notifications.makeAsyncIterator()
            _ = try MeetingCanvasMCPTests.update(server, fixture.meetingA, [MeetingCanvasMCPTests.label("a")])
            #expect(await iterator.next() != nil)
        }
    }

    @MainActor
    @Suite(.serialized)
    struct MeetingCanvasDisplayTests {
        @Test
        func chatHandsTheCanvasLinkToThisApp() {
            let meetingID = UUID.v7()
            let url = MeetingCanvasLink.url(meetingID: meetingID)
            // The chat page hands a clicked Canvas link to the app instead of loading it.
            #expect(ChatWebSurface.decision(url: url, isMainFrame: true, isLinkClick: true) == .open(url))
            #expect(MeetingCanvasLink.meetingID(from: url) == meetingID)
        }

        @Test
        func initialMissingCanvasPublishesResolvedAbsenceAfterLoading() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(!model.isLoaded)
            #expect(await pollUntil { model.isLoaded })
            #expect(model.isLoaded && model.canvas == nil)
            model.show(meetingID: fixture.meetingB, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(!model.isLoaded)
            #expect(await pollUntil { model.isLoaded })
            #expect(model.isLoaded && model.canvas == nil)
        }

        @Test(.timeLimit(.minutes(1)))
        func deletionUpdatesOtherOpenCanvasViews() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            _ = try MeetingCanvasMCPTests.update(fixture.server(), fixture.meetingA, [MeetingCanvasMCPTests.label("a")])
            let main = MeetingCanvasModel()
            let popup = MeetingCanvasModel()
            for model in [main, popup] {
                model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
                #expect(await pollUntil { model.isLoaded })
                #expect(model.canvas?.blockIDs == ["a"])
            }
            try await main.delete()
            #expect(await pollUntil { main.canvas == nil })
            #expect(await pollUntil { popup.canvas == nil })
        }

        @Test
        func deletionReloadsACanvasRecreatedBeforeItsContinuationResumes() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let meetingID = fixture.meetingA
            let originalBody = try String(decoding: MeetingCanvas(title: "Original").data(), as: UTF8.self)
            try await fixture.manager.dbQueue.write { db in
                try MeetingCanvasRecord(
                    meetingId: meetingID, body: originalBody, revision: 1, createdAt: .now, updatedAt: .now
                ).insert(db)
            }
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.isLoaded })
            let body = try String(decoding: MeetingCanvas(title: "Recreated").data(), as: UTF8.self)
            // Recreate immediately after DELETE commits, before the writer returns to the deletion task.
            try await fixture.manager.dbQueue.writer.writeWithoutTransaction { db in
                db.afterNextTransaction { db in
                    try? MeetingCanvasRecord(
                        meetingId: meetingID, body: body, revision: 1, createdAt: .now, updatedAt: .now
                    ).insert(db)
                    // Deliver the notification's reload before the deletion continuation can clear it.
                    // The main actor is free because delete() awaits the asynchronous database write.
                    DispatchQueue.main.sync {
                        MainActor.assumeIsolated { model.reload() }
                    }
                }
            }
            try await model.delete()
            #expect(await pollUntil { model.canvas?.title == "Recreated" })
        }

        @Test(.timeLimit(.minutes(1)), arguments: [false, true])
        func meetingRenameAndDeletionUpdateOpenCanvasViews(bulkDeletion: Bool) async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            _ = try MeetingCanvasMCPTests.update(fixture.server(), fixture.meetingA, [MeetingCanvasMCPTests.label("a")])
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.isLoaded })
            let repository = fixture.manager.dbQueue
            try await MeetingWriteStore(database: repository).renameMeeting(id: fixture.meetingA, newName: "Renamed")
            #expect(await pollUntil { model.meetingName == "Renamed" })
            if bulkDeletion {
                try await MeetingDeletionStore(database: repository).deleteMeetings(ids: [fixture.meetingA])
            } else {
                try await MeetingDeletionStore(database: repository).deleteMeeting(id: fixture.meetingA)
            }
            #expect(await pollUntil { model.canvas == nil && model.meetingName == nil })
        }

        @Test(.timeLimit(.minutes(1)), arguments: ["project", "workspace"])
        func parentDeletionClearsTheOpenCanvas(parent: String) async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let repository = fixture.manager.dbQueue
            let project = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: fixture.workspaceA, parentProjectId: nil, name: "Parent", description: "", projectType: nil
            )
            try await fixture.manager.dbQueue.write { db in
                try db.execute(sql: "UPDATE meetings SET projectId = ? WHERE id = ?", arguments: [project.id, fixture.meetingA])
            }
            _ = try MeetingCanvasMCPTests.update(fixture.server(), fixture.meetingA, [MeetingCanvasMCPTests.label("a")])
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.canvas?.blockIDs == ["a"] })
            if parent == "project" {
                _ = try ProjectOperationsStore(dbQueue: repository).deleteProjectHierarchy(
                    projectId: project.id, workspaceId: fixture.workspaceA, meetingDisposition: .deleteMeetings
                )
            } else {
                try await MeetingDeletionStore(database: repository).deleteWorkspace(id: fixture.workspaceA)
            }
            #expect(await pollUntil { model.canvas == nil && model.meetingName == nil })
        }

        @Test(.timeLimit(.minutes(1)))
        func openingAMeetingShowsItsCanvasAndFollowsHelperUpdates() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let server = try fixture.server()
            // Written while the meeting was not shown, as by an agent while the app was closed.
            _ = try MeetingCanvasMCPTests.update(server, fixture.meetingA, [MeetingCanvasMCPTests.label("before")])
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.isLoaded })
            #expect(model.canvas?.blockIDs == ["before"])

            _ = try MeetingCanvasMCPTests.update(server, fixture.meetingA, [MeetingCanvasMCPTests.label("after")])
            #expect(await pollUntil { model.canvas?.blockIDs == ["before", "after"] })

            try await model.delete()
            #expect(await pollUntil { model.canvas == nil })
            #expect(try await fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchCount(db) } == 0)
        }

        @Test
        func aReadForTheMeetingBeforeASwitchIsDiscarded() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            _ = try MeetingCanvasMCPTests.update(fixture.server(), fixture.meetingA, [MeetingCanvasMCPTests.label("a")])
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            let stale = model.loading
            model.show(meetingID: fixture.meetingB, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(model.canvas == nil)
            await stale?.value
            #expect(await pollUntil { model.isLoaded })
            #expect(model.canvas == nil && model.meetingID == fixture.meetingB)
        }

        @Test
        func navigationLoadsOnlyThePageAndOpensClickedWebLinksInTheBrowser() throws {
            let page = try #require(ResourceLocator.application.url(forResource: "canvas-surface", withExtension: "html"))
            let web = try #require(URL(string: "https://example.com/doc"))
            func decision(_ url: URL?, main: Bool = true, click: Bool = true) -> CanvasWebSurface.NavigationDecision {
                CanvasWebSurface.decision(url: url, isMainFrame: main, isLinkClick: click)
            }
            #expect(decision(page, click: false) == .allow)
            #expect(decision(URL(string: "about:srcdoc"), main: false, click: false) == .allow)
            #expect(decision(web) == .openInBrowser(web))
            // A link inside an html block, a navigation nobody clicked, and other schemes do nothing.
            #expect(decision(web, main: false) == .cancel)
            #expect(decision(web, click: false) == .cancel)
            #expect(decision(URL(string: "mailto:a@example.com")) == .cancel)
            #expect(decision(URL(string: "file:///etc/hosts"), main: false) == .cancel)
            #expect(decision(URL(string: "about:blank")) == .cancel)
        }

        @Test(.timeLimit(.minutes(1)))
        func pageRebuildsOnlyChangedBlocksAndIsolatesHTML() async throws {
            let harness = Harness()
            defer { harness.stop() }
            var canvas = MeetingCanvas()
            try canvas.apply(MeetingCanvasTests.values([
                MeetingCanvasMCPTests.label("a"), MeetingCanvasMCPTests.label("b"),
                ["upsert": [
                    "id": "raw", "type": "html", "height": 80,
                    "html": "<p id=p>static</p><script>document.body.dataset.ran = '1'</script><img src='canvas-probe://load/x.png'>",
                ]],
            ]))
            harness.show(canvas)
            #expect(await harness.waitFor("document.querySelectorAll('#blocks > .block').length === 3"))
            _ = try await harness.webView.evaluateJavaScript("document.querySelector('[data-block-id=a]').dataset.kept = '1'; true")
            try canvas.apply(MeetingCanvasTests.values([["upsert": ["id": "b", "type": "label", "text": "changed"]], ["title": "T"]]))
            harness.show(canvas)
            #expect(await harness.waitFor("document.querySelector('[data-block-id=b]').textContent === 'changed'"))
            #expect(try await harness.evaluate("document.querySelector('[data-block-id=a]').dataset.kept") as? String == "1")
            #expect(try await harness.evaluate("document.getElementById('title').textContent") as? String == "T")

            #expect(await harness.waitFor("document.querySelector('iframe').contentDocument?.getElementById('p') != null"))
            #expect(try await harness.evaluate("document.querySelector('iframe').contentDocument.body.dataset.ran ?? 'no'") as? String == "no")
            #expect(harness.probe.requests.isEmpty)
        }

        @Test
        func savedListsRenderAsCardsWithoutChangingTheirStoredForm() async throws {
            let harness = Harness()
            defer { harness.stop() }
            let canvas = try MeetingCanvas(data: JSONSerialization.data(withJSONObject: [
                "apiVersion": "canvas/v1", "title": "Saved", "blocks": [
                    ["id": "legacy", "type": "list", "head": "Decisions", "ordered": true, "items": ["First", "Second"]],
                ],
            ]))
            harness.show(canvas)
            #expect(await harness.waitFor("document.querySelector('[data-block-id=legacy].card')?.textContent.includes('2. Second') === true"))
            #expect(canvas.blocks[0].objectValue?["ordered"]?.boolValue == true)
        }

        @Test
        func displacedLabelsRenderALeaderToTheirOwningArrow() async throws {
            let harness = Harness()
            defer { harness.stop() }
            let cards: [[String: Any]] = [1, 2, 4, 8].enumerated().map { index, row in
                ["type": "card", "id": "c\(index)", "col": 1, "row": row, "head": "Card"]
            }
            var canvas = MeetingCanvas()
            try canvas.apply(MeetingCanvasTests.values([["upsert": [
                "id": "diagram", "type": "frame", "items": cards + [
                    ["type": "arrow", "from": "c1", "to": "c2", "label": Array(repeating: "Tall", count: 8).joined(separator: "<br>")],
                    ["type": "arrow", "from": "c2", "to": "c3"],
                ],
            ]]]))
            harness.show(canvas)
            #expect(await harness.waitFor("document.querySelectorAll('.label-leader-anchor').length === 1"))
            #expect(try await harness.evaluate("""
            (() => {
              const leader = document.querySelector('.label-leader');
              const dot = document.querySelector('.label-leader-anchor');
              const own = document.querySelector('polyline.edge:not(.label-leader)').points;
              const cards = [...document.querySelectorAll('.stage > .card')];
              const visible = [...Array(leader.points.numberOfItems - 1).keys()].every(index => {
                const a = leader.points[index], b = leader.points[index + 1];
                return cards.every(card => Math.max(a.x, b.x) <= card.offsetLeft ||
                  Math.min(a.x, b.x) >= card.offsetLeft + card.offsetWidth ||
                  Math.max(a.y, b.y) <= card.offsetTop ||
                  Math.min(a.y, b.y) >= card.offsetTop + card.offsetHeight);
              });
              return visible && leader.style.strokeDasharray.length > 0 &&
                Number(dot.getAttribute('cx')) === (own[0].x + own[1].x) / 2 &&
                Number(dot.getAttribute('cy')) === (own[0].y + own[1].y) / 2;
            })()
            """) as? Bool == true)
        }

        @Test
        func twentyFourMonthSchedulesFitTheContentWidth() async throws {
            let harness = Harness()
            defer { harness.stop() }
            var canvas = MeetingCanvas()
            let months = (1 ... 24).map { "Month\($0)" }
            let row: [String: Any] = [
                "head": String(repeating: "Workstream", count: 8),
                "bars": [["from": 1, "to": 24, "text": "Delivery"]],
            ]
            try canvas.apply(MeetingCanvasTests.values([
                ["upsert": ["id": "plain", "type": "gantt", "cols": months, "rows": [row]]],
                ["upsert": [
                    "id": "notes",
                    "type": "gantt",
                    "cols": months,
                    "rows": [row.merging(["note": String(repeating: "Supplement", count: 10)]) { $1 }],
                ]],
            ]))
            harness.show(canvas)
            #expect(await harness.waitFor("document.querySelectorAll('.g-col').length === 48"))
            #expect(try await harness.evaluate("""
            [...document.querySelectorAll('.gantt')].every(block => {
              const bounds = block.getBoundingClientRect();
              return block.scrollWidth <= block.clientWidth && [...block.querySelectorAll('.g-col, .g-head, .g-note, .g-track')]
                .every(cell => cell.getBoundingClientRect().right <= bounds.right + 1 && cell.scrollWidth <= cell.clientWidth + 1);
            }) && document.documentElement.scrollWidth <= 960
            """) as? Bool == true)
        }

        @Test
        func numberBadgesUseAccentByDefaultAndPreserveExplicitTones() async throws {
            let harness = Harness()
            defer { harness.stop() }
            var canvas = MeetingCanvas()
            try canvas.apply(MeetingCanvasTests.values([
                ["upsert": ["id": "list", "type": "list", "items": ["Automatic", ["num": "A", "text": "Explicit"]]]],
                ["upsert": ["id": "num", "type": "num", "n": 1]],
                ["upsert": ["id": "card", "type": "card", "num": 1, "head": "Default"]],
                ["upsert": ["id": "toned-list", "type": "list", "tone": "positive", "items": ["Toned"]]],
                ["upsert": ["id": "toned-num", "type": "num", "tone": "positive", "n": 2]],
                ["upsert": ["id": "toned-card", "type": "card", "tone": "positive", "num": 2, "head": "Toned"]],
            ]))
            harness.show(canvas)
            #expect(await harness.waitFor("document.querySelectorAll('.mark.num').length === 7"))
            for scheme in ["light", "dark"] {
                let correct = try await harness.evaluate("""
                (() => {
                  document.documentElement.style.colorScheme = '\(scheme)';
                  const probe = document.createElement('span');
                  document.body.append(probe);
                  probe.style.backgroundColor = '-apple-system-control-accent';
                  const accent = getComputedStyle(probe).backgroundColor;
                  probe.style.backgroundColor = '-apple-system-green';
                  const positive = getComputedStyle(probe).backgroundColor;
                  probe.remove();
                  return [...document.querySelectorAll('.mark.num')].every(mark => {
                    const style = getComputedStyle(mark);
                    const expected = mark.closest('.tone-positive') ? positive : accent;
                    return style.backgroundColor === expected && style.color === 'rgb(255, 255, 255)';
                  });
                })()
                """)
                #expect(correct as? Bool == true, "Numeric badge colors in \(scheme) appearance")
            }
        }

        @Test
        func standaloneWindowHasASixteenByNineCanvasViewport() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            _ = try MeetingCanvasMCPTests.update(fixture.server(), fixture.meetingA, [MeetingCanvasMCPTests.label("a")])
            // AppKit shrinks a titled window to the screen, and a CI runner's display is narrower than the Canvas.
            final class UnconstrainedWindow: NSWindow {
                override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect { frameRect }
            }
            let window = UnconstrainedWindow(
                contentRect: NSRect(origin: .zero, size: MeetingCanvasWindowView.defaultSize),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: MeetingCanvasWindowView(
                meetingID: fixture.meetingA,
                store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue)
            )
            .dahliaSimpleWindowStyle())
            window.contentView = hosting
            window.setContentSize(MeetingCanvasWindowView.defaultSize)
            window.makeKeyAndOrderFront(nil)
            defer {
                window.orderOut(nil)
                window.contentView = nil
                window.close()
            }
            func webView(in view: NSView) -> WKWebView? {
                if let web = view as? WKWebView { return web }
                return view.subviews.lazy.compactMap { webView(in: $0) }.first
            }
            #expect(await pollUntil {
                hosting.layoutSubtreeIfNeeded()
                return webView(in: hosting)?.frame.size == NSSize(width: 1440, height: 810)
            })
            let web = try #require(webView(in: hosting))
            #expect(web.pageZoom == 1.5)
        }

        @Test
        func standaloneWindowFitsSmallScreensWithoutChangingTheViewportRatio() {
            #expect(MeetingCanvasWindowView.initialSize(in: CGSize(width: 1728, height: 1084)) == MeetingCanvasWindowView.defaultSize)
            #expect(MeetingCanvasWindowView.defaultSize.width == 1440)
            for visible in [CGSize(width: 1280, height: 800), CGSize(width: 1440, height: 800)] {
                let size = MeetingCanvasWindowView.initialSize(in: visible)
                let viewportHeight = size.height - DahliaDesign.windowHeaderHeight - 1
                #expect(size.width <= visible.width)
                #expect(size.height <= visible.height)
                #expect(abs(size.width / viewportHeight - 16 / 9) < 0.000001)
                #expect(CanvasWebSurface.zoom(forWidth: size.width) < CanvasWebSurface.maximumZoom)
            }
            #expect(MeetingCanvasWindowView.initialSize(in: CGSize(width: 1280, height: 800)).width == 1280)
            #expect(MeetingCanvasWindowView.initialSize(in: CGSize(width: 1440, height: 800)).height == 800)
        }

        @Test
        func pageStaysNineSixtyWideAndZoomsToTheView() async throws {
            #expect(CanvasWebSurface.zoom(forWidth: 960) == 1)
            #expect(CanvasWebSurface.zoom(forWidth: 900) == 0.9375)
            #expect(CanvasWebSurface.zoom(forWidth: 600) == 0.625)
            #expect(CanvasWebSurface.zoom(forWidth: 420) == 0.4375)
            #expect(CanvasWebSurface.zoom(forWidth: 2400) == 1.5)

            let harness = Harness()
            defer { harness.stop() }
            var canvas = MeetingCanvas()
            try canvas.apply(MeetingCanvasTests.values([MeetingCanvasMCPTests.label("a")]))
            harness.show(canvas)
            #expect(await harness.waitFor("document.querySelectorAll('#blocks > .block').length === 1"))
            // Even a narrow meeting column fits the complete fixed-width page without horizontal scrolling.
            #expect(harness.webView.pageZoom == 0.625)
            #expect(try await harness.evaluate("document.querySelector('main').offsetWidth") as? Int == 960)
            #expect(await harness.waitFor("window.innerWidth === 960 && document.documentElement.scrollWidth <= 960"))
            harness.window.setContentSize(NSSize(width: 420, height: 400))
            #expect(harness.webView.pageZoom == 0.4375)
            #expect(await harness.waitFor("window.innerWidth === 960 && document.documentElement.scrollWidth <= 960"))
            harness.window.setContentSize(NSSize(width: 900, height: 400))
            #expect(harness.webView.pageZoom == 0.9375)
            #expect(await harness.waitFor("window.innerWidth === 960 && document.documentElement.scrollWidth <= 960"))
            harness.window.setContentSize(NSSize(width: CanvasWebSurface.pageWidth, height: 640))
            #expect(harness.webView.pageZoom == 1)
            #expect(await harness.waitFor("window.innerWidth === 960 && document.documentElement.scrollWidth <= 960"))
        }

        @Test
        func zeroBarsHaveZeroExtentAndFrameImagesRelayoutAfterDecoding() async throws {
            let harness = Harness()
            defer { harness.stop() }
            var canvas = MeetingCanvas()
            let image = "data:image/svg+xml," + "<svg xmlns='http://www.w3.org/2000/svg' width='100' height='120'><rect width='100' height='120'/></svg>"
                .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
            try canvas.apply(MeetingCanvasTests.values([
                ["upsert": ["id": "zero", "type": "bars", "items": [["A", 0], ["B", 0]], "horizontal": true, "ticks": true]],
                ["upsert": ["id": "zero-max", "type": "bars", "items": [["A", 0]], "max": 0]],
                ["upsert": ["id": "image-frame", "type": "frame", "items": [
                    ["type": "image", "id": "pic", "src": image, "col": 1, "row": 1],
                    ["type": "card", "id": "next", "head": "Next", "col": 1, "row": 2],
                    ["type": "arrow", "from": "pic", "to": "next"],
                ]]],
            ]))
            harness.show(canvas)
            #expect(await harness.waitFor("document.querySelectorAll('.bar').length === 3"))
            #expect(try await harness
                .evaluate("[...document.querySelectorAll('.horizontal .bar')].every(b => b.style.width === '0%')") as? Bool == true)
            #expect(try await harness.evaluate("document.querySelector('.vertical .bar').style.height") as? String == "0%")
            #expect(try await harness.evaluate("document.querySelector('.axis span').style.left") as? String == "0%")
            let placed = await harness.waitFor("""
            (() => {
              const image = document.querySelector('.frame img');
              const next = document.querySelector('.frame .card');
              return image?.complete && image.naturalHeight > 0 && next.getBoundingClientRect().top >= image.getBoundingClientRect().bottom;
            })()
            """)
            let dimensions = try await harness.evaluate("""
            JSON.stringify([...document.querySelectorAll('.frame img, .frame .image, .frame .card')].map(n =>
              ({tag:n.tagName, cls:n.className, natural:n.naturalHeight, top:n.getBoundingClientRect().top, bottom:n.getBoundingClientRect().bottom})))
            """)
            #expect(placed, "\(String(describing: dimensions))")
        }

        @MainActor private final class Probe: NSObject, WKURLSchemeHandler {
            private(set) var requests: [URL] = []
            func webView(_: WKWebView, start task: any WKURLSchemeTask) {
                if let url = task.request.url { requests.append(url) }
                task.didFailWithError(URLError(.cancelled))
            }

            func webView(_: WKWebView, stop _: any WKURLSchemeTask) {}
        }

        @MainActor private final class Harness {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            let webView: WKWebView
            let probe = Probe()
            let coordinator = CanvasWebSurface(resources: .application, contentID: UUID(), canvas: MeetingCanvas()).makeCoordinator()
            let meetingID = UUID()

            init() {
                window.isReleasedWhenClosed = false
                let configuration = WKWebViewConfiguration()
                configuration.userContentController.add(coordinator, name: "canvas")
                // Any load the html block attempts would reach this handler; the page's policy must stop it first.
                configuration.setURLSchemeHandler(probe, forURLScheme: "canvas-probe")
                webView = CanvasWebSurface.WebView(frame: window.contentLayoutRect, configuration: configuration)
                webView.navigationDelegate = coordinator
                window.contentView = webView
                coordinator.host.view = webView
                coordinator.load()
            }

            func show(_ canvas: MeetingCanvas) {
                coordinator.parent = CanvasWebSurface(resources: .application, contentID: meetingID, canvas: canvas)
                coordinator.send()
            }

            func evaluate(_ script: String) async throws -> Any? {
                try await webView.evaluateJavaScript(script)
            }

            func waitFor(_ script: String) async -> Bool {
                await pollUntil { await (try? self.evaluate(script)) as? Bool == true }
            }

            func stop() {
                webView.configuration.userContentController.removeScriptMessageHandler(forName: "canvas")
                webView.stopLoading()
                window.contentView = nil
                window.close()
            }
        }
    }
#endif

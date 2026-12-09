import Foundation

/// The `canvas/v1` components and their validation.
///
/// Component types, keys, and meanings follow desk-tools `slides/v1`, so what an agent writes for slides carries over.
/// The Canvas decides sizes and positions itself and has no theme, so the slides keys for those (`size`, `w`, `x`,
/// `gap`, `fill`, `color`, …) are refused with what to write instead: grid cells on a `frame`, and `tone` for color.
extension MeetingCanvas {
    /// The value a key takes.
    enum Kind: Sendable {
        case text, flag, mark, image
        /// `lucide:<name>`, one of the bundled Lucide icons.
        case icon
        /// Checked by the component's own rules.
        case nested
        case count(ClosedRange<Int>)
        /// A number of 0 or more.
        case amount
        case choice([String])
        /// Numbers counted from 1: lines, bars, or columns.
        case counts
        /// Positive numbers, such as column width ratios.
        case ratios
        case choices([String])
    }

    typealias Keys = [String: Kind]

    public static let sides = ["top", "right", "bottom", "left"]
    public static let routes = ["straight", "bent"]
    public static let ganttStatuses = ["plan", "tbd", "done", "hot"]
    /// Grid and count limits of a `frame`: columns, rows, and items (components, boxes, and arrows).
    public static let frameLimits = (columns: 6, rows: 12, items: 160)
    public static var types: [String] { components.keys.sorted() }
    /// The Lucide icon names the Canvas page bundles, generated with its icon data by `pnpm documents:build`.
    public static let iconNames: Set<String> = {
        guard let url = Bundle.dahliaFoundation.url(forResource: "CanvasIcons", withExtension: "json"),
              let names = try? JSONDecoder().decode([String].self, from: Data(contentsOf: url)) else {
            preconditionFailure("Missing Canvas icon names")
        }
        return Set(names)
    }()

    static let tone: Kind = .choice(tones)
    static let align: Kind = .choice(["left", "center", "right"])
    static let valign: Kind = .choice(["top", "middle", "bottom"])
    static let shape: Kind = .choice(["ellipse", "round_rectangle"])
    static let markSize: Kind = .choice(["xsmall", "small", "medium", "large"])

    /// Keys each component requires and accepts besides `type` and `id` (and the grid cell on a `frame`'s items).
    static let components: [String: (required: Keys, optional: Keys)] = [
        "text": (["text": .text], ["tone": tone, "bold": .flag, "mono": .flag, "align": align, "valign": valign]),
        "label": (["text": .text], ["tone": tone, "bold": .flag, "mono": .flag, "align": align]),
        "card": ([:], [
            "head": .text, "text": .text, "items": .nested, "tone": tone, "num": .mark, "image": .image, "icon": .icon, "shape": shape,
            "align": .choice(["left", "center"]), "valign": .choice(["top", "middle"]), "corner": .choice(["round", "square", "pill"]),
        ]),
        "list": (["items": .nested], [
            "tone": tone, "icon": .icon, "start": .count(1 ... 999), "digits": .count(1 ... 3), "size": markSize, "shape": shape,
        ]),
        "stat": (["value": .text], ["unit": .text, "label": .text, "sub": .text, "tone": tone, "align": .choice(["left", "center"])]),
        "table": (["rows": .nested], [
            "header": .nested, "widths": .ratios, "first_col": .flag, "zebra": .flag, "align": .choices(["left", "center", "right"]),
            "valign": valign, "borders": .choice(["rows", "grid", "none"]), "mono_cols": .counts,
        ]),
        "code": (["text": .text], ["title": .text, "hot": .counts]),
        "image": (["src": .image], ["alt": .text]),
        "num": (["n": .mark], ["size": markSize, "shape": shape, "tone": tone]),
        "icon": (["name": .icon], ["tone": tone]),
        "row": (["items": .nested], ["arrows": .flag, "widths": .ratios]),
        "stack": (["items": .nested], [:]),
        "grid": (["items": .nested], ["cols": .count(1 ... 4)]),
        "frame": (["items": .nested], [:]),
        "box": ([:], ["head": .text, "tone": tone, "dash": .flag]),
        "arrow": (["from": .text, "to": .text], ["label": .text, "tone": tone, "dash": .flag, "head": .flag, "route": .choice(routes)]),
        "gantt": (["cols": .nested, "rows": .nested], ["today": .amount]),
        "bars": (["items": .nested], [
            "unit": .text, "label": .text, "max": .amount, "ticks": .flag, "horizontal": .flag, "hot": .counts, "tentative": .nested,
            "line": .nested, "threshold": .nested, "series": .nested, "stack": .flag,
        ]),
        "html": (["html": .text], ["height": .count(40 ... 1200)]),
    ]

    static let leaves: Set = ["text", "label", "card", "list", "stat", "table", "code", "image", "num", "icon", "bars"]
    /// What each container holds. A top-level block may be any component except `box` and `arrow`.
    static let children: [String: Set<String>] = [
        "row": leaves.union(["stack"]), "grid": leaves.union(["stack"]), "stack": leaves, "frame": leaves.union(["box", "arrow"]),
    ]
    static let itemLimits = ["row": 6, "grid": 24, "stack": 12, "frame": frameLimits.items]
    static let placement: Keys = [
        "col": .count(1 ... frameLimits.columns), "row": .count(1 ... frameLimits.rows),
        "colspan": .count(1 ... frameLimits.columns), "rowspan": .count(1 ... frameLimits.rows),
    ]

    /// slides/v1 keys the Canvas does not take, with what to write instead.
    static func slidesOnly(_ key: String) -> String? {
        switch key {
        case "fill", "color", "line": "colors are tone on the Canvas"
        case "x", "y", "w", "h": "place frame items with col, row, colspan, and rowspan"
        case "raw": "the Canvas has no raw"
        case "size", "head_size", "gap", "pad", "spacing", "para_gap", "radius", "weight", "step", "row_h", "fills", "label_side",
             "offset", "depth":
            "the Canvas decides sizes and positions itself"
        default: nil
        }
    }

    static func isID(_ value: JSONValue?) -> Bool {
        guard let id = value?.stringValue else { return false }
        return (1 ... 64).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private static func number(_ value: JSONValue?) -> Double? {
        guard case let .number(number)? = value, number.isFinite else { return nil }
        return number
    }

    private static func check(_ value: JSONValue, _ kind: Kind, _ key: String, _ fail: (String) -> MeetingCanvasError) throws {
        switch kind {
        case .nested:
            return
        case .text:
            guard value.stringValue != nil else { throw fail("\(key) must be a string") }
        case .flag:
            guard value.boolValue != nil else { throw fail("\(key) must be a boolean") }
        case let .count(range):
            guard let count = value.intValue, range.contains(count) else {
                throw fail("\(key) must be an integer from \(range.lowerBound) to \(range.upperBound)")
            }
        case .amount:
            guard (number(value) ?? -1) >= 0 else { throw fail("\(key) must be a number of 0 or more") }
        case let .choice(values):
            guard let choice = value.stringValue, values.contains(choice) else {
                throw fail("\(key) must be one of \(values.joined(separator: ", "))")
            }
        case let .choices(values):
            guard let list = value.arrayValue, !list.isEmpty, list.allSatisfy({ $0.stringValue.map(values.contains) ?? false }) else {
                throw fail("\(key) must be an array of \(values.joined(separator: ", "))")
            }
        case .mark:
            guard value.intValue.map({ (0 ... 999).contains($0) }) ?? value.stringValue.map({ (1 ... 3).contains($0.count) }) ?? false else {
                throw fail("\(key) must be an integer from 0 to 999 or a string of up to 3 characters")
            }
        case .icon:
            guard let icon = value.stringValue, icon.hasPrefix("lucide:") else {
                throw fail("\(key) must be lucide:<name>; the Canvas bundles Lucide icons only (lucide.dev/icons)")
            }
            guard iconNames.contains(String(icon.dropFirst("lucide:".count))) else {
                throw fail("\(key): Lucide has no icon named \"\(icon.dropFirst("lucide:".count))\"")
            }
        case .image:
            guard value.stringValue?.hasPrefix("data:image/") == true else {
                throw fail("\(key) must be a data:image/ URL; the Canvas loads nothing from the network")
            }
        case .counts:
            guard let list = value.arrayValue, list.allSatisfy({ ($0.intValue ?? 0) >= 1 }) else {
                throw fail("\(key) must be an array of numbers counted from 1")
            }
        case .ratios:
            guard let list = value.arrayValue, !list.isEmpty, list.allSatisfy({ (number($0) ?? 0) > 0 }) else {
                throw fail("\(key) must be an array of numbers greater than 0")
            }
        }
    }

    /// Checks an object's keys against required and optional kinds. Returns the object for the caller's own rules.
    @discardableResult
    private static func checkKeys(
        _ value: JSONValue, at path: String, required: Keys, optional: Keys, _ fail: (String) -> MeetingCanvasError
    ) throws -> [String: JSONValue] {
        guard let object = value.objectValue else { throw fail("\(path) must be an object") }
        let prefix = path.isEmpty ? "" : "\(path): "
        if let key = Set(object.keys).subtracting(required.keys).subtracting(optional.keys).min() {
            throw fail(prefix + "unknown key \"\(key)\"" + (slidesOnly(key).map { "; \($0)" } ?? ""))
        }
        if let key = required.keys.sorted().first(where: { object[$0] == nil }) { throw fail(prefix + "missing \"\(key)\"") }
        for (key, value) in object.sorted(by: { $0.key < $1.key }) {
            try check(value, required[key] ?? optional[key]!, path.isEmpty ? key : "\(path).\(key)", fail)
        }
        return object
    }

    // swiftlint:disable cyclomatic_complexity
    /// Validates one component at `path`. `container` is the type holding it, or nil for a top-level block.
    static func validate(_ block: JSONValue, at path: String, in container: String? = nil) throws {
        guard let object = block.objectValue else { throw MeetingCanvasError("\(path): must be an object") }
        guard let type = object["type"]?.stringValue, let spec = components[type] else {
            throw MeetingCanvasError("\(path): type must be one of \(types.joined(separator: ", "))")
        }
        func fail(_ message: String) -> MeetingCanvasError { MeetingCanvasError("\(path) (\(type)): \(message)") }
        if let container, let allowed = children[container], !allowed.contains(type) {
            throw fail("a \(container) holds only \(allowed.sorted().joined(separator: ", "))")
        }
        if container == nil, type == "box" || type == "arrow" { throw fail("box and arrow go only in the items of a frame") }
        let placed = container == "frame" && type != "arrow"
        var optional = spec.optional.merging(["type": .text, "id": .text]) { $1 }
        if placed { optional.merge(placement) { $1 } }
        try checkKeys(
            block,
            at: "",
            required: spec.required.merging(placed ? ["col": placement["col"]!, "row": placement["row"]!] : [:]) { $1 },
            optional: optional,
            fail
        )
        if container == nil || object["id"] != nil {
            guard isID(object["id"]) else { throw fail("id must be 1 to 64 letters, digits, - or _") }
        }
        switch type {
        case "card":
            guard object["head"] != nil || object["text"] != nil || object["items"] != nil else { throw fail("needs head, text, or items") }
            guard ["num", "image", "icon"].count(where: { object[$0] != nil }) <= 1 else { throw fail("takes one mark: num, icon, or image") }
            if let items = object["items"] {
                guard let pairs = items.arrayValue, !pairs.isEmpty,
                      pairs.allSatisfy({ $0.arrayValue.map { $0.count == 2 && $0.allSatisfy { $0.stringValue != nil } } ?? false }) else {
                    throw fail(#"items must be [["heading", "description"], …]"#)
                }
            }
        case "list":
            try validateList(object, fail)
        case "table":
            try validateTable(object, fail)
        case "code":
            let lines = (object["text"]?.stringValue ?? "").split(separator: "\n", omittingEmptySubsequences: false).count
            if let hot = object["hot"]?.arrayValue, let line = hot.compactMap(\.intValue).first(where: { $0 > lines }) {
                throw fail("hot has line \(line), but the code has \(lines) lines")
            }
        case "row", "grid", "stack", "frame":
            let maximum = itemLimits[type]!
            guard let items = object["items"]?.arrayValue, (1 ... maximum).contains(items.count) else {
                throw fail("items must be an array of 1 to \(maximum) components")
            }
            for (index, item) in items.enumerated() {
                try validate(item, at: "\(path).items[\(index)]", in: type)
            }
            if type == "frame" { try validateFrame(items, at: path) }
        case "gantt":
            try validateGantt(object, fail)
        case "bars":
            try validateBars(object, fail)
        default:
            break
        }
        if container == nil, let duplicate = Dictionary(grouping: nestedIDs(object["items"]), by: { $0 }).first(where: { $0.value.count > 1 })?.key {
            throw fail("ids inside a block must be unique; \"\(duplicate)\" repeats")
        }
    }

    // swiftlint:enable cyclomatic_complexity

    private static func nestedIDs(_ items: JSONValue?) -> [String] {
        (items?.arrayValue ?? []).compactMap(\.objectValue).flatMap { item in
            (item["id"]?.stringValue.map { [$0] } ?? []) + nestedIDs(item["items"])
        }
    }

    /// Items are text, or `{head, text}` with at most one mark; items without one are numbered from `start`.
    private static func validateList(_ object: [String: JSONValue], _ fail: (String) -> MeetingCanvasError) throws {
        guard let items = object["items"]?.arrayValue, !items.isEmpty else {
            throw fail("items must be a non-empty array")
        }
        for (index, item) in items.enumerated() where item.stringValue == nil {
            let path = "items[\(index)]"
            let entry = try checkKeys(
                item, at: path, required: [:], optional: ["text": .text, "head": .text, "num": .mark, "image": .image, "icon": .icon], fail
            )
            guard entry["text"] != nil || entry["head"] != nil else { throw fail("\(path): needs text or head") }
            guard ["num", "image", "icon"].count(where: { entry[$0] != nil }) <= 1 else {
                throw fail("\(path): takes one mark: num, icon, or image")
            }
        }
    }

    // swiftlint:disable cyclomatic_complexity
    /// Cells are text or `{text, colspan, rowspan, tone, align, valign}`, merged as in HTML tables: a row skips the
    /// columns a `rowspan` above covers, and every row has as many columns as the first.
    private static func validateTable(
        _ object: [String: JSONValue],
        _ fail: (String) -> MeetingCanvasError
    ) throws {
        guard let rows = object["rows"]?.arrayValue, !rows.isEmpty else {
            throw fail("rows must be a non-empty array")
        }
        let cellKeys: Keys = ["colspan": .count(1 ... 50), "rowspan": .count(1 ... 100), "tone": tone, "align": align, "valign": valign]
        var covered: [Int: Set<Int>] = [:]
        var columns = 0
        for (rowIndex, row) in rows.enumerated() {
            guard let cells = row.arrayValue else { throw fail("rows[\(rowIndex)] must be an array of cells") }
            var column = 0
            for (cellIndex, cell) in cells.enumerated() {
                var span = (cols: 1, rows: 1)
                if cell.stringValue == nil {
                    let path = "rows[\(rowIndex)][\(cellIndex)]"
                    guard cell.objectValue != nil else { throw fail(#"\#(path) must be a string or {"text": …}"#) }
                    let entry = try checkKeys(cell, at: path, required: ["text": .text], optional: cellKeys, fail)
                    span = (entry["colspan"]?.intValue ?? 1, entry["rowspan"]?.intValue ?? 1)
                }
                while covered[rowIndex, default: []].contains(column) {
                    column += 1
                }
                guard covered[rowIndex, default: []].isDisjoint(with: column ..< column + span.cols) else {
                    throw fail("rows[\(rowIndex)][\(cellIndex)]: colspan overlaps a rowspan above")
                }
                for down in 1 ..< span.rows {
                    covered[rowIndex + down, default: []].formUnion(column ..< column + span.cols)
                }
                column += span.cols
            }
            while covered[rowIndex, default: []].contains(column) {
                column += 1
            }
            if rowIndex == 0 { columns = column }
            guard columns > 0, column == columns else {
                throw fail(
                    "rows[\(rowIndex)] has \(column) columns, but rows[0] has \(columns); count colspan, and skip the cells a rowspan above covers"
                )
            }
        }
        guard covered.keys.allSatisfy({ $0 < rows.count }) else { throw fail("a rowspan runs past the last row") }
        if let header = object["header"], header.boolValue == nil {
            guard let count = header.intValue, (0 ... rows.count).contains(count) else {
                throw fail("header must be a boolean or the number of heading rows, 0 to \(rows.count)")
            }
        }
        for key in ["widths", "align"] {
            if let count = object[key]?.arrayValue?.count, count != columns {
                throw fail("\(key) has \(count) entries, but the table has \(columns) columns")
            }
        }
        if let column = object["mono_cols"]?.arrayValue?.compactMap(\.intValue).first(where: { $0 > columns }) {
            throw fail("mono_cols has column \(column), but the table has \(columns) columns")
        }
    }

    // swiftlint:enable cyclomatic_complexity

    /// Column n runs from position n to n + 1: bars give columns (`from` to `to`, both included), and `today` and the
    /// milestones' `at` give positions.
    private static func validateGantt(_ object: [String: JSONValue], _ fail: (String) -> MeetingCanvasError) throws {
        guard let cols = object["cols"]?.arrayValue, (1 ... 24).contains(cols.count), cols.allSatisfy({ $0.stringValue != nil }) else {
            throw fail("cols must be an array of 1 to 24 column names")
        }
        guard let rows = object["rows"]?.arrayValue, (1 ... 50).contains(rows.count) else {
            throw fail("rows must be an array of 1 to 50 rows")
        }
        let columns = cols.count, positions = 1.0 ... Double(columns + 1)
        for (rowIndex, row) in rows.enumerated() {
            let path = "rows[\(rowIndex)]"
            let entry = try checkKeys(row, at: path, required: ["head": .text], optional: ["bars": .nested, "marks": .nested, "note": .text], fail)
            for key in ["bars", "marks"] where entry[key] != nil {
                guard let list = entry[key]?.arrayValue, list.count <= 20 else { throw fail("\(path).\(key) must be an array of up to 20 objects") }
                for (index, item) in list.enumerated() {
                    let at = "\(path).\(key)[\(index)]"
                    if key == "bars" {
                        let bar = try checkKeys(
                            item,
                            at: at,
                            required: ["from": .count(1 ... columns), "to": .count(1 ... columns)],
                            optional: ["text": .text, "status": .choice(ganttStatuses)],
                            fail
                        )
                        guard (bar["from"]?.intValue ?? 0) <= (bar["to"]?.intValue ?? 0) else { throw fail("\(at): from must not be after to") }
                    } else {
                        let mark = try checkKeys(item, at: at, required: ["at": .amount, "text": .text], optional: [:], fail)
                        guard positions.contains(number(mark["at"]) ?? 0) else {
                            throw fail("\(at).at must be a position from 1 to \(columns + 1)")
                        }
                    }
                }
            }
        }
        if let today = object["today"], !positions.contains(number(today) ?? 0) {
            throw fail("today must be a position from 1 to \(columns + 1)")
        }
    }

    // swiftlint:disable cyclomatic_complexity
    private static func validateBars(
        _ object: [String: JSONValue],
        _ fail: (String) -> MeetingCanvasError
    ) throws {
        var series = 0
        if let names = object["series"] {
            guard let list = names.arrayValue, (2 ... 4).contains(list.count), list.allSatisfy({ $0.stringValue != nil }) else {
                throw fail("series must be an array of 2 to 4 names; for one series, leave it out and give each item one number")
            }
            series = list.count
            if let key = ["hot", "line", "horizontal"].first(where: { object[$0] != nil }) { throw fail("\(key) cannot be written with series") }
        } else if object["stack"] != nil {
            throw fail("stack needs series")
        }
        guard let items = object["items"]?.arrayValue, (1 ... 30).contains(items.count) else {
            throw fail("items must be an array of 1 to 30 bars")
        }
        var largest = 0.0
        for (index, item) in items.enumerated() {
            let pair = item.arrayValue ?? []
            let values = series > 0 ? (pair.count == 2 ? pair[1].arrayValue ?? [] : []).map(number) : [pair.count == 2 ? number(pair[1]) : nil]
            guard pair.count == 2, pair[0].stringValue != nil, values.count == max(series, 1),
                  values.allSatisfy({ ($0 ?? -1) >= 0 && $0! <= 1e15 }) else {
                throw fail(series > 0 ? "items[\(index)] must be [name, [\(series) numbers of 0 or more]]" :
                    "items[\(index)] must be [name, number of 0 or more]")
            }
            let numbers = values.compactMap(\.self)
            largest = max(largest, object["stack"]?.boolValue == true ? numbers.reduce(0, +) : numbers.max() ?? 0)
        }
        let bars = items.count
        if let hot = object["hot"]?.arrayValue?.compactMap(\.intValue) {
            guard hot.count <= 1 else { throw fail("hot marks one bar") }
            if let bar = hot.first(where: { $0 > bars }) { throw fail("hot has bar \(bar), but there are \(bars) bars") }
        }
        if let line = object["line"] {
            guard object["horizontal"]?.boolValue != true else { throw fail("line goes only on vertical bars") }
            let entry = try checkKeys(line, at: "line", required: ["values": .nested], optional: ["unit": .text, "label": .text], fail)
            guard let values = entry["values"]?.arrayValue, values.count == bars, values.allSatisfy({ (number($0) ?? -1) >= 0 }) else {
                throw fail("line.values must be \(bars) numbers of 0 or more, one per bar in the order of items")
            }
        }
        if let threshold = object["threshold"] {
            let entry = try checkKeys(threshold, at: "threshold", required: ["value": .amount], optional: ["label": .text], fail)
            largest = max(largest, number(entry["value"]) ?? 0)
        }
        if let tentative = object["tentative"] {
            let marks = tentative.arrayValue ?? []
            let valid = marks.allSatisfy { mark in
                if let bar = mark.intValue { return (1 ... bars).contains(bar) }
                guard series > 0, let pair = mark.arrayValue, pair.count == 2,
                      let bar = pair[0].intValue, let part = pair[1].intValue else { return false }
                return (1 ... bars).contains(bar) && (1 ... series).contains(part)
            }
            guard tentative.arrayValue != nil, valid else {
                throw fail(series > 0 ? "tentative must list bar numbers, or [bar, series] pairs, counted from 1" :
                    "tentative must list bar numbers counted from 1")
            }
            let hot = Set(object["hot"]?.arrayValue?.compactMap(\.intValue) ?? [])
            if let bar = marks.compactMap(\.intValue).first(where: hot.contains) { throw fail("bar \(bar) cannot be both hot and tentative") }
        }
        if let limit = number(object["max"]), largest > limit {
            // Decimal sums can exceed their limit by a few rounding ulps, one for each series added.
            let tolerance = object["stack"]?.boolValue == true ? max(largest.ulp, limit.ulp) * Double(series) : 0
            if largest - limit > tolerance {
                throw fail("max is \(limit), but a bar, stacked total, or threshold reaches \(largest)")
            }
        }
    }

    // swiftlint:enable cyclomatic_complexity

    // swiftlint:disable cyclomatic_complexity
    /// Items other than arrows sit on grid cells without sharing one; boxes nest or stay apart, so the renderer can
    /// stack their padding; arrows join the ids of other items in the frame, with a side on both ends or neither.
    /// Runs after each item validated, so types and keys are known to be right.
    static func validateFrame(_ items: [JSONValue], at path: String) throws {
        struct Area {
            let col, row, endCol, endRow: Int
            func contains(_ other: Self) -> Bool {
                col <= other.col && other.endCol <= endCol && row <= other.row && other.endRow <= endRow
            }

            func overlaps(_ other: Self) -> Bool {
                col <= other.endCol && other.col <= endCol && row <= other.endRow && other.row <= endRow
            }
        }
        var cells: [(index: Int, area: Area)] = [], boxes: [(index: Int, area: Area)] = [], ids: Set<String> = []
        let objects = items.compactMap(\.objectValue)
        for (index, item) in objects.enumerated() where item["type"]?.stringValue != "arrow" {
            let type = item["type"]?.stringValue ?? ""
            func fail(_ message: String) -> MeetingCanvasError { MeetingCanvasError("\(path).items[\(index)] (\(type)): \(message)") }
            let col = item["col"]?.intValue ?? 1, row = item["row"]?.intValue ?? 1
            let endCol = col + (item["colspan"]?.intValue ?? 1) - 1, endRow = row + (item["rowspan"]?.intValue ?? 1) - 1
            let area = Area(col: col, row: row, endCol: endCol, endRow: endRow)
            guard area.endCol <= frameLimits.columns, area.endRow <= frameLimits.rows else {
                throw fail("must end within \(frameLimits.columns) columns and \(frameLimits.rows) rows")
            }
            if type == "box" {
                if let other = boxes.first(where: { $0.area.overlaps(area) && !$0.area.contains(area) && !area.contains($0.area) }) {
                    throw fail("partly overlaps items[\(other.index)]; boxes must nest or stay apart")
                }
                if let cell = cells.first(where: { $0.area.overlaps(area) && !area.contains($0.area) }) {
                    throw fail("covers part of items[\(cell.index)]; an item is wholly inside or outside a box")
                }
                boxes.append((index, area))
            } else {
                if let other = cells.first(where: { $0.area.overlaps(area) }) { throw fail("shares a cell with items[\(other.index)]") }
                if let box = boxes.first(where: { $0.area.overlaps(area) && !$0.area.contains(area) }) {
                    throw fail("is partly covered by items[\(box.index)]; an item is wholly inside or outside a box")
                }
                cells.append((index, area))
            }
            if let id = item["id"]?.stringValue { ids.insert(id) }
        }
        for (index, item) in objects.enumerated() where item["type"]?.stringValue == "arrow" {
            func fail(_ message: String) -> MeetingCanvasError { MeetingCanvasError("\(path).items[\(index)] (arrow): \(message)") }
            let ends = try ["from", "to"].map { key in
                let parts = (item[key]?.stringValue ?? "").split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                guard let id = parts.first, ids.contains(id), parts.count == 1 || sides.contains(parts[1]) else {
                    throw fail("\(key) must be the id of another item in this frame, optionally with .\(sides.joined(separator: ", ."))")
                }
                return (id: id, sided: parts.count == 2)
            }
            guard ends[0].id != ends[1].id else { throw fail("from and to must be different items") }
            guard ends[0].sided == ends[1].sided else { throw fail("write a side on both ends or on neither") }
            guard !(ends[0].sided && item["route"] != nil) else { throw fail("route cannot be written with sides") }
        }
    }
    // swiftlint:enable cyclomatic_complexity
}

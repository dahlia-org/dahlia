import CoreGraphics
import Foundation

enum ScreenshotSharedContentRegionDetector {
    private static let width = 320
    private static let height = 180

    struct Detection: Sendable {
        let candidate: CGRect?
        let pixels: [UInt8]
        var dock: CGRect?

        func wouldClipContent(_ region: CGRect, imageSize: CGSize) -> Bool {
            guard pixels.count == width * height else { return false }
            let scaleX = CGFloat(width) / imageSize.width
            let scaleY = CGFloat(height) / imageSize.height
            let left = (region.minX * scaleX).rounded()
            let top = (region.minY * scaleY).rounded()
            let rect = CGRect(
                x: left, y: top,
                width: (region.maxX * scaleX).rounded() - left,
                height: (region.maxY * scaleY).rounded() - top
            )
            return joinsParticipantPanes(rect, pixels: pixels) || hasSlideContentOutside(rect, pixels: pixels, dock: dock)
        }
    }

    @concurrent
    static func analyze(_ image: CGImage) async -> Detection? {
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        // Downsample before color conversion so the conversion only touches the model input.
        guard let thumbnail = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        thumbnail.interpolationQuality = .none
        thumbnail.draw(image, in: bounds)
        guard let sample = thumbnail.makeImage(), let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: 0
        ) else { return nil }
        guard let data = context.data else { return nil }
        context.interpolationQuality = .none
        context.draw(sample, in: bounds)
        let scaleX = Double(image.width) / Double(width)
        let scaleY = Double(image.height) / Double(height)
        let pixels = withExtendedLifetime(context) {
            Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height))
        }
        guard let window = detect(pixels, scaleX: scaleX, scaleY: scaleY) else {
            return Detection(candidate: nil, pixels: pixels)
        }
        let share = excludingDock(window, pixels: pixels)
        let region = share.applying(CGAffineTransform(scaleX: scaleX, y: scaleY)).integral
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let dock = window.divided(atDistance: share.height, from: .minYEdge).remainder
        return Detection(candidate: region.intersection(frame), pixels: pixels, dock: dock.isEmpty ? nil : dock)
    }

    private struct Edge {
        let position: Int
        let strength: Int
        let prefix: [Int]
        var margin: [Int] = []

        func marginFraction(across span: Span) -> Double {
            guard !margin.isEmpty else { return 0 }
            return Double(margin[span.end.position] - margin[span.start.position]) / Double(span.length)
        }

        /// A toolbar or table rule often continues past the corners of a proposed share.
        func continuation(_ start: Int, _ end: Int) -> Double {
            guard !prefix.isEmpty else { return 0 }
            return Double(strength - (prefix[end] - prefix[start])) / Double(prefix.count - 1)
        }

        func coverage(_ start: Int, _ end: Int) -> Double {
            // An edge of the capture can bound a share without a visible contrast step.
            guard !prefix.isEmpty else { return 0.6 }
            // Rounded corners can interrupt an otherwise continuous border.
            let inset = (end - start) / 10
            if prefix[end - inset] - prefix[start + inset] == end - start - 2 * inset { return 1 }
            return Double(prefix[end] - prefix[start]) / Double(end - start)
        }
    }

    private static func edges(_ pixels: UnsafePointer<UInt8>, vertical: Bool, trailing: Bool) -> [Edge] {
        let count = vertical ? width : height
        let length = vertical ? height : width
        let step = vertical ? 1 : width
        let lineStride = vertical ? width : 1
        var peaks = [Edge]()
        for distance in 1 ... count * 45 / 100 {
            let position = trailing ? count - distance : distance
            let base = position * step
            var prefix = [0]
            prefix.reserveCapacity(length + 1)
            var total = 0
            for offset in 0 ..< length {
                let index = base + offset * lineStride
                let contrast = abs(Int(pixels[index]) - Int(pixels[index - step]))
                if contrast >= 6 { total += 1 }
                prefix.append(total)
            }
            if total * 5 >= length {
                peaks.append(Edge(position: position, strength: total, prefix: prefix))
            }
        }
        var result = [Edge(position: trailing ? count : 0, strength: 0, prefix: [])]
        for edge in peaks.sorted(by: { $0.strength > $1.strength })
            where result.dropFirst().allSatisfy({ abs($0.position - edge.position) > 2 }) {
            var candidate = edge
            if vertical, abs(edge.position - (trailing ? width : 0)) >= 3 {
                let offset = trailing ? edge.position + 1 : edge.position - 2
                var smooth = 0
                candidate.margin = [0]
                for row in 0 ..< height {
                    let index = row * width + offset
                    if pixels[index] < 55, abs(Int(pixels[index]) - Int(pixels[index + (trailing ? 1 : -1)])) < 6 {
                        smooth += 1
                    }
                    candidate.margin.append(smooth)
                }
            }
            result.append(candidate)
            if result.count == 6 { break }
        }
        return result
    }

    private struct Span {
        let start: Edge
        let end: Edge
        var length: Int { end.position - start.position }
        var observed: Int { (start.strength > 0 ? 1 : 0) + (end.strength > 0 ? 1 : 0) }

        func support(across span: Self) -> (sum: Double, weakest: Double, continuation: Double) {
            let first = start.coverage(span.start.position, span.end.position)
            let last = end.coverage(span.start.position, span.end.position)
            let outside = start.continuation(span.start.position, span.end.position)
                + end.continuation(span.start.position, span.end.position)
            return (first + last, min(first, last), outside)
        }
    }

    private static func spans(_ pixels: UnsafePointer<UInt8>, vertical: Bool) -> [Span] {
        let starts = edges(pixels, vertical: vertical, trailing: false)
        let ends = edges(pixels, vertical: vertical, trailing: true)
        return starts.flatMap { start in ends.map { Span(start: start, end: $0) } }
    }

    private static func detect(_ pixels: UnsafePointer<UInt8>, scaleX: Double, scaleY: Double) -> CGRect? {
        let columns = spans(pixels, vertical: true)
        let rows = spans(pixels, vertical: false)
        let count = width * height
        var texture = 0
        var bright = 0
        for index in 1 ..< count {
            let delta = abs(Int(pixels[index]) - Int(pixels[index - 1]))
            if (3 ... 28).contains(delta) { texture += 1 }
            if pixels[index] > 220 { bright += 1 }
        }
        let bias = -6.234 + (1.694 * Double(bright) - 5.740 * Double(texture)) / Double(count)
        let brightFrame = bright * 100 > count * 35
        var best = 0.0
        var region: CGRect?
        var slides: [(rect: CGRect, score: Double)] = []
        for column in columns {
            for row in rows {
                let area = column.length * row.length
                let aspect = Double(column.length) * scaleX / (Double(row.length) * scaleY)
                guard area >= count / 4, area < count * 97 / 100, aspect > 1.15, aspect < 2.55 else { continue }
                let prediction = predict(column: column, row: row, aspect: aspect)
                let score = adjustedScore(
                    bias + prediction.logit, pixels: pixels, column: column, row: row,
                    brightFrame: brightFrame
                )
                guard score > 0 else { continue }
                let rect = CGRect(
                    x: column.start.position, y: row.start.position,
                    width: column.length, height: row.length
                )
                if prediction.slide { slides.append((rect, score)) }
                if score > best {
                    best = score
                    region = rect
                }
            }
        }
        guard let region else { return nil }
        // A floating video tile can break a slide border and leave an inner chart as the strongest rectangle.
        let enclosing = slides.lazy.filter { $0.rect.insetBy(dx: 1, dy: 1).contains(region) }.max { $0.score < $1.score }
        return enclosing != nil && hasBlackMargins(region, pixels: pixels) ? region : (enclosing?.rect ?? region)
    }

    /// Two equal tiles can share an outline. A gutter continues the stage through both
    /// horizontal edges, unlike a divider inside a slide.
    private static func joinsParticipantPanes(_ rect: CGRect, pixels: UnsafePointer<UInt8>) -> Bool {
        let top = Int(rect.minY)
        let bottom = Int(rect.maxY)
        let center = Int(rect.midX)
        let offset = Int(rect.width) / 4
        guard top > 0, bottom < height, offset > 1 else { return false }
        let stage = Int(pixels[(top - 1) * width + center])
        guard abs(Int(pixels[bottom * width + center]) - stage) < 6 else { return false }
        var gutter = 0
        var paired = 0
        for y in top ..< bottom {
            let line = pixels + y * width + center
            guard abs(Int(line[0]) - stage) < 6, abs(Int(line[-1]) - stage) < 6,
                  abs(Int(line[1]) - stage) < 6 else {
                if y == top || y == bottom - 1 { return false }
                continue
            }
            gutter += 1
            if abs(Int(line[-offset]) - stage) >= 12, abs(Int(line[offset]) - stage) >= 12 { paired += 1 }
        }
        let span = bottom - top
        return gutter * 10 >= span * 9 && paired * 2 > span
    }

    /// A thin rule near a separate toolbar cannot establish a slide background for its labels.
    private struct InverseTitle {
        private var textRows = 0
        private var paperRows = 0
        private var lastText: Int?
        private var lastPaper: Int?
        private(set) var found = false

        mutating func observe(row: Int, paper: Bool, text: Bool) {
            // At 320 × 180 allow up to eight rows of padding on either side of the title.
            textRows = text ? textRows + 1 : 0
            paperRows = paper ? paperRows + 1 : 0
            if textRows >= 2 {
                lastText = row
                if let lastPaper, row - textRows - lastPaper <= 8 { found = true }
            }
            if paperRows >= 5 {
                lastPaper = row
                if let lastText, row - paperRows - lastText <= 8 { found = true }
            }
        }
    }

    /// Check each margin independently so a gray body cannot hide a white heading band.
    /// Video thumbnails in a light gallery usually have much more texture than a slide heading.
    private static func hasSlideContentOutside(_ rect: CGRect, pixels: UnsafePointer<UInt8>, dock: CGRect?) -> Bool {
        let left = Int(rect.minX)
        let right = Int(rect.maxX)
        let top = Int(rect.minY)
        let bottom = Int(rect.maxY)
        func containsContent(_ rows: Range<Int>, _ columns: Range<Int>) -> Bool {
            guard rows.count >= 5, columns.count >= 5 else { return false }
            var first = rows.upperBound
            var last = rows.lowerBound
            var ink = 0
            var inverseTitle = InverseTitle()
            // Only count ink between light rows, including solid rules inside the page.
            var pending = 0
            var texture = 0
            for y in rows {
                let line = pixels + y * width
                var light = 0
                var dark = 0
                var strokes = 0
                // Keep the stabilized crop, but ignore icons already classified as Dock in this frame.
                let excluded = dock.flatMap { rect in
                    (Int(rect.minY) ..< Int(rect.maxY)).contains(y) ? Int(rect.minX) ..< Int(rect.maxX) : nil
                }
                for x in columns where excluded?.contains(x) != true {
                    if line[x] > 220 { light += 1 }
                    if line[x] < 160 { dark += 1 }
                    if x > columns.lowerBound, x != excluded?.upperBound {
                        if (3 ... 28).contains(abs(Int(line[x]) - Int(line[x - 1]))) { texture += 1 }
                        if line[x - 1] < 160, line[x] > 220 { strokes += 1 }
                    }
                }
                inverseTitle.observe(row: y, paper: light * 2 >= columns.count, text: dark * 2 > columns.count && strokes >= 3)
                if light * 2 >= columns.count {
                    first = min(first, y)
                    last = y
                    ink += pending + dark
                    pending = 0
                } else if first < y {
                    pending += dark
                }
            }
            // A detached light strip surrounded by other UI is often a meeting toolbar.
            guard first < last, first - rows.lowerBound <= 4 || rows.upperBound - last <= 5 else { return false }
            return (ink >= 20 || inverseTitle.found) && texture * 20 < rows.count * columns.count
        }
        return containsContent(0 ..< top, 0 ..< width) || containsContent(bottom ..< height, 0 ..< width) ||
            containsContent(top ..< bottom, 0 ..< left) || containsContent(top ..< bottom, right ..< width)
    }

    /// Sample only the candidate borders. A white slide on a dark stage has opposite
    /// contrast to the black letterbox inside the player.
    private static func strip(
        _ pixels: UnsafePointer<UInt8>, column: Span, rows: Range<Int>, matching: (UInt8) -> Bool
    ) -> Double {
        var hits = 0
        var samples = 0
        for row in rows where row >= 0 && row < height {
            for offset in stride(from: column.start.position, to: column.end.position, by: 4) {
                if matching(pixels[row * width + offset]) { hits += 1 }
                samples += 1
            }
        }
        return Double(hits) / Double(max(1, samples))
    }

    private static func adjustedScore(
        _ logit: Double, pixels: UnsafePointer<UInt8>, column: Span, row: Span, brightFrame: Bool
    ) -> Double {
        let top = row.start.position
        let bottom = row.end.position
        let caps = row.support(across: column)
        // Shared windows can fill the capture below a light participant strip.
        if brightFrame, column.start.position <= 4, column.end.position >= width - 4,
           bottom >= height - 6, top >= 24, row.start.coverage(column.start.position, column.end.position) > 0.8,
           strip(pixels, column: column, rows: top - 2 ..< top, matching: { $0 < 50 }) < 0.3 {
            return logit + 2
        }
        let margin = min(column.start.marginFraction(across: row), column.end.marginFraction(across: row))
        guard margin > 0.75, column.length < width - 15 else { return logit }
        let sides = column.support(across: row)
        var score = logit
        if margin > 0.8, column.start.position >= 8, column.end.position <= width - 8,
           sides.weakest > 0.85, caps.weakest >= 0.60, row.start.coverage(column.start.position, column.end.position) > 0.75 {
            let area = Double(row.length * column.length) / Double(width * height)
            score += max(0, 2 + 2 * area - 7 * sides.continuation)
        }
        guard score > 0 else { return score }
        if strip(pixels, column: column, rows: top ..< top + 4, matching: { $0 < 10 }) > 0.9 ||
            strip(pixels, column: column, rows: bottom - 4 ..< bottom, matching: { $0 < 10 }) > 0.9 {
            score -= 3
        }
        guard score > 0 else { return score }
        let above = strip(pixels, column: column, rows: top - 2 ..< top) { $0 < 50 }
        let below = strip(pixels, column: column, rows: bottom ..< bottom + 2) { $0 < 50 }
        let header = strip(pixels, column: column, rows: top ..< top + 3) { $0 > 160 }
        let footer = strip(pixels, column: column, rows: bottom - 3 ..< bottom) { $0 > 160 }
        return score + 3 * (above * header + below * footer)
    }

    private static func hasBlackMargins(_ rect: CGRect, pixels: UnsafePointer<UInt8>) -> Bool {
        for range in [0 ..< Int(rect.minX), Int(rect.maxX) ..< width] {
            var black = 0
            for row in Int(rect.minY) ..< Int(rect.maxY) {
                for offset in range where pixels[row * width + offset] < 10 {
                    black += 1
                }
            }
            if Double(black) <= 0.85 * Double(range.count) * rect.height { return false }
        }
        return true
    }

    private static func excludingDock(_ rect: CGRect, pixels: UnsafePointer<UInt8>) -> CGRect {
        // Require a dark separator and several dense rows of icons in a narrow light strip.
        let bottom = Int(rect.maxY)
        let start = Int(rect.minX)
        let end = Int(rect.maxX)
        let length = end - start
        var denseRows = 0
        var means = [Int]()
        for row in stride(from: bottom - 1, through: bottom - Int(rect.height) / 8, by: -1) {
            let line = pixels + row * width
            var changes = 0
            var total = 0
            for offset in start ..< end {
                total += Int(line[offset])
                if offset > start, abs(Int(line[offset]) - Int(line[offset - 1])) > 45 { changes += 1 }
            }
            if changes * 5 > length { denseRows += 1 }
            means.append(total / length)
            if denseRows >= 3, means.count >= 5, means.suffix(2).allSatisfy({ $0 < 75 }),
               means.dropLast(2).suffix(3).reduce(0, +) > 405 {
                return CGRect(x: start, y: Int(rect.minY), width: length, height: row + 2 - Int(rect.minY))
            }
        }
        return rect
    }

    /// Logistic regression trained on meeting captures and synthetic share and gallery layouts.
    private static func predict(column: Span, row: Span, aspect: Double) -> (logit: Double, slide: Bool) {
        let sides = column.support(across: row)
        let caps = row.support(across: column)
        let horizontalOffset = abs(column.start.position + column.end.position - width)
        let verticalOffset = abs(row.start.position + row.end.position - height)
        let weakest = min(sides.weakest, caps.weakest)
        let closed = weakest > 0.94 && sides.continuation + caps.continuation < 0.05
        let border = 4.796 * sides.sum + 5.361 * caps.sum + 0.424 * sides.weakest + 0.759 * caps.weakest
            - 5.210 * sides.continuation - 1.575 * caps.continuation
            - 2.072 * weakest + (closed ? 1.611 : 0)
        let alignment = (horizontalOffset < 5 ? 0.957 : 0) - (verticalOffset < 4 ? 0.663 : 0)
            - (row.start.position == 0 ? 2.482 : 0)
        let widescreen = abs(aspect - 16.0 / 9)
        let slide = min(widescreen, abs(aspect - 4.0 / 3), abs(aspect - 1.6))
        let logit = border + alignment
            - 0.662 * Double(column.observed) - 2.265 * Double(row.observed)
            - 7.906 * Double(column.length * row.length) / Double(width * height)
            - 1.985 * Double(horizontalOffset) / Double(width)
            - 4.956 * Double(verticalOffset) / Double(height)
            - 4.591 * min(widescreen, 0.5) - 1.516 * min(widescreen, 0.10)
            - 4.707 * min(slide, 0.16)
        return (logit, slide < 0.035 && weakest > 0.72)
    }
}

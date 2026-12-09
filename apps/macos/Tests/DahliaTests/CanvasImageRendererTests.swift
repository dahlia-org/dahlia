import AppKit
import DahliaFoundation
import Foundation
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaMCPServerLib
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct CanvasImageRendererTests {
        static let pageURL = ResourceLocator.application.url(forResource: "canvas-surface", withExtension: "html")
        nonisolated(unsafe) static let operations: [[String: Any]] = [
            ["title": "Plan"],
            ["upsert": ["id": "intro", "type": "text", "text": "**Goal**: ship it"]],
            ["upsert": ["id": "pair", "type": "row", "items": [
                ["type": "card", "head": "Left", "text": "a"], ["type": "card", "head": "Right", "text": "b"],
            ]]],
        ]

        @MainActor @Test
        func rendersThePageAndCutsABlockOutOfIt() async throws {
            var canvas = MeetingCanvas()
            try canvas.apply(MeetingCanvasTests.values(Self.operations))
            let page = try await CanvasImageRenderer.render(canvas, blockID: nil, pageURL: Self.pageURL)
            // The whole 960 px page at 2×, whatever the screen's backing scale.
            #expect(page.width == 1920 && page.scale == 2)
            #expect(page.height > 0)

            let row = try await CanvasImageRenderer.render(canvas, blockID: "pair", pageURL: Self.pageURL)
            // The block keeps the page's content width (888 px) plus 8 px around it, not a width of its own.
            #expect(row.width == (888 + 16) * 2)
            #expect(row.height < page.height)
            // Not blank: a cut-out of a white page alone would hold one color.
            #expect(row.mimeType == "image/webp")
            let pixels = try #require(NSBitmapImageRep(data: row.data))
            let colors = Set((0 ..< 40).map { pixels.colorAt(x: row.width * $0 / 40, y: row.height / 2) })
            #expect(colors.count > 1)

            // Each format keeps the same pixels; WebP is a fraction of PNG.
            let png = try await CanvasImageRenderer.render(canvas, blockID: "pair", format: .png, pageURL: Self.pageURL)
            let jpeg = try await CanvasImageRenderer.render(canvas, blockID: "pair", format: .jpeg, pageURL: Self.pageURL)
            #expect(png.mimeType == "image/png" && jpeg.mimeType == "image/jpeg")
            #expect(png.width == row.width && jpeg.height == row.height)
            #expect(row.data.count < png.data.count)

            await #expect(throws: MeetingCanvasError.self) {
                try await CanvasImageRenderer.render(canvas, blockID: "missing", pageURL: Self.pageURL)
            }
        }

        @MainActor @Test(arguments: [false, true])
        func waitsForHTMLImagesBeforeTakingTheSnapshot(crop: Bool) async throws {
            // A substantial data image keeps srcdoc loading after the initial about:blank reports complete.
            let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"4000\" height=\"4000\">"
                + String(repeating: "<rect width=\"4000\" height=\"4000\" fill=\"red\"/>", count: 5000) + "</svg>"
            let encoded = try #require(svg.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
            var canvas = MeetingCanvas()
            try canvas.apply(MeetingCanvasTests.values([["upsert": [
                "id": "html", "type": "html", "height": 120,
                "html": "<img width=\"100\" height=\"100\" src=\"data:image/svg+xml,\(encoded)\">",
            ]]]))
            let snapshot = try await CanvasImageRenderer.render(canvas, blockID: crop ? "html" : nil, format: .png, pageURL: Self.pageURL)
            let pixels = try #require(NSBitmapImageRep(data: snapshot.data))
            let containsRed = stride(from: 0, to: pixels.pixelsHigh, by: 20).contains { y in
                stride(from: 0, to: pixels.pixelsWide, by: 20).contains { x in
                    guard let color = pixels.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    return color.redComponent > 0.8 && color.greenComponent < 0.2 && color.blueComponent < 0.2
                }
            }
            #expect(containsRed)
        }

        /// The helper answers on its worker thread while the main thread renders, as `dahlia-mcp` does.
        @Test
        func mcpReturnsThePNGWithItsSize() throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let server = try fixture.server(allowsWrites: false)
            server.canvasPageURL = Self.pageURL
            let meetingID = TypeID.encode(fixture.meetingA, as: .meeting)
            let none = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID])
            #expect(((none["structuredContent"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String == "not_found")

            _ = try MeetingCanvasMCPTests.update(fixture.server(), fixture.meetingA, Self.operations)
            let result = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID, "block_id": "pair"])
            let content = try #require(result["content"] as? [[String: Any]])
            let image = try #require(content.last)
            #expect(image["type"] as? String == "image" && image["mimeType"] as? String == "image/webp")
            let webp = try #require(Data(base64Encoded: image["data"] as? String ?? ""))
            #expect(NSBitmapImageRep(data: webp)?.pixelsWide == (888 + 16) * 2)
            let structured = try #require(result["structuredContent"] as? [String: Any])
            #expect(structured["meeting_id"] as? String == meetingID && structured["block_id"] as? String == "pair")
            #expect(structured["width"] as? Int == (888 + 16) * 2 && structured["scale"] as? Double == 2)

            let jpeg = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID, "format": "jpeg"])
            #expect((jpeg["content"] as? [[String: Any]])?.last?["mimeType"] as? String == "image/jpeg")
            let gif = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID, "format": "gif"])
            #expect((gif["message"] as? String)?.hasPrefix("format must be one of") == true)

            let missing = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID, "block_id": "nope"])
            #expect(((missing["structuredContent"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String == "invalid_input")

            server.canvasPageURL = Self.pageURL?.deletingLastPathComponent().appending(path: "missing-canvas.html")
            let failed = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID])
            #expect(((failed["structuredContent"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String == "render_failed")
        }
    }
#endif

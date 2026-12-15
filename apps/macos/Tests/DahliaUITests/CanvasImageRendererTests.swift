import AppKit
import DahliaFoundation
import Foundation
@testable import DahliaDomain
@testable import DahliaMCPServerLib
#if canImport(Testing)
    import Testing

    struct CanvasImageRendererTests {
        static let pageURL = ResourceLocator.testApplication.url(forResource: "canvas-surface", withExtension: "html")
        static let nodes = [
            ["id": "intro", "type": "card", "title": "Goal", "icon": "tabler:cloud"],
            ["id": "pair", "type": "card", "title": "Second", "backgroundColor": "PANEL"],
        ]

        @MainActor @Test
        func rendersTheBoardAndCropsANode() async throws {
            let source: [String: Any] = [
                "apiVersion": "canvas/v1", "kind": "canvas", "name": "Plan", "nodes": Self.nodes,
                "edges": [["id": "next", "from": "intro", "to": "pair"]],
            ]
            let canvas = try MeetingCanvas(data: JSONSerialization.data(withJSONObject: source))
            let page = try await CanvasImageRenderer.render(canvas, crop: nil, pageURL: Self.pageURL)
            #expect(page.width > 0 && page.scale == 2 && page.height > 0)
            let row = try await CanvasImageRenderer.render(canvas, crop: "pair", pageURL: Self.pageURL)
            #expect(row.width < page.width && row.height > 0)
            // Not blank: a cut-out of a white page alone would hold one color.
            #expect(row.mimeType == "image/webp")
            let pixels = try #require(NSBitmapImageRep(data: row.data))
            let colors = Set((0 ..< 40).map { pixels.colorAt(x: row.width * $0 / 40, y: row.height / 2) })
            #expect(colors.count > 1)

            // Each format keeps the same pixels; WebP is a fraction of PNG.
            let png = try await CanvasImageRenderer.render(canvas, crop: "pair", format: .png, pageURL: Self.pageURL)
            let jpeg = try await CanvasImageRenderer.render(canvas, crop: "pair", format: .jpeg, pageURL: Self.pageURL)
            #expect(png.mimeType == "image/png" && jpeg.mimeType == "image/jpeg")
            #expect(png.width == row.width && jpeg.height == row.height)
            #expect(row.data.count < png.data.count)

            await #expect(throws: MeetingCanvasError.self) {
                try await CanvasImageRenderer.render(canvas, crop: "missing", pageURL: Self.pageURL)
            }
        }

        /// The helper answers on its worker thread while the main thread renders, as `dahlia-mcp` does.
        @Test
        func mcpReturnsTheImageWithItsSize() throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let server = try fixture.server(allowsWrites: false)
            server.canvasPageURL = Self.pageURL
            let meetingID = TypeID.encode(fixture.meetingA, as: .meeting)
            let none = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID])
            #expect(((none["structuredContent"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String == "not_found")

            _ = try MeetingCanvasMCPTests.update(fixture.server(), fixture.meetingA, Self.nodes)
            let result = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID, "crop": "pair"])
            let content = try #require(result["content"] as? [[String: Any]])
            let image = try #require(content.last)
            #expect(image["type"] as? String == "image" && image["mimeType"] as? String == "image/webp")
            let webp = try #require(Data(base64Encoded: image["data"] as? String ?? ""))
            let pixels = try #require(NSBitmapImageRep(data: webp))
            let structured = try #require(result["structuredContent"] as? [String: Any])
            #expect(structured["meeting_id"] as? String == meetingID && structured["crop"] as? String == "pair")
            #expect(structured["width"] as? Int == pixels.pixelsWide && structured["scale"] as? Double == 2)

            let jpeg = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID, "format": "jpeg"])
            #expect((jpeg["content"] as? [[String: Any]])?.last?["mimeType"] as? String == "image/jpeg")
            let gif = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID, "format": "gif"])
            #expect((gif["message"] as? String)?.hasPrefix("format must be one of") == true)

            let missing = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID, "crop": "nope"])
            #expect(((missing["structuredContent"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String == "invalid_input")

            server.canvasPageURL = Self.pageURL?.deletingLastPathComponent().appending(path: "missing-canvas.html")
            let failed = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas_image", ["meeting_id": meetingID])
            #expect(((failed["structuredContent"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String == "render_failed")
        }
    }
#endif

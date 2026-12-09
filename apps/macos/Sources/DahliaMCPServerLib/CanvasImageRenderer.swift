import AppKit
import DahliaDomain
import DahliaFoundation
import os
import WebKit

/// Renders a meeting's Canvas to an image with the page the Canvas tab uses, so an AI can see what it drew
/// (`get_meeting_canvas_image`).
///
/// The whole Canvas is always laid out at the page's 960 px width; one block is cut out of that page, so its size and
/// line breaks match what the user sees.
@MainActor
public enum CanvasImageRenderer {
    public struct Snapshot: Equatable, Sendable {
        public var data: Data
        public var mimeType: String
        public var width: Int
        public var height: Int
        /// Image pixels per page px.
        public var scale: Double
    }

    /// WebP is the default: a model only needs to see the page, and it is a fraction of PNG's size.
    public enum Format: String, CaseIterable, Sendable {
        case webp, jpeg, png
    }

    public struct RenderError: LocalizedError {
        public let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// The Canvas page's fixed width: a 16:9 slide's 13.333 in at 1 px = 1 pt.
    public nonisolated static let pageWidth = MeetingCanvas.pageWidth
    /// 2× keeps the 9 px small text legible; a taller image is scaled down to stay within common image-input limits.
    static let scale: CGFloat = 2
    static let maximumPixelHeight: CGFloat = 7680

    /// The bundled page in the app's resource bundle, which the app (Contents/MacOS) and its MCP helper
    /// (Contents/Helpers) share in Contents/Resources; a `swift build` puts the bundle beside the executables.
    public nonisolated static var defaultPageURL: URL? {
        guard let directory = Bundle.main.executableURL?.deletingLastPathComponent() else { return nil }
        return [directory.deletingLastPathComponent().appending(path: "Resources"), directory].lazy
            .compactMap { Bundle(url: $0.appending(path: "Dahlia_Dahlia.bundle")) }
            .compactMap { $0.url(forResource: "canvas-surface", withExtension: "html") }
            .first
    }

    /// For the MCP helper's worker thread, which answers each request synchronously while the main thread runs WebKit.
    public nonisolated static func renderBlocking(
        _ canvas: MeetingCanvas, blockID: String?, format: Format = .webp, pageURL: URL?
    ) throws -> Snapshot {
        precondition(!Thread.isMainThread, "Rendering waits for the main thread")
        let result = OSAllocatedUnfairLock<Result<Snapshot, any Error>?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            let value: Result<Snapshot, any Error>
            do {
                let snapshot = try await render(canvas, blockID: blockID, format: format, pageURL: pageURL)
                value = .success(snapshot)
            } catch let error as MeetingCanvasError {
                value = .failure(error)
            } catch {
                value = .failure(RenderError(error.localizedDescription))
            }
            result.withLock { $0 = value }
            done.signal()
        }
        done.wait()
        return try result.withLock { $0! }.get()
    }

    public static func render(
        _ canvas: MeetingCanvas, blockID: String?, format: Format = .webp, pageURL: URL?
    ) async throws -> Snapshot {
        if let blockID, !canvas.blockIDs.contains(blockID) {
            throw MeetingCanvasError("block_id: no top-level block \"\(blockID)\"; block_ids are \(canvas.blockIDs)")
        }
        guard let url = pageURL else { throw RenderError("The Canvas page is missing from the app.") }
        _ = NSApplication.shared

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: pageWidth, height: 600), configuration: configuration)
        // Light, as a reviewer of the drawing reads it best; the page follows the view's appearance.
        view.appearance = NSAppearance(named: .aqua)
        let loader = Loader()
        view.navigationDelegate = loader
        try await loader.load(url, in: view)

        let blocks = try canvas.displayBlocks.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
        let update: [String: Any] = ["reset": true, "title": canvas.title, "order": canvas.blockIDs, "blocks": blocks]
        let pageHeight: Double = try await measure(view, script: """
        window.dahliaCanvas.apply(update);
        await document.fonts.ready;
        await Promise.all([...document.images].map((image) => image.decode().catch(() => {})));
        // The initial about:blank is complete before the requested srcdoc starts loading.
        await Promise.all([...document.querySelectorAll("iframe")].map((frame) => frame.contentDocument?.URL === "about:srcdoc"
          && frame.contentDocument.readyState === "complete"
          ? null : new Promise((done) => frame.addEventListener("load", done, { once: true }))));
        // Let the frames' own image-load relayouts run first.
        await new Promise((done) => setTimeout(done, 0));
        return Math.ceil(document.documentElement.scrollHeight);
        """, arguments: ["update": update])
        // The snapshot covers only the view, so the view takes the page's full height. The width stays, so does the layout.
        view.setFrameSize(NSSize(width: pageWidth, height: max(CGFloat(pageHeight), 1)))
        let rect: [Double] = try await measure(view, script: """
        await new Promise((done) => setTimeout(done, 0));
        const node = blockID === null ? document.querySelector("main")
          : [...document.querySelectorAll("#blocks > [data-block-id]")].find((node) => node.dataset.blockId === blockID);
        const rect = node.getBoundingClientRect();
        return [rect.left + scrollX, rect.top + scrollY, rect.width, rect.height];
        """, arguments: ["blockID": blockID ?? NSNull()])
        guard rect.count == 4, rect[2] > 0, rect[3] > 0 else { throw RenderError("The block has nothing to show.") }
        // A block keeps a little of the page around it, as it sits on the page.
        let margin: CGFloat = blockID == nil ? 0 : 8
        let target = NSRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3]).insetBy(dx: -margin, dy: -margin)
            .intersection(view.bounds)

        let factor = min(scale, maximumPixelHeight / target.height)
        return try await snapshot(view, rect: target, factor: factor, format: format)
    }

    /// The view's rect at `factor` image pixels per page px, redrawn at a fixed size so every Mac returns the same image.
    static func snapshot(_ view: WKWebView, rect target: NSRect, factor: CGFloat, format: Format) async throws -> Snapshot {
        let snapshot = WKSnapshotConfiguration()
        snapshot.rect = target
        snapshot.snapshotWidth = NSNumber(value: Double(target.width * factor))
        let image = try await view.takeSnapshot(configuration: snapshot)
        // The snapshot's pixels follow the screen's backing scale.
        let width = Int((target.width * factor).rounded()), height = Int((target.height * factor).rounded())
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw RenderError("The page could not be drawn.") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        let data: Data? = switch format {
        case .webp: bitmap.cgImage.flatMap { ImageEncoder.encode($0) }
        case .jpeg: bitmap.cgImage.flatMap { ImageEncoder.encodeJPEG($0) }
        case .png: bitmap.representation(using: .png, properties: [:])
        }
        // WebP falls back to JPEG for an image beyond its maximum size; the MIME type follows the bytes.
        guard let data, let mimeType = ImageEncoder.mimeType(for: data) else { throw RenderError("The page could not be drawn.") }
        return Snapshot(data: data, mimeType: mimeType, width: width, height: height, scale: Double(factor))
    }

    static func measure<Value>(_ view: WKWebView, script: String, arguments: [String: Any]) async throws -> Value {
        guard let value = try await view.callAsyncJavaScript(script, arguments: arguments, contentWorld: .page) as? Value else {
            throw RenderError("The Canvas could not be drawn.")
        }
        return value
    }

    /// Waits for the bundled page and, like the Canvas tab, lets nothing else load in the view.
    @MainActor final class Loader: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Void, any Error>?

        func load(_ url: URL, in view: WKWebView) async throws {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            }
        }

        private func finish(_ error: (any Error)?) {
            if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
            continuation = nil
        }

        func webView(_: WKWebView, didFinish _: WKNavigation!) { finish(nil) }
        func webView(_: WKWebView, didFail _: WKNavigation!, withError error: any Error) { finish(error) }
        func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: any Error) { finish(error) }
        func webViewWebContentProcessDidTerminate(_: WKWebView) { finish(RenderError("The Canvas page stopped.")) }

        func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            let url = action.request.url, isMainFrame = action.targetFrame?.isMainFrame ?? false
            return isMainFrame && url?.isFileURL == true || !isMainFrame && url?.absoluteString == "about:srcdoc" ? .allow : .cancel
        }
    }
}

import AppKit
import DahliaDomain
import DahliaFoundation
import DahliaWebSupport
import os
import WebKit

/// Renders a meeting's Canvas to an image with the page the Canvas tab uses, so an AI can see what it drew
/// (`get_meeting_canvas_image`).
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

    static let scale: CGFloat = 2

    /// For the MCP helper's worker thread, which answers each request synchronously while the main thread runs WebKit.
    public nonisolated static func renderBlocking(
        _ canvas: MeetingCanvas, crop: String?, format: Format = .webp, pageURL: URL?
    ) throws -> Snapshot {
        precondition(!Thread.isMainThread, "Rendering waits for the main thread")
        let result = OSAllocatedUnfairLock<Result<Snapshot, any Error>?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            let value: Result<Snapshot, any Error>
            do {
                let snapshot = try await render(canvas, crop: crop, format: format, pageURL: pageURL)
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
        _ canvas: MeetingCanvas, crop: String?, format: Format = .webp, pageURL: URL?
    ) async throws -> Snapshot {
        if let crop, !canvas.nodeIDs.contains(crop), !canvas.groupIDs.contains(crop) {
            throw MeetingCanvasError("crop must name a node or group on this Canvas")
        }
        guard let url = pageURL else { throw RenderError("The Canvas page is missing from the app.") }
        _ = NSApplication.shared

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(
            CanvasFileSchemeHandler(directory: url.deletingLastPathComponent()), forURLScheme: CanvasFileSchemeHandler.scheme
        )
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 600), configuration: configuration)
        let loader = Loader()
        view.navigationDelegate = loader
        try await loader.load(url, in: view)

        let size: [Double] = try await measure(
            view, script: "return await window.dahliaCanvas.snapshot(source, crop);",
            arguments: ["source": canvas.source, "crop": crop ?? NSNull()]
        )
        guard size.count == 2, size[0] > 0, size[1] > 0 else { throw RenderError("The Canvas has nothing to show.") }
        let target = NSRect(x: 0, y: 0, width: ceil(size[0]), height: ceil(size[1]))
        let factor = min(scale, 3840 / max(target.width, target.height))
        view.setFrameSize(target.size)
        return try await snapshot(view, rect: target, factor: factor, format: format)
    }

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
            return isMainFrame && url?.isFileURL == true ? .allow : .cancel
        }
    }
}

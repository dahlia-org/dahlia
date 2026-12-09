import AppKit
import DahliaDomain
import DahliaFoundation
import DahliaWebSupport
import os
import WebKit

/// Renders one slides page to an image with the page the slides window uses (`get_slides_image`), so an AI can see
/// what it wrote: the same kumu build, fonts, and 960 × 540 px page.
@MainActor
public enum SlidesImageRenderer {
    static let pageSize = CGSize(width: 960, height: 540)
    /// kumu's viewer keeps 12 px around the page.
    static let viewSize = CGSize(width: pageSize.width + 24, height: pageSize.height + 24)

    /// The slides page beside the Canvas page in the app's resource bundle.
    public nonisolated static var defaultPageURL: URL? {
        CanvasImageRenderer.defaultPageURL?.deletingLastPathComponent().appending(path: "slides-surface.html")
    }

    /// For the MCP helper's worker thread, which answers each request synchronously while the main thread runs WebKit.
    public nonisolated static func renderBlocking(
        _ slides: SlidesArtifactState, pageIndex: Int, format: CanvasImageRenderer.Format = .webp, pageURL: URL?
    ) throws -> CanvasImageRenderer.Snapshot {
        precondition(!Thread.isMainThread, "Rendering waits for the main thread")
        let result = OSAllocatedUnfairLock<Result<CanvasImageRenderer.Snapshot, any Error>?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            let value: Result<CanvasImageRenderer.Snapshot, any Error>
            do {
                value = try await .success(render(slides, pageIndex: pageIndex, format: format, pageURL: pageURL))
            } catch let error as CanvasImageRenderer.RenderError {
                value = .failure(error)
            } catch {
                value = .failure(CanvasImageRenderer.RenderError(error.localizedDescription))
            }
            result.withLock { $0 = value }
            done.signal()
        }
        done.wait()
        return try result.withLock { $0! }.get()
    }

    /// `slides` carries the bodies of every page.
    public static func render(
        _ slides: SlidesArtifactState, pageIndex: Int, format: CanvasImageRenderer.Format = .webp, pageURL: URL?
    ) async throws -> CanvasImageRenderer.Snapshot {
        guard let url = pageURL else { throw CanvasImageRenderer.RenderError("The slides page is missing from the app.") }
        _ = NSApplication.shared

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(
            SlidesFileSchemeHandler(directory: url.deletingLastPathComponent()),
            forURLScheme: SlidesFileSchemeHandler.scheme
        )
        let view = WKWebView(frame: NSRect(origin: .zero, size: viewSize), configuration: configuration)
        view.appearance = NSAppearance(named: .aqua)
        let loader = CanvasImageRenderer.Loader()
        view.navigationDelegate = loader
        try await loader.load(url, in: view)

        let object = { (value: JSONValue) in try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) }
        let order = slides.pages.map { TypeID.encode($0.id, as: .page) }
        let update: [String: Any] = try [
            "reset": true, "title": slides.title, "header": object(slides.header), "order": order,
            "pages": zip(order, slides.pages).map { try ["id": $0, "body": object($1.body ?? .object([:]))] },
        ]
        let rect: [Double] = try await CanvasImageRenderer.measure(view, script: """
        await window.dahliaSlides.apply(update);
        window.dahliaSlides.go(index);
        // The viewer shows the page once its fonts are loaded.
        const shown = () => [...document.querySelectorAll("#deck svg[data-kumu-id]")].find((svg) => svg.style.visibility !== "hidden");
        for (let wait = 0; !shown() && wait < 200; wait++) await new Promise((done) => setTimeout(done, 50));
        const page = shown() ?? document.querySelector("#deck .empty");
        if (!page) return [];
        const rect = page.getBoundingClientRect();
        return [rect.left, rect.top, rect.width, rect.height];
        """, arguments: ["update": update, "index": pageIndex])
        guard rect.count == 4, rect[2] > 0, rect[3] > 0 else { throw CanvasImageRenderer.RenderError("The page has nothing to show.") }
        return try await CanvasImageRenderer.snapshot(
            view, rect: NSRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3]), factor: CanvasImageRenderer.scale, format: format
        )
    }
}

import Foundation
import WebKit

/// Answers `dahlia-canvas://file/<name>` with the fonts kumu measures lines with and the Tabler icons, bundled beside the
/// Canvas page. The window and `get_meeting_canvas_image` share it, so both draw the same lines and icons.
@MainActor public final class CanvasFileSchemeHandler: NSObject, WKURLSchemeHandler {
    public static let scheme = "dahlia-canvas"
    static let files = [
        "NotoSansJP-400.woff2": "font/woff2", "NotoSansJP-700.woff2": "font/woff2",
        "CascadiaMono-400.woff2": "font/woff2", "CascadiaMono-700.woff2": "font/woff2", "canvas-icons.json": "application/json",
    ]

    private let directory: URL
    private var stopped: Set<ObjectIdentifier> = []

    /// `directory` holds the Canvas page and its fonts.
    public init(directory: URL) {
        self.directory = directory
    }

    public func webView(_: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "file", let type = Self.files[url.lastPathComponent]
        else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
        let file = directory.appending(path: url.lastPathComponent)
        Task {
            let data = await Self.read(file)
            guard !stopped.contains(ObjectIdentifier(task)) else { return }
            guard let data else { return task.didFailWithError(URLError(.cannotOpenFile)) }
            // The file:// page fetches across origins, so WebKit hands it the bytes only with this header.
            task.didReceive(HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": type, "Access-Control-Allow-Origin": "*"]
            )!)
            task.didReceive(data)
            task.didFinish()
        }
    }

    public func webView(_: WKWebView, stop task: any WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(task))
    }

    @concurrent private nonisolated static func read(_ file: URL) async -> Data? {
        try? Data(contentsOf: file)
    }
}

import Foundation
import WebKit

/// Answers `dahlia-slides://file/<name>` with the fonts kumu measures lines with and the Tabler icons, bundled beside the
/// slides page. The window and `get_slides_image` share it, so both draw the same lines and icons.
@MainActor public final class SlidesFileSchemeHandler: NSObject, WKURLSchemeHandler {
    public static let scheme = "dahlia-slides"
    static let files = [
        "NotoSansJP-400.woff2": "font/woff2", "NotoSansJP-700.woff2": "font/woff2",
        "CascadiaMono-400.woff2": "font/woff2", "CascadiaMono-700.woff2": "font/woff2", "slides-icons.json": "application/json",
    ]

    private let directory: URL
    private var stopped: Set<ObjectIdentifier> = []

    /// `directory` holds the slides page and its fonts.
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

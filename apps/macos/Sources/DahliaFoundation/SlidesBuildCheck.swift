import Foundation
import JavaScriptCore

/// kumu's own page checks, run in JavaScriptCore with the bundled `slides-check.global.js` that `packages/ui` builds
/// from the same code the slides window draws with. A page that passes is a page the window can build.
///
/// One instance per write: a `JSContext` is not thread-safe, and loading the script takes about 15 ms.
public final class SlidesBuildCheck {
    private let context: JSContext
    private let function: JSValue

    public init() throws {
        guard let url = Bundle.dahliaFoundation.url(forResource: "slides-check.global", withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8),
              let context = JSContext()
        else { throw SlidesNotationError("The slides checker is missing from the app.") }
        context.evaluateScript(script)
        // JavaScriptCore runs the promise jobs before call(withArguments:) returns, so the result is ready then.
        guard context.exception == nil, let function = context.evaluateScript("""
        (header, page) => {
          const out = {};
          DahliaDocuments.checkPage(JSON.parse(header), JSON.parse(page))
            .then((error) => { out.error = error; }, (error) => { out.error = String(error); });
          return out;
        }
        """), context.exception == nil else { throw SlidesNotationError("The slides checker cannot start.") }
        self.context = context
        self.function = function
    }

    /// kumu's error for the page, or nil when it builds.
    public func check(header: JSONValue, page: JSONValue) throws -> String? {
        let json = { (value: JSONValue) in try String(decoding: JSONEncoder().encode(value), as: UTF8.self) }
        guard let result = try function.call(withArguments: [json(header), json(page)]), context.exception == nil,
              let error = result.forProperty("error"), !error.isUndefined
        else { throw SlidesNotationError("The slides checker failed.") }
        return error.isNull ? nil : error.toString()
    }
}

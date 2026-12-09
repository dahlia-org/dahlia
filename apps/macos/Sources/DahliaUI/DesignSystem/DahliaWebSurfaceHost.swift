import AppKit
import WebKit

/// The common WebKit boundary. Feature resources and message handlers are supplied by the app.
@MainActor
package enum DahliaWebSurface {
    package static func configuration(handler: any WKScriptMessageHandler, name: String) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(handler, name: name)
        return configuration
    }

    package static func configure(_ view: WKWebView, navigation: any WKNavigationDelegate) {
        view.navigationDelegate = navigation
        view.underPageBackgroundColor = .clear
        // WebKit exposes the under-page color but no public switch for transparent web content on macOS.
        view.setValue(false, forKey: "drawsBackground")
    }

    package static func dismantle(_ view: WKWebView, messageName: String) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: messageName)
        view.navigationDelegate = nil
    }
}

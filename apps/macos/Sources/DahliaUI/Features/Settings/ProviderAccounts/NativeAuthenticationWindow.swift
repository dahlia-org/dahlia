import AppKit
import DahliaFoundation
import DahliaProviderAccounts

@MainActor
package struct NativeAuthenticationWindow: AuthenticationWindowPresenting {
    private let window: NSWindow

    package init(window: NSWindow) { self.window = window }

    package static var current: Self? {
        (NSApp.keyWindow ?? NSApp.mainWindow).map { Self(window: $0) }
    }

    package func open(_ url: URL, activatesApp: Bool) -> Bool {
        window.orderFrontRegardless()
        if activatesApp { activate() }
        return NSWorkspace.shared.open(url)
    }

    package func activate() { NSApp.activate(ignoringOtherApps: true) }
}

package extension GoogleSignInProviding {
    func signIn(withPresentingWindow window: NSWindow, requestedScopes: Set<String>) async throws -> GoogleSession {
        try await signIn(presentation: NativeAuthenticationWindow(window: window), requestedScopes: requestedScopes)
    }
}

import Foundation

/// The caller owns native window presentation and browser activation; authentication owns its protocol and state.
@MainActor
package protocol AuthenticationWindowPresenting: Sendable {
    func open(_ url: URL, activatesApp: Bool) -> Bool
    func activate()
}

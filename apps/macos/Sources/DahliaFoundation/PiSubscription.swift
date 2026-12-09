import Foundation

/// A subscription the Local Account signs in to through Pi's own OAuth flow. Several can be signed in at once.
package enum PiSubscription: String, CaseIterable, Identifiable, Sendable {
    case openai
    case anthropic

    package var id: String { rawValue }

    /// Pi's names for these sign-ins.
    package var displayName: String {
        switch self {
        case .openai: "OpenAI (ChatGPT subscription)"
        case .anthropic: "Anthropic (Claude Pro/Max)"
        }
    }
}

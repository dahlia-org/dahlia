import Foundation

/// Bridges BCP-47 language codes used by Apple APIs to Whisper's historical token codes.
package enum WhisperLanguageIdentifier {
    /// Persisted language snapshots must decode without loading the inference runtime.
    /// A regression test keeps this vocabulary aligned with the pinned WhisperKit version.
    package static let supportedIdentifiers: Set = [
        "af", "am", "ar", "as", "az", "ba", "be", "bg", "bn", "bo", "br", "bs", "ca", "cs", "cy",
        "da", "de", "el", "en", "es", "et", "eu", "fa", "fi", "fo", "fr", "gl", "gu", "ha", "haw",
        "he", "hi", "hr", "ht", "hu", "hy", "id", "is", "it", "ja", "jw", "ka", "kk", "km", "kn",
        "ko", "la", "lb", "ln", "lo", "lt", "lv", "mg", "mi", "mk", "ml", "mn", "mr", "ms", "mt",
        "my", "ne", "nl", "nn", "no", "oc", "pa", "pl", "ps", "pt", "ro", "ru", "sa", "sd", "si",
        "sk", "sl", "sn", "so", "sq", "sr", "su", "sv", "sw", "ta", "te", "tg", "th", "tk", "tl",
        "tr", "tt", "uk", "ur", "uz", "vi", "yi", "yo", "yue", "zh",
    ]

    package static func canonicalIdentifier(from identifier: String) -> String? {
        let languageIdentifier = TranscriptTranslationLanguage
            .normalizedLanguageIdentifier(from: identifier)
            .lowercased()
            .nilIfBlank
        guard let languageIdentifier else { return nil }
        return switch languageIdentifier {
        case "nb": "no"
        case "fil": "tl"
        case "jv": "jw"
        default: languageIdentifier
        }
    }

    package static func supportedCanonicalIdentifier(from identifier: String) -> String? {
        guard let identifier = canonicalIdentifier(from: identifier),
              supportedIdentifiers.contains(identifier) else { return nil }
        return identifier
    }

    package static func matches(_ lhs: String, _ rhs: String) -> Bool {
        guard let lhs = canonicalIdentifier(from: lhs),
              let rhs = canonicalIdentifier(from: rhs) else { return false }
        return lhs == rhs
    }
}

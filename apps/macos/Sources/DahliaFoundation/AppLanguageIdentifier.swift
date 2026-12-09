import Foundation

package enum AppLanguageIdentifier {
    package static func canonicalIdentifier(from identifier: String) -> String? {
        let locale = Locale(identifier: identifier.replacing("_", with: "-"))
        guard let language = locale.language.languageCode?.identifier.lowercased().nilIfBlank else {
            return nil
        }
        guard language == "zh" else { return language }
        if let script = locale.language.script?.identifier.nilIfBlank {
            return "zh-\(script)"
        }
        return switch locale.region?.identifier.uppercased() {
        case "TW", "HK", "MO": "zh-Hant"
        case "CN", "SG": "zh-Hans"
        default: "zh"
        }
    }

}

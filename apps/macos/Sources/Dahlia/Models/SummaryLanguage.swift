import Foundation

/// AI 要約の出力言語。
enum SummaryLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case ja
    case en
    case zh
    case ko
    case fr
    case de
    case es

    var id: String { rawValue }

    /// Its lowercase English name, as an agent's `SOUL.md` writes it (`language: japanese`).
    var englishName: String {
        Locale(identifier: "en").localizedString(forLanguageCode: rawValue)!.lowercased()
    }

    var displayName: String {
        switch self {
        case .ja: "日本語"
        case .en: "English"
        case .zh: "中文"
        case .ko: "한국어"
        case .fr: "Français"
        case .de: "Deutsch"
        case .es: "Español"
        }
    }
}

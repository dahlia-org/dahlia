import Foundation

/// アプリの表示言語。
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case ja
    case en

    /// UserDefaults キー。
    public nonisolated static let userDefaultsKey = "appLanguage"

    public var id: String { rawValue }

    /// ピッカーに表示する名前（各言語のネイティブ名）。
    public var displayName: String {
        switch self {
        case .system: L10n.followSystem
        case .ja: "日本語"
        case .en: "English"
        }
    }

    /// 対応する lproj リソース名。system の場合は nil。
    public var lprojName: String? {
        switch self {
        case .system: nil
        case .ja: "ja"
        case .en: "en"
        }
    }

    public var locale: Locale {
        switch self {
        case .system:
            .current
        case .ja:
            Locale(identifier: "ja")
        case .en:
            Locale(identifier: "en")
        }
    }
}

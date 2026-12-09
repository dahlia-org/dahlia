import Foundation
import Synchronization

/// Type-safe localized strings; the composition root supplies the app language.
public enum L10n {
    private struct BundleCache: Sendable {
        var bundle: Bundle = .dahliaFoundation
        var languageRaw = AppLanguage.system.rawValue
    }

    private static let cache = Mutex(BundleCache())

    /// The language of localized controls, independently of the system's formatting locale.
    public nonisolated static var languageCode: String {
        languageCode(for: cache.withLock { $0.languageRaw })
    }

    public nonisolated static func languageCode(for rawValue: String) -> String {
        AppLanguage(rawValue: rawValue)?.lprojName ?? Bundle.dahliaFoundation.preferredLocalizations.first ?? "ja"
    }

    /// The composition root supplies the saved language and each subsequent settings change.
    public nonisolated static func setLanguage(_ language: AppLanguage) {
        let resolved: Bundle = if let path = Bundle.dahliaFoundation.path(forResource: languageCode(for: language.rawValue), ofType: "lproj"),
                                  let localized = Bundle(path: path) {
            localized
        } else {
            .dahliaFoundation
        }
        cache.withLock { state in
            state.languageRaw = language.rawValue
            state.bundle = resolved
        }
    }

    nonisolated static var bundle: Bundle { cache.withLock { $0.bundle } }

}

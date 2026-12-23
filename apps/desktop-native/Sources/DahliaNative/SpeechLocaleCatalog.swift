import DahliaFoundation
import Foundation
import Speech

struct SpeechLocaleCatalog: Encodable {
    let locales: [String]
    let detectable: [String]

    init(supported: [Locale]) {
        locales = Set(supported.map { $0.identifier(.bcp47) }).sorted()
        detectable = locales.filter { WhisperLanguageIdentifier.supportedCanonicalIdentifier(from: $0) != nil }
    }

    static func load() async -> Self {
        await Self(supported: Array(SpeechTranscriber.supportedLocales))
    }

    static func eligible(_ supported: [Locale], candidates: [String]?) -> [Locale] {
        guard let candidates else { return supported }
        let scripts = Set(candidates.compactMap { chineseScript(Locale(identifier: $0)) })
        return supported.filter { locale in
            guard let script = chineseScript(locale) else { return true }
            return scripts.contains(script)
        }
    }

    private static func chineseScript(_ locale: Locale) -> String? {
        guard locale.language.languageCode?.identifier == "zh" else { return nil }
        return locale.language.script?.identifier
    }
}

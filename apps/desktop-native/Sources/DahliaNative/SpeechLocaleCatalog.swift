import Foundation
import Speech

struct LanguageDetectionOptions: Decodable {
    let candidates: [String]?
}

struct SpeechLocaleCatalog: Encodable {
    let locales: [String]
    let detectable: [String]

    init(supported: [Locale], installed: [Locale]) {
        let available = Set(installed.map { $0.identifier(.bcp47) })
        locales = Set(supported.map { $0.identifier(.bcp47) }).sorted()
        detectable = locales.filter(available.contains)
    }

    static func load() async -> Self {
        await Self(supported: Array(SpeechTranscriber.supportedLocales), installed: Array(SpeechTranscriber.installedLocales))
    }

    func recognitionLocales(preferred: Locale, candidates: [String]?) throws -> [Locale] {
        func language(_ id: String) -> String {
            let language = Locale(identifier: id).language
            let code = language.languageCode?.identifier ?? id
            return code == "zh" ? "zh-\(language.script?.identifier ?? "")" : code
        }

        let allowed = candidates.map { Set($0.map(language)) }
        let groups = Dictionary(grouping: detectable, by: language)
        var seen = Set<String>()
        let order = [preferred.identifier(.bcp47)] + (candidates ?? []) + ["en-US"] + detectable
        let result = order.compactMap { id -> Locale? in
            let key = language(id)
            guard allowed?.contains(key) != false, let regions = groups[key], seen.insert(key).inserted else { return nil }
            let region = order.first(where: regions.contains) ?? regions[0]
            return Locale(identifier: region)
        }
        guard !result.isEmpty else {
            throw NativeError("候補の言語がこの Mac にありません。言語を指定して文字起こしすると、Apple Speech の言語データを取得できます。")
        }
        return result
    }
}

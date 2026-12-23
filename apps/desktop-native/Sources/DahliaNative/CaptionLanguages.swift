import Foundation
import Speech
import Translation

struct CaptionLanguages: Decodable {
    enum Availability: String, Encodable {
        case installed, missing, unsupported
    }

    struct Status: Encodable {
        let speech: Availability
        let translation: Availability?
    }

    let locale: String
    let target: String?

    static func translationStatus(from source: Locale.Language, to destination: Locale.Language) async -> Availability {
        switch await LanguageAvailability().status(from: source, to: destination) {
        case .installed: .installed
        case .supported: .missing
        default: .unsupported
        }
    }

    func status() async -> Status {
        let source = Locale(identifier: locale)
        let speech: Availability
        if let supported = await SpeechTranscriber.supportedLocale(equivalentTo: source) {
            speech = await SpeechTranscriber.installedLocales.contains(supported) ? .installed : .missing
        } else {
            speech = .unsupported
        }
        guard let target, !target.isEmpty else { return Status(speech: speech, translation: nil) }
        let destination = Locale.Language(identifier: target)
        guard source.language.languageCode != destination.languageCode else { return Status(speech: speech, translation: nil) }
        let translation = await Self.translationStatus(from: source.language, to: destination)
        return Status(speech: speech, translation: translation)
    }
}

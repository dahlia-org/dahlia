import DahliaCapture
import Foundation

struct TestBatchSpeechRecognizer: BatchSpeechRecognizing {
    func recognize(audioURL _: URL, locale _: Locale) async throws -> [BatchSpeechRecognition] { [] }

    func recognize(audioSlices _: [BatchSpeechAudioSlice], locale _: Locale) async throws -> [BatchSpeechRecognition] {
        []
    }
}

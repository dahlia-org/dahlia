@preconcurrency import AVFoundation
import DahliaFoundation

/// recognizer が要求する形式と、開始前のrecognition sessionをまとめたprepare結果。
package struct PreparedProgressiveRecognitionSession {
    package let analyzerFormat: AVAudioFormat
    package let session: any ProgressiveRecognitionSession
    package init(analyzerFormat: AVAudioFormat, session: any ProgressiveRecognitionSession) {
        self.analyzerFormat = analyzerFormat
        self.session = session
    }

}

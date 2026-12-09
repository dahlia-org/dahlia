// swiftformat:disable:next redundantSendable
/// 録音セッションで有効にする文字起こし機能の組み合わせ。
package struct TranscriptionSessionPlan: Equatable {
    package let finalMode: TranscriptionMode
    package var liveSubtitlesEnabled: Bool
    package var liveTranscriptDraftEnabled = false
    /// 正本文字起こし、ライブ初版、またはライブ字幕のために逐次認識が必要か。
    package var requiresLiveRecognition: Bool {
        finalMode == .realtime || liveTranscriptDraftEnabled || liveSubtitlesEnabled
    }

    /// バッチ文字起こし用の音声を録音するか。
    package var recordsBatchAudio: Bool {
        finalMode == .batch
    }

    /// 逐次認識の結果を正本文字起こしとして永続化するか。
    package var persistsRealtimeTranscript: Bool {
        finalMode == .realtime || liveTranscriptDraftEnabled
    }

    /// 有効な各音源に対して生成する逐次認識器数。
    /// realtime + live でも常に1つだけとする。
    package var liveRecognizerCountPerSource: Int {
        requiresLiveRecognition ? 1 : 0
    }

    package var batchRecorderCountPerSource: Int {
        recordsBatchAudio ? 1 : 0
    }

    package init(finalMode: TranscriptionMode, liveSubtitlesEnabled: Bool, liveTranscriptDraftEnabled: Bool = false) {
        self.finalMode = finalMode
        self.liveSubtitlesEnabled = liveSubtitlesEnabled
        self.liveTranscriptDraftEnabled = liveTranscriptDraftEnabled
    }

}

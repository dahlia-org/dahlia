import Foundation

public extension L10n {

    // MARK: - Conversation Analytics

    static var liveTranscriptDraft: String { String(localized: "liveTranscriptDraft", bundle: bundle) }
    static var liveTranscriptDraftSectionTitle: String { String(localized: "liveTranscriptDraftSectionTitle", bundle: bundle) }
    static var automaticRecordingProcessing: String { String(localized: "automaticRecordingProcessing", bundle: bundle) }
    static var processingConfirmationTitle: String { String(localized: "録音を処理", bundle: bundle) }
    static var processingConfirmationDescription: String { String(localized: "保存した録音から文字起こしと要約を作成します。", bundle: bundle) }
    static var startProcessing: String { String(localized: "処理を開始", bundle: bundle) }
    static var processingLocalTranscription: String { String(localized: "processingLocalTranscription", bundle: bundle) }
    static var processingCloudTranscription: String { String(localized: "processingCloudTranscription", bundle: bundle) }
    static var processingDirectAudio: String { String(localized: "processingDirectAudio", bundle: bundle) }
    static var processingMethod: String { String(localized: "processingMethod", bundle: bundle) }
    static var processingUploading: String { String(localized: "processingUploading", bundle: bundle) }
    static var processingTranscribing: String { String(localized: "processingTranscribing", bundle: bundle) }
    static var processingSummarizing: String { String(localized: "processingSummarizing", bundle: bundle) }
    static var processingGenerating: String { String(localized: "processingGenerating", bundle: bundle) }
    static var processingSaving: String { String(localized: "processingSaving", bundle: bundle) }
    static var processingFailureDismissalFailed: String { String(localized: "processingFailureDismissalFailed", bundle: bundle) }
    static var processingCancelled: String { String(localized: "processingCancelled", bundle: bundle) }
    static var transcriptionModel: String { String(localized: "transcriptionModel", bundle: bundle) }
}

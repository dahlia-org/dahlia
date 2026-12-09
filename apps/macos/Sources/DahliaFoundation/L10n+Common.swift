import Foundation

public extension L10n {

    // MARK: - Common

    static var delete: String { String(localized: "Delete", bundle: bundle) }
    static var removeProjectAssignment: String { String(localized: "Remove from Project", bundle: bundle) }
    static var rename: String { String(localized: "Rename", bundle: bundle) }
    static var retry: String { String(localized: "Retry", bundle: bundle) }
    static var create: String { String(localized: "Create", bundle: bundle) }
    static var auto: String { String(localized: "Auto", bundle: bundle) }
    static var apply: String { String(localized: "Apply", bundle: bundle) }
    static var clear: String { String(localized: "Clear", bundle: bundle) }
    static var edit: String { String(localized: "Edit", bundle: bundle) }
    static var reload: String { String(localized: "Reload", bundle: bundle) }
    static var close: String { String(localized: "Close", bundle: bundle) }
    static var copyImage: String { String(localized: "Copy Image", bundle: bundle) }
    static var previousImage: String { String(localized: "Previous Image", bundle: bundle) }
    static var nextImage: String { String(localized: "Next Image", bundle: bundle) }
    static var done: String { String(localized: "Done", bundle: bundle) }
    static var select: String { String(localized: "Select", bundle: bundle) }
    static var selectAll: String { String(localized: "Select All", bundle: bundle) }
    static var download: String { String(localized: "Download", bundle: bundle) }
    static var imageInformation: String { String(localized: "Image Information", bundle: bundle) }
    static var capturedAt: String { String(localized: "Captured", bundle: bundle) }
    static var fileType: String { String(localized: "File Type", bundle: bundle) }
    static var fileSize: String { String(localized: "File Size", bundle: bundle) }
    static var imageDimensions: String { String(localized: "Dimensions", bundle: bundle) }
    static var layout: String { String(localized: "Layout", bundle: bundle) }
    static var large: String { String(localized: "Large", bundle: bundle) }
    static var small: String { String(localized: "Small", bundle: bundle) }
    static var deleteSelectedScreenshotsConfirmation: String { String(
        localized: "The selected screenshots will be permanently deleted. Screenshots used in the summary are protected.",
        bundle: bundle
    ) }
    static var screenshotUsedInSummary: String { String(localized: "Used in summary", bundle: bundle) }

    static func enlargeScreenshot(caption: String?) -> String {
        guard let caption else {
            return String(localized: "Enlarge screenshot", bundle: bundle)
        }
        return String(localized: "Enlarge screenshot: \(caption)", bundle: bundle)
    }

    static var search: String { String(localized: "Search", bundle: bundle) }
    static var searchResults: String { String(localized: "Search Results", bundle: bundle) }
    static var searchQueryTooBroad: String { String(localized: "Search query is too broad", bundle: bundle) }
    static var fullTextSearch: String { String(localized: "Full-text search", bundle: bundle) }
    static var searchIndexStatus: String { String(localized: "Search index status", bundle: bundle) }
    static var searchQueuePending: String { String(localized: "Pending search jobs", bundle: bundle) }
    static var searchQueueProcessing: String { String(localized: "Processing search jobs", bundle: bundle) }
    static var searchIndexProgress: String { String(localized: "Indexing progress", bundle: bundle) }
    static var searchIndexDescription: String { String(localized: "Search index description", bundle: bundle) }

    static var searchDictionarySettings: String { String(localized: "Search dictionary settings", bundle: bundle) }
    static var searchDictionary: String { String(localized: "Search dictionary", bundle: bundle) }
    static var searchDictionaryIPADIC: String { String(localized: "Search dictionary IPADIC", bundle: bundle) }
    static var searchActiveDictionary: String { String(localized: "Search active dictionary", bundle: bundle) }
    static var searchNeologdDownloadDescription: String { String(localized: "Search NEologd download description", bundle: bundle) }
    static var searchNeologdUpgradeRequired: String { String(localized: "Search NEologd upgrade required", bundle: bundle) }
    static var searchNeologdUnsupported: String { String(localized: "Search NEologd unsupported", bundle: bundle) }
    static var searchNeologdDownloaded: String { String(localized: "Search NEologd downloaded", bundle: bundle) }
    static var searchNeologdDownloadOnSelection: String { String(localized: "Search NEologd download on selection", bundle: bundle) }
    static var searchNeologdDownloading: String { String(localized: "Search NEologd downloading", bundle: bundle) }
    static var searchNeologdRefresh: String { String(localized: "Search NEologd refresh", bundle: bundle) }
    static var searchNeologdCatalogUnavailable: String { String(localized: "Search NEologd catalog unavailable", bundle: bundle) }
    static var searchUserDictionary: String { String(localized: "Search user dictionary", bundle: bundle) }
    static var searchUserDictionaryNone: String { String(localized: "Search user dictionary none", bundle: bundle) }
    static var searchUserDictionaryImport: String { String(localized: "Search user dictionary import", bundle: bundle) }
    static var searchUserDictionaryRemove: String { String(localized: "Search user dictionary remove", bundle: bundle) }
    static var searchUserDictionaryDescription: String { String(localized: "Search user dictionary description", bundle: bundle) }
    static var searchDictionaryRebuildRequired: String { String(localized: "Search dictionary rebuild required", bundle: bundle) }
    static var searchDictionaryScope: String { String(localized: "Search dictionary scope", bundle: bundle) }
    static var searchNeologdLicense: String { String(localized: "Search NEologd license", bundle: bundle) }
    static var searchDictionaryDownloadFailed: String { String(localized: "Search dictionary download failed", bundle: bundle) }
    static var searchDictionaryChecksumMismatch: String { String(localized: "Search dictionary checksum mismatch", bundle: bundle) }
    static var searchDictionaryInvalid: String { String(localized: "Search dictionary invalid", bundle: bundle) }
    static var searchUserDictionaryInvalid: String { String(localized: "Search user dictionary invalid", bundle: bundle) }

    static var searchDictionaryFile: String { String(localized: "Search dictionary file", bundle: bundle) }
    static var searchDictionaryReplace: String { String(localized: "Search dictionary replace", bundle: bundle) }
    static var searchDictionaryReplaceDescription: String { String(localized: "Search dictionary replace description", bundle: bundle) }
    static var searchDictionaryClearDescription: String { String(localized: "Search dictionary clear description", bundle: bundle) }

    static var searchRanking: String { String(localized: "Search ranking", bundle: bundle) }
    static var advancedSearchSettings: String { String(localized: "Advanced search settings", bundle: bundle) }
    static var searchRankingDescription: String { String(localized: "Search ranking description", bundle: bundle) }
    static var searchRankingPreset: String { String(localized: "Ranking preset", bundle: bundle) }
    static var searchRankingPresetStandard: String { String(localized: "Ranking preset standard", bundle: bundle) }
    static var searchRankingPresetCustom: String { String(localized: "Ranking preset custom", bundle: bundle) }
    static var searchRankingFieldExcluded: String { String(localized: "Excluded from search", bundle: bundle) }

    static func searchRankingWeight(_ weight: Double) -> String {
        String(format: "%.1f", weight)
    }

    static var searchBenchmark: String { String(localized: "Search benchmark", bundle: bundle) }
    static var searchBenchmarkDescription: String { String(localized: "Search benchmark description", bundle: bundle) }
    static var searchBenchmarkRun: String { String(localized: "Run benchmark", bundle: bundle) }
    static var searchBenchmarkReevaluate: String { String(localized: "Re-evaluate", bundle: bundle) }
    static var searchBenchmarkGenerating: String { String(localized: "Building the evaluation set", bundle: bundle) }
    static var searchBenchmarkEvaluating: String { String(localized: "Scoring ranking weights", bundle: bundle) }
    static var searchBenchmarkQueryCount: String { String(localized: "Evaluated queries", bundle: bundle) }
    static var searchBenchmarkCurrentScore: String { String(localized: "Current weights", bundle: bundle) }
    static var searchBenchmarkScoreFormat: String { String(localized: "Benchmark score format", bundle: bundle) }
    static var searchBenchmarkRecommendationFormat: String {
        String(localized: "Benchmark recommendation format", bundle: bundle)
    }

    static var searchBenchmarkApplyRecommendation: String { String(localized: "Apply recommended", bundle: bundle) }
    static var searchBenchmarkCurrentIsBest: String { String(localized: "Benchmark current is best", bundle: bundle) }
    static var searchBenchmarkNeedsMeetings: String { String(localized: "Benchmark needs meetings", bundle: bundle) }
    static var searchBenchmarkNoJudgments: String { String(localized: "Benchmark no judgments", bundle: bundle) }

    static var rebuildFullTextSearch: String { String(localized: "Rebuild full-text search", bundle: bundle) }

    static var searchIndexPending: String { String(localized: "Search index pending", bundle: bundle) }
    static var searchIndexMetadata: String { String(localized: "Indexing meeting metadata", bundle: bundle) }
    static var searchIndexReady: String { String(localized: "Search index ready", bundle: bundle) }
    static var searchIndexFailed: String { String(localized: "Search index failed", bundle: bundle) }
    static var searchIndexErrorFormat: String { String(localized: "Search index error format", bundle: bundle) }
    static var searchImageAnalysisErrorFormat: String { String(localized: "Last image analysis error format", bundle: bundle) }
    static var searchLegacyImageAnalysisError: String { String(
        localized: "Image analysis failed. This older error has no recorded details. Check the AI settings for the account.",
        bundle: bundle
    ) }
    static var searchInvalidImageAnalysisResponse: String { String(
        localized: "The image analysis response did not match the requested format.",
        bundle: bundle
    ) }
    static var searchInvalidImageAnalysisBatch: String { String(
        localized: "Image analysis requires exactly one screenshot per request.",
        bundle: bundle
    ) }
    static var actions: String { String(localized: "Actions", bundle: bundle) }
    static var status: String { String(localized: "Status", bundle: bundle) }

    static var dahlia: String { String(localized: "Dahlia", bundle: bundle) }
    static var anotherDahliaInstanceTitle: String { String(localized: "Dahlia Is Already Running", bundle: bundle) }
    static var anotherDahliaInstanceMessage: String { String(
        localized: "Another Dahlia process is already using the recording database. This process will now quit.",
        bundle: bundle
    ) }
    static var recordingStorageUnavailable: String { String(
        localized: "The recording storage is unavailable.",
        bundle: bundle
    ) }
    static var recordingAudioSessionActive: String { String(
        localized: "The recording is still active and cannot be changed.",
        bundle: bundle
    ) }
    static var recordingAudioAmbiguous: String { String(
        localized: "Multiple recording files exist and Dahlia cannot safely choose one.",
        bundle: bundle
    ) }
    static var recordingAudioDiskSpaceLow: String { String(
        localized: "Recording stopped because less than 1 GB of safe disk space remains.",
        bundle: bundle
    ) }
    static var recordingAudioIntegrityMismatch: String { String(
        localized: "The recording failed its integrity check.",
        bundle: bundle
    ) }
    static var recordingAudioInvalidPath: String { String(
        localized: "Dahlia refused an unsafe recording file path.",
        bundle: bundle
    ) }
    static var recordingAudioInvalidState: String { String(
        localized: "The recording is not in a state that allows this operation.",
        bundle: bundle
    ) }
    static var recordingAudioMissingSessionLease: String { String(
        localized: "The recording session lease is not held.",
        bundle: bundle
    ) }
    static var recordingAudioMissing: String { String(
        localized: "A recording file is missing.",
        bundle: bundle
    ) }
    static var recordingAudioFinalizationDelayed: String { String(
        localized: "Recording continues, but durable storage is temporarily delayed.",
        bundle: bundle
    ) }
    static var recordingAudioSafetyLimit: String { String(
        localized: "Recording stopped because the active segment reached its safety limit.",
        bundle: bundle
    ) }
    static var recordingAudioWriteQueueOverflow: String { String(
        localized: "Recording stopped because audio arrived faster than it could be stored.",
        bundle: bundle
    ) }
    static func recordingAudioStoppedWithDurableTime(reason: String, durableTime: String) -> String {
        String(
            localized: "\(reason) Audio through \(durableTime) is durable for every required source.",
            bundle: bundle
        )
    }

    static func recordingAudioRecoveryIncomplete(durableTime: String) -> String {
        String(
            localized: "The interrupted recording contains a damaged or missing interval. Audio through \(durableTime) is durable for every required source.",
            bundle: bundle
        )
    }

    static var language: String { String(localized: "Language", bundle: bundle) }
    static var join: String { String(localized: "Join", bundle: bundle) }
    static var expand: String { String(localized: "Expand", bundle: bundle) }
    static var collapse: String { String(localized: "Collapse", bundle: bundle) }
    static var back: String { String(localized: "Back", bundle: bundle) }
    static var backToApp: String { String(localized: "Back to App", bundle: bundle) }
    static var forward: String { String(localized: "Forward", bundle: bundle) }
    static var hideSidebar: String { String(localized: "Hide Sidebar", bundle: bundle) }
    static var showSidebar: String { String(localized: "Show Sidebar", bundle: bundle) }
}

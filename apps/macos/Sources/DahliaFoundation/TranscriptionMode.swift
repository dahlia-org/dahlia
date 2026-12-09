import Foundation

/// 録音セッションで使用する文字起こし方式。
package enum TranscriptionMode: String, CaseIterable, Codable, Sendable {
    case realtime
    case batch

    package nonisolated static let userDefaultsKey = "transcriptionMode"
    package nonisolated static let defaultMode: TranscriptionMode = .batch

    package var displayName: String {
        switch self {
        case .realtime: L10n.realtimeTranscription
        case .batch: L10n.batchTranscription
        }
    }
}

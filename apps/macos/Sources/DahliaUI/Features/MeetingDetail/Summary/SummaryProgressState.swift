import DahliaFoundation
import Foundation

/// 要約生成の各ステップの進捗状態を管理する。
@MainActor @Observable
package final class SummaryProgressState {
    package enum StepStatus {
        case pending
        case running
        case completed
        case skipped
        case failed(String)

        package var isTerminal: Bool {
            switch self {
            case .completed, .skipped, .failed: true
            default: false
            }
        }

        package var isSkipped: Bool {
            if case .skipped = self {
                true
            } else {
                false
            }
        }

        package var isFailed: Bool {
            if case .failed = self {
                true
            } else {
                false
            }
        }

        package var failureMessage: String? {
            if case let .failed(message) = self {
                message
            } else {
                nil
            }
        }

        package var accessibilityDescription: String {
            switch self {
            case .pending: L10n.waiting
            case .running: L10n.inProgress
            case .completed: L10n.completed
            case .skipped: L10n.skipped
            case let .failed(message): message
            }
        }
    }

    package var workspaceExport: StepStatus = .pending
    package var summaryGeneration: StepStatus = .pending
    package var transcription: StepStatus = .skipped
    package var transcriptionProgress: Double?

    /// 全ステップが完了・失敗・スキップのいずれかに到達したか。
    package var isAllDone: Bool {
        workspaceExport.isTerminal
            && summaryGeneration.isTerminal
            && transcription.isTerminal
    }

}

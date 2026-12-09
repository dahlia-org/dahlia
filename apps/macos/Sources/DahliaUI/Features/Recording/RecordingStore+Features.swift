import AppKit
import CoreAudio
import CoreMedia
import DahliaAI
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Observation
import Speech
import SwiftUI
import UniformTypeIdentifiers

package extension RecordingStore {

    func updateRecordingWorkspace(_ workspaceURL: URL?) {
        guard var context = recordingContext else { return }
        context.workspaceURL = workspaceURL
        context.projectURL = context.projectName.flatMap { workspaceURL?.appending(path: $0, directoryHint: .isDirectory) }
        recordingContext = context
    }

    var store: TranscriptStore {
        get { details.store }
        set { details.store = newValue }
    }

    var currentMeetingId: UUID? {
        get { details.currentMeetingId }
        set { details.currentMeetingId = newValue }
    }

    var currentProjectURL: URL? {
        get { details.currentProjectURL }
        set { details.currentProjectURL = newValue }
    }

    var currentProjectId: UUID? {
        get { details.currentProjectId }
        set { details.currentProjectId = newValue }
    }

    var currentProjectName: String? {
        get { details.currentProjectName }
        set { details.currentProjectName = newValue }
    }

    var currentWorkspaceURL: URL? {
        get { details.currentWorkspaceURL }
        set { details.currentWorkspaceURL = newValue }
    }

    var draftMeeting: DraftMeeting? {
        get { details.draftMeeting }
        set { details.draftMeeting = newValue }
    }

    var pendingDraftMaterializations: [DraftMeetingMaterialization] {
        get { details.pendingDraftMaterializations }
        set { details.pendingDraftMaterializations = newValue }
    }

    var currentDbQueue: (any WriteDatabase)? {
        get { details.currentDbQueue }
        set { details.currentDbQueue = newValue }
    }

    var documentPersistence: DocumentPersistence? {
        get { details.documentPersistence }
        set { details.documentPersistence = newValue }
    }

    var documentDatabaseQueue: (any WriteDatabase)? { details.documentDatabaseQueue }
    var currentMeetingHasTranscriptSegments: Bool {
        get { details.currentMeetingHasTranscriptSegments }
        set { details.currentMeetingHasTranscriptSegments = newValue }
    }

    var hasDraftMeeting: Bool { details.hasDraftMeeting }
    var draftMeetingTitle: String { details.draftMeetingTitle }
    var isViewingHistory: Bool { details.isViewingHistory }
    var selectedProjectName: String? { details.selectedProjectName }

    /// 録音コンテキストをバックアップする（初回ナビゲーション時のみ）。
    func saveRecordingContextIfNeeded() {
        guard recordingContext == nil else { return }
        recordingContext = RecordingContext(
            meetingId: currentMeetingId,
            store: store,
            projectURL: currentProjectURL,
            projectId: currentProjectId,
            projectName: currentProjectName,
            workspaceURL: currentWorkspaceURL,
            dbQueue: currentDbQueue,
            batchTranscriptionState: batch.batchTranscriptionState
        )
    }

    // UI 状態をリセットし、次の文字起こし読み込みに備える。

    // 現在の文字起こしコンテキスト（ID・プロジェクト情報）をセットする。

}

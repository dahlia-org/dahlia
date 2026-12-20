import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class ChatSessionController: Identifiable {
    package let composer = ChatComposerState()
    package let timeline = ChatTimelineState()
    package let turnControl = ChatTurnControlState()
    package let approval = ChatApprovalState()

    package let id: ChatSessionID
    package let accountID: String
    package var contextWorkspaceID: UUID? { settings.currentWorkspace?.id }
    package var isReadOnly = false
    package var backendThreadID: String? {
        didSet {
            guard let backendThreadID, backendThreadID != oldValue else { return }
            for handler in backendThreadDidBindHandlers.values {
                handler(backendThreadID)
            }
        }
    }

    package var parentThread: ChatThreadSummary?
    package var intakeContext: ChatIntakeContext?
    package var didStartBackendThread = false
    package var title: String

    package var errorMessage: String? {
        get { turnControl.operationErrorMessage ?? turnControl.failedSubmission?.message ?? composer.modelPreparationErrorMessage }
        set {
            turnControl.operationErrorMessage = newValue
            composer.modelPreparationErrorMessage = nil
        }
    }

    package var canDecidePendingApproval: Bool {
        guard let pendingApproval = approval.pendingApproval else { return false }
        return approval.approvalDecisionReadyID == pendingApproval.id
            && approval.respondingApprovalID == nil
            && !turnControl.isStopRequested
    }

    package var canShowEditableEmptyState: Bool {
        !turnControl.needsRestore && !turnControl.isRestoring && !isReadOnly
    }

    @ObservationIgnored let service: any ChatServicing
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let contextProvider: any ChatContextProviding
    @ObservationIgnored let streamingUpdateInterval: Duration
    @ObservationIgnored let usageTelemetryReporter: UsageTelemetryReporter
    package var deliveryMode: ChatDeliveryMode {
        get { settings.chatDeliveryMode }
        set { settings.chatDeliveryMode = newValue }
    }

    package enum ThreadBindingObserver: Hashable { case navigation, liveCanvas }
    @ObservationIgnored var backendThreadDidBindHandlers: [ThreadBindingObserver: @MainActor (String) -> Void] = [:]
    @ObservationIgnored var threadDidStartHandler: (@MainActor () -> Void)?
    @ObservationIgnored var generationCompletionHandler: (@MainActor () -> Void)?
    @ObservationIgnored let workspaceSettings: WorkspaceAISettingsModel

    package var hasRecoverablePendingInputs: Bool {
        !turnControl.pendingManualInputs.isEmpty && (errorMessage == nil || backendThreadID != nil)
    }

    package var hasPendingGenerationWork: Bool {
        let hasReachablePendingInput = !turnControl.isQueuePaused && composer.editingPendingInputID == nil && hasRecoverablePendingInputs
        return turnControl.isGenerating
            || turnControl.isTurnCleanupPending
            || turnControl.steerTask != nil
            || hasReachablePendingInput
    }

    package init(
        id: ChatSessionID = ChatSessionID(),
        accountID: String? = nil,
        backendThreadID: String? = nil,
        title: String = "",
        messages: [ChatMessage] = [],
        modelID: String? = nil,
        effort: String? = nil,
        approvalMethod: ChatApprovalMethod? = nil,
        service: any ChatServicing,
        settings: AppSettings = AppSettings(),
        workspaceSettings: WorkspaceAISettingsModel? = nil,
        contextProvider: any ChatContextProviding = ChatContextProvider(),
        streamingUpdateInterval: Duration = .milliseconds(50),
        usageTelemetryReporter: @escaping UsageTelemetryReporter = { event in
            ApplicationDiagnostics.record(event)
        }
    ) {
        self.id = id
        let workspaceSettings = workspaceSettings ?? settings.workspaceAISettings
        let resolvedWorkspaceID = settings.currentWorkspace?.id
        let usesWorkspaceSettings = workspaceSettings.workspaceID == resolvedWorkspaceID
        self.accountID = accountID ?? AppAccount.key
        self.backendThreadID = backendThreadID
        self.title = title
        self.service = service
        self.settings = settings
        self.workspaceSettings = workspaceSettings
        self.contextProvider = contextProvider
        self.streamingUpdateInterval = streamingUpdateInterval
        self.usageTelemetryReporter = usageTelemetryReporter
        self.timeline.messages = messages
        self.composer.selectedModelID = modelID ?? (usesWorkspaceSettings ? workspaceSettings.chatModelID : settings.chatModelID)
        self.composer.selectedEffort = effort ?? (usesWorkspaceSettings ? workspaceSettings.chatReasoningEffort : settings.chatReasoningEffort)
        self.approval.selectedApprovalMethod = approvalMethod ?? .autoReview
        self.turnControl.needsRestore = backendThreadID != nil && messages.isEmpty && approvalMethod == nil
        timeline.conversationWindow.update(in: timeline.conversationMessages)
    }

}

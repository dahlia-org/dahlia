import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class ChatSessionModel: Identifiable {
    package let id: ChatSessionID
    package let accountID: String
    package var contextWorkspaceID: UUID? { settings.currentWorkspace?.id }
    package var isReadOnly = false
    package var backendThreadID: String? {
        didSet {
            guard let backendThreadID, backendThreadID != oldValue else { return }
            backendThreadDidBindHandler?(backendThreadID)
        }
    }

    package var parentThread: ChatThreadSummary?
    /// The source and agent shown in the intake breadcrumb.
    package var intakeContext: ChatIntakeContext?
    package var didStartBackendThread = false
    package var title: String
    package var messages: [ChatMessage] {
        didSet { conversationWindow.update(in: conversationMessages) }
    }

    package var preparingUserMessage: ChatMessage? {
        didSet { conversationWindow.update(in: conversationMessages) }
    }

    package var conversationWindow = ChatConversationWindow()

    package var conversationMessages: [ChatMessage] {
        guard let preparingUserMessage else { return messages }
        return messages + [preparingUserMessage]
    }

    package var earlierMessagesCursor: String?
    package var lastLoadedItemSeq: Int64?
    package var isLoadingEarlierMessages = false
    package var earlierMessagesError: String?
    package var draft = ""
    /// Armed by `/clear`: the next turn starts a new Pi session while this thread and its history stay.
    package var startsFreshSession = false

    package var selectedModelID: String
    package var selectedEffort: String
    package var selectedApprovalMethod: ChatApprovalMethod
    package var models: [AIModel] = []
    package var isLoading = false
    package var isRestoring = false
    @ObservationIgnored var historySynchronizationGeneration = 0
    /// The service's latest state of this thread, set by the coordinator.
    @ObservationIgnored var runtimeState: ChatRuntimeState?
    /// The last run this view showed to its end, and the last settled run it reloaded history for.
    @ObservationIgnored var displayedRunID: UUID?
    @ObservationIgnored var synchronizedRunID: UUID?
    /// True while this view follows a run it did not start; such a run never changes the user's model or effort.
    @ObservationIgnored var isFollowingRun = false
    /// Set when this view lost events of a run; cleared once it has the run's snapshot or its saved history.
    @ObservationIgnored var lostRunEvents = false
    package var needsRestore: Bool
    package var isGenerating = false
    package var operationErrorMessage: String?
    package var modelPreparationErrorMessage: String?

    package var errorMessage: String? {
        get { operationErrorMessage ?? failedSubmission?.message ?? modelPreparationErrorMessage }
        set {
            operationErrorMessage = newValue
            modelPreparationErrorMessage = nil
        }
    }

    package var noticeMessage: String?
    /// MCP servers the open chat process cannot use until the user signs in; reported again at each turn.
    package var mcpServersNeedingSignIn: [String] = []
    package var toolActivity: ChatToolActivity?
    package var activeTurnID: String?
    package var activeTurnHandleID: UUID?
    package var pendingApprovals: [ChatApprovalRequest] = []
    package var pendingUserInput: ChatUserInputRequest?
    package var respondingApprovalID: String?
    package var respondingUserInputID: String?
    package var isPreparingTurn = false
    package var isAwaitingTurnOutput = false
    package var isFinalizingTurn = false
    package var lastSubmittedText: String?
    package var attachedImages: [ChatImageAttachment] = []
    package var pendingImagePreparationCount = 0
    package var availableMeetingReferences: [ChatMeetingReference] = []
    package var selectedMeetingReferenceIDs: [UUID] = []
    package var selectedThreadReferences: [ChatThreadSummary] = []
    package var meetingNamesByID: [UUID: String] = [:]
    package var meetingReferencesByID: [UUID: ChatMeetingReference] = [:]

    package var pendingApproval: ChatApprovalRequest? {
        pendingApprovals.first
    }

    package var canDecidePendingApproval: Bool {
        guard let pendingApproval else { return false }
        return approvalDecisionReadyID == pendingApproval.id
            && respondingApprovalID == nil
            && !isStopRequested
    }

    package var showsStandaloneThinking: Bool {
        // A running compaction shows its own progress row.
        isGenerating && !isCompacting && (isPreparingTurn || isAwaitingTurnOutput || isFinalizingTurn)
    }

    /// A selected history thread's permissions are unknown until restoration finishes.
    package var canShowEditableEmptyState: Bool {
        !needsRestore && !isRestoring && !isReadOnly
    }

    package var isCompacting = false

    @ObservationIgnored let service: any ChatServicing
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let contextProvider: any ChatContextProviding
    @ObservationIgnored let streamingUpdateInterval: Duration
    @ObservationIgnored let usageTelemetryReporter: UsageTelemetryReporter
    @ObservationIgnored var isStopRequested = false
    package var isTurnCleanupPending = false
    @ObservationIgnored var isRequestingTurnHandle = false
    @ObservationIgnored var isReleased = false
    @ObservationIgnored var didUnsubscribe = false
    @ObservationIgnored var threadLeaseID: UUID?
    @ObservationIgnored var approvalDecisionReadyID: String?
    @ObservationIgnored var approvalRearmTask: Task<Void, Never>?
    package var deliveryMode: ChatDeliveryMode {
        get { settings.chatDeliveryMode }
        set { settings.chatDeliveryMode = newValue }
    }

    package var isQueuePaused = false
    package var editingPendingInputID: UUID?
    package var pendingInputEditDraft = ""
    package var pendingInputEditImages: [ChatImageAttachment] = []
    package var pendingManualInputs: [ChatManualSubmission] = []
    @ObservationIgnored var preparingSubmission: (input: ChatManualSubmission, fromQueue: Bool)?
    @ObservationIgnored var preparingManualComposerSnapshot: ChatComposerSnapshot?
    @ObservationIgnored var lastManualSubmission: ChatManualSubmission?
    package var activeSteeringManualSubmission: ChatManualSubmission?
    @ObservationIgnored var referenceWorkspaceIDs: [UUID: UUID] = [:]
    @ObservationIgnored var activeTurnSupportsImages: Bool?
    @ObservationIgnored var activeTurnIsCommand = false
    @ObservationIgnored var activeSubmissionID: UUID?
    @ObservationIgnored var activeResponseID: String?
    @ObservationIgnored var activeOutputItemIDs: Set<String> = []
    @ObservationIgnored var turnOutputGeneration: UInt = 0
    @ObservationIgnored var turnTask: Task<Void, Never>?
    @ObservationIgnored var steerTask: Task<Void, Never>?
    package struct SubmissionFailure {
        package let input: ChatManualSubmission
        package let message: String?

        package init(input: ChatManualSubmission, message: String? = nil) {
            self.input = input
            self.message = message
        }
    }

    package var failedSubmission: SubmissionFailure?
    @ObservationIgnored var backendThreadDidBindHandler: (@MainActor (String) -> Void)?
    @ObservationIgnored var threadDidStartHandler: (@MainActor () -> Void)?
    @ObservationIgnored var generationCompletionHandler: (@MainActor () -> Void)?
    @ObservationIgnored var syncedApprovalMethod: ChatApprovalMethod?
    @ObservationIgnored var approvalMethodUpdateTask: Task<Void, Never>?
    @ObservationIgnored var approvalMethodUpdateErrorMessage: String?
    @ObservationIgnored var approvalMethodSelectionGeneration: UInt = 0
    @ObservationIgnored var restoreSelectionGeneration: UInt?
    @ObservationIgnored var restoreTask: Task<Void, Never>?
    @ObservationIgnored let workspaceSettings: WorkspaceAISettingsModel
    @ObservationIgnored var preparedModelsGeneration: Int?

    package var hasRecoverablePendingInputs: Bool {
        !pendingManualInputs.isEmpty && (errorMessage == nil || backendThreadID != nil)
    }

    package var hasPendingGenerationWork: Bool {
        let hasReachablePendingInput = !isQueuePaused && editingPendingInputID == nil && hasRecoverablePendingInputs
        return isGenerating
            || isTurnCleanupPending
            || steerTask != nil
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
        self.messages = messages
        self.selectedModelID = modelID ?? (usesWorkspaceSettings ? workspaceSettings.chatModelID : settings.chatModelID)
        self.selectedEffort = effort ?? (usesWorkspaceSettings ? workspaceSettings.chatReasoningEffort : settings.chatReasoningEffort)
        self.selectedApprovalMethod = approvalMethod ?? .autoReview
        self.needsRestore = backendThreadID != nil && messages.isEmpty && approvalMethod == nil
        self.service = service
        self.settings = settings
        self.workspaceSettings = workspaceSettings
        self.contextProvider = contextProvider
        self.streamingUpdateInterval = streamingUpdateInterval
        self.usageTelemetryReporter = usageTelemetryReporter
        conversationWindow.update(in: conversationMessages)
    }

}

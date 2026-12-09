import Foundation

package struct ChatRunRecord: Codable, Sendable {
    package var id: UUID
    package var threadID: String
    package var requestedByThreadID: String?
    package var rootRunID: UUID
    package var status: String
    package var input: String
    package var model: String?
    package var effort: String
    package var approvalMethod: String
    package var clientRequestID: String?
    package var resultDeliveredAt: Date?
    package var createdAt: Date
    package var resultExcerpt = ""
    package var suppressAutomaticNotification = false
    /// The user stopped this run; results of work it started never restart its thread.
    package var stoppedByUser = false
    package var origin = "user"
    package var profile = "interactive"
    package var startedAt: Date?
    package var completedAt: Date?
    package var requestedByRunID: UUID?
    /// Acceptance position on the same sequence as actual starts.
    package var logicalSequence: Int64?
    /// Actual first-start order, inherited by continuations; createdAt remains this attempt's timestamp.
    package var executionSequence: Int64?
    /// Finish captured with a saved follow-up; only replaying this input can confirm it after restart.
    package var recoverySteerFinishID: String?

    package init(
        id: UUID,
        threadID: String,
        requestedByThreadID: String? = nil,
        rootRunID: UUID,
        status: String,
        input: String,
        model: String? = nil,
        effort: String,
        approvalMethod: String,
        clientRequestID: String? = nil,
        resultDeliveredAt: Date? = nil,
        createdAt: Date,
        resultExcerpt: String = "",
        suppressAutomaticNotification: Bool = false,
        stoppedByUser: Bool = false,
        origin: String = "user",
        profile: String = "interactive",
        startedAt: Date? = nil,
        completedAt: Date? = nil,
        requestedByRunID: UUID? = nil,
        logicalSequence: Int64? = nil,
        executionSequence: Int64? = nil,
        recoverySteerFinishID: String? = nil
    ) {
        self.id = id
        self.threadID = threadID
        self.requestedByThreadID = requestedByThreadID
        self.rootRunID = rootRunID
        self.status = status
        self.input = input
        self.model = model
        self.effort = effort
        self.approvalMethod = approvalMethod
        self.clientRequestID = clientRequestID
        self.resultDeliveredAt = resultDeliveredAt
        self.createdAt = createdAt
        self.resultExcerpt = resultExcerpt
        self.suppressAutomaticNotification = suppressAutomaticNotification
        self.stoppedByUser = stoppedByUser
        self.origin = origin
        self.profile = profile
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.requestedByRunID = requestedByRunID
        self.logicalSequence = logicalSequence
        self.executionSequence = executionSequence
        self.recoverySteerFinishID = recoverySteerFinishID
    }
}

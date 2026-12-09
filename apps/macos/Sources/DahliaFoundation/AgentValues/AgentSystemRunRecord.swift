import Foundation

/// One unattended run of a system task (the skill Curator, a review). Kept apart from chat threads, with its own retention.
package struct AgentSystemRunRecord: Codable, Identifiable, Sendable {
    package var id: String
    package var accountID: String
    package var task: String
    package var status: String
    package var summary: String
    package var report: String
    package var startedAt: Date
    package var finishedAt: Date?

    package init(
        id: String,
        accountID: String,
        task: String,
        status: String,
        summary: String,
        report: String,
        startedAt: Date,
        finishedAt: Date? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.task = task
        self.status = status
        self.summary = summary
        self.report = report
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}

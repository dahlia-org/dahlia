import DahliaDomain
import DahliaFoundation
import Foundation

package extension AgentLearningEngine {
    typealias ReviewSnapshot = AgentLearningStore.ReviewSnapshot

    func enqueueReview(_ run: AgentLearningStore.Turn, account: String, launch: ReviewSnapshot) throws {
        if try learningStore().enqueueReview(run, account: account, launch: launch) {
            runtime.reportLearningError(
                PiRuntimeError.turnFailed("Learning review skipped a range that kept failing."),
                source: "agentReviewSkippedRange"
            )
        }
    }
}

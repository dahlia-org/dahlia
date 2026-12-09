import DahliaDomain
import Observation

/// A graph-owned restore fence, shared by recording and backup surfaces.
@MainActor
@Observable
package final class BackupRestoreState {
    package var outcome: BackupRestoreStartupOutcome = .none
    package private(set) var isPreparing = false
    package init() {}

    package func beginPreparation() -> Bool {
        guard !isPreparing else { return false }
        isPreparing = true
        return true
    }

    package func cancelPreparation() { isPreparing = false }
}

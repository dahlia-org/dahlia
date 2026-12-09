import DahliaDomain
import Foundation
import Observation

/// The Workspace's most recently updated meetings. Reads off MainActor; only the latest read is applied.
@MainActor
@Observable
package final class RecentMeetingsModel {
    package init() {}

    package typealias Item = WorkspaceReadStore.RecentMeeting

    package private(set) var items: [Item] = []
    private var workspaceID: UUID?
    private var observation: Task<Void, Never>?

    package func show(workspaceID: UUID?, store: WorkspaceReadStore?) {
        guard workspaceID != self.workspaceID else { return }
        observation?.cancel()
        self.workspaceID = workspaceID
        items = []
        guard let workspaceID, let store else { return }
        observation = Task { [weak self] in
            do {
                for try await items in store.recentMeetings(workspaceID: workspaceID, limit: 5) {
                    guard !Task.isCancelled, self?.workspaceID == workspaceID else { return }
                    self?.items = items
                }
            } catch {
                // The page keeps its last list if observation stops.
            }
        }
    }

    isolated deinit {
        observation?.cancel()
    }
}

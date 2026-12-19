import DahliaAI
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class AgentInboxModel {
    package static let pageSize = 30
    package private(set) var itemLimit = pageSize
    package private(set) var observationID = 0
    package private(set) var items: [AgentItemRecord] = []
    package private(set) var agents: [String: AgentRecord] = [:]
    package private(set) var taskThreads: [String: String] = [:]
    package private(set) var hasMoreItems = false
    package private(set) var hasLoaded = false
    package private(set) var isBusy = false
    package private(set) var error: String?
    package private(set) var actionErrors: [String: String] = [:]
    package var answers: [String: String] = [:]
    private let service: ChatSessionEngine

    package init(service: ChatSessionEngine) { self.service = service }

    package func observe(in inbox: AgentInboxService) async {
        let generation = observationID
        let limit = itemLimit
        do {
            for try await snapshot in inbox.itemChanges(limit: limit + 1) {
                guard !Task.isCancelled, observationID == generation else { return }
                let visible = Array(snapshot.items.prefix(limit))
                if items != visible { items = visible }
                if agents != snapshot.agents { agents = snapshot.agents }
                if taskThreads != snapshot.taskThreads { taskThreads = snapshot.taskThreads }
                hasMoreItems = snapshot.items.count > limit
                hasLoaded = true
                error = nil
            }
        } catch {
            guard !Task.isCancelled, observationID == generation else { return }
            self.error = error.localizedDescription
        }
    }

    package func loadMoreItems() {
        itemLimit += Self.pageSize
        retry()
    }

    package func retry() { observationID += 1 }

    package func answer(_ item: AgentItemRecord, with text: String) async {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        await settle(item, answer: text)
    }

    package func dismiss(_ item: AgentItemRecord) async { await settle(item, answer: nil) }

    private func settle(_ item: AgentItemRecord, answer: String?) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await service.orchestrator.updateAlwaysOnSettings(item.agentID) { inbox in
                if let answer {
                    _ = try inbox.answer(itemID: item.id, revision: item.revision, answer: answer)
                } else {
                    _ = try inbox.dismiss(itemID: item.id, revision: item.revision)
                }
            }
            answers[item.id] = nil
            actionErrors[item.id] = nil
        } catch { actionErrors[item.id] = error.localizedDescription }
    }
}

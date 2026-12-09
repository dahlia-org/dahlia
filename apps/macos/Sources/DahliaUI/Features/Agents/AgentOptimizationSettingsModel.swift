import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

/// Account settings: bounded system-task history, plus skill curation data on the Skills page.
@MainActor
@Observable
package final class AgentOptimizationSettingsModel {
    package static let pageSize = 20
    package let tasks: [String]
    /// The newest runs of each requested task.
    package var runs: [String: [AgentSystemRunRecord]] = [:]
    package var hasMoreRuns: Set<String> = []
    package var archived: [String] = []
    /// Unlocked account skills, the ones the skill optimizer may rewrite.
    package var optimizableSkills: [String] = []
    package var error: String?
    package var isBusy = false
    private var limits: [String: Int] = [:]

    private let service: ChatSessionEngine

    package init(tasks: [String] = ["skillReview", "curator", "optimizer", "review"], service: ChatSessionEngine) {
        self.service = service
        self.tasks = tasks
    }

    package func refresh() async {
        do {
            let skills = try await self.service.skillService()
            let key = AppAccount.key
            let limits = Dictionary(uniqueKeysWithValues: tasks.map { ($0, self.limits[$0] ?? Self.pageSize) })
            // One extra row tells whether another page exists; the task index keeps this independent of history size.
            let rows = try await self.service.learning.systemRuns(account: key, limits: limits)
            runs = Dictionary(uniqueKeysWithValues: rows.map { task, rows in (task, Array(rows.prefix(limits[task] ?? Self.pageSize))) })
            hasMoreRuns = Set(rows.compactMap { task, rows in rows.count > (limits[task] ?? Self.pageSize) ? task : nil })
            guard tasks.contains("curator") || tasks.contains("optimizer") else { return }
            let states = try await skills.curationStates(account: key)
            archived = states.filter { $0.state == "archived" }.map(\.name)
            let locked = Set(states.filter(\.locked).map(\.name))
            let root = try await self.service.skillsRoot()
            optimizableSkills = await Self.availableSkills(root: root, locked: locked)
        } catch { self.error = error.localizedDescription }
    }

    package func loadMore(_ task: String) async {
        limits[task, default: Self.pageSize] += Self.pageSize
        await refresh()
    }

    package func restore(_ name: String) async {
        guard !isBusy else { return }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            let service = try await self.service.skillService()
            let root = try await self.service.skillsRoot()
            try await service.restore(name: name, account: AppAccount.key, root: root)
        } catch { self.error = error.localizedDescription }
        await refresh()
    }

    @concurrent
    private nonisolated static func availableSkills(root: URL, locked: Set<String>) async -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter {
            AgentSkillService.validName($0) && !locked.contains($0)
                && FileManager.default.fileExists(atPath: root.appending(path: $0).appending(path: "SKILL.md").path)
        }.sorted()

    }

}

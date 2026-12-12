/// Each calendar owns its task. A caller leaving must not cancel a refresh shared with other views.
@MainActor
final class CalendarRefresh {
    private var task: Task<Void, Never>?

    func run(force: Bool, hasSnapshot: Bool, operation: @escaping @MainActor () async -> Void) async {
        if !force, let task, !task.isCancelled {
            if !hasSnapshot { await task.value }
            return
        }
        if force { task?.cancel() }
        let next = Task { await operation() }
        task = next
        await next.value
        if task == next { task = nil }
    }

    func waitForCompletion() async {
        await task?.value
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

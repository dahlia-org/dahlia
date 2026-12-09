import Foundation

/// Owns unattended chores and their cancellation. One slow chore never delays another chore's schedule.
package actor Housekeeping {
    package struct Chore: Sendable {
        package let name: String
        package let everyTicks: Int
        package var firstTick = 0
        package let run: @Sendable () async -> Void

        package init(name: String, everyTicks: Int, firstTick: Int = 0, run: @escaping @Sendable () async -> Void) {
            self.name = name
            self.everyTicks = everyTicks
            self.firstTick = firstTick
            self.run = run
        }
    }

    package static let tick: Duration = .seconds(60)
    private let interval: Duration
    private var loop: Task<Void, Never>?
    private var running: [String: Task<Void, Never>] = [:]
    private var stopping: Task<Void, Never>?

    package init(interval: Duration = Housekeeping.tick) {
        self.interval = interval
    }

    package func start(_ chores: [Chore]) {
        guard loop == nil, stopping == nil else { return }
        let interval = interval
        loop = Task(priority: .utility) { [weak self] in
            var count = 0
            while !Task.isCancelled {
                await self?.runDueChores(chores, at: count)
                count += 1
                do { try await Task.sleep(for: interval) } catch { return }
            }
        }
    }

    private func runDueChores(_ chores: [Chore], at count: Int) {
        guard stopping == nil, !Task.isCancelled else { return }
        for chore in chores where Self.isDue(chore, at: count) && running[chore.name] == nil {
            running[chore.name] = Task(priority: .utility) { [weak self] in
                guard !Task.isCancelled else { return }
                await chore.run()
                await self?.finished(chore.name)
            }
        }
    }

    private func finished(_ name: String) {
        running[name] = nil
    }

    package func stop() async {
        if let stopping { return await stopping.value }
        let loop = loop
        let tasks = Array(running.values)
        loop?.cancel()
        for task in tasks {
            task.cancel()
        }
        let stopping = Task {
            await loop?.value
            for task in tasks {
                await task.value
            }
        }
        self.stopping = stopping
        await stopping.value
        self.loop = nil
        running.removeAll()
        self.stopping = nil
    }

    package nonisolated static func isDue(_ chore: Chore, at count: Int) -> Bool {
        count >= chore.firstTick && (count - chore.firstTick).isMultiple(of: max(1, chore.everyTicks))
    }
}

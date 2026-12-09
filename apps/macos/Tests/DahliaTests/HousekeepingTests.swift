@testable import DahliaAI
#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    @MainActor
    struct HousekeepingTests {
        @Test
        func slowChoreDoesNotBlockOtherChoresOrOverlapItself() async {
            let scheduler = Housekeeping(interval: .milliseconds(5))
            let (release, resume) = AsyncStream<Void>.makeStream()
            var slowStarts = 0
            var fastStarts = 0
            await scheduler.start([
                .init(name: "slow", everyTicks: 1) {
                    await MainActor.run { slowStarts += 1 }
                    for await _ in release {
                        break
                    }
                },
                .init(name: "fast", everyTicks: 1) {
                    await MainActor.run { fastStarts += 1 }
                },
            ])
            #expect(await pollUntil { fastStarts >= 3 && slowStarts == 1 })
            #expect(slowStarts == 1)
            resume.finish()
            await scheduler.stop()
            let stopped = fastStarts
            // stop is idempotent and joins work before a later lifecycle can start.
            await scheduler.stop()
            #expect(fastStarts == stopped)
        }

        @Test
        func stopCancelsAndJoinsRunningChoresAndAllowsRestart() async {
            let scheduler = Housekeeping(interval: .milliseconds(5))
            var started = false
            var cancelled = false
            await scheduler.start([
                .init(name: "pending", everyTicks: 1) {
                    await MainActor.run { started = true }
                    do { try await Task.sleep(for: .seconds(60)) } catch {}
                    await MainActor.run { cancelled = Task.isCancelled }
                },
            ])
            #expect(await pollUntil { started })
            await scheduler.stop()
            #expect(cancelled)
            var restarted = false
            await scheduler.start([.init(name: "pending", everyTicks: 1) {
                await MainActor.run { restarted = true }
            }])
            #expect(await pollUntil { restarted })
            await scheduler.stop()
        }
    }
#endif

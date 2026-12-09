import Foundation
@testable import DahliaUI
#if canImport(Testing)
    import Testing

    @MainActor
    struct DahliaWebSurfaceHostTests {
        @Test func cancelledDocumentRecoveryCannotRetireItsReplacement() async throws {
            let host = DahliaWebSurfaceHost(messageName: "document")
            let first = RecoveryGate()
            let second = RecoveryGate()
            let firstTask = try #require(host.recoverDocument { await first.wait() })
            await first.waitUntilStarted()
            #expect(host.recoverDocument {} == nil)
            host.stop()
            let secondTask = try #require(host.recoverDocument { await second.wait() })
            await second.waitUntilStarted()
            // The previous owner ignores cancellation while it finishes saving accepted edits.
            await first.open()
            await firstTask.value
            #expect(host.recoverDocument {} == nil)
            await second.open()
            await secondTask.value
            let next = try #require(host.recoverDocument {})
            await next.value
        }

        private actor RecoveryGate {
            private var continuation: CheckedContinuation<Void, Never>?
            private var started: [CheckedContinuation<Void, Never>] = []

            func wait() async {
                await withCheckedContinuation { continuation in
                    self.continuation = continuation
                    for observer in started {
                        observer.resume()
                    }
                    started.removeAll()
                }
            }

            func waitUntilStarted() async {
                if continuation != nil { return }
                await withCheckedContinuation { started.append($0) }
            }

            func open() {
                continuation?.resume()
                continuation = nil
            }
        }
    }
#endif

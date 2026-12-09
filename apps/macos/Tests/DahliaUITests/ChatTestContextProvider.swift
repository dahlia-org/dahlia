import DahliaAI
import DahliaFoundation
import Foundation
@testable import Dahlia
@testable import DahliaUI

#if canImport(Testing)
    @MainActor
    final class TestChatContextProvider: ChatContextProviding {
        var context: ChatContext?
        var error: PiRuntimeError?
        var requestCount = 0
        private var shouldBlock: Bool
        private var continuation: CheckedContinuation<Void, Never>?

        init(
            context: ChatContext? = nil,
            error: PiRuntimeError? = nil,
            shouldBlock: Bool = false
        ) {
            self.context = context
            self.error = error
            self.shouldBlock = shouldBlock
        }

        func currentContext(workspaceID _: UUID) async throws -> ChatContext? {
            requestCount += 1
            if shouldBlock {
                await withCheckedContinuation { continuation in
                    self.continuation = continuation
                }
            }
            if let error {
                throw error
            }
            return context
        }

        func resume() {
            shouldBlock = false
            continuation?.resume()
            continuation = nil
        }

        func block() {
            shouldBlock = true
        }
    }
#endif

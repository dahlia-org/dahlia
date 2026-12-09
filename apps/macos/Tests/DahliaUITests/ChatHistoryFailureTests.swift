import DahliaFoundation
import DahliaStorage
import Foundation
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct ChatHistoryFailureTests {
        @Test func malformedResumeHeaderIsNotSilentlyAccepted() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appending(path: "broken.jsonl")
            let original = Data("{broken header}\n{durable body}".utf8)
            try original.write(to: file)
            #expect(throws: (any Error).self) { try PiChatSessionFiles.setWorkingDirectory(root, in: file) }
            #expect(try Data(contentsOf: file) == original)
        }

        @MainActor private final class Settings: ChatSettingsTools {
            var calls = 0
            func search(_: JSONValue, approvalMethod _: ChatApprovalMethod?) async -> JSONValue { calls += 1
                return .null
            }

            func prepare(_: JSONValue, threadID _: String) async -> JSONValue { calls += 1
                return .null
            }

            func commit(_: JSONValue, threadID _: String) async -> JSONValue { calls += 1
                return .null
            }

            func open(_: JSONValue) async -> JSONValue { calls += 1
                return .null
            }

            func discard(threadID _: String) {}
        }

        @Test func unreadableHistoryCannotAuthorizeSettingsOrRelaxApproval() async throws {
            let fixture = try ChatSessionEngineTests.fixture { _ in }
            defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
            let thread = try await fixture.chat.startThread(model: nil, effort: "low")
            _ = try await fixture.chat.beginTurn(
                threadID: thread.id, inputs: [.text("Wait")], model: nil, effort: "low", approvalMethod: .fullAccess
            )
            let process = try #require(await fixture.chat.sessions[thread.id]?.processID)
            let settings = await Settings()
            await fixture.chat.configureNativeTools(settings: settings, calendarSnapshot: { AgentCalendarSnapshot() })
            // Keep the process alive while its authorization source is unavailable.
            await fixture.chat.removeHistoryForFailureTest()
            for method in ["settings_prepare", "settings_commit", "settings_open"] {
                let result = await fixture.chat.settingsTool(method, payload: .object([:]), threadID: thread.id, processID: process)
                #expect(result.objectValue?["error"] != nil)
            }
            #expect(await settings.calls == 0)
            #expect(await fixture.chat.effectiveApprovalMethod(thread.id) == .ask)
            await #expect(throws: (any Error).self) { _ = try await fixture.chat.launchProfile(thread.id) }
            await fixture.chat.restoreHistoryForFailureTest(fixture.store)
            await fixture.chat.closeSession(thread.id)
        }

        @Test func failedWithdrawalRetainsItsCancellationGuardUntilPersistenceRecovers() async throws {
            let fixture = try ChatSessionEngineTests.fixture { _ in }
            defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
            let thread = try await fixture.chat.startThread(model: nil, effort: "low")
            _ = try await fixture.chat.beginTurn(threadID: thread.id, inputs: [.text("Wait")], model: nil, effort: "low", approvalMethod: .ask)
            let delivery = LiveCanvasTranscript.Delivery()
            let id = try await fixture.chat.queueTranscriptRun(threadID: thread.id, input: "cancelled speech", delivery: delivery)
            await fixture.chat.removeHistoryForFailureTest()
            await fixture.chat.withdrawTranscriptRuns(delivery)
            #expect(delivery.isCancelled)
            #expect(await fixture.chat.transcriptDeliveries[id] === delivery)
            await fixture.chat.restoreHistoryForFailureTest(fixture.store)
            await fixture.chat.withdrawTranscriptRuns(delivery)
            #expect(try fixture.store.run(id: id)?.status == "interrupted")
            #expect(await fixture.chat.transcriptDeliveries[id] == nil)
            await fixture.chat.closeSession(thread.id)
        }

        @Test(arguments: [false, true]) func botStopDoesNotNeedHistoryAndPreservesUserTurns(isAgentThread: Bool) async throws {
            let fixture = try ChatSessionEngineTests.fixture { _ in }
            defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
            let thread = try await fixture.chat.startThread(model: nil, effort: "low")
            _ = try await fixture.chat.beginTurn(threadID: thread.id, inputs: [.text("Wait")], model: nil, effort: "low", approvalMethod: .ask)
            await fixture.chat.removeHistoryForFailureTest()
            await fixture.chat.closeBotRuns(stop: true)
            #expect(await fixture.chat.sessions[thread.id]?.turn != nil)
            await fixture.chat.markTurnAsBotForFailureTest(thread.id, isAgentThread: isAgentThread)
            await fixture.chat.closeBotRuns(stop: true)
            #expect(await fixture.chat.sessions[thread.id]?.turn?.stopRequested == isAgentThread)
            await fixture.chat.restoreHistoryForFailureTest(fixture.store)
            await fixture.chat.closeSession(thread.id)
        }
    }

    private extension ChatSessionEngine {
        func removeHistoryForFailureTest() { historyStore = nil }
        func restoreHistoryForFailureTest(_ store: ChatThreadStore) { historyStore = store }
        func markTurnAsBotForFailureTest(_ thread: String, isAgentThread: Bool) {
            sessions[thread]?.isAgentThread = isAgentThread
            sessions[thread]?.profile = .bot
            sessions[thread]?.turn?.run.origin = "bot"
        }
    }
#endif

import DahliaFoundation
import Foundation
import os
@testable import DahliaAI
@testable import DahliaDomain

#if canImport(Testing)
    import Testing

    struct PiAuthenticationRecoveryTests {
        private static let connectionID = UUID.v7()

        @Test(.providerAccounts([.init(id: connectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]))
        func providerAccountRecoveryForcesRefreshWithoutStartingPi() async throws {
            let calls = OSAllocatedUnfairLock(initialState: [Bool]())
            let pi = TestPiRuntime(tokenResolver: { account, forceRefresh in
                #expect(account == .databricks(connectionID: Self.connectionID))
                calls.withLock { $0.append(forceRefresh) }
                return "refreshed"
            }) { _ in
                Issue.record("Provider account recovery must use the app's OAuth service")
                return TestPiTransport()
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            #expect(try await pi.service.reauthenticateProvider("own.cloud.databricks.com", openURL: { _ in false }))
            #expect(calls.withLock { $0 } == [true])
        }

        @Test(arguments: ["openai", "anthropic", "unregistered.example.com"])
        func unknownAndSubscriptionProvidersDoNotStartSignIn(provider: String) async throws {
            let pi = TestPiRuntime { _ in
                Issue.record("Unregistered providers must not start Pi")
                return TestPiTransport()
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            #expect(try await !pi.service.reauthenticateProvider(provider, openURL: { _ in
                Issue.record("Unregistered providers must not open a browser")
                return false
            }))
        }

        private static func waitingRecoveryRuntime(
            gateways: [AgentMCPProvider]
        ) -> (TestPiRuntime, TestPiTransportLog) {
            let log = TestPiTransportLog()
            let pi = TestPiRuntime(gatewayWorkspaces: { gateways }) { _ in
                let transport = TestPiTransport { command in
                    if command["message"]?.stringValue?.hasPrefix("/databricks-login ") == true {
                        return [TestPiTransport.notify("databricks:auth_url https://example.com/oidc/v1/authorize")]
                    }
                    return TestPiTransport.acknowledge(command)
                }
                log.append(transport)
                return transport
            }
            return (pi, log)
        }

        @Test(arguments: ["signOut", "cancel", "removeCredentials", "shutdown", "reload"], [1, 2])
        func endingRecoveryDrainsPendingSignIns(action: String, count: Int) async throws {
            let gateway = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://legacy.cloud.databricks.com")))
            let (pi, log) = Self.waitingRecoveryRuntime(gateways: [gateway])
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let (opened, continuation) = AsyncStream<Void>.makeStream()
            var browser = opened.makeAsyncIterator()
            var recoveries: [Task<Bool, any Error>] = []
            for _ in 0 ..< count {
                recoveries.append(Task {
                    try await pi.service.reauthenticateProvider(gateway.id) { _ in
                        continuation.yield(())
                        return true
                    }
                })
                _ = await browser.next()
            }
            switch action {
            case "signOut": try await pi.service.signOut(gateway)
            case "removeCredentials": await pi.service.removeCredentials()
            case "shutdown": await pi.service.shutdown()
            case "reload": try await pi.service.reloadConfiguration(interruptActiveOperations: true)
            default: recoveries.forEach { $0.cancel() }
            }
            if action != "cancel" {
                for index in 0 ..< count {
                    #expect(await log.transport(at: index).isClosed)
                }
            }
            recoveries.forEach { $0.cancel() }
            for recovery in recoveries {
                do {
                    _ = try await recovery.value
                    Issue.record("A revoked recovery completed successfully")
                } catch {}
            }
            for index in 0 ..< count {
                #expect(await log.transport(at: index).isClosed)
            }
            await pi.service.shutdown()
        }

        @Test
        func signOutCancelsRecoveryWhileItsProcessIsPreparing() async throws {
            let gateway = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://legacy.cloud.databricks.com")))
            let (started, continuation) = AsyncStream<Void>.makeStream()
            let attempts = OSAllocatedUnfairLock(initialState: 0)
            let pi = TestPiRuntime(gatewayWorkspaces: { [gateway] }, allowsBackgroundActivity: { _ in
                let first = attempts.withLock { $0 += 1
                    return $0 == 1
                }
                if first {
                    continuation.yield(())
                    let pending = AsyncStream<Void> { _ in }
                    for await _ in pending {}
                }
                return true
            }) { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let recovery = Task {
                try await pi.service.reauthenticateProvider(gateway.id) { _ in
                    Issue.record("A cancelled recovery opened the browser")
                    return false
                }
            }
            var iterator = started.makeAsyncIterator()
            _ = await iterator.next()
            try await pi.service.signOut(gateway)
            do {
                _ = try await recovery.value
                Issue.record("A cancelled recovery completed")
            } catch {}
            // Only the sign-out process launches; the pending sign-in must never reach admission.
            #expect(pi.launches.all.count == 1)
            await pi.service.shutdown()
        }

        @Test
        func signingOutOneGatewayPreservesAnotherGatewaysRecovery() async throws {
            let first = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://first.cloud.databricks.com")))
            let second = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://second.cloud.databricks.com")))
            let (pi, log) = Self.waitingRecoveryRuntime(gateways: [first, second])
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let (opened, continuation) = AsyncStream<Void>.makeStream()
            var browser = opened.makeAsyncIterator()
            let recover: @Sendable (AgentMCPProvider) async throws -> Bool = { gateway in
                try await pi.service.reauthenticateProvider(gateway.id) { _ in
                    continuation.yield(())
                    return true
                }
            }
            let firstRecovery = Task { try await recover(first) }
            _ = await browser.next()
            let secondRecovery = Task { try await recover(second) }
            _ = await browser.next()
            try await pi.service.signOut(first)
            let firstTransport = await log.transport(at: 0)
            let secondTransport = await log.transport(at: 1)
            #expect(await firstTransport.isClosed)
            #expect(await !secondTransport.isClosed)
            firstRecovery.cancel()
            _ = await firstRecovery.result
            await secondTransport.emit(TestPiTransport.notify("databricks:login_succeeded"))
            #expect(try await secondRecovery.value)
            await pi.service.shutdown()
        }

        @Test(arguments: [true, false])
        func standaloneGatewayUsesSavedWorkspaceAndReportsBrowserFailure(opensBrowser: Bool) async throws {
            let gateway = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://legacy.cloud.databricks.com")))
            let opened = OSAllocatedUnfairLock(initialState: [URL]())
            let pi = TestPiRuntime(gatewayWorkspaces: { [gateway] }) { _ in
                TestPiTransport(reply: { command in
                    guard command["type"] == .string("prompt") else { return TestPiTransport.acknowledge(command) }
                    #expect(command["message"] == .string("/databricks-login https://legacy.cloud.databricks.com"))
                    return [
                        TestPiTransport.notify("databricks:auth_url https://legacy.cloud.databricks.com/oidc/v1/authorize"),
                        TestPiTransport.notify("databricks:login_succeeded"),
                    ]
                })
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            do {
                #expect(try await pi.service.reauthenticateProvider(gateway.id, openURL: { url in
                    opened.withLock { $0.append(url) }
                    return opensBrowser
                }))
                #expect(opensBrowser)
            } catch {
                #expect(!opensBrowser)
                #expect(error as? PiRuntimeError == .loginPageCouldNotOpen)
            }
            #expect(opened.withLock { $0.count } == 1)
        }
    }
#endif

import DahliaRuntimeSupport
import Foundation
import os
@testable import Dahlia

#if canImport(Testing)
    import Testing

    private let ownConnectionID = UUID()

    struct PiRuntimeServiceTests {
        @Test(arguments: [false, true])
        func subscriptionVisibilityDefaultsAndChoicesPreservePisCatalogAndSignIn(hasGateway: Bool) async throws {
            let gatewayReferences = hasGateway ? ["extra.cloud.databricks.com/system.ai.gpt-6-luna"] : []
            let references = [
                "anthropic/claude-opus-5-5", "anthropic/claude-sonnet-5-5", "anthropic/claude-haiku-5-5",
                "openai/gpt-6.1-sol", "openai/gpt-6.1-terra", "openai/gpt-6-luna",
                "anthropic/claude-sonnet-4-6", "openai/gpt-6-sol",
            ] + gatewayReferences
            let choices = OSAllocatedUnfairLock(initialState: [String: Bool]())
            let pi = TestPiRuntime(modelChoices: { choices.withLock { $0 } }) { _ in
                TestPiTransport(reply: TestPiRuntime.modelsReply(references.map {
                    let parts = $0.split(separator: "/", maxSplits: 1).map(String.init)
                    return TestPiTransport.model(provider: parts[0], id: parts[1])
                }))
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let agentURL = try PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL).agentURL()
            let providers: [String: JSONValue] = ["preserved": .object(["models": .array([])])]
            try PiProviderConfiguration.write(providers, agentURL: agentURL)
            // Finish the initial gateway refresh before counting Pi listings.
            _ = try await pi.service.models()
            await pi.service.currentGatewayRefresh()?.value

            #expect(try await pi.service.models().map(\.model) == Array(references.prefix(6)) + gatewayReferences)
            let listingCount = pi.launches.all.count
            choices.withLock {
                $0["openai/gpt-6.1-sol"] = false
                $0["openai/gpt-6-sol"] = true
            }
            await pi.service.subscriptionModelChoicesDidChange()
            let customized = try await pi.service.models().map(\.model)
            #expect(!customized.contains("openai/gpt-6.1-sol"))
            #expect(customized.contains("openai/gpt-6-sol"))

            choices.withLock { $0 = Dictionary(uniqueKeysWithValues: references.map { ($0, false) }) }
            await pi.service.subscriptionModelChoicesDidChange()
            #expect(try await pi.service.models().map(\.model) == gatewayReferences)
            #expect(try await pi.service.accountStatus(for: .openai).isAuthenticated)
            #expect(try await pi.service.accountStatus(for: .anthropic).isAuthenticated)
            #expect(try await pi.service.subscriptionModels(for: .openai).count == 4)
            #expect(try await pi.service.subscriptionModels(for: .anthropic).count == 4)
            #expect(pi.launches.all.count == listingCount)
            let configuration = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: agentURL.appending(path: "models.json")))
            #expect(configuration.objectValue?["providers"]?.objectValue == providers)
        }

        @Test
        func triageDiscoveryDoesNotUseStaleServicesWhenRefreshFails() async throws {
            let gateway = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://example.cloud.databricks.com")))
            let failListing = OSAllocatedUnfairLock(initialState: false)
            let pi = TestPiRuntime(gatewayWorkspaces: { [gateway] }) { _ in
                TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    guard command["message"]?.stringValue?.hasPrefix("/databricks-model-services") == true else {
                        return [TestPiTransport.response(id: id)]
                    }
                    let notification = failListing.withLock { $0 }
                        ? "databricks:model_services_sign_in_required"
                        : #"databricks:model_services [{"name":"model-services/system.ai.openjev-qwen35-4b","#
                        + #""supported_api_types":["typesafe/v1/systemone"],"capabilities":{"function_calling":false}}]"#
                    return [TestPiTransport.response(id: id), TestPiTransport.notify(notification)]
                }
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            #expect(try await pi.service.autoReviewTriage() == nil)
            #expect(pi.launches.all.isEmpty)
            #expect(try await pi.service.autoReviewTriage(forceRefresh: true) != nil)
            let launches = pi.launches.all.count
            #expect(try await pi.service.autoReviewTriage() != nil)
            #expect(pi.launches.all.count == launches)
            failListing.withLock { $0 = true }
            #expect(try await pi.service.autoReviewTriage(forceRefresh: true) == nil)
            failListing.withLock { $0 = false }
            #expect(try await pi.service.autoReviewTriage(forceRefresh: true) != nil)
        }

        @Test
        func triageIsUnavailableWithoutAConnectedGateway() async throws {
            let pi = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            #expect(try await pi.service.autoReviewTriage(forceRefresh: true) == nil)
            #expect(pi.launches.all.isEmpty)
        }

        @Test
        func skillListingUsesPisRecognizedResourcesAndClosesItsProcess() async throws {
            let transport = TestPiTransport { command in
                guard let id = command["id"] else { return [] }
                return [TestPiTransport.response(id: id, data: .object(["commands": .array([
                    .object([
                        "name": .string("skill:learned"),
                        "description": .string("Learned skill"),
                        "source": .string("skill"),
                        "sourceInfo": .object(["path": .string("/account/skills/learned/SKILL.md")]),
                    ]),
                    .object(["name": .string("prompt"), "source": .string("prompt")]),
                    .object(["name": .string("login"), "source": .string("extension")]),
                ])]))]
            }
            let pi = TestPiRuntime { _ in transport }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let skills = try await pi.service.skills()
            #expect(skills.map(\.name) == ["skill:learned"])
            #expect(skills.first?.sourceInfo?.path == "/account/skills/learned/SKILL.md")
            let launch = try #require(pi.launches.all.first)
            #expect(launch.mode == .skills)
            #expect(launch.arguments.contains("--no-tools"))
            #expect(launch.arguments.contains("--no-session"))
            #expect(launch.arguments.contains("--skill"))
            let creator = try #require(PiBundle.presetSkillURLs().first { $0.lastPathComponent == "skill-creator" })
            #expect(launch.arguments.contains(creator.path))
            #expect(FileManager.default.fileExists(atPath: creator.appending(path: "SKILL.md").path))
            #expect(await transport.isClosed)
        }

        private static let schema = Data(#"{"type":"object","properties":{"a":{"type":"string"}},"required":["a"]}"#.utf8)

        private static func runtime(
            models: [JSONValue] = [TestPiTransport.model(provider: "openai", id: "gpt-test")],
            summary: [JSONValue],
            transports: TestPiTransportLog = TestPiTransportLog()
        ) -> TestPiRuntime {
            TestPiRuntime { options in
                let reply: TestPiTransport.Reply = { command in
                    guard let id = command["id"] else { return [] }
                    return [TestPiTransport.response(id: id)] + (command["type"]?.stringValue == "prompt" ? summary : [])
                }
                let transport = options.mode == .control
                    ? TestPiTransport(reply: TestPiRuntime.modelsReply(models))
                    : TestPiTransport(reply: reply)
                transports.append(transport)
                return transport
            }
        }

        private static func request(model: String? = "openai/gpt-test", inputs: [AgentInput]) -> AgentRequest {
            AgentRequest(
                model: model,
                requiresExactModel: true,
                reasoningEffort: "high",
                developerInstructions: "Summarize.",
                inputs: inputs,
                outputSchema: schema
            )
        }

        @Test
        func generateSendsModelSchemaAndNumberedImagesAndAcceptsFencedJSON() async throws {
            let transports = TestPiTransportLog()
            let pi = Self.runtime(summary: [
                TestPiTransport.assistantEnd("```json\n{\"a\":\"日本語😀\"}\n```"),
                TestPiTransport.settled(),
            ], transports: transports)

            let text = try await pi.service.generate(Self.request(inputs: [
                .text("<transcript>hi</transcript>"),
                .imageMetadata("<image_id>1</image_id>"),
                .imageDataURI("data:image/png;base64,AAEC"),
            ]))

            #expect(text == #"{"a":"日本語😀"}"#)
            let launch = try #require(pi.launches.all.first { $0.mode == .summary })
            #expect(launch.arguments.contains("--no-tools"))
            #expect(launch.arguments.contains("openai/gpt-test"))
            #expect(launch.arguments.contains("high"))
            #expect(launch.environment["PI_OUTPUT_STRICT_SCHEMA"] == "1")
            #expect(try pi.launches.promptText(for: launch.arguments[#require(launch.arguments.firstIndex(of: "--system-prompt")) + 1])
                .contains(#""required":["a"]"#))
            let prompt = await transports.all[1].command("prompt")
            #expect(prompt["message"]?.stringValue?.contains("[Attached image 1] <image_id>1</image_id>") == true)
            #expect(prompt["images"]?.arrayValue?.first?.objectValue?["data"]?.stringValue == "AAEC")
            #expect(prompt["images"]?.arrayValue?.first?.objectValue?["mimeType"]?.stringValue == "image/png")
            #expect(await transports.allClosed())
        }

        @Test(arguments: ["I can't help with that.", "", "# Summary\nMarkdown"])
        func refusalsEmptyAndMarkdownRepliesFail(reply: String) async {
            let pi = Self.runtime(summary: [TestPiTransport.assistantEnd(reply), TestPiTransport.settled()])
            await #expect(throws: PiRuntimeError.self) {
                _ = try await pi.service.generate(Self.request(inputs: [.text("x")]))
            }
        }

        @Test
        func providerErrorsAndTruncationFail() async {
            let unauthorized = Self.runtime(summary: [
                TestPiTransport.assistantEnd("", stopReason: "error", errorMessage: "401 Unauthorized"),
                TestPiTransport.settled(),
            ])
            await #expect(throws: PiRuntimeError.notLoggedIn) {
                _ = try await unauthorized.service.generate(Self.request(inputs: [.text("x")]))
            }
            // A reply that names its provider names the sign-in to fix.
            let signedOut = Self.runtime(summary: [
                TestPiTransport.assistantEnd(
                    "", stopReason: "error", errorMessage: "No API key for old.cloud.databricks.com/system.ai.claude-haiku-5-5",
                    provider: "old.cloud.databricks.com"
                ),
                TestPiTransport.settled(),
            ])
            await #expect(throws: PiRuntimeError.providerSignInRequired("old.cloud.databricks.com")) {
                _ = try await signedOut.service.generate(Self.request(inputs: [.text("x")]))
            }
            let truncated = Self.runtime(summary: [TestPiTransport.assistantEnd(#"{"a":"#, stopReason: "length"), TestPiTransport.settled()])
            await #expect(throws: PiRuntimeError.turnFailed("length")) {
                _ = try await truncated.service.generate(Self.request(inputs: [.text("x")]))
            }
        }

        @Test(.providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://old.cloud.databricks.com")!)]))
        func substituteSkipsFailedModelsAndSignedOutProviders() async {
            let pi = Self.runtime(models: [
                TestPiTransport.model(provider: "old.cloud.databricks.com", id: "system.ai.claude-haiku-5-5"),
                TestPiTransport.model(provider: "old.cloud.databricks.com", id: "system.ai.claude-sonnet-5-5"),
                TestPiTransport.model(provider: "openai", id: "gpt-test"),
            ], summary: [])
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }

            let afterSignOut = await pi.service.substituteModel(
                for: [.init(model: "old.cloud.databricks.com/system.ai.claude-haiku-5-5", signInFailed: true)], requiresImageInput: false
            )
            #expect(afterSignOut == "openai/gpt-test")
            // An unlisted model rules out only itself; its provider's other models stay.
            let afterUnlisted = await pi.service.substituteModel(
                for: [
                    .init(model: "old.cloud.databricks.com/system.ai.claude-haiku-5-5", signInFailed: false),
                    .init(model: "openai/gpt-test", signInFailed: true),
                ],
                requiresImageInput: false
            )
            #expect(afterUnlisted == "old.cloud.databricks.com/system.ai.claude-sonnet-5-5")
            let nothingLeft = await pi.service.substituteModel(
                for: [
                    .init(model: "old.cloud.databricks.com/system.ai.claude-haiku-5-5", signInFailed: true),
                    .init(model: "openai/gpt-test", signInFailed: true),
                ],
                requiresImageInput: false
            )
            #expect(nothingLeft == nil)
        }

        @Test(.providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://old.cloud.databricks.com")!)]))
        func imageSubstituteResolvesAliasesAmongImageModels() async {
            let pi = Self.runtime(models: [
                TestPiTransport.model(provider: "openai", id: "shared", input: ["text"]),
                TestPiTransport.model(provider: "old.cloud.databricks.com", id: "shared"),
                TestPiTransport.model(provider: "old.cloud.databricks.com", id: "other"),
                TestPiTransport.model(provider: "openai", id: "gpt-test"),
            ], summary: [])
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }

            let substitute = await pi.service.substituteModel(
                for: [.init(model: "shared", signInFailed: true)], requiresImageInput: true
            )
            #expect(substitute == "openai/gpt-test")
        }

        @Test(
            .providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]),
            arguments: [false, true], [false, true]
        )
        func automaticSubstituteStaysWithinAccountProviders(requiresImages: Bool, hasOwnCandidate: Bool) async {
            let pi = Self.runtime(models: [
                TestPiTransport.model(provider: "own.cloud.databricks.com", id: "saved"),
                TestPiTransport.model(provider: "legacy.cloud.databricks.com", id: "unselected"),
            ] + (hasOwnCandidate ? [TestPiTransport.model(provider: "openai", id: "gpt-test")] : []), summary: [])
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }

            let substitute = await pi.service.substituteModel(
                for: [.init(model: "own.cloud.databricks.com/saved", signInFailed: true)], requiresImageInput: requiresImages
            )
            #expect(substitute == (hasOwnCandidate ? "openai/gpt-test" : nil))
        }

        struct TokenFailure: Error, Equatable {}

        @Test(.providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]))
        func failedTokenRefreshSurfacesItsErrorInsteadOfTheProviderFailure() async throws {
            // The bridge answers a token request on the account's connection; the error waits for the next turn to read.
            let log = TestPiTransportLog()
            let pi = TestPiRuntime(tokenResolver: { _ in throw TokenFailure() }) { _ in
                let transport = TestPiTransport()
                log.append(transport)
                return transport
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let connection = try await pi.service.connect(.init(mode: .summary, cwd: FileManager.default.temporaryDirectory))
            let transport = await log.transport(at: 0)
            await transport.emit(TestPiTransport.bridgeRequest(
                id: "ui-1", method: "token", payload: .object(["provider": .string("own.cloud.databricks.com")])
            ))

            let answer = await transport.command("extension_ui_response")
            #expect(answer["cancelled"] == .bool(true))
            let error = await connection.takeBridgeError()
            #expect(error as? PiRuntimeError == .providerAuthenticationFailed(TokenFailure().localizedDescription))
            await pi.service.close(connection)
        }

        final class ResolvedAccounts: @unchecked Sendable {
            // Guarded by `lock`.
            private let lock = NSLock()
            private var storage: [ProviderAccount] = []
            var all: [ProviderAccount] { lock.withLock { storage } }
            func append(_ account: ProviderAccount) { lock.withLock { storage.append(account) } }
        }

        /// The extension names the provider it needs. Only a provider the account bridges gets a token, and it is that
        /// provider account's token.
        @Test(
            .providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]),
            arguments: [("own.cloud.databricks.com", true), ("openai", false), ("dahlia", false)]
        )
        func tokenRequestsResolveOnlyTheNamedBridgedProvider(providerID: String, bridged: Bool) async throws {
            let log = TestPiTransportLog()
            let resolved = ResolvedAccounts()
            let pi = TestPiRuntime(tokenResolver: { account in
                resolved.append(account)
                throw TokenFailure()
            }) { _ in
                let transport = TestPiTransport()
                log.append(transport)
                return transport
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let connection = try await pi.service.connect(.init(mode: .summary, cwd: FileManager.default.temporaryDirectory))
            let transport = await log.transport(at: 0)
            await transport.emit(TestPiTransport.bridgeRequest(id: "ui-1", method: "token", payload: .object(["provider": .string(providerID)])))

            let answer = await transport.command("extension_ui_response")
            #expect(answer["cancelled"] == .bool(true))
            #expect(resolved.all == (bridged ? [.databricks(connectionID: ownConnectionID)] : []))
            await pi.service.close(connection)
        }

        @Test(.providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]))
        func providerRefreshKeepsAnUnchangedLiveCredentialAvailable() async throws {
            let transports = TestPiTransportLog()
            let pi = TestPiRuntime { _ in
                let transport = TestPiTransport()
                transports.append(transport)
                return transport
            }
            let connection = try await pi.service.connect(.init(mode: .summary, cwd: pi.rootURL))
            let transport = await transports.transport(at: 0)
            pi.contextStore.beginActivation()
            await transport.emit(TestPiTransport.bridgeRequest(
                id: "unchanged", method: "token", payload: .object(["provider": .string("own.cloud.databricks.com")])
            ))
            let answer = await transport.command("extension_ui_response")
            #expect(answer["value"] == .string(#""test-token""#))
            #expect(answer["cancelled"] != .bool(true))
            await pi.service.close(connection)
        }

        @Test
        func aProviderChangeDuringChildStartupClosesAndRetriesTheLaunch() async throws {
            let firstID = UUID.v7()
            let secondID = UUID.v7()
            try await ProviderAccountDirectory.$connections.withValue([
                .init(id: firstID, workspaceURL: #require(URL(string: "https://first.example"))),
                .init(id: secondID, workspaceURL: #require(URL(string: "https://second.example"))),
            ]) {
                let transports = TestPiTransportLog()
                let resolved = ResolvedAccounts()
                let pi = TestPiRuntime(tokenResolver: { account in
                    resolved.append(account)
                    return "test-token"
                }) { _ in
                    let transport = transports.all.isEmpty ? TestPiTransport(delaysStartup: true) : TestPiTransport()
                    transports.append(transport)
                    return transport
                }
                pi.contextStore.apply(providers: [.databricks(connectionID: firstID)])
                let startup = Task { try await pi.service.connect(.init(mode: .summary, cwd: pi.rootURL)) }
                let first = await transports.transport(at: 0)
                let ready = await first.command("get_state")
                pi.contextStore.beginActivation()
                pi.contextStore.apply(providers: [.databricks(connectionID: secondID)])
                try await first.emit(TestPiTransport.response(id: #require(ready["id"])))
                let connection = try await startup.value
                #expect(await first.isClosed)
                #expect(transports.all.count == 2)
                let second = await transports.transport(at: 1)
                await second.emit(TestPiTransport.bridgeRequest(
                    id: "fresh", method: "token", payload: .object(["provider": .string("second.example")])
                ))
                let response = await second.command("extension_ui_response")
                #expect(response["cancelled"] != .bool(true))
                #expect(resolved.all == [.databricks(connectionID: secondID)])
                await pi.service.close(connection)
            }
        }

        @Test
        func cancellingChildStartupClosesItsProcess() async throws {
            let transport = TestPiTransport(delaysStartup: true)
            let pi = TestPiRuntime { _ in transport }
            let startup = Task { try await pi.service.connect(.init(mode: .summary, cwd: pi.rootURL)) }
            _ = await transport.command("get_state")
            startup.cancel()
            await #expect(throws: CancellationError.self) { try await startup.value }
            #expect(await transport.isClosed)
        }

        @Test(arguments: [Bool?.none, false, true], [false, true])
        func resumedChatRequiresConfirmedRestorationBeforeConnecting(reportedReady: Bool?, archived: Bool) async throws {
            let transport = TestPiTransport(delaysStartup: true) { command in
                if command["type"]?.stringValue == "prompt", command["message"]?.stringValue == "/session-slim reload" { return [] }
                return TestPiTransport.acknowledge(command)
            }
            let pi = TestPiRuntime { _ in transport }
            try FileManager.default.createDirectory(at: pi.rootURL, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let file = pi.rootURL.appending(path: "archived.jsonl")
            try Data("stub".utf8).write(to: file)
            let archive = URL(fileURLWithPath: file.path + ".zst")
            if archived { try Data("archive".utf8).write(to: archive) }
            let startup = Task {
                try await pi.service.connect(.init(mode: .chat, cwd: pi.rootURL, arguments: ["--session", file.path]))
            }
            let state = await transport.command("get_state")
            #expect(await !transport.commands.contains { $0["type"]?.stringValue == "prompt" })
            try await transport.emit(TestPiTransport.response(id: #require(state["id"])))
            let reload = await transport.command("prompt")
            #expect(reload["message"]?.stringValue == "/session-slim reload")
            let reloadID = try #require(reload["id"])
            if let reportedReady {
                await transport.emit(TestPiTransport.bridgeRequest(
                    id: "restore-ready", method: "sessionSlimReady", payload: .object(["success": .bool(reportedReady)])
                ))
                let acknowledgement = await transport.command("extension_ui_response")
                #expect(acknowledgement["id"]?.stringValue == "restore-ready")
            }
            await transport.emit(TestPiTransport.response(id: reloadID))
            if reportedReady == true {
                let connection = try await startup.value
                await pi.service.close(connection)
            } else {
                await #expect(throws: PiRuntimeError.self) { try await startup.value }
            }
            #expect(await transport.isClosed)
            #expect(await !transport.commands.contains {
                $0["type"]?.stringValue == "prompt" && $0["message"]?.stringValue != "/session-slim reload"
            })
            #expect(try Data(contentsOf: file) == Data("stub".utf8))
            if archived { #expect(try Data(contentsOf: archive) == Data("archive".utf8)) }
        }

        @Test
        func aLiveProcessCannotResolveAReplacementGatewaysToken() async throws {
            let workspaceURL = try #require(URL(string: "https://replaced.cloud.databricks.com"))
            let providerID = AgentMCPProvider.id(for: workspaceURL)
            let oldID = UUID.v7()
            let newID = UUID.v7()
            let resolved = ResolvedAccounts()
            try await ProviderAccountDirectory.$connections.withValue([.init(id: oldID, workspaceURL: workspaceURL)]) {
                let transports = TestPiTransportLog()
                let pi = TestPiRuntime(tokenResolver: { account in
                    resolved.append(account)
                    return "test-token"
                }) { _ in
                    let transport = TestPiTransport()
                    transports.append(transport)
                    return transport
                }
                let connection = try await pi.service.connect(.init(mode: .summary, cwd: pi.rootURL))
                let transport = await transports.transport(at: 0)
                try await ProviderAccountDirectory.$connections.withValue([.init(id: newID, workspaceURL: workspaceURL)]) {
                    pi.contextStore.apply(providers: [.databricks(connectionID: newID)])
                    await transport.emit(TestPiTransport.bridgeRequest(
                        id: "retired",
                        method: "token",
                        payload: .object(["provider": .string(providerID)])
                    ))
                    let answer = await transport.command("extension_ui_response")
                    #expect(answer["cancelled"] == .bool(true))
                    #expect(resolved.all.isEmpty)
                    await pi.service.close(connection)
                    let replacement = try await pi.service.connect(.init(mode: .summary, cwd: pi.rootURL))
                    let fresh = await transports.transport(at: 1)
                    await fresh.emit(TestPiTransport.bridgeRequest(id: "current", method: "token", payload: .object(["provider": .string(providerID)])))
                    _ = await fresh.command("extension_ui_response")
                    #expect(resolved.all == [.databricks(connectionID: newID)])
                    await pi.service.close(replacement)
                }
            }
        }

        @Test(arguments: [
            ("401 Unauthorized", true), ("HTTP error 401: invalid token", true), ("No API key found for provider openai", true),
            ("prompt is too long: 214013 tokens > 200000 maximum", false), ("429 rate limited", false),
        ])
        func authenticationFailuresAreRecognizedWithoutMatchingOtherNumbers(detail: String, expected: Bool) {
            #expect(PiRuntimeService.isAuthenticationFailure(detail) == expected)
        }

        @Test
        func textOnlyModelOmitsImagesAndClaudeGetsStrictSchema() async throws {
            let transports = TestPiTransportLog()
            let pi = Self.runtime(
                models: [TestPiTransport.model(provider: "anthropic", id: "claude-test", input: ["text"])],
                summary: [TestPiTransport.assistantEnd(#"{"a":"b"}"#), TestPiTransport.settled()],
                transports: transports
            )

            _ = try await pi.service.generate(Self.request(model: nil, inputs: [
                .text("t"), .imageMetadata("meta"), .imageDataURI("data:image/png;base64,AA"),
            ]))

            let prompt = await transports.all[1].command("prompt")
            #expect(prompt["images"] == nil)
            #expect(prompt["message"]?.stringValue == "t")
            let launch = try #require(pi.launches.all.first { $0.mode == .summary })
            #expect(launch.environment["PI_OUTPUT_STRICT_SCHEMA"] == "1")
            #expect(launch.arguments.contains("anthropic/claude-test"))
        }

        @Test
        func addedWorkspaceWithEveryModelOffLeavesPi() async throws {
            let workspace = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://dbc-1.cloud.databricks.com")))
            let choices = OSAllocatedUnfairLock(initialState: [String: Bool]())
            let pi = TestPiRuntime(modelChoices: { choices.withLock { $0 } }, gatewayWorkspaces: { [workspace] }) { _ in
                TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    guard command["message"]?.stringValue?.hasPrefix("/databricks-model-services") == true else {
                        return [TestPiTransport.response(id: id)]
                    }
                    let services = #"[{"name":"model-services/system.ai.gemini-3-8-flash","#
                        + #""supported_api_types":["gemini/v1/generateContent"],"capabilities":{"function_calling":true,"image_input":true}}]"#
                    return [TestPiTransport.response(id: id), TestPiTransport.notify("databricks:model_services \(services)")]
                }
            }
            let agentURL = try PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL).agentURL()
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let listed = {
                let data = try Data(contentsOf: agentURL.appending(path: "models.json"))
                let provider = try JSONDecoder().decode(JSONValue.self, from: data).objectValue?["providers"]?.objectValue?[workspace.id]
                return (provider?.objectValue?["models"]?.arrayValue ?? []).compactMap { $0.objectValue?["id"]?.stringValue }
            }

            // An added workspace starts with every model off.
            _ = try await pi.service.gatewayModels(provider: workspace, forceRefresh: true)
            #expect(try listed().isEmpty)
            choices.withLock { $0["\(workspace.id)/system.ai.gemini-3-8-flash"] = true }
            try await pi.service.applyGatewayModelChoices()
            #expect(try listed() == ["system.ai.gemini-3-8-flash"])

            // The last model of a workspace turned off leaves models.json, while the provider stays for its sign-in.
            choices.withLock { $0["\(workspace.id)/system.ai.gemini-3-8-flash"] = false }
            try await pi.service.applyGatewayModelChoices()
            #expect(try listed().isEmpty)
        }

        @Test
        func gatewaysAreListedInTheBackgroundOncePerActivation() async throws {
            let workspace = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://dbc-1.cloud.databricks.com")))
            let listings = OSAllocatedUnfairLock(initialState: [String]())
            let pi = TestPiRuntime(gatewayWorkspaces: { [workspace] }) { _ in
                TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    if command["type"]?.stringValue == "get_available_models" {
                        return [TestPiTransport.response(
                            id: id,
                            data: .object(["models": .array([TestPiTransport.model(provider: "openai", id: "gpt")])])
                        )]
                    }
                    guard let message = command["message"]?.stringValue, message.hasPrefix("/databricks-model-services") else {
                        return [TestPiTransport.response(id: id)]
                    }
                    listings.withLock { $0.append(message) }
                    return [
                        TestPiTransport.response(id: id),
                        TestPiTransport.notify(
                            #"databricks:model_services [{"name":"model-services/system.ai.kimi-k3","supported_api_types":["mlflow/v1/responses"]}]"#
                        ),
                    ]
                }
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let agentURL = try PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL).agentURL()
            try Data(#"{"dbc-1.cloud.databricks.com":{}}"#.utf8).write(to: agentURL.appending(path: "auth.json"))

            _ = try await pi.service.models()
            await pi.service.currentGatewayRefresh()?.value
            #expect(listings.withLock { $0 } == ["/databricks-model-services https://dbc-1.cloud.databricks.com"])
            #expect(PiProviderConfiguration.gatewayServices(agentURL: agentURL) == [
                workspace.id: [.object([
                    "name": .string("model-services/system.ai.kimi-k3"),
                    "supported_api_types": .array([.string("mlflow/v1/responses")]),
                ])],
            ])
            // A switch in Agents settings rewrites models.json from the saved list; the pickers' listing lists no gateway.
            try await pi.service.applyGatewayModelChoices()
            _ = try await pi.service.models()
            await pi.service.currentGatewayRefresh()?.value
            #expect(listings.withLock { $0.count } == 1)
            // Activating the account again lists its gateways again.
            try await pi.service.reloadConfiguration()
            _ = try await pi.service.models()
            await pi.service.currentGatewayRefresh()?.value
            #expect(listings.withLock { $0.count } == 2)
        }

        @Test
        func theModelsTabJoinsAGatewayListingAlreadyRunning() async throws {
            let workspace = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://dbc-1.cloud.databricks.com")))
            let (listings, listed) = AsyncStream<(TestPiTransport, JSONValue)>.makeStream()
            let count = OSAllocatedUnfairLock(initialState: 0)
            let pi = TestPiRuntime(gatewayWorkspaces: { [workspace] }) { _ in
                let current = OSAllocatedUnfairLock<TestPiTransport?>(initialState: nil)
                let transport = TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    if command["type"]?.stringValue == "get_available_models" {
                        return [TestPiTransport.response(
                            id: id,
                            data: .object(["models": .array([TestPiTransport.model(provider: "openai", id: "gpt")])])
                        )]
                    }
                    guard command["message"]?.stringValue?.hasPrefix("/databricks-model-services") == true,
                          let transport = current.withLock({ $0 })
                    else { return [TestPiTransport.response(id: id)] }
                    // The test answers the first two listings once the Models tab is waiting too; a tab that starts its
                    // own listing after the shared one ended is refused at once.
                    let listing = count.withLock { value -> Int in
                        value += 1
                        return value
                    }
                    guard listing <= 2 else {
                        return [TestPiTransport.response(id: id), TestPiTransport.notify("databricks:model_services_sign_in_required")]
                    }
                    listed.yield((transport, id))
                    return []
                }
                current.withLock { $0 = transport }
                return transport
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let agentURL = try PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL).agentURL()
            try Data(#"{"dbc-1.cloud.databricks.com":{}}"#.utf8).write(to: agentURL.appending(path: "auth.json"))

            // The first listing after activation starts the background listing; the tab opens while it runs.
            _ = try await pi.service.models()
            var iterator = listings.makeAsyncIterator()
            let (transport, id) = try #require(await iterator.next())
            let tab = Task { try await pi.service.gatewayModels(provider: workspace, forceRefresh: false) }
            let services = #"[{"name":"model-services/system.ai.kimi-k3","supported_api_types":["mlflow/v1/responses"]}]"#
            await transport.emit(TestPiTransport.response(id: id))
            await transport.emit(TestPiTransport.notify("databricks:model_services \(services)"))

            let models = try await tab.value
            #expect(models.map(\.id) == ["system.ai.kimi-k3"])
            await pi.service.currentGatewayRefresh()?.value
            #expect(count.withLock { $0 } == 1)

            // A failed listing reaches every caller that joined it, so the tab shows the sign-in it needs.
            try await pi.service.reloadConfiguration()
            try FileManager.default.removeItem(at: agentURL.appending(path: "gateway-models.json"))
            _ = try await pi.service.models()
            let (failing, failingID) = try #require(await iterator.next())
            let failedTab = Task { try await pi.service.gatewayModels(provider: workspace, forceRefresh: false) }
            await failing.emit(TestPiTransport.response(id: failingID))
            await failing.emit(TestPiTransport.notify("databricks:model_services_sign_in_required"))
            await #expect(throws: PiRuntimeError.notLoggedIn) { try await failedTab.value }
        }

        @Test
        func aListingSupersededByAnActivationSavesNothing() async throws {
            let workspace = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://dbc-1.cloud.databricks.com")))
            let (listings, listed) = AsyncStream<(TestPiTransport, JSONValue)>.makeStream()
            let pi = TestPiRuntime(gatewayWorkspaces: { [workspace] }) { _ in
                let current = OSAllocatedUnfairLock<TestPiTransport?>(initialState: nil)
                let transport = TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    if command["type"]?.stringValue == "get_available_models" {
                        return [TestPiTransport.response(
                            id: id,
                            data: .object(["models": .array([TestPiTransport.model(provider: "openai", id: "gpt")])])
                        )]
                    }
                    guard command["message"]?.stringValue?.hasPrefix("/databricks-model-services") == true,
                          let transport = current.withLock({ $0 })
                    else { return [TestPiTransport.response(id: id)] }
                    listed.yield((transport, id))
                    return []
                }
                current.withLock { $0 = transport }
                return transport
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let agentURL = try PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL).agentURL()
            try Data(#"{"dbc-1.cloud.databricks.com":{}}"#.utf8).write(to: agentURL.appending(path: "auth.json"))
            let answer = { (model: String) in
                TestPiTransport
                    .notify(
                        #"databricks:model_services [{"name":"model-services/system.ai.\#(model)","supported_api_types":["mlflow/v1/responses"]}]"#
                    )
            }
            var iterator = listings.makeAsyncIterator()

            // The first listing is held while the account is activated again and lists anew.
            _ = try await pi.service.models()
            let first = await pi.service.currentGatewayRefresh()
            let (older, olderID) = try #require(await iterator.next())
            try await pi.service.reloadConfiguration()
            _ = try await pi.service.models()
            let (newer, newerID) = try #require(await iterator.next())
            await newer.emit(TestPiTransport.response(id: newerID))
            await newer.emit(answer("kimi-k3"))
            await pi.service.currentGatewayRefresh()?.value
            // The older answer lands last and is discarded.
            await older.emit(TestPiTransport.response(id: olderID))
            await older.emit(answer("glm-5-3"))
            await first?.value

            let saved = PiProviderConfiguration.gatewayServices(agentURL: agentURL)[workspace.id]
            #expect(saved?.first?.objectValue?["name"] == .string("model-services/system.ai.kimi-k3"))
        }

        @Test(arguments: [false, true])
        func reloadConfigurationClearsShadowedPiCredentialsDuringActivation(interruptActiveOperations: Bool) async throws {
            let events = OSAllocatedUnfairLock(initialState: [String]())
            let pi = TestPiRuntime { _ in
                TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    if let message = command["message"]?.stringValue {
                        events.withLock { $0.append(message) }
                    }
                    return [TestPiTransport.response(id: id)]
                }
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let agentURL = try PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL).agentURL()
            let auth = #"{"gtm-ai-agent.cloud.databricks.com":{"type":"oauth"},"other.cloud.databricks.com":{"type":"oauth"},"openai":{"type":"oauth"}}"#
            try Data(auth.utf8).write(to: agentURL.appending(path: "auth.json"))
            let shadowed = try ProviderAccountDirectory.Connection(
                id: ownConnectionID, workspaceURL: #require(URL(string: "https://gtm-ai-agent.cloud.databricks.com"))
            )

            pi.contextStore.beginActivation()
            try await ProviderAccountDirectory.$connections.withValue([shadowed]) {
                try await PiRPCConnection.withTimeout(.seconds(2)) {
                    try await pi.service.reloadConfiguration(applyingContext: {
                        pi.contextStore.apply()
                        events.withLock { $0.append("applied") }
                    }, interruptActiveOperations: interruptActiveOperations)
                }
            }
            #expect(events.withLock { $0 } == ["applied", "/dahlia-logout gtm-ai-agent.cloud.databricks.com"])
            #expect(pi.launches.all.count == 1)

            // When no bridged provider shares a key in auth.json, reloadConfiguration does not launch Pi.
            let unshadowed = try ProviderAccountDirectory.Connection(
                id: ownConnectionID, workspaceURL: #require(URL(string: "https://fresh.cloud.databricks.com"))
            )
            try await ProviderAccountDirectory.$connections.withValue([unshadowed]) {
                try await pi.service.reloadConfiguration()
            }
            #expect(pi.launches.all.count == 1)
        }

        @Test
        func reloadConfigurationStillAppliesContextWhenShadowedCredentialLogoutFails() async throws {
            let applied = OSAllocatedUnfairLock(initialState: false)
            let pi = TestPiRuntime { _ in
                TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    return [.object(["type": .string("response"), "id": id, "success": .bool(false), "error": .string("Pi failed")])]
                }
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let agentURL = try PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL).agentURL()
            try Data(#"{"gtm-ai-agent.cloud.databricks.com":{"type":"oauth"}}"#.utf8).write(to: agentURL.appending(path: "auth.json"))
            let shadowed = try ProviderAccountDirectory.Connection(
                id: ownConnectionID, workspaceURL: #require(URL(string: "https://gtm-ai-agent.cloud.databricks.com"))
            )

            pi.contextStore.beginActivation()
            try await ProviderAccountDirectory.$connections.withValue([shadowed]) {
                try await PiRPCConnection.withTimeout(.seconds(2)) {
                    try await pi.service.reloadConfiguration(applyingContext: {
                        pi.contextStore.apply()
                        applied.withLock { $0 = true }
                    })
                }
            }
            #expect(applied.withLock { $0 })
            #expect(pi.launches.all.count == 1)
        }

        @Test(
            .providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]),
            arguments: [Bool?.none, false, true]
        )
        func reloadBlocksConsumersUntilCredentialCleanupFinishes(succeeds: Bool?) async throws {
            let cleanup = TestPiTransport { command in
                command["type"]?.stringValue == "prompt" ? [] : TestPiTransport.acknowledge(command)
            }
            let pi = TestPiRuntime { options in options.mode == .control ? cleanup : TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let agentURL = try PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL).agentURL()
            try Data(#"{"own.cloud.databricks.com":{"type":"oauth"}}"#.utf8).write(to: agentURL.appending(path: "auth.json"))
            let reload = Task { try await pi.service.reloadConfiguration() }
            defer { reload.cancel() }
            let logout = await cleanup.command("prompt")
            let requestID = try #require(logout["id"])

            await #expect(throws: PiRuntimeError.requestTimedOut("Pi")) {
                try await PiRPCConnection.withTimeout(.milliseconds(50)) {
                    try await pi.service.connect(.init(mode: .chat, cwd: pi.rootURL))
                }
            }
            await #expect(throws: PiRuntimeError.requestTimedOut("Pi")) {
                try await PiRPCConnection.withTimeout(.milliseconds(50)) { try await pi.service.requireConfigured() }
            }
            #expect(pi.launches.all.count == 1)

            if let succeeds {
                await cleanup.emit(.object([
                    "type": .string("response"), "id": requestID, "success": .bool(succeeds), "error": .string("Pi failed"),
                ]))
                try await reload.value
            } else {
                reload.cancel()
                await #expect(throws: CancellationError.self) { try await reload.value }
            }
            try await pi.service.requireConfigured()
            let consumer = try await pi.service.connect(.init(mode: .chat, cwd: pi.rootURL))
            #expect(pi.launches.all.count == 2)
            await pi.service.close(consumer)
        }

        @Test(.providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]))
        func staleCleanupDoesNotLogOutAHostAfterProviderRemoval() async throws {
            let transports = TestPiTransportLog()
            let pi = TestPiRuntime { _ in
                let transport = TestPiTransport(delaysStartup: transports.all.isEmpty)
                transports.append(transport)
                return transport
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let agentURL = try PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL).agentURL()
            try Data(#"{"own.cloud.databricks.com":{"type":"oauth"}}"#.utf8).write(to: agentURL.appending(path: "auth.json"))
            let reload = Task { try await pi.service.reloadConfiguration() }
            defer { reload.cancel() }
            let first = await transports.transport(at: 0)
            let startup = await first.command("get_state")

            try await ProviderAccountDirectory.$connections.withValue([]) {
                pi.contextStore.beginActivation()
                try await pi.service.reloadConfiguration(applyingContext: { pi.contextStore.apply() })
            }
            try await first.emit(TestPiTransport.response(id: #require(startup["id"])))
            await #expect(throws: CancellationError.self) { try await reload.value }
            #expect(await first.isClosed)
            #expect(transports.all.count == 2)
            for transport in transports.all {
                #expect(await !transport.commands.contains { $0["type"]?.stringValue == "prompt" })
                #expect(await transport.isClosed)
            }
            try await pi.service.requireConfigured()
        }

        @Test(.providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]))
        func modelListingsAndSwitchesNeverWaitForAGateway() async throws {
            let workspaceURL = try #require(URL(string: "https://own.cloud.databricks.com"))
            let choices = ["own.cloud.databricks.com/system.ai.claude-opus-6": true]
            let pi = TestPiRuntime(modelChoices: { choices }) { _ in
                // The gateway never answers its listing.
                TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    if command["type"]?.stringValue == "get_available_models" {
                        return [TestPiTransport.response(
                            id: id,
                            data: .object(["models": .array([TestPiTransport.model(
                                provider: "own.cloud.databricks.com",
                                id: "system.ai.claude-haiku-5-5"
                            )])])
                        )]
                    }
                    return command["message"]?.stringValue?.hasPrefix("/databricks-model-services") == true ? [] : [TestPiTransport.response(id: id)]
                }
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let agentURL = try PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL).agentURL()
            try PiProviderConfiguration.write(
                PiProviderConfiguration.databricksProviders(
                    PiProviderConfiguration.databricksModels(
                        workspaceURL: workspaceURL,
                        providerID: "own.cloud.databricks.com",
                        isProviderAccount: true
                    ),
                    choices: [:],
                    workspaceURL: workspaceURL,
                    providerID: "own.cloud.databricks.com"
                ),
                agentURL: agentURL
            )
            // The gateway answered with a model the bundle lacks in an earlier activation, and the user turned it on.
            try PiProviderConfiguration.saveGatewayServices([.object([
                "name": .string("model-services/system.ai.claude-opus-6"),
                "supported_api_types": .array([.string("anthropic/v1/messages")]),
            ])], providerID: "own.cloud.databricks.com", agentURL: agentURL)

            #expect(try await pi.service.models().map(\.model) == ["own.cloud.databricks.com/system.ai.claude-haiku-5-5"])
            try await pi.service.applyGatewayModelChoices()
            let data = try Data(contentsOf: agentURL.appending(path: "models.json"))
            let own = try JSONDecoder().decode(JSONValue.self, from: data).objectValue?["providers"]?.objectValue?["own.cloud.databricks.com"]
            #expect((own?.objectValue?["models"]?.arrayValue ?? []).compactMap { $0.objectValue?["id"]?.stringValue } == ["system.ai.claude-opus-6"])
            await pi.service.shutdown()
        }

        @Test(.providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]))
        func databricksAccountsOwnGatewayListsThroughPiWithItsBridgedSignIn() async throws {
            let own = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://own.cloud.databricks.com")))
            let listings = OSAllocatedUnfairLock(initialState: [String]())
            let pi = TestPiRuntime { _ in
                TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    guard let message = command["message"]?.stringValue, message.hasPrefix("/databricks-model-services") else {
                        return [TestPiTransport.response(id: id)]
                    }
                    listings.withLock { $0.append(message) }
                    // A refused sign-in reads as sign-in required, which Agents settings shows as such.
                    return [TestPiTransport.response(id: id), TestPiTransport.notify("databricks:model_services_sign_in_required")]
                }
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }

            await #expect(throws: PiRuntimeError.notLoggedIn) {
                try await pi.service.gatewayModels(provider: own, forceRefresh: true)
            }
            #expect(listings.withLock { $0 } == ["/databricks-model-services https://own.cloud.databricks.com --provider own.cloud.databricks.com"])
        }

        @Test(.providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]))
        func theAccountsOwnModelsComeBeforeAddedWorkspaces() async throws {
            let pi = TestPiRuntime { _ in
                TestPiTransport(reply: TestPiRuntime.modelsReply([
                    TestPiTransport.model(provider: "dbc-1.cloud.databricks.com", id: "system.ai.claude-opus-5-5"),
                    TestPiTransport.model(provider: "own.cloud.databricks.com", id: "system.ai.claude-sonnet-5-5"),
                ]))
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }

            // A saved model that is gone falls back to the first listed one, which is the account's own.
            let listed = try await pi.service.models()
            #expect(listed.map(\.model) == [
                "own.cloud.databricks.com/system.ai.claude-sonnet-5-5",
                "dbc-1.cloud.databricks.com/system.ai.claude-opus-5-5",
            ])
            let request = AgentRequest(
                model: "own.cloud.databricks.com/system.ai.claude-haiku-5-5",
                developerInstructions: "",
                inputs: [],
                outputSchema: Data()
            )
            #expect(try PiRuntimeService.resolvedModel(for: request, in: listed).model == "own.cloud.databricks.com/system.ai.claude-sonnet-5-5")
        }

        @Test
        func listingThatStartedBeforeAModelChangeListsAgain() async throws {
            let log = TestPiTransportLog()
            let pi = TestPiRuntime { _ in
                // The first listing waits for the test's answer; later ones answer with the new list.
                let transport = log.all.isEmpty
                    ? TestPiTransport { $0["type"]?.stringValue == "get_available_models" ? [] : TestPiTransport.acknowledge($0) }
                    : TestPiTransport(reply: TestPiRuntime.modelsReply([TestPiTransport.model(provider: "openai", id: "new")]))
                log.append(transport)
                return transport
            }
            let listing = Task { try await pi.service.models() }
            let first = await log.transport(at: 0)
            let id = try #require(await first.command("get_available_models")["id"])

            // A model switch or sign-in lands while Pi lists the old models.
            try await pi.service.reloadConfiguration()
            await first.emit(TestPiTransport.response(
                id: id,
                data: .object(["models": .array([TestPiTransport.model(provider: "openai", id: "old")])])
            ))

            #expect(try await listing.value.map(\.model) == ["openai/new"])
            #expect(try await pi.service.models().map(\.model) == ["openai/new"])
        }

        @Test(arguments: [
            ("openai/gpt-test", true), ("anthropic/claude-test", true), ("dahlia/any", true),
            ("dbc-1.cloud.databricks.com/system.ai.gpt-6-luna", true), ("dbc-1.cloud.databricks.com/system.ai.claude-opus-5-5", true),
            ("dbc-1.cloud.databricks.com/system.ai.gemini-4-argon", true),
            // Databricks's MLflow route serves these as OpenAI Responses without strict schema support.
            ("dbc-1.cloud.databricks.com/system.ai.glm-5-3", false), ("dbc-1.cloud.databricks.com/system.ai.kimi-k3", false),
            // A workspace added in Agents settings is named by its host.
            ("dbc-1.cloud.databricks.com/system.ai.claude-opus-5-5", true), ("dbc-1.cloud.databricks.com/system.ai.glm-5-3", false),
            ("other/system.ai.gpt-6-luna", false),
        ])
        func strictSchemaCoversOpenAIClaudeAndGeminiButNotTheMLflowRoute(model: String, expected: Bool) {
            #expect(PiRuntimeService.supportsStrictSchema(model: model) == expected)
        }

        @Test(.providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]))
        func modelsListTheAccountsSignedInProvidersAndDeriveEfforts() async throws {
            let models = [
                TestPiTransport.model(provider: "openai", id: "gpt-test"),
                TestPiTransport.model(provider: "google", id: "gemini"),
                TestPiTransport.model(
                    provider: "own.cloud.databricks.com",
                    id: "system.ai.claude",
                    thinkingLevelMap: .object(["off": .null, "minimal": .null, "xhigh": .string("xhigh")])
                ),
            ]
            let local = Self.runtime(models: models, summary: [])

            // The app's account lists its subscription and its Databricks connection's gateway, in Pi's order.
            let listed = try await local.service.models()
            #expect(listed.map(\.model) == ["openai/gpt-test", "own.cloud.databricks.com/system.ai.claude"])
            let gateway = try #require(listed.first { $0.model.hasPrefix("own.cloud.databricks.com/") })
            #expect(gateway.supportedReasoningEfforts.map(\.reasoningEffort) == ["low", "medium", "high", "xhigh"])
            #expect(gateway.defaultReasoningEffort == "medium")
            #expect(try await local.service.accountStatus(for: .openai) == .init(isAuthenticated: true))
            #expect(try await local.service.accountStatus(for: .anthropic) == .init(isAuthenticated: false))
        }

        @Test(.providerAccounts([.init(id: ownConnectionID, workspaceURL: URL(string: "https://own.cloud.databricks.com")!)]))
        func localAccountListsItsSubscriptionsAndTheConnectionsGatewayOnly() async throws {
            let models = [
                TestPiTransport.model(provider: "openai", id: "gpt-6-luna"),
                TestPiTransport.model(provider: "own.cloud.databricks.com", id: "system.ai.gpt-6-luna"),
                // The legacy single-provider ID is no connection's provider any more.
                TestPiTransport.model(provider: "databricks", id: "system.ai.gpt-6-luna"),
            ]
            let pi = TestPiRuntime { _ in
                TestPiTransport(reply: TestPiRuntime.modelsReply(models))
            }

            let listed = try await pi.service.models()

            // Pi lists every provider with a credential, in its order; a bare name resolves to the first of them.
            #expect(listed.map(\.model) == ["openai/gpt-6-luna", "own.cloud.databricks.com/system.ai.gpt-6-luna"])
            #expect(PiRuntimeService.matchingModel("gpt-6-luna", in: listed)?.model == "openai/gpt-6-luna")
        }

        @Test
        func concurrentModelRequestsShareOneListingAndSignInListsAgain() async throws {
            let pi = TestPiRuntime { _ in
                TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    switch command["type"]?.stringValue {
                    case "get_available_models":
                        let models = [TestPiTransport.model(provider: "openai", id: "gpt-test")]
                        return [TestPiTransport.response(id: id, data: .object(["models": .array(models)]))]
                    case "prompt":
                        return [
                            TestPiTransport.notify("dahlia:auth_url https://auth.example.com/a"),
                            TestPiTransport.notify("dahlia:login_succeeded"),
                        ]
                    default:
                        return [TestPiTransport.response(id: id)]
                    }
                }
            }

            async let first = pi.service.models()
            async let second = pi.service.models()
            #expect(try await first == second)
            _ = try await pi.service.models()
            #expect(pi.launches.all.count(where: { $0.mode == .control }) == 1)

            try await pi.service.signIn(.anthropic) { _ in true }
            _ = try await pi.service.models()
            // The sign-in process and one new listing; the cache from before the sign-in is gone.
            #expect(pi.launches.all.count(where: { $0.mode == .control }) == 3)
        }

        @Test
        func anEmptyModelListIsListedAgainOnTheNextRequest() async throws {
            let calls = OSAllocatedUnfairLock(initialState: 0)
            let pi = TestPiRuntime { _ in
                TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    let count = calls.withLock { value -> Int in
                        value += 1
                        return value
                    }
                    let models = count == 1 ? [] : [TestPiTransport.model(provider: "example.cloud.databricks.com", id: "gpt")]
                    return [TestPiTransport.response(id: id, data: .object(["models": .array(models)]))]
                }
            }

            await #expect(throws: PiRuntimeError.notLoggedIn) { try await pi.service.models() }
            #expect(try await pi.service.models().map(\.model) == ["example.cloud.databricks.com/gpt"])
            #expect(try await pi.service.models().map(\.model) == ["example.cloud.databricks.com/gpt"])
            #expect(calls.withLock { $0 } == 2)
        }

        @Test
        func signedOutSubscriptionHasNoModels() async {
            let pi = Self.runtime(models: [], summary: [])
            await #expect(throws: PiRuntimeError.notLoggedIn) {
                _ = try await pi.service.models()
            }
            #expect(await (try? pi.service.accountStatus(for: .openai)) == .init(isAuthenticated: false))
        }

        @Test
        func codexEraModelNamesMigrateBySuffixAndExactReferencesStayExact() throws {
            let models = [
                PiProviderConfiguration.aiModel([
                    "provider": .string("databricks"),
                    "id": .string("system.ai.claude"),
                    "input": .array([.string("text")]),
                ]),
                PiProviderConfiguration.aiModel(["provider": .string("databricks"), "id": .string("system.ai.gpt-6-luna")]),
            ].compactMap(\.self)
            func request(_ model: String, images: Bool = false, exact: Bool = false) -> AgentRequest {
                AgentRequest(
                    model: model,
                    requiresExactModel: exact,
                    requiresImageInput: images,
                    developerInstructions: "",
                    inputs: [],
                    outputSchema: Data()
                )
            }

            #expect(try PiRuntimeService.resolvedModel(for: request("gpt-6-luna"), in: models)
                .model == "databricks/system.ai.gpt-6-luna")
            #expect(try PiRuntimeService.resolvedModel(for: request("gpt-5.5"), in: models).model == "databricks/system.ai.claude")
            #expect(try PiRuntimeService.resolvedModel(for: request("gpt-5.5", images: true), in: models)
                .model == "databricks/system.ai.gpt-6-luna")
            #expect(try PiRuntimeService.resolvedModel(for: request("gpt-6-luna", exact: true), in: models)
                .model == "databricks/system.ai.gpt-6-luna")
            // Screenshot analysis requires its model: a missing one stays unavailable instead of using another model.
            for missing in ["openai/gone", "gpt-5.5"] {
                #expect(throws: PiRuntimeError.requestedModelUnavailable(missing)) {
                    try PiRuntimeService.resolvedModel(for: request(missing, exact: true), in: models)
                }
            }
            #expect(PiRuntimeService.matchingModel(" gpt-6-luna ", in: models)?.model == "databricks/system.ai.gpt-6-luna")
            #expect(PiRuntimeService.matchingModel("gpt-5.5", in: models) == nil)
            #expect(PiRuntimeService.matchingModel("openai/gpt-6-luna", in: models) == nil)
        }

        @Test
        func signInOpensPiAuthorizationURLAndWaitsForCompletion() async throws {
            let pi = TestPiRuntime { _ in
                TestPiTransport { command in
                    guard command["type"]?.stringValue == "prompt" else { return [] }
                    return [
                        TestPiTransport.notify("dahlia:auth_url https://auth.example.com/authorize?x=1"),
                        TestPiTransport.notify("dahlia:login_succeeded"),
                    ]
                }
            }
            let opened = OpenedURLs()

            try await pi.service.signIn(.anthropic) { url in
                opened.append(url)
                return true
            }

            #expect(opened.all == [URL(string: "https://auth.example.com/authorize?x=1")])
            let launch = try #require(pi.launches.all.first)
            #expect(UUID(uuidString: launch.environment["DAHLIA_PI_DEVICE_ID"] ?? "") != nil)
        }

        @Test(arguments: [false, true])
        func signOutPreservesRunningChatsAndSummaries(mcp: Bool) async throws {
            let pi = TestPiRuntime { _ in TestPiTransport() }
            let cwd = FileManager.default.temporaryDirectory
            let local = try await pi.service.connect(.init(mode: .chat, cwd: cwd))
            let summary = try await pi.service.connect(.init(mode: .summary, cwd: cwd))

            if mcp {
                try await pi.service.signOut(AgentMCPProvider(workspaceURL: #require(URL(string: "https://other.example.com"))))
            } else {
                try await pi.service.signOut(.openai)
            }

            #expect(await local.isOpen)
            #expect(await summary.isOpen)
            await pi.service.shutdown()
        }

        @Test(arguments: ["subscription", "workspace", "service"])
        func reauthenticationPreservesRunningChatsAndSummaries(kind: String) async throws {
            let pi = TestPiRuntime { _ in
                TestPiTransport { command in
                    guard command["type"]?.stringValue == "prompt" else { return [] }
                    let message = command["message"]?.stringValue ?? ""
                    let prefix = message.hasPrefix("/dahlia-login") ? "dahlia:"
                        : message.hasPrefix("/databricks-connection-login") ? "databricks:connection_" : "databricks:"
                    return [TestPiTransport.notify(prefix + "login_succeeded")]
                }
            }
            let cwd = FileManager.default.temporaryDirectory
            let chat = try await pi.service.connect(.init(mode: .chat, cwd: cwd))
            let summary = try await pi.service.connect(.init(mode: .summary, cwd: cwd))
            let provider = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://other.example.com")))
            switch kind {
            case "subscription": try await pi.service.signIn(.anthropic) { _ in true }
            case "workspace": try await pi.service.signIn(provider) { _ in true }
            default: try await pi.service.signInToService("system.ai.github", of: provider) { _ in true }
            }
            #expect(await chat.isOpen)
            #expect(await summary.isOpen)
            await pi.service.shutdown()
        }

        @Test
        func signInRejectsNonHTTPSURLsAndReportsFailure() async {
            for message in ["dahlia:auth_url file:///etc/passwd", "dahlia:login_failed denied"] {
                let pi = TestPiRuntime { _ in
                    TestPiTransport { command in
                        command["type"]?.stringValue == "prompt" ? [TestPiTransport.notify(message)] : []
                    }
                }
                await #expect(throws: PiRuntimeError.self) {
                    try await pi.service.signIn(.openai) { _ in true }
                }
            }
        }

        @Test
        func bridgeAnswersTokenRequestsOverStdin() async {
            let transport = TestPiTransport()
            let connection = PiRPCConnection(transport: transport) { method, payload in
                #expect(method == "token")
                #expect(payload.objectValue?["provider"]?.stringValue == "dahlia")
                return .string("secret")
            }
            await connection.start()

            await transport.emit(TestPiTransport.bridgeRequest(id: "ui-1", method: "token", payload: .object(["provider": .string("dahlia")])))
            let response = await transport.command("extension_ui_response")

            #expect(response["id"]?.stringValue == "ui-1")
            #expect(response["value"]?.stringValue == #""secret""#)
            await connection.close()
        }

        @Test
        func extensionConfirmationsAskAsApprovalsAndAnswerWithConfirmed() async {
            for (decision, confirmed) in [("accept", true), ("decline", false)] {
                let transport = TestPiTransport()
                let connection = PiRPCConnection(transport: transport) { method, payload in
                    #expect(method == "approval")
                    #expect(payload == .object([
                        "kind": .string("confirmation"), "title": .string("Open example.com?"), "message": .string("https://example.com/a"),
                    ]))
                    return .string(decision)
                }
                await connection.start()
                await transport.emit(.object([
                    "type": .string("extension_ui_request"), "id": .string("c-1"), "method": .string("confirm"),
                    "title": .string("Open example.com?"), "message": .string("https://example.com/a"),
                ]))
                let response = await transport.command("extension_ui_response")
                #expect(response["id"]?.stringValue == "c-1")
                #expect(response["confirmed"]?.boolValue == confirmed)
                await connection.close()
            }
        }

        final class OpenedURLs: @unchecked Sendable {
            // Guarded by `lock`.
            private let lock = NSLock()
            private var storage: [URL] = []
            var all: [URL] { lock.withLock { storage } }
            func append(_ url: URL) { lock.withLock { storage.append(url) } }
        }
    }
#endif

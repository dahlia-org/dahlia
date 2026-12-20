import DahliaFoundation
import Foundation
@testable import DahliaAI
#if canImport(Testing)
    import Testing

    struct PiPromptFilesTests {
        @Test
        func largePromptUsesOwnerOnlyFilesInsteadOfArguments() throws {
            let text = String(repeating: "private profile\n", count: 100_000)
            let prompts = try PiPromptFiles(system: text, appending: text)
            defer { prompts.remove() }
            let directory = try #require(prompts.directoryURL)
            #expect(try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int == 0o700)
            #expect(prompts.arguments.count == 4)
            for index in [1, 3] {
                let path = prompts.arguments[index]
                #expect(path.utf8.count < 1024)
                #expect(try String(contentsOfFile: path, encoding: .utf8) == text)
                #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
            }
        }

        @Test(arguments: [false, true])
        func runtimeRetainsFilesForReloadAndRemovesThemOnClose(shutdown: Bool) async throws {
            let pi = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let connection = try await pi.service.connect(.init(
                mode: .control, cwd: pi.rootURL, privateSystemPrompt: "Private system", privateAppendedSystemPrompt: "Private profile"
            ))
            let launch = try #require(pi.launches.all.last)
            #expect(launch.privateSystemPrompt == nil && launch.privateAppendedSystemPrompt == nil)
            #expect(!launch.arguments.contains { $0.contains("Private") })
            let paths = ["--system-prompt", "--append-system-prompt"].compactMap { flag in
                launch.arguments.firstIndex(of: flag).map { launch.arguments[$0 + 1] }
            }
            #expect(paths.count == 2)
            #expect(paths.allSatisfy { FileManager.default.fileExists(atPath: $0) })
            _ = try await connection.request("get_state")
            #expect(paths.allSatisfy { FileManager.default.fileExists(atPath: $0) })
            if shutdown { await pi.service.shutdown() } else { await pi.service.close(connection) }
            #expect(paths.allSatisfy { !FileManager.default.fileExists(atPath: $0) })
        }

        @Test
        func cancelledStartupRemovesPrivateFiles() async throws {
            let transport = TestPiTransport(delaysStartup: true)
            let pi = TestPiRuntime { _ in transport }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let connecting = Task {
                try await pi.service.connect(.init(mode: .control, cwd: pi.rootURL, privateAppendedSystemPrompt: "Private"))
            }
            let command = await transport.command("get_state")
            let id = try #require(command["id"])
            connecting.cancel()
            await transport.emit(TestPiTransport.response(id: id))
            await #expect(throws: CancellationError.self) { _ = try await connecting.value }
            let launch = try #require(pi.launches.all.last)
            let index = try #require(launch.arguments.firstIndex(of: "--append-system-prompt"))
            #expect(!FileManager.default.fileExists(atPath: launch.arguments[index + 1]))
        }

        @Test(arguments: [false, true])
        func shutdownDuringAnEarlierCloseFindsNoUnownedFiles(bulk: Bool) async throws {
            let closing = AsyncStream<Void>.makeStream()
            let resume = AsyncStream<Void>.makeStream()
            let pi = TestPiRuntime { _ in
                TestPiTransport(onClose: {
                    closing.continuation.yield(())
                    for await _ in resume.stream {
                        break
                    }
                }, reply: TestPiTransport.acknowledge)
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let connection = try await pi.service.connect(.init(
                mode: .control, cwd: pi.rootURL, privateSystemPrompt: "Private system", privateAppendedSystemPrompt: "Private profile"
            ))
            let launch = try #require(pi.launches.all.last)
            let paths = ["--system-prompt", "--append-system-prompt"].compactMap { flag in
                launch.arguments.firstIndex(of: flag).map { launch.arguments[$0 + 1] }
            }
            #expect(paths.count == 2)
            let firstClose = Task {
                if bulk { await pi.service.shutdown() } else { await pi.service.close(connection) }
            }
            for await _ in closing.stream {
                break
            }
            await pi.service.shutdown()
            #expect(paths.allSatisfy { !FileManager.default.fileExists(atPath: $0) })
            resume.continuation.yield(())
            await firstClose.value
        }

        @Test(arguments: [false, true])
        func failedStartupRemovesPrivateFiles(afterLaunch: Bool) async throws {
            let pi = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let launches = TestPiRuntime.LaunchLog()
            let runtime = PiRuntimeService(
                adapters: PiRuntimeAdapters(
                    launcher: { options, _ in
                        launches.append(options)
                        if afterLaunch {
                            let transport = TestPiTransport(delaysStartup: true)
                            Task {
                                let command = await transport.command("get_state")
                                guard let id = command["id"] else { return }
                                await transport.emit(.object([
                                    "type": .string("response"), "id": id, "success": .bool(false), "error": .string("Startup failed"),
                                ]))
                            }
                            return transport
                        }
                        throw PiRuntimeError.processExited(nil)
                    },
                    tracing: TestPiTracing(),
                    prepareTracing: { _ in nil },
                    allowsBackgroundActivity: { _ in true },
                    resourceURL: { try PiBundle.resourceURL($0, resources: .testApplication) },
                    presetSkillURLs: { PiBundle.presetSkillURLs(resources: .testApplication) },
                    removeSecrets: {}
                ),
                resources: .testApplication,
                directory: TestProviderAccounts.directory,
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL), contextStore: pi.contextStore,
                configurationReadiness: { true }, tokenResolver: { _, _ in "test-token" }
            )
            await #expect(throws: PiRuntimeError.self) {
                _ = try await runtime.connect(.init(mode: .control, cwd: pi.rootURL, privateAppendedSystemPrompt: "Private"))
            }
            let launch = try #require(launches.all.last)
            let index = try #require(launch.arguments.firstIndex(of: "--append-system-prompt"))
            #expect(!FileManager.default.fileExists(atPath: launch.arguments[index + 1]))
        }
    }
#endif

#if canImport(Testing)
    import DahliaAI
    import DahliaFoundation
    import Foundation
    import Synchronization
    import Testing

    struct PiRuntimeManagerTests {
        private actor Transport: AgentTransport {
            private(set) var isClosed = false
            func sendLine(_: Data) {}
            func receiveLine() -> Data? { nil }
            func close() { isClosed = true }
        }

        @Test
        func shutdownRemovesPrivatePromptsRevokesOnceAndRefusesAnotherLaunch() async throws {
            let revoked = Mutex<[String]>([])
            let manager = PiRuntimeManager { secret in revoked.withLock { $0.append(secret) } }
            let transport = Transport()
            let connection = PiRPCConnection(transport: transport) { _, _ in .null }
            let prompts = try PiPromptFiles(system: "private prompt", appending: nil)
            let directory = try #require(prompts.directoryURL)
            defer { prompts.remove() }
            try await manager.admit(connection, mode: .chat, prompts: prompts, telemetrySecret: "test-secret")

            await manager.shutdown()
            await manager.close(connection)

            #expect(await transport.isClosed)
            #expect(!FileManager.default.fileExists(atPath: directory.path))
            #expect(revoked.withLock { $0 } == ["test-secret"])
            await #expect(throws: CancellationError.self) {
                try await manager.connect {
                    Issue.record("A stopped manager must not call the launcher")
                    return nil
                }
            }
        }

        @Test
        func retiringOneModePreservesOtherProcesses() async throws {
            let manager = PiRuntimeManager { _ in }
            let control = PiRPCConnection(transport: Transport()) { _, _ in .null }
            let chat = PiRPCConnection(transport: Transport()) { _, _ in .null }
            let prompts = try PiPromptFiles(system: nil, appending: nil)
            try await manager.admit(control, mode: .control, prompts: prompts, telemetrySecret: nil)
            try await manager.admit(chat, mode: .chat, prompts: prompts, telemetrySecret: nil)

            await manager.closeAll(mode: .control)

            #expect(await !control.isOpen)
            #expect(await chat.isOpen)
            await manager.shutdown()
            #expect(await !chat.isOpen)
        }
    }
#endif

import DahliaFoundation
import Foundation
@testable import DahliaAI
@testable import DahliaDomain

/// A scripted `pi --mode rpc` process. `reply` returns the records Pi would write after each command.
actor TestPiTransport: AgentTransport {
    typealias Reply = @Sendable (_ command: [String: JSONValue]) -> [JSONValue]

    private let reply: Reply
    private let delaysStartup: Bool
    private let onClose: @Sendable () async -> Void
    private var lines: [Data] = []
    private var sessionReload: (requestID: JSONValue, bridgeID: String)?
    private var receiver: CheckedContinuation<Data?, Never>?
    typealias Match = @Sendable ([String: JSONValue]) -> Bool
    private var commandWaiters: [(Match, CheckedContinuation<[String: JSONValue], Never>)] = []
    private(set) var commands: [[String: JSONValue]] = []
    private(set) var isClosed = false

    init(reply: @escaping Reply = TestPiTransport.acknowledge) {
        self.reply = reply
        delaysStartup = false
        onClose = {}
    }

    init(onClose: @escaping @Sendable () async -> Void, reply: @escaping Reply) {
        self.reply = reply
        delaysStartup = false
        self.onClose = onClose
    }

    init(delaysStartup: Bool, reply: @escaping Reply = TestPiTransport.acknowledge) {
        self.delaysStartup = delaysStartup
        self.reply = reply
        onClose = {}
    }

    func sendLine(_ data: Data) async throws {
        guard !isClosed else { throw PiRuntimeError.processExited(nil) }
        guard let command = try JSONDecoder().decode(JSONValue.self, from: data).objectValue else {
            throw PiRuntimeError.invalidProtocolResponse
        }
        commands.append(command)
        var waiting: [(Match, CheckedContinuation<[String: JSONValue], Never>)] = []
        for waiter in commandWaiters {
            if waiter.0(command) { waiter.1.resume(returning: command) } else { waiting.append(waiter) }
        }
        commandWaiters = waiting
        if !delaysStartup, command["type"]?.stringValue == "prompt",
           command["message"]?.stringValue == "/session-slim reload", let id = command["id"] {
            // The bundled extension acknowledges readiness before Pi acknowledges its internal reload command.
            let bridgeID = "session-slim-\(id.stringValue ?? "reload")"
            sessionReload = (id, bridgeID)
            emit(Self.bridgeRequest(id: bridgeID, method: "sessionSlimReady", payload: .object(["success": .bool(true)])))
            return
        }
        if let reload = sessionReload, command["type"]?.stringValue == "extension_ui_response",
           command["id"]?.stringValue == reload.bridgeID {
            sessionReload = nil
            emit(Self.response(id: reload.requestID))
            return
        }
        if command["type"]?.stringValue == "get_state" {
            if !delaysStartup, let id = command["id"] { emit(Self.response(id: id)) }
        } else {
            reply(command).forEach(emit)
        }
    }

    func receiveLine() async -> Data? {
        if !lines.isEmpty { return lines.removeFirst() }
        if isClosed { return nil }
        return await withCheckedContinuation { receiver = $0 }
    }

    func close() async {
        guard !isClosed else { return }
        isClosed = true
        receiver?.resume(returning: nil)
        receiver = nil
        commandWaiters.forEach { $0.1.resume(returning: [:]) }
        commandWaiters.removeAll()
        await onClose()
    }

    func emit(_ record: JSONValue) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        if let receiver {
            self.receiver = nil
            receiver.resume(returning: data)
        } else {
            lines.append(data)
        }
    }

    /// Returns the first command of `type`, waiting for it when it has not been sent yet.
    func command(_ type: String) async -> [String: JSONValue] {
        await command { $0["type"]?.stringValue == type }
    }

    /// Returns the first matching command, waiting for it when it has not been sent yet. Returns `[:]` after close.
    func command(where match: @escaping Match) async -> [String: JSONValue] {
        if let command = commands.first(where: match) { return command }
        guard !isClosed else { return [:] }
        return await withCheckedContinuation { commandWaiters.append((match, $0)) }
    }

    static func acknowledge(_ command: [String: JSONValue]) -> [JSONValue] {
        guard let id = command["id"] else { return [] }
        return [response(id: id)]
    }

    static func response(id: JSONValue, data: JSONValue = .object([:])) -> JSONValue {
        .object(["type": .string("response"), "id": id, "success": .bool(true), "data": data])
    }

    static func assistantEnd(_ text: String, stopReason: String = "stop", errorMessage: String? = nil, provider: String? = nil) -> JSONValue {
        var message: [String: JSONValue] = [
            "role": .string("assistant"),
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "stopReason": .string(stopReason),
        ]
        if let errorMessage { message["errorMessage"] = .string(errorMessage) }
        if let provider { message["provider"] = .string(provider) }
        return .object(["type": .string("message_end"), "message": .object(message)])
    }

    static func settled(aborted: Bool = false) -> JSONValue {
        .object(["type": .string("agent_settled"), "aborted": .bool(aborted)])
    }

    static func notify(_ message: String) -> JSONValue {
        .object([
            "type": .string("extension_ui_request"),
            "id": .string(UUID().uuidString),
            "method": .string("notify"),
            "message": .string(message),
        ])
    }

    static func bridgeRequest(id: String, method: String, payload: JSONValue) -> JSONValue {
        let text = String(decoding: (try? JSONEncoder().encode(payload)) ?? Data(), as: UTF8.self)
        return .object([
            "type": .string("extension_ui_request"),
            "id": .string(id),
            "method": .string("input"),
            "title": .string("dahlia:\(method)"),
            "placeholder": .string(text),
        ])
    }

    static func model(provider: String, id: String, input: [String] = ["text", "image"], thinkingLevelMap: JSONValue? = nil) -> JSONValue {
        var model: [String: JSONValue] = [
            "id": .string(id),
            "name": .string(id.uppercased()),
            "provider": .string(provider),
            "reasoning": .bool(true),
            "input": .array(input.map(JSONValue.string)),
        ]
        if let thinkingLevelMap { model["thinkingLevelMap"] = thinkingLevelMap }
        return .object(model)
    }
}

/// Builds a `PiRuntimeService` whose processes are `TestPiTransport`s chosen by launch mode.
struct TestPiRuntime {
    let service: PiRuntimeService
    let launches: LaunchLog
    let rootURL: URL
    let contextStore: PiRuntimeContextStore

    final class LaunchLog: @unchecked Sendable {
        // Guarded by `lock`; written by the service's launcher and read by tests after awaiting it.
        private let lock = NSLock()
        private var storage: [PiRuntimeService.LaunchOptions] = []
        private var promptStorage: [String: String] = [:]

        var all: [PiRuntimeService.LaunchOptions] {
            lock.withLock { storage }
        }

        func append(_ options: PiRuntimeService.LaunchOptions) {
            var prompts: [String: String] = [:]
            for index in options.arguments.indices where ["--system-prompt", "--append-system-prompt"].contains(options.arguments[index]) {
                let value = options.arguments[index + 1]
                if value.hasPrefix("/"), let text = try? String(contentsOfFile: value, encoding: .utf8) { prompts[value] = text }
            }
            lock.withLock {
                storage.append(options)
                promptStorage.merge(prompts) { $1 }
            }
        }

        /// Fake Pi reads prompt files at startup, before runtime cleanup removes them.
        func promptText(for argument: String) -> String {
            lock.withLock { promptStorage[argument] ?? argument }
        }
    }

    init(
        directory: ProviderAccountDirectory? = nil,
        preferences: PreferencesAccess = PreferencesAccess(),
        tokenResolver: @escaping PiRuntimeService.TokenResolver = { _, _ in "test-token" },
        modelChoices: @escaping @Sendable () -> [String: Bool] = {
            // Runtime fixtures explicitly enable their synthetic and legacy models, like a user's saved choices.
            Dictionary(uniqueKeysWithValues: [
                "openai/gpt-test", "openai/gpt-new", "openai/gpt", "openai/new", "openai/old",
                "openai/default-model", "openai/primary", "openai/fallback", "openai/unrelated",
                "openai/other", "openai/selection-model", "anthropic/claude-test",
                "openai/gpt-5.6-luna",
            ].map { ($0, true) })
        },
        gatewayWorkspaces: @escaping @Sendable () -> [AgentMCPProvider] = { [] },
        contextStore: PiRuntimeContextStore? = nil,
        tracing: any PiRuntimeTracing = TestPiTracing(),
        prepareTracing: @escaping @Sendable (PiRuntimeService.LaunchOptions) async -> PiRuntimeTraceLaunch? = { _ in nil },
        allowsBackgroundActivity: (@Sendable (PiRuntimeService.LaunchOptions) async -> Bool)? = nil,
        transport: @escaping @Sendable (PiRuntimeService.LaunchOptions) -> TestPiTransport
    ) {
        let rootURL = FileManager.default.temporaryDirectory
            .appending(path: "dahlia-pi-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        let directory = directory ?? TestProviderAccounts.directory
        let contextStore = contextStore ?? PiRuntimeContextStore()
        contextStore.apply(providers: TestProviderAccounts.connections.map { .databricks(connectionID: $0.id) }, directory: directory)
        let launches = LaunchLog()
        self.rootURL = rootURL
        self.launches = launches
        self.contextStore = contextStore
        let launcher: PiRuntimeService.Launcher = { options, _ in
            launches.append(options)
            // Fake Pi creates the resume header that a later process needs, without touching user history.
            if let sessionIndex = options.arguments.firstIndex(of: "--session-id"),
               let directoryIndex = options.arguments.firstIndex(of: "--session-dir") {
                let id = options.arguments[sessionIndex + 1]
                let directory = URL(filePath: options.arguments[directoryIndex + 1])
                let header: JSONValue = .object(["type": .string("session"), "id": .string(id), "cwd": .string(options.cwd.path)])
                try JSONEncoder().encode(header).write(to: directory.appending(path: "test_\(id).jsonl"))
            }
            return transport(options)
        }
        service = PiRuntimeService(
            adapters: PiRuntimeAdapters(
                launcher: launcher, tracing: tracing, prepareTracing: prepareTracing,
                allowsBackgroundActivity: allowsBackgroundActivity ??
                    { AgentLearningRuntimePolicy.permitsBackgroundActivity($0, defaults: preferences) },
                resourceURL: { try PiBundle.resourceURL($0, resources: .testApplication) },
                presetSkillURLs: { PiBundle.presetSkillURLs(resources: .testApplication) },
                removeSecrets: { PiLaunchSettings.removeSecrets(accountKey: AppAccount.key, defaults: preferences) }
            ),
            resources: .testApplication,
            directory: directory,
            agentLocator: PiAgentDirectoryLocator(applicationSupportURL: rootURL),
            preferences: preferences,
            contextStore: contextStore,
            configurationReadiness: { true },
            tokenResolver: tokenResolver,
            modelChoices: modelChoices,
            gatewayWorkspaces: gatewayWorkspaces
        )
    }

    static func modelsReply(_ models: [JSONValue]) -> TestPiTransport.Reply {
        { command in
            guard let id = command["id"] else { return [] }
            if command["type"]?.stringValue == "get_available_models" {
                return [TestPiTransport.response(id: id, data: .object(["models": .array(models)]))]
            }
            return [TestPiTransport.response(id: id)]
        }
    }
}

final class TestPiTransportLog: @unchecked Sendable {
    // Guarded by `lock`; appended by the launcher and read by tests after the awaited operation.
    private let lock = NSLock()
    private var storage: [TestPiTransport] = []
    private var waiters: [(Int, CheckedContinuation<TestPiTransport, Never>)] = []

    var all: [TestPiTransport] {
        lock.withLock { storage }
    }

    func append(_ transport: TestPiTransport) {
        let ready = lock.withLock {
            storage.append(transport)
            let ready = waiters.filter { $0.0 < storage.count }
            waiters.removeAll { $0.0 < storage.count }
            return ready.map { ($0.1, storage[$0.0]) }
        }
        ready.forEach { $0.0.resume(returning: $0.1) }
    }

    func allClosed() async -> Bool {
        for transport in all where await !transport.isClosed {
            return false
        }
        return true
    }

    /// Waits until the launcher has created the transport at `index`.
    func transport(at index: Int) async -> TestPiTransport {
        await withCheckedContinuation { continuation in
            let existing: TestPiTransport? = lock.withLock {
                if index < storage.count { return storage[index] }
                waiters.append((index, continuation))
                return nil
            }
            if let existing { continuation.resume(returning: existing) }
        }
    }
}

extension TestPiRuntime {
    /// Lists `models` and answers every structured generation with `reply`.
    static func generating(
        models: [JSONValue],
        reply: String,
        log: TestPiTransportLog = TestPiTransportLog()
    ) -> TestPiRuntime {
        generating(models: models, replyForModel: { _ in reply }, log: log)
    }

    static func generating(
        models: [JSONValue],
        replyForModel: @escaping @Sendable (String?) -> String,
        log: TestPiTransportLog = TestPiTransportLog()
    ) -> TestPiRuntime {
        generating(models: models, messageForModel: { TestPiTransport.assistantEnd(replyForModel($0)) }, log: log)
    }

    /// Answers each structured generation with the `message_end` its model gets, such as a provider's sign-in error.
    static func generating(
        models: [JSONValue],
        messageForModel: @escaping @Sendable (String?) -> JSONValue,
        log: TestPiTransportLog = TestPiTransportLog()
    ) -> TestPiRuntime {
        TestPiRuntime { options in
            let model = options.arguments.firstIndex(of: "--model").map { options.arguments[$0 + 1] }
            let transport = if options.mode == .control {
                TestPiTransport(reply: modelsReply(models))
            } else {
                TestPiTransport { command in
                    guard let id = command["id"] else { return [] }
                    guard command["type"]?.stringValue == "prompt" else { return [TestPiTransport.response(id: id)] }
                    return [TestPiTransport.response(id: id), messageForModel(model), TestPiTransport.settled()]
                }
            }
            log.append(transport)
            return transport
        }
    }

    func argument(after flag: String, mode: PiRuntimeService.LaunchOptions.Mode = .summary) -> String? {
        guard let arguments = launches.all.last(where: { $0.mode == mode })?.arguments,
              let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        let argument = arguments[index + 1]
        return ["--system-prompt", "--append-system-prompt"].contains(flag) ? launches.promptText(for: argument) : argument
    }
}

struct TestPiTracing: PiRuntimeTracing {
    func revoke(_: String) async {}
    func isCurrentChatLaunch(secret _: String?) async -> Bool { true }
    func isCurrentTraceGeneration(_: UUID) async -> Bool { true }
}

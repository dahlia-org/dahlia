import Foundation
import Synchronization
@testable import Dahlia

#if canImport(Testing)
    import Testing

    struct OTelCollectorTests {
        private let host = "otel-\(UUID().uuidString.lowercased()).example"

        /// A destination on the stub host that receives every signal unless `signals` says otherwise.
        private func destination(
            signals: [OTLPSignal] = OTLPSignal.allCases,
            on host: String? = nil,
            account: ProviderAccount = .databricks(connectionID: UUID()),
            onToken: @escaping @Sendable (_ forceRefresh: Bool) -> Void = { _ in }
        ) -> OTLPDestination {
            let host = host ?? self.host
            return OTLPDestination(
                account: account,
                endpoints: Dictionary(uniqueKeysWithValues: signals.map { signal in
                    (signal, .init(url: URL(string: "https://\(host)/v1/\(signal.rawValue)")!, headers: ["X-Table": "t.\(signal.rawValue)"]))
                }),
                accessToken: { force in
                    onToken(force)
                    return force ? "token-1" : "token-0"
                },
                resource: ["user.id": "42"],
                summary: nil
            )
        }

        private func collector(
            _ destinations: [ProviderAccount: OTLPDestination] = [:],
            handler: @escaping StorageStubURLProtocol.Handler = { _ in .init() },
            delegate: (any URLSessionDelegate)? = nil,
            content: Set<OTelContent> = []
        ) -> (OTelCollector, URLSession) {
            let session = StorageStubURLProtocol.session(host: host, delegate: delegate, handler: handler)
            let collector = OTelCollector(
                session: session,
                prepare: { destinations[$0] },
                content: content,
                exportInterval: .seconds(3600),
                metricsInterval: .zero
            )
            return (collector, session)
        }

        private func finish(_ session: URLSession, _ collector: OTelCollector) async {
            await collector.apply(nil)
            session.invalidateAndCancel()
            StorageStubURLProtocol.reset(host: host)
        }

        private func sent(_ signal: OTLPSignal, host: String? = nil) -> [URLRequest] {
            StorageStubURLProtocol.requests(host: host ?? self.host).filter { $0.url?.path == "/v1/\(signal.rawValue)" }
        }

        @Test(arguments: [false, true])
        func runtimeRevokesTheSecretOnlyAfterProcessClose(bulk: Bool) async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let (collector, session) = collector([account: destination()])
            await collector.apply(account)
            await collector.waitForPreparation()
            let secret = Mutex<String?>(nil)
            let accepted = Mutex<Int?>(nil)
            let pi = TestPiRuntime(collector: collector) { options in
                secret.withLock { $0 = options.environment["OTEL_EXPORTER_OTLP_HEADERS"] }
                return TestPiTransport(onClose: {
                    let authorization = secret.withLock { $0 }?.replacingOccurrences(of: "authorization=", with: "")
                    let status = await collector.receive(.traces, authorization: authorization, body: Data("final-span".utf8))
                    accepted.withLock { $0 = status }
                }, reply: TestPiTransport.acknowledge)
            }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let connection = try await pi.service.connect(.init(mode: .chat, cwd: pi.rootURL))
            if bulk { await pi.service.shutdown() } else { await pi.service.close(connection) }
            #expect(accepted.withLock { $0 } == 200)
            let authorization = try #require(secret.withLock { $0 })
                .replacingOccurrences(of: "authorization=", with: "")
            #expect(await collector.receive(.traces, authorization: authorization, body: Data("late".utf8)) == 401)
            await collector.exportNow()
            #expect(sent(.traces).first?.httpBody == Data("final-span".utf8))
            await finish(session, collector)
        }

        @Test
        func logErrorsContainOnlyDomainAndCode() {
            let error = NSError(domain: "TestFailure", code: 42, userInfo: [NSLocalizedDescriptionKey: "private search text /private/path"])
            #expect(AppLogger.fields(error) == "domain=TestFailure code=42")
        }

        @Test(arguments: [PiRuntimeService.LaunchOptions.Mode.chat, .summary], [false, true])
        func interruptedTelemetryPreparationNeverLaunchesAndRevokesItsGrant(
            mode: PiRuntimeService.LaunchOptions.Mode, shutdown: Bool
        ) async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let (collector, session) = collector([account: destination()])
            await collector.apply(account)
            await collector.waitForPreparation()
            let grant = try #require(await collector.piLaunch(mode: mode.rawValue, profile: "interactive", managedPi: false))
            let preparing = AsyncStream<Void>.makeStream()
            let resume = AsyncStream<Void>.makeStream()
            let pi = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let launches = TestPiRuntime.LaunchLog()
            let runtime = PiRuntimeService(
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL), contextStore: pi.contextStore,
                configurationReadiness: { true }, launcher: { options, _ in
                    launches.append(options)
                    return TestPiTransport()
                }, collector: collector, prepareTelemetry: { _ in
                    preparing.continuation.yield(())
                    for await _ in resume.stream { break }
                    return grant
                }
            )
            let connecting = Task {
                try await runtime.connect(.init(
                    mode: mode, cwd: pi.rootURL, privateSystemPrompt: "Private summary", privateAppendedSystemPrompt: "Private profile"
                ))
            }
            for await _ in preparing.stream { break }
            if shutdown { await runtime.shutdown() } else { connecting.cancel() }
            resume.continuation.yield(())
            await #expect(throws: CancellationError.self) { _ = try await connecting.value }
            #expect(launches.all.isEmpty)
            #expect(await !collector.isCurrentChatLaunch(secret: grant.secret))
            await runtime.shutdown()
            await finish(session, collector)
        }

        @Test
        func protobufMatchesTheOTLPSchema() {
            // Encoded from the same values with the Server's generated opentelemetry-proto v1.8.0 code (@bufbuild/protobuf).
            let resource = ["service.name": "dahlia-desktop", "user.id": "42"]
            let logs = OTLPProtobuf.logs([.init(
                timeUnixNano: 1_700_000_000_000_000_000, severityNumber: 17, severityText: "ERROR", body: "Failed", attributes: ["category": "App"]
            )], resource: resource)
            #expect(logs.hex == """
            0a83010a330a200a0c736572766963652e6e616d6512100a0e6461686c69612d6465736b746f700a0f0a07757365722e696412040a023432124c0a100a0e\
            6461686c69612d6465736b746f7012380900002a36fe9c971710111a054552524f522a080a064661696c656432110a0863617465676f727912050a0341\
            70705900002a36fe9c9717
            """)
            let metrics = OTLPProtobuf.sums(
                [.init(name: "dahlia.recording.count", unit: "1", attributes: ["outcome": "started"], value: 3)],
                start: 1, time: 2, resource: resource
            )
            #expect(metrics.hex == """
            0a9f010a330a200a0c736572766963652e6e616d6512100a0e6461686c69612d6465736b746f700a0f0a07757365722e696412040a02343212680a100a\
            0e6461686c69612d6465736b746f7012540a166461686c69612e7265636f7264696e672e636f756e741a01313a370a3111010000000000000019020000\
            00000000003103000000000000003a140a076f7574636f6d6512090a077374617274656410021801
            """)
        }

        @Test
        func receiverReadsContentLengthAndChunkedBodies() {
            let head = "POST /v1/traces HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/x-protobuf\r\n"
            #expect(OTLPReceiver.Request.parse(Data((head + "Content-Length: 3\r\n\r\nabc").utf8)) == .complete(.init(
                method: "POST", path: "/v1/traces",
                headers: ["host": "127.0.0.1", "content-type": "application/x-protobuf", "content-length": "3"], body: Data("abc".utf8)
            )))
            #expect(OTLPReceiver.Request.parse(Data((head + "Content-Length: 3\r\n\r\nab").utf8)) == .incomplete)
            let chunked = head + "Transfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2;x=y\r\nde\r\n0\r\n\r\n"
            guard case let .complete(request) = OTLPReceiver.Request.parse(Data(chunked.utf8)) else {
                Issue.record("chunked body not read")
                return
            }
            #expect(request.body == Data("abcde".utf8))
            #expect(OTLPReceiver.Request.parse(Data((head + "Transfer-Encoding: chunked\r\n\r\n3\r\nab").utf8)) == .incomplete)
            #expect(OTLPReceiver.Request.parse(Data((head + "Content-Length: \(OTLPReceiver.maximumBodyBytes + 1)\r\n\r\n").utf8)) == .failed(413))
            #expect(OTLPReceiver.Request.parse(Data((head + "Transfer-Encoding: chunked\r\n\r\nzz\r\n").utf8)) == .failed(400))
            #expect(OTLPReceiver.Request.parse(Data(repeating: 0x41, count: 17 * 1024)) == .failed(431))
        }

        @Test
        func piRequestsAreForwardedOnlyWithTheirSecret() async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let (collector, session) = collector([account: destination()])
            await collector.apply(account)
            await collector.waitForPreparation()
            let launch = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            #expect(await collector.receive(.traces, authorization: nil, body: Data("x".utf8)) == 401)
            #expect(await collector.receive(.traces, authorization: "Bearer other", body: Data("x".utf8)) == 401)
            #expect(await collector.receive(.traces, authorization: "Bearer \(launch.secret)", body: Data("spans".utf8)) == 200)
            await collector.exportNow()
            let request = try #require(sent(.traces).first)
            #expect(request.httpBody == Data("spans".utf8))
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token-0")
            #expect(request.value(forHTTPHeaderField: "X-Table") == "t.traces")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-protobuf")
            await collector.revoke(launch.secret)
            #expect(await collector.receive(.traces, authorization: "Bearer \(launch.secret)", body: Data("x".utf8)) == 401)
            await finish(session, collector)
        }

        @Test
        func piLaunchPointsTheExporterAtTheReceiverWithTheDestinationsResource() async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let (collector, session) = collector([account: destination()])
            #expect(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false) == nil)
            await collector.apply(account)
            await collector.waitForPreparation()
            let launch = try #require(await collector.piLaunch(mode: "chat", profile: "review", managedPi: false))
            let environment = launch.environment
            #expect(environment["OTEL_EXPORTER_OTLP_ENDPOINT"]?.hasPrefix("http://127.0.0.1:") == true)
            #expect(environment["OTEL_EXPORTER_OTLP_PROTOCOL"] == "http/protobuf")
            #expect(environment["OTEL_EXPORTER_OTLP_HEADERS"] == "authorization=Bearer \(launch.secret)")
            #expect(environment["OTEL_SERVICE_NAME"] == "dahlia-desktop-pi")
            #expect(environment["OTEL_RESOURCE_ATTRIBUTES"] == "agent.harness.source=path,dahlia.pi.mode=chat,dahlia.pi.profile=review,user.id=42")
            let other = try #require(await collector.piLaunch(mode: "chat", profile: "review", managedPi: false))
            #expect(other.secret != launch.secret)
            await finish(session, collector)
        }

        @Test
        func chatAndSummaryUseTheOptInsAndRevocationDiscardsQueuedContent() async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let (collector, session) = collector([account: destination()], content: [.userPrompts, .toolContent])
            await collector.apply(account)
            await collector.waitForPreparation()
            let chat = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            #expect(chat.environment["OTEL_LOG_USER_PROMPTS"] == "1")
            #expect(chat.environment["OTEL_LOG_TOOL_CONTENT"] == "1")
            // Off is explicit, so responses do not follow prompts.
            #expect(chat.environment["OTEL_LOG_ASSISTANT_RESPONSES"] == "0")
            #expect(chat.environment["OTEL_LOG_TOOL_DETAILS"] == "0")
            let summary = try #require(await collector.piLaunch(mode: "summary", profile: "interactive", managedPi: false))
            #expect(summary.environment["OTEL_LOG_USER_PROMPTS"] == "1")
            #expect(summary.environment["OTEL_LOG_ASSISTANT_RESPONSES"] == "0")
            #expect(summary.environment["OTEL_LOG_TOOL_CONTENT"] == "0")
            #expect(await collector.isCurrentChatLaunch(secret: chat.secret))
            #expect(await collector.receive(.traces, authorization: "Bearer \(chat.secret)", body: Data("queued".utf8)) == 200)
            #expect(await collector.receive(.traces, authorization: "Bearer \(summary.secret)", body: Data("summary".utf8)) == 200)
            await collector.revoke(summary.secret)
            collector.setContent(.userPrompts, isOn: false)
            collector.setContent(.userPrompts, isOn: true)
            #expect(!(await collector.isCurrentChatLaunch(secret: chat.secret)))
            #expect(await collector.receive(.traces, authorization: "Bearer \(chat.secret)", body: Data("old launch".utf8)) == 200)
            let next = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            #expect(await collector.isCurrentChatLaunch(secret: next.secret))
            #expect(await collector.receive(.traces, authorization: "Bearer \(next.secret)", body: Data("new launch".utf8)) == 200)
            await collector.exportNow()
            #expect(sent(.traces).map(\.httpBody) == [Data("new launch".utf8)])
            await finish(session, collector)
        }

        @Test
        func dahliaServerLaunchNeverIncludesOptedInContent() async throws {
            let account = ProviderAccount.dahlia(connectionID: UUID())
            let (collector, session) = collector([account: destination(account: account)], content: Set(OTelContent.allCases))
            await collector.apply(account)
            await collector.waitForPreparation()
            for mode in ["chat", "summary"] {
                let launch = try #require(await collector.piLaunch(mode: mode, profile: "interactive", managedPi: false))
                #expect(OTelContent.allCases.allSatisfy { launch.environment[$0.environmentKey] == "0" })
                if mode == "chat" {
                    #expect(await collector.isCurrentChatLaunch(secret: launch.secret))
                }
            }
            await finish(session, collector)
        }

        @Test
        func revocationAfterTaskCreationRemovesThePrivatePacketBeforeResume() async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let current = Mutex<OTelCollector?>(nil)
            let delegate = OnTraceTaskCreated {
                current.withLock { $0 }?.setContent(.userPrompts, isOn: false)
            }
            let (collector, session) = collector([account: destination()], delegate: delegate)
            current.withLock { $0 = collector }
            defer { current.withLock { $0 = nil } }
            await collector.apply(account)
            await collector.waitForPreparation()
            let metadataOnly = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            collector.setContent(.userPrompts, isOn: true)
            let withContent = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            #expect(await collector.receive(.traces, authorization: "Bearer \(metadataOnly.secret)", body: Data("safe".utf8)) == 200)
            #expect(await collector.receive(.traces, authorization: "Bearer \(withContent.secret)", body: Data("private".utf8)) == 200)
            await collector.exportNow()
            #expect(sent(.traces).map(\.httpBody) == [Data("safe".utf8)])
            await finish(session, collector)
        }

        @Test
        func revocationDuringTokenRefreshPreventsResendingThePacket() async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let current = Mutex<OTelCollector?>(nil)
            let destination = destination { forceRefresh in
                if forceRefresh { current.withLock { $0 }?.setContent(.userPrompts, isOn: false) }
            }
            let (collector, session) = collector([account: destination], handler: { _ in .init(status: 401) }, content: [.userPrompts])
            current.withLock { $0 = collector }
            await collector.apply(account)
            await collector.waitForPreparation()
            let launch = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            #expect(await collector.receive(.traces, authorization: "Bearer \(launch.secret)", body: Data("trace".utf8)) == 200)
            await collector.exportNow()
            #expect(sent(.traces).map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer token-0"])
            current.withLock { $0 = nil }
            await finish(session, collector)
        }

        @Test
        func theReceiverAcceptsChunkedProtobufOverLoopback() async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let (collector, session) = collector([account: destination()])
            await collector.apply(account)
            await collector.waitForPreparation()
            let launch = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            let endpoint = try #require(launch.environment["OTEL_EXPORTER_OTLP_ENDPOINT"])
            func post(_ path: String, authorization: String?, type: String = "application/x-protobuf") async throws -> Int {
                var request = URLRequest(url: URL(string: endpoint + path)!)
                request.httpMethod = "POST"
                request.httpBodyStream = InputStream(data: Data("spans".utf8))
                request.setValue(type, forHTTPHeaderField: "Content-Type")
                request.setValue(authorization, forHTTPHeaderField: "Authorization")
                let (_, response) = try await URLSession(configuration: .ephemeral).data(for: request)
                return try #require(response as? HTTPURLResponse).statusCode
            }
            #expect(try await post("/v1/traces", authorization: nil) == 401)
            #expect(try await post("/v1/traces", authorization: "Bearer \(launch.secret)", type: "application/json") == 415)
            #expect(try await post("/v1/other", authorization: "Bearer \(launch.secret)") == 404)
            #expect(try await post("/v1/traces", authorization: "Bearer \(launch.secret)") == 200)
            await collector.exportNow()
            #expect(sent(.traces).first?.httpBody == Data("spans".utf8))
            await finish(session, collector)
        }

        @Test
        func switchingDestinationsDropsEverythingMadeForThePreviousOne() async throws {
            let first = ProviderAccount.databricks(connectionID: UUID())
            let second = ProviderAccount.dahlia(connectionID: UUID())
            let otherHost = "otel-other-\(UUID().uuidString.lowercased()).example"
            let (collector, session) = collector([first: destination(on: otherHost), second: destination()])
            await collector.apply(first)
            await collector.waitForPreparation()
            let old = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            #expect(await collector.receive(.logs, authorization: "Bearer \(old.secret)", body: Data("queued-for-first".utf8)) == 200)
            collector.recordLog("app line for first", level: .info, category: "App")
            await collector.apply(second)
            await collector.waitForPreparation()
            // A process started before the switch keeps its secret, but nothing it sends is forwarded.
            #expect(await collector.receive(.logs, authorization: "Bearer \(old.secret)", body: Data("late-from-first".utf8)) == 200)
            let new = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            #expect(await collector.receive(.logs, authorization: "Bearer \(new.secret)", body: Data("for-second".utf8)) == 200)
            await collector.exportNow()
            #expect(StorageStubURLProtocol.requests(host: otherHost).isEmpty)
            let bodies = sent(.logs).map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) }
            #expect(bodies == ["for-second"])
            await collector.apply(nil)
            #expect(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false) == nil)
            await finish(session, collector)
        }

        @Test(arguments: [false, true], [false, true])
        func anUnauthorizedExportRetriesOnceWithAFreshToken(oversized: Bool, announced: Bool) async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let tokens = TokenLog()
            let errorBody = oversized ? Data(repeating: 1, count: 64 * 1024 + 1) : Data()
            let (collector, session) = collector([account: destination(signals: [.traces]) { force in
                tokens.values.withLock { $0.append(force) }
            }]) { request in
                request.value(forHTTPHeaderField: "Authorization") == "Bearer token-1" ? .init() : .init(
                    status: 401, headers: announced ? ["Content-Length": String(errorBody.count)] : [:], body: errorBody
                )
            }
            await collector.apply(account)
            await collector.waitForPreparation()
            let launch = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            _ = await collector.receive(.traces, authorization: "Bearer \(launch.secret)", body: Data("spans".utf8))
            await collector.exportNow()
            #expect(sent(.traces).map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer token-0", "Bearer token-1"])
            #expect(tokens.values.withLock { $0 } == [false, true])
            let status = await collector.status.signals[.traces]
            #expect(status?.lastSuccess != nil)
            #expect(status?.lastFailure == nil)
            await finish(session, collector)
        }

        @Test
        func aRejectedExportIsDroppedAfterOneRetry() async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let (collector, session) = collector([account: destination()]) { _ in .init(status: 401, body: Data(repeating: 1, count: 64 * 1024 + 1)) }
            await collector.apply(account)
            await collector.waitForPreparation()
            let launch = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            _ = await collector.receive(.traces, authorization: "Bearer \(launch.secret)", body: Data("spans".utf8))
            await collector.exportNow()
            await collector.exportNow()
            #expect(sent(.traces).count == 2)
            let status = await collector.status.signals[.traces]
            #expect(status?.lastFailure != nil)
            #expect(status?.dropped == 1)
            await finish(session, collector)
        }

        @Test
        func theQueueIsBoundedAndSignalsTheDestinationRefusesAreDropped() async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let (collector, session) = collector([account: destination(signals: [.traces, .logs])])
            await collector.apply(account)
            await collector.waitForPreparation()
            let launch = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            let megabyte = Data(repeating: 1, count: 1024 * 1024)
            let oversized = megabyte + Data([1])
            #expect(await collector.receive(.traces, authorization: "Bearer \(launch.secret)", body: oversized) == 200)
            #expect(await collector.status.signals[.traces]?.dropped == 1)
            for _ in 0 ..< 5 {
                #expect(await collector.receive(.traces, authorization: "Bearer \(launch.secret)", body: megabyte) == 200)
            }
            #expect(await collector.receive(.metrics, authorization: "Bearer \(launch.secret)", body: Data("points".utf8)) == 200)
            #expect(await collector.status.signals[.traces]?.dropped == 2)
            await collector.exportNow()
            let sizes: [Int?] = sent(.traces).map { $0.httpBody?.count }
            let expectedSizes: [Int?] = Array(repeating: megabyte.count, count: 4)
            #expect(sizes == expectedSizes)
            #expect(sent(.metrics).isEmpty)
            await finish(session, collector)
        }

        @Test
        func theAppsLogsAndUsageAreSentOnlyWhileThereIsADestination() async throws {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let (collector, session) = collector([account: destination()])
            collector.recordLog("before the destination", level: .info, category: "App")
            collector.recordUsage(.aiChatPromptSubmitted)
            await collector.apply(account)
            await collector.waitForPreparation()
            collector.recordLog("Translation failed domain=X code=1", level: .error, category: "TranscriptTranslation")
            collector.recordUsage(.aiChatPromptSubmitted)
            collector.recordUsage(.summary(.failed(.generation), trigger: .manual))
            await collector.exportNow()
            let logs = try #require(sent(.logs).first?.httpBody)
            #expect(logs.contains(Data("Translation failed domain=X code=1".utf8)))
            #expect(!logs.contains(Data("before the destination".utf8)))
            #expect(logs.contains(Data("user.id".utf8)))
            let metrics = try #require(sent(.metrics).first?.httpBody)
            for text in ["dahlia.aichat.count", "promptSubmitted", "dahlia.summary.count", "failed", "generation", "dahlia.otel.dropped"] {
                #expect(metrics.contains(Data(text.utf8)), "\(text)")
            }
            await finish(session, collector)
        }

        @Test
        func aDestinationThatCannotBePreparedReportsItsError() async {
            let account = ProviderAccount.databricks(connectionID: UUID())
            let session = StorageStubURLProtocol.session(host: host) { _ in .init() }
            let collector = OTelCollector(session: session, prepare: { _ in throw OTelDestinationError.schemaNotConfigured })
            await collector.apply(account)
            await collector.waitForPreparation()
            let status = await collector.status
            #expect(status.error == OTelDestinationError.schemaNotConfigured.errorDescription)
            #expect(status.needsCatalogSchema)
            #expect(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false) == nil)
            await finish(session, collector)
        }

        @Test
        func piLaunchDropsInheritedOTelSettingsAndHidesTheSecretFromCommands() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiOTel-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let work = root.appending(path: "work")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let launch = PiLaunchSettings(variables: [
                .init(id: .v7(), name: "PATH", value: "/usr/bin:/bin"),
                .init(id: .v7(), name: "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT", value: "https://elsewhere.example/v1/traces"),
                .init(id: .v7(), name: "OTEL_EXPORTER_OTLP_LOGS_HEADERS", value: "authorization=user"),
                .init(id: .v7(), name: "OTEL_SDK_DISABLED", value: "true"),
                .init(id: .v7(), name: "TRACEPARENT", value: "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01"),
            ])
            func environment(_ extra: [String: String]) throws -> [String: String] {
                var options = PiRuntimeService.LaunchOptions(mode: .chat, cwd: work)
                options.environment = extra
                return try PiRuntimeService.launchEnvironment(
                    options, agentURL: root.appending(path: "agent"), executableURL: URL(fileURLWithPath: "/usr/bin/true"),
                    launch: launch, secret: { _ in nil }, autoReviewEntryURL: { throw PiRuntimeError.helperNotBundled }
                )
            }
            let collector = [
                "OTEL_EXPORTER_OTLP_ENDPOINT": "http://127.0.0.1:1234",
                "OTEL_EXPORTER_OTLP_HEADERS": "authorization=Bearer secret",
            ]
            let traced = try environment(collector)
            #expect(traced.filter { $0.key.hasPrefix("OTEL_") || $0.key.hasPrefix("TRACE") } == collector)
            let hidden = try JSONDecoder().decode([String].self, from: Data(#require(traced["DAHLIA_PI_SANDBOX_HIDDEN_ENV"]).utf8))
            #expect(hidden.contains("OTEL_EXPORTER_OTLP_HEADERS"))
            // Without a destination, the user's own settings stay as they were.
            let plain = try environment([:])
            #expect(plain["OTEL_EXPORTER_OTLP_TRACES_ENDPOINT"] == "https://elsewhere.example/v1/traces")
            #expect(plain["TRACEPARENT"] != nil)
        }

        @Test
        func threadToolsCarryOnlyAW3CTraceparent() {
            let valid = "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01"
            let generation = UUID()
            let context = PiChatService.traceparent([
                "traceparent": .string(valid), PiRuntimeService.traceGenerationKey: .string(generation.uuidString),
            ])
            #expect(context?.traceparent == valid)
            #expect(context?.generation == generation)
            #expect(PiChatService.traceparent(["traceparent": .string(valid)]) == nil)
            for value in ["", "00-xyz", valid + " ", "00-0AF7651916CD43DD8448EB211C80319C-B7AD6B7169203331-01"] {
                #expect(PiChatService.traceparent([
                    "traceparent": .string(value), PiRuntimeService.traceGenerationKey: .string(generation.uuidString),
                ]) == nil)
            }
            #expect(PiChatService.traceparent([:]) == nil)
        }
    }

    private final class OnTraceTaskCreated: NSObject, URLSessionTaskDelegate {
        private let action: @Sendable () -> Void

        init(_ action: @escaping @Sendable () -> Void) {
            self.action = action
        }

        func urlSession(_: URLSession, didCreateTask task: URLSessionTask) {
            if task.originalRequest?.url?.path == "/v1/traces" { action() }
        }
    }

    private final class TokenLog: Sendable {
        let values = Mutex<[Bool]>([])
    }

    private extension Data {
        var hex: String { map { String(format: "%02x", $0) }.joined() }

        func contains(_ other: Data) -> Bool { range(of: other) != nil }
    }
#endif

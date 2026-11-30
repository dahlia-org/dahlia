import Foundation
import Synchronization

/// The app's OTel collector: it receives the Pi processes' OTLP on a 127.0.0.1 port, adds the app's own logs and
/// metrics, and forwards everything to the selected provider account's destination. Off the main actor and
/// best-effort: callers never wait for delivery, memory is bounded, and a failed export is dropped, not retried.
actor OTelCollector {
    static let shared = OTelCollector()

    /// Everything queued for export, Pi's and the app's together.
    static let maximumQueuedBytes = 4 * 1024 * 1024
    /// One request concatenates queued messages of a signal up to this size.
    static let maximumRequestBytes = 1024 * 1024

    struct SignalStatus: Equatable, Sendable {
        var lastSuccess: Date?
        var lastFailure: String?
        var dropped = 0
    }

    struct Status: Equatable, Sendable {
        var account: ProviderAccount?
        var isPreparing = false
        var error: String?
        /// The Databricks account has no catalog and schema yet, which Settings offers to choose.
        var needsCatalogSchema = false
        var summary: String?
        var signals: [OTLPSignal: SignalStatus] = [:]
    }

    /// Environment for one Pi process; `secret` authorizes its requests until `revoke`.
    struct PiLaunch: Equatable, Sendable {
        let environment: [String: String]
        let secret: String
        let generation: UUID
    }

    /// The app's logs and counters, recorded synchronously from any thread and drained by the export loop.
    private struct AppSignals {
        var isEnabled = false
        var logs: [OTLPProtobuf.LogRecord] = []
        var logBytes = 0
        var counters: [CounterKey: Int64] = [:]
        var droppedLogs = 0
    }

    private struct CounterKey: Hashable {
        let name: String
        let unit: String
        let attributes: [String: String]
    }

    /// Turning a switch off discards its grant. Turning it back on cannot revive an older process or export.
    private typealias ContentGrants = [OTelContent: UUID]

    private struct Packet {
        let signal: OTLPSignal
        let data: Data
        let grants: ContentGrants
    }

    private nonisolated let appSignals = Mutex(AppSignals())
    private nonisolated let contentGrants: Mutex<ContentGrants>
    private let session: URLSession
    private let prepare: @Sendable (ProviderAccount) async throws -> OTLPDestination?
    private let exportInterval: Duration
    private let metricsInterval: Duration
    private let launchID = UUID().uuidString.lowercased()

    private var destination: OTLPDestination?
    private var generation = 0
    private var traceGeneration = UUID()
    /// The generation and the trace content each Pi process was launched with, by its secret.
    private var secrets: [String: (generation: Int, grants: ContentGrants)] = [:]
    private var queue: [Packet] = []
    private var queuedBytes = 0
    private var receiver: OTLPReceiver?
    private var loop: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    private var metricsStart: UInt64 = 0
    private var lastMetrics = ContinuousClock.now
    private(set) var status = Status()

    init(
        session: URLSession = URLSession(configuration: .ephemeral),
        prepare: @escaping @Sendable (ProviderAccount) async throws -> OTLPDestination? = { try await $0.otlpDestination() },
        content: Set<OTelContent> = OTelContent.current(),
        exportInterval: Duration = .seconds(5),
        metricsInterval: Duration = .seconds(60)
    ) {
        self.session = session
        self.prepare = prepare
        contentGrants = Mutex(Dictionary(uniqueKeysWithValues: content.map { ($0, UUID()) }))
        self.exportInterval = exportInterval
        self.metricsInterval = metricsInterval
    }

    nonisolated func setContent(_ item: OTelContent, isOn: Bool) {
        contentGrants.withLock { grants in
            if isOn {
                if grants[item] == nil { grants[item] = UUID() }
            } else {
                grants[item] = nil
            }
        }
    }

    private static func permits(_ issued: ContentGrants, in current: ContentGrants) -> Bool {
        issued.allSatisfy { current[$0.key] == $0.value }
    }

    // MARK: Destination

    /// Switches to `account`, or stops with nil. Whatever was queued or being sent for the previous destination is
    /// dropped, and Pi processes started before stay unauthorized: nothing made for one destination reaches another.
    func apply(_ account: ProviderAccount?) {
        preparation?.cancel()
        preparation = nil
        generation += 1
        traceGeneration = UUID()
        let current = generation
        destination = nil
        queue.removeAll()
        queuedBytes = 0
        loop?.cancel()
        loop = nil
        appSignals.withLock { $0 = AppSignals() }
        status = Status(account: account, isPreparing: account != nil)
        guard let account else {
            receiver?.stop()
            receiver = nil
            return
        }
        preparation = Task { [weak self] in
            guard let self else { return }
            await prepareDestination(account, generation: current)
        }
    }

    /// Tests and explicit readiness consumers can join the collector-owned preparation without owning its lifetime.
    func waitForPreparation() async {
        await preparation?.value
    }

    private func prepareDestination(_ account: ProviderAccount, generation current: Int) async {
        do {
            let prepared = try await prepare(account)
            try Task.checkCancellation()
            guard current == generation else { return }
            guard let prepared else { throw OTelDestinationError.notSignedIn }
            if receiver == nil {
                let started = try await OTLPReceiver { [weak self] signal, authorization, body in
                    await self?.receive(signal, authorization: authorization, body: body) ?? 503
                }
                guard current == generation, !Task.isCancelled else {
                    started.stop()
                    return
                }
                receiver = started
            }
            try Task.checkCancellation()
            guard current == generation else { return }
            destination = prepared
            status.isPreparing = false
            status.summary = prepared.summary
            metricsStart = Self.now()
            lastMetrics = .now
            appSignals.withLock { $0.isEnabled = true }
            loop = Task { [weak self, exportInterval] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: exportInterval)
                    await self?.export(generation: current)
                }
            }
        } catch is CancellationError {
            guard current == generation else { return }
            status.isPreparing = false
            status.error = CancellationError().localizedDescription
        } catch {
            guard current == generation else { return }
            status.isPreparing = false
            status.error = error.localizedDescription
            status.needsCatalogSchema = error as? OTelDestinationError == .schemaNotConfigured
        }
    }

    /// The `pi-otel-exporter` environment for a Pi process, or nil while there is no destination. `managedPi` tells
    /// Dahlia's installation from the `pi` found on PATH, without sending the path, which names the user's home.
    func piLaunch(mode: String, profile: String, managedPi: Bool) -> PiLaunch? {
        guard let destination, let port = receiver?.port else { return nil }
        let secret = (0 ..< 4).map { _ in String(UInt64.random(in: .min ... .max), radix: 16) }.joined()
        var grants = grants(for: destination)
        if mode == "summary" {
            grants[.toolDetails] = nil
            grants[.toolContent] = nil
        }
        secrets[secret] = (generation, grants)
        let resource = [
            "dahlia.pi.mode": mode, "dahlia.pi.profile": profile, "agent.harness.source": managedPi ? "managed" : "path",
        ].merging(destination.resource) { $1 }
        // Every switch is explicit: an unset OTEL_LOG_ASSISTANT_RESPONSES would follow OTEL_LOG_USER_PROMPTS.
        let contentEnvironment = Dictionary(uniqueKeysWithValues: OTelContent.allCases.map {
            ($0.environmentKey, grants[$0] != nil ? "1" : "0")
        })
        return PiLaunch(environment: contentEnvironment.merging([
            "OTEL_EXPORTER_OTLP_ENDPOINT": "http://127.0.0.1:\(port)",
            "OTEL_EXPORTER_OTLP_PROTOCOL": "http/protobuf",
            "OTEL_EXPORTER_OTLP_HEADERS": "authorization=Bearer \(secret)",
            "OTEL_SERVICE_NAME": "dahlia-desktop-pi",
            "OTEL_RESOURCE_ATTRIBUTES": resource.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","),
        ]) { $1 }, secret: secret, generation: traceGeneration)
    }

    func isCurrentTraceGeneration(_ candidate: UUID) -> Bool {
        destination != nil && candidate == traceGeneration
    }

    /// Idle chat processes use a fresh launch when the destination or any content switch changed.
    func isCurrentChatLaunch(secret: String?) -> Bool {
        guard let secret else { return destination == nil }
        guard let destination, let issued = secrets[secret], issued.generation == generation else { return false }
        return issued.grants == grants(for: destination)
    }

    private func grants(for destination: OTLPDestination) -> ContentGrants {
        // The Dahlia Server receiver forwards unchanged to its operator's upstream and accepts metadata only.
        guard destination.account.databricksConnectionID != nil else { return [:] }
        return contentGrants.withLock { $0 }
    }

    func revoke(_ secret: String) {
        secrets[secret] = nil
    }

    // MARK: Receiving

    /// One Pi request. A request of an earlier destination, or one that does not fit, is answered 200 and dropped:
    /// an error would make the exporter keep it to retry.
    func receive(_ signal: OTLPSignal, authorization: String?, body: Data) -> Int {
        guard let secret = authorization?.split(separator: " ", maxSplits: 1).last.map(String.init),
              authorization?.lowercased().hasPrefix("bearer ") == true,
              let issued = secrets[secret] else { return 401 }
        // A process launched with content the user has since turned off sends nothing more, so turning it off acts at once.
        guard issued.generation == generation, Self.permits(issued.grants, in: contentGrants.withLock { $0 }),
              destination?.endpoints[signal] != nil else { return 200 }
        enqueue(signal, body, grants: issued.grants)
        return 200
    }

    private func enqueue(_ signal: OTLPSignal, _ data: Data, grants: ContentGrants = [:]) {
        guard !data.isEmpty else { return }
        guard data.count <= Self.maximumRequestBytes, queuedBytes + data.count <= Self.maximumQueuedBytes else {
            status.signals[signal, default: .init()].dropped += 1
            return
        }
        queue.append(Packet(signal: signal, data: data, grants: grants))
        queuedBytes += data.count
    }

    // MARK: The app's own signals

    /// One line of the app log, as written to `Dahlia.log`. Synchronous and bounded; a no-op without a destination.
    nonisolated func recordLog(_ message: String, level: AppLogger.Level, category: String) {
        appSignals.withLock { signals in
            guard signals.isEnabled else { return }
            guard signals.logBytes + message.utf8.count <= Self.maximumRequestBytes else {
                signals.droppedLogs += 1
                return
            }
            let severity = switch level {
            case .info: (9, "INFO")
            case .notice: (10, "INFO2")
            case .error: (17, "ERROR")
            }
            signals.logs.append(.init(
                timeUnixNano: Self.now(), severityNumber: severity.0, severityText: severity.1, body: message,
                attributes: ["category": category]
            ))
            signals.logBytes += message.utf8.count
        }
    }

    /// Counts a usage event as `dahlia.<component>.count` with its allowlisted parameters and `outcome`.
    nonisolated func recordUsage(_ event: UsageTelemetryEvent) {
        let parts = event.signalName.split(separator: ".")
        guard parts.count == 3 else { return }
        let component = parts[1].lowercased()
        var attributes = event.parameters
        attributes["outcome"] = String(parts[2])
        appSignals.withLock { signals in
            guard signals.isEnabled else { return }
            signals.counters[CounterKey(name: "dahlia.\(component).count", unit: "1", attributes: attributes), default: 0] += 1
            if let minutes = event.floatValue {
                signals.counters[CounterKey(name: "dahlia.\(component).duration", unit: "min", attributes: attributes), default: 0] +=
                    Int64(minutes)
            }
        }
    }

    // MARK: Export

    /// Exports what is queued now instead of at the next interval; tests decide when it runs.
    func exportNow() async {
        await export(generation: generation)
    }

    private func export(generation current: Int) async {
        guard current == generation, let destination else { return }
        let resource = [
            "service.name": "dahlia-desktop",
            "service.version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            "service.instance.id": launchID,
            "os.version": ProcessInfo.processInfo.operatingSystemVersionString,
        ].merging(destination.resource) { $1 }
        let (logs, dropped) = appSignals.withLock { signals in
            defer {
                signals.logs = []
                signals.logBytes = 0
                signals.droppedLogs = 0
            }
            return (signals.logs, signals.droppedLogs)
        }
        status.signals[.logs, default: .init()].dropped += dropped
        if !logs.isEmpty { enqueue(.logs, OTLPProtobuf.logs(logs, resource: resource)) }
        if ContinuousClock.now - lastMetrics >= metricsInterval {
            lastMetrics = .now
            var counters = appSignals.withLock { $0.counters }
            for signal in OTLPSignal.allCases {
                counters[CounterKey(name: "dahlia.otel.dropped", unit: "1", attributes: ["signal": signal.rawValue])] =
                    Int64(status.signals[signal]?.dropped ?? 0)
            }
            let points = counters.map { OTLPProtobuf.SumPoint(name: $0.key.name, unit: $0.key.unit, attributes: $0.key.attributes, value: $0.value) }
                .sorted { ($0.name, $0.attributes.description) < ($1.name, $1.attributes.description) }
            enqueue(.metrics, OTLPProtobuf.sums(points, start: metricsStart, time: Self.now(), resource: resource))
        }
        let pending = queue
        queue.removeAll()
        queuedBytes = 0
        for signal in OTLPSignal.allCases {
            var batch: [Packet] = []
            var bytes = 0
            for item in pending where item.signal == signal {
                if !batch.isEmpty, bytes + item.data.count > Self.maximumRequestBytes {
                    await send(signal, batch, to: destination, generation: current)
                    batch.removeAll()
                    bytes = 0
                }
                batch.append(item)
                bytes += item.data.count
            }
            if !batch.isEmpty { await send(signal, batch, to: destination, generation: current) }
        }
    }

    private func send(_ signal: OTLPSignal, _ batch: [Packet], to destination: OTLPDestination, generation current: Int) async {
        guard current == generation, let endpoint = destination.endpoints[signal] else { return }
        var failure: String?
        do {
            for attempt in 0 ... 1 {
                var request = URLRequest(url: endpoint.url, timeoutInterval: 30)
                request.httpMethod = "POST"
                request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
                for (name, value) in endpoint.headers {
                    request.setValue(value, forHTTPHeaderField: name)
                }
                try await request.setValue("Bearer \(destination.accessToken(attempt == 1))", forHTTPHeaderField: "Authorization")
                guard current == generation, let (data, response) = try await responseData(for: request, batch: batch) else { return }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 401, attempt == 0 { continue }
                failure = switch code {
                case 200 ... 299: try OTLPExportResponse.hasRejectedRecords(data) ? L10n.tracingPartiallyRejected : nil
                case 403: L10n.tracingPermissionDenied
                // The Dahlia Server has a receiver only for the signals it forwards somewhere.
                case 404: L10n.tracingSignalNotAccepted
                default: L10n.tracingRequestFailed(code)
                }
                break
            }
        } catch is CancellationError {
            return
        } catch {
            failure = error.localizedDescription
        }
        guard current == generation else { return }
        if let failure {
            status.signals[signal, default: .init()].lastFailure = failure
            status.signals[signal, default: .init()].dropped += 1
        } else {
            status.signals[signal, default: .init()].lastSuccess = .now
            status.signals[signal, default: .init()].lastFailure = nil
        }
    }

    private func responseData(for request: URLRequest, batch: [Packet]) async throws -> (Data, URLResponse)? {
        let active = Mutex<URLSessionDataTask?>(nil)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { completion in
                var request = request
                var eligible = batch
                let reader = OTLPResponseReader(completion)
                while !Task.isCancelled {
                    let grants = contentGrants.withLock { $0 }
                    eligible.removeAll { !Self.permits($0.grants, in: grants) }
                    guard !eligible.isEmpty else {
                        completion.resume(returning: nil)
                        return
                    }
                    request.httpBody = eligible.reduce(into: Data()) { $0.append($1.data) }
                    let task = session.dataTask(with: request)
                    // The off switch and resume are ordered by the same lock. Task creation, body assembly and response
                    // handling stay outside it. Each retry of the loop removes at least one revoked grant.
                    let submitted = contentGrants.withLock { grants in
                        guard eligible.allSatisfy({ Self.permits($0.grants, in: grants) }) else { return false }
                        return active.withLock { active in
                            guard !Task.isCancelled else { return false }
                            task.delegate = reader
                            active = task
                            task.resume()
                            return true
                        }
                    }
                    if submitted { return }
                    task.cancel()
                }
                completion.resume(throwing: CancellationError())
            }
        } onCancel: {
            active.withLock { $0 }?.cancel()
        }
    }

    private nonisolated static func now() -> UInt64 {
        UInt64(Date.now.timeIntervalSince1970 * 1_000_000_000)
    }
}

/// Reads the same bounded OTLP reply as a byte stream while letting the collector authorize a suspended task at resume.
private final class OTLPResponseReader: NSObject, URLSessionDataDelegate {
    private static let maximumBytes = 64 * 1024
    private typealias Completion = CheckedContinuation<(Data, URLResponse)?, Error>

    private struct State {
        var completion: Completion?
        var data = Data()
    }

    private let state: Mutex<State>

    fileprivate init(_ completion: CheckedContinuation<(Data, URLResponse)?, Error>) {
        state = Mutex(State(completion: completion))
    }

    func urlSession(
        _: URLSession,
        dataTask _: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        // Error bodies are irrelevant to HTTP recovery and may be arbitrarily large or unreadable.
        guard let code = (response as? HTTPURLResponse)?.statusCode, (200 ..< 300).contains(code) else {
            finish(.success((Data(), response)))
            completionHandler(.cancel)
            return
        }
        guard response.expectedContentLength <= Self.maximumBytes else {
            finish(.failure(URLError(.dataLengthExceedsMaximum)))
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let overflow = state.withLock { state in
            guard state.completion != nil else { return false }
            guard data.count <= Self.maximumBytes - state.data.count else { return true }
            state.data.append(data)
            return false
        }
        if overflow {
            finish(.failure(URLError(.dataLengthExceedsMaximum)))
            dataTask.cancel()
        }
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        } else if let response = task.response {
            finish(.success((state.withLock { $0.data }, response)))
        } else {
            finish(.failure(URLError(.badServerResponse)))
        }
    }

    private func finish(_ result: Result<(Data, URLResponse)?, Error>) {
        let completion = state.withLock { state in
            defer { state.completion = nil }
            return state.completion
        }
        completion?.resume(with: result)
    }
}

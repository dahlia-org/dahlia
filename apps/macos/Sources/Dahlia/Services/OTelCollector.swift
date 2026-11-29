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

    private nonisolated let appSignals = Mutex(AppSignals())
    private let session: URLSession
    private let prepare: @Sendable (ProviderAccount) async throws -> OTLPDestination?
    private let exportInterval: Duration
    private let metricsInterval: Duration
    private let launchID = UUID().uuidString.lowercased()

    private var destination: OTLPDestination?
    private var generation = 0
    private var traceGeneration = UUID()
    private var secrets: [String: Int] = [:]
    private var queue: [(signal: OTLPSignal, data: Data)] = []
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
        exportInterval: Duration = .seconds(5),
        metricsInterval: Duration = .seconds(60)
    ) {
        self.session = session
        self.prepare = prepare
        self.exportInterval = exportInterval
        self.metricsInterval = metricsInterval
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

    /// The `pi-otel-exporter` environment for a Pi process, or nil while there is no destination.
    func piLaunch(mode: String, profile: String) -> PiLaunch? {
        guard let destination, let port = receiver?.port else { return nil }
        let secret = (0 ..< 4).map { _ in String(UInt64.random(in: .min ... .max), radix: 16) }.joined()
        secrets[secret] = generation
        let resource = ["dahlia.pi.mode": mode, "dahlia.pi.profile": profile].merging(destination.resource) { $1 }
        return PiLaunch(environment: [
            "OTEL_EXPORTER_OTLP_ENDPOINT": "http://127.0.0.1:\(port)",
            "OTEL_EXPORTER_OTLP_PROTOCOL": "http/protobuf",
            "OTEL_EXPORTER_OTLP_HEADERS": "authorization=Bearer \(secret)",
            "OTEL_SERVICE_NAME": "dahlia-desktop-pi",
            "OTEL_RESOURCE_ATTRIBUTES": resource.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","),
        ], secret: secret, generation: traceGeneration)
    }

    func isCurrentTraceGeneration(_ candidate: UUID) -> Bool {
        destination != nil && candidate == traceGeneration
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
        guard issued == generation, destination?.endpoints[signal] != nil else { return 200 }
        enqueue(signal, body)
        return 200
    }

    private func enqueue(_ signal: OTLPSignal, _ data: Data) {
        guard !data.isEmpty else { return }
        guard queuedBytes + data.count <= Self.maximumQueuedBytes else {
            status.signals[signal, default: .init()].dropped += 1
            return
        }
        queue.append((signal, data))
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
            var batch = Data()
            for item in pending where item.signal == signal {
                if !batch.isEmpty, batch.count + item.data.count > Self.maximumRequestBytes {
                    await send(signal, batch, to: destination, generation: current)
                    batch = Data()
                }
                batch.append(item.data)
            }
            if !batch.isEmpty { await send(signal, batch, to: destination, generation: current) }
        }
    }

    private func send(_ signal: OTLPSignal, _ body: Data, to destination: OTLPDestination, generation current: Int) async {
        guard current == generation, let endpoint = destination.endpoints[signal] else { return }
        var failure: String?
        do {
            for attempt in 0 ... 1 {
                var request = URLRequest(url: endpoint.url, timeoutInterval: 30)
                request.httpMethod = "POST"
                request.httpBody = body
                request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
                for (name, value) in endpoint.headers {
                    request.setValue(value, forHTTPHeaderField: name)
                }
                try await request.setValue("Bearer \(destination.accessToken(attempt == 1))", forHTTPHeaderField: "Authorization")
                let (data, response) = try await responseData(for: request)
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

    private func responseData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let maximumBytes = 64 * 1024
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        // Error bodies are irrelevant to HTTP recovery and may be arbitrarily large or unreadable.
        guard let code = (response as? HTTPURLResponse)?.statusCode, (200 ..< 300).contains(code) else { return (Data(), response) }
        guard response.expectedContentLength <= maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return (data, response)
    }

    private nonisolated static func now() -> UInt64 {
        UInt64(Date.now.timeIntervalSince1970 * 1_000_000_000)
    }
}

import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaUI
import Darwin
import Dispatch
import Foundation
import Synchronization

/// Socket readiness and DispatchIO keep both admitted clients off blocking threads.
/// A cancelled resolver retains its admission slot until it finishes.
final class DahliaImageBrokerServer: Sendable {
    typealias Resolver = @Sendable (DahliaImageBrokerProtocol.Request) async throws -> Data
    private enum Phase { case reading, resolving, writing, closed }
    private struct Client {
        let descriptor: Int32
        let channel: DispatchIO
        var input = Data()
        var phase = Phase.reading
        var resolution: Task<Void, Never>?
        var deadline: (id: UUID, task: Task<Void, Never>)?
    }

    private struct State {
        var listener: Int32?
        var listenerSource: (any DispatchSourceRead)?
        var socketURL: URL?
        var clients: [UUID: Client] = [:]
    }

    private let state = Mutex(State())
    private let ioQueue = DispatchQueue(label: "app.dahlia.image-broker")
    private let helperURL: URL
    private let imageDeadline: DispatchTimeInterval
    private let resolver: Resolver

    init(
        helperURL: URL = DahliaMCPBundle.expectedExecutableURL(),
        imageDeadline: DispatchTimeInterval = .seconds(30),
        resolver: @escaping Resolver
    ) {
        self.helperURL = helperURL.resolvingSymlinksInPath()
        self.imageDeadline = imageDeadline
        self.resolver = resolver
    }

    convenience init(
        dbQueue: any WriteDatabase,
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider(),
        helperURL: URL = DahliaMCPBundle.expectedExecutableURL()
    ) {
        self.init(helperURL: helperURL) { request in
            if let text = request.text {
                return try await TextContentAccess.resolve(text, workspaceId: request.workspaceId, dbQueue: dbQueue, contentProvider: contentProvider)
            }
            guard let screenshotId = request.screenshotId else { throw ScreenshotContentError.deleted }
            let matches = try await ScreenshotReadStore(database: dbQueue).contains(
                id: screenshotId, meetingID: request.meetingId, workspaceID: request.workspaceId
            )
            guard matches else { throw ScreenshotContentError.deleted }
            return try await contentProvider.content(id: screenshotId, dbQueue: dbQueue).data
        }
    }

    func start(socketURL: URL = DahliaImageBrokerProtocol.socketURL()) throws {
        guard state.withLock({ $0.listener == nil }) else { return }
        try FileManager.default.createDirectory(
            at: socketURL.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.removeItem(at: socketURL)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        do {
            var address = try DahliaTokenBrokerProtocol.unixAddress(path: socketURL.path)
            let bound = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(descriptor, $0, DahliaTokenBrokerProtocol.unixAddressLength(path: socketURL.path))
                }
            }
            guard bound == 0, Darwin.listen(descriptor, 4) == 0, chmod(socketURL.path, 0o600) == 0,
                  fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { throw POSIXError(.EIO) }
        } catch {
            Darwin.close(descriptor)
            throw error
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: ioQueue)
        source.setEventHandler { [weak self] in self?.acceptAvailableClients(descriptor) }
        source.setCancelHandler { Darwin.close(descriptor) }
        state.withLock {
            $0.listener = descriptor
            $0.listenerSource = source
            $0.socketURL = socketURL
        }
        source.activate()
    }

    func stop() {
        let (clients, socketURL) = state.withLock { value in
            value.listenerSource?.cancel()
            value.listenerSource = nil
            value.listener = nil
            let socketURL = value.socketURL
            value.socketURL = nil
            return (Array(value.clients.keys), socketURL)
        }
        for id in clients {
            closeClient(id)
        }
        if let socketURL { try? FileManager.default.removeItem(at: socketURL) }
    }

    func stopAndWait() async {
        stop()
        let tasks = state.withLock { $0.clients.values.compactMap(\.resolution) }
        for task in tasks {
            await task.value
        }
    }

    private func acceptAvailableClients(_ listener: Int32) {
        // Yield the queue even when other processes keep connecting.
        for _ in 0 ..< 16 {
            guard state.withLock({ $0.listener == listener }) else { return }
            let descriptor = Darwin.accept(listener, nil, nil)
            guard descriptor >= 0 else { return }
            guard isTrusted(descriptor) else { Darwin.close(descriptor)
                continue
            }
            let channel = DispatchIO(type: .stream, fileDescriptor: descriptor, queue: ioQueue) { _ in
                Darwin.close(descriptor)
            }
            channel.setLimit(lowWater: 1)
            let id = UUID()
            let admitted = state.withLock { value in
                guard value.listener == listener, value.clients.count < 2 else { return false }
                value.clients[id] = Client(descriptor: descriptor, channel: channel)
                return true
            }
            guard admitted else { channel.close(flags: .stop)
                continue
            }
            setDeadline(.seconds(2), for: id)
            readByte(from: id)
        }
    }

    private func isTrusted(_ descriptor: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(descriptor, &uid, &gid) == 0, uid == getuid(),
              Self.peerExecutableURL(descriptor: descriptor)?.resolvingSymlinksInPath() == helperURL else { return false }
        return (try? DahliaImageBrokerProtocol.configure(descriptor, timeout: 2)) != nil
    }

    private static func peerExecutableURL(descriptor: Int32) -> URL? {
        var peerPID: pid_t = 0
        var peerPIDLength = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &peerPID, &peerPIDLength) == 0 else { return nil }
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        let pathLength = proc_pidpath(peerPID, &path, UInt32(path.count))
        guard pathLength > 0 else { return nil }
        return URL(filePath: String(
            decoding: path.prefix(Int(pathLength)).map { UInt8(bitPattern: $0) },
            as: UTF8.self
        ))
    }

    private func readByte(from id: UUID) {
        guard let channel = state.withLock({ $0.clients[id]?.channel }) else { return }
        // Read one bounded request line without leaving a read operation pending while writing its response.
        channel.read(offset: 0, length: 1, queue: ioQueue) { [weak self] done, bytes, error in
            guard done, let self else { return }
            guard error == 0, let bytes, let byte = bytes.first else { closeClient(id)
                return
            }
            if byte == 0x0A {
                beginResolution(id)
            } else {
                let acceptsMore = state.withLock { value in
                    guard var client = value.clients[id], client.phase == .reading, client.input.count < 64 * 1024 - 1 else { return false }
                    client.input.append(byte)
                    value.clients[id] = client
                    return true
                }
                if acceptsMore { readByte(from: id) } else { closeClient(id) }
            }
        }
    }

    private func beginResolution(_ id: UUID) {
        let input = state.withLock { $0.clients[id]?.input }
        guard let input else { return }
        do {
            let request = try JSONDecoder().decode(DahliaImageBrokerProtocol.Request.self, from: input)
            let started = state.withLock { value in
                guard var client = value.clients[id], client.phase == .reading else { return false }
                client.phase = .resolving
                client.input = Data()
                client.resolution = Task { [weak self, resolver] in
                    let result: Result<Data, any Error>
                    do { result = try await .success(resolver(request)) } catch { result = .failure(error) }
                    self?.didResolve(result, for: id)
                }
                value.clients[id] = client
                return true
            }
            guard started else { return }
            // Text hydration already has per-page deadlines; never truncate a healthy full transcript by elapsed time.
            let interval: DispatchTimeInterval = request.text?.operation == .touch
                ? .seconds(2) : request.text == nil ? imageDeadline : .never
            setDeadline(interval, for: id, phase: .resolving)
        } catch { send(.failure(error), to: id) }
    }

    private func didResolve(_ result: Result<Data, any Error>, for id: UUID) {
        let canSend = state.withLock { value in
            guard var client = value.clients[id] else { return false }
            client.resolution = nil
            value.clients[id] = client.phase == .closed ? nil : client
            return client.phase == .resolving
        }
        if canSend { send(result, to: id) }
    }

    private func send(_ result: Result<Data, any Error>, to id: UUID) {
        let channel = state.withLock { value -> DispatchIO? in
            guard var client = value.clients[id], client.phase == .reading || client.phase == .resolving else { return nil }
            client.phase = .writing
            value.clients[id] = client
            return client.channel
        }
        guard let channel else { return }
        setDeadline(.seconds(2), for: id, phase: .writing)
        guard let data = try? responseBytes(result) else { closeClient(id)
            return
        }
        let packet = data.withUnsafeBytes { DispatchData(bytes: $0) }
        channel.write(offset: 0, data: packet, queue: ioQueue) { [weak self] done, _, error in
            if done || error != 0 { self?.closeClient(id) }
        }
    }

    private func responseBytes(_ result: Result<Data, any Error>) throws -> Data {
        var bytes = Data()
        let response: DahliaImageBrokerProtocol.Response
        do {
            let data = try result.get()
            guard (1 ... 64 * 1024 * 1024).contains(data.count) else { throw ScreenshotContentError.integrityFailure }
            response = .init(byteCount: data.count)
            bytes = data
        } catch {
            let code: String = switch error {
            case let error as TextContentError: error.rawValue
            case let error as URLError where error.code == .notConnectedToInternet: TextContentError.offline.rawValue
            default: "image_unavailable"
            }
            response = .init(byteCount: 0, error: code)
        }
        var packet = try JSONEncoder().encode(response)
        packet.append(0x0A)
        packet.append(bytes)
        return packet
    }

    private func setDeadline(_ interval: DispatchTimeInterval, for id: UUID, phase: Phase = .reading) {
        let duration: Duration? = switch interval {
        case let .seconds(value): .seconds(value)
        case let .milliseconds(value): .milliseconds(value)
        case let .microseconds(value): .microseconds(value)
        case let .nanoseconds(value): .nanoseconds(value)
        case .never: nil
        @unknown default: .seconds(30)
        }
        state.withLock { value in
            guard var client = value.clients[id], client.phase == phase else { return }
            client.deadline?.task.cancel()
            client.deadline = nil
            if let duration {
                let token = UUID()
                client.deadline = (token, Task { [weak self] in
                    do { try await Task.sleep(for: duration) } catch { return }
                    self?.deadlineExpired(token, for: id)
                })
            }
            value.clients[id] = client
        }
    }

    private func deadlineExpired(_ token: UUID, for id: UUID) {
        let phase = state.withLock { value -> Phase? in
            guard let client = value.clients[id], client.deadline?.id == token else { return nil }
            client.resolution?.cancel()
            return client.phase
        }
        if phase == .resolving {
            send(.failure(ScreenshotContentError.unavailable), to: id)
        } else if phase != nil { closeClient(id) }
    }

    private func closeClient(_ id: UUID) {
        let connection = state.withLock { value -> (Int32, DispatchIO)? in
            guard var client = value.clients[id], client.phase != .closed else { return nil }
            client.phase = .closed
            client.deadline?.task.cancel()
            client.deadline = nil
            client.resolution?.cancel()
            value.clients[id] = client.resolution == nil ? nil : client
            return (client.descriptor, client.channel)
        }
        guard let (descriptor, channel) = connection else { return }
        Darwin.shutdown(descriptor, SHUT_RDWR)
        channel.close(flags: .stop)
    }

    deinit { stop() }
}

import Foundation
import Network

/// Node only sees a private Unix socket. Only Dahlia can bind TCP, on IPv4 loopback.
actor AgentViewProxy {
    private let listener: NWListener
    private let socket: String
    private var connections: [UUID: (NWConnection, NWConnection)] = [:]
    private let queue = DispatchQueue(label: "Dahlia.ViewProxy")

    init(socket: String) throws {
        self.socket = socket
        let tcp = NWParameters.tcp
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AgentViews.invalid }
        defer { Darwin.close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var length = socklen_t(address.sin_len)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0
            }
        }
        guard bound, let port = NWEndpoint.Port(rawValue: UInt16(bigEndian: address.sin_port)) else { throw AgentViews.invalid }
        tcp.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        tcp.requiredInterfaceType = .loopback
        listener = try NWListener(using: tcp)
    }

    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] client in
            Task { await self?.accept(client) }
        }
        listener.start(queue: queue)
        for _ in 0 ..< 200 {
            switch listener.state {
            case .ready:
                if let port = listener.port, port.rawValue != 0 { return port.rawValue }
            case let .failed(error), let .waiting(error): throw error
            case .cancelled: throw CancellationError()
            default: break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw URLError(.timedOut)
    }

    private func accept(_ client: NWConnection) {
        guard connections.count < 32, case .ready = listener.state else { client.cancel()
            return
        }
        let id = UUID()
        let server = NWConnection(to: .unix(path: socket), using: .tcp)
        connections[id] = (client, server)
        for (input, output) in [(client, server), (server, client)] {
            input.stateUpdateHandler = { [weak self] state in
                switch state {
                case .waiting, .failed, .cancelled: Task { await self?.close(id) }
                default: break
                }
            }
            input.start(queue: queue)
            forward(id, input, output)
        }
    }

    private func forward(_ id: UUID, _ input: NWConnection, _ output: NWConnection) {
        guard connections[id] != nil else { return }
        input.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, end, error in
            guard let data, error == nil else {
                Task { await self?.close(id) }
                return
            }
            output.send(content: data, completion: .contentProcessed { [weak self] error in
                Task {
                    if end || error != nil { await self?.close(id) } else { await self?.forward(id, input, output) }
                }
            })
        }
    }

    private func close(_ id: UUID) {
        guard let pair = connections.removeValue(forKey: id) else { return }
        pair.0.cancel()
        pair.1.cancel()
    }

    func stop() {
        listener.cancel()
        for id in connections.keys {
            close(id)
        }
    }
}

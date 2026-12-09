import DahliaProviderAccounts
import DahliaUI
import Foundation
import Network
import Synchronization

/// OTLP/HTTP on 127.0.0.1 for the Pi processes the app starts: `POST /v1/{traces,logs,metrics}` with
/// `application/x-protobuf` bodies, read with `Content-Length` or chunked encoding. Every response closes the
/// connection. The handler decides the status; it runs off the listener's queue and never on the main actor.
final class OTLPReceiver: Sendable {
    typealias Handler = @Sendable (_ signal: OTLPSignal, _ authorization: String?, _ body: Data) async -> Int

    static let maximumBodyBytes = 4 * 1024 * 1024
    /// Includes HTTP headers and chunk framing, before authentication or decoding.
    static let maximumRequestBytes = maximumBodyBytes + 64 * 1024
    private static let maximumHeaderBytes = 16 * 1024

    let port: UInt16
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.dahlia.otel-receiver")

    init(handler: @escaping Handler) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        let queue = queue
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            Self.receive(connection, buffer: Data(), handler: handler)
        }
        port = try await withCheckedThrowingContinuation { continuation in
            let resumed = ResumeOnce(continuation)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: resumed.resume(with: listener.port.map { .success($0.rawValue) } ?? .failure(POSIXError(.EADDRNOTAVAIL)))
                case let .failed(error), let .waiting(error): resumed.resume(with: .failure(error))
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }

    deinit {
        listener.cancel()
    }

    private static func receive(_ connection: NWConnection, buffer: Data, handler: @escaping Handler) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, isComplete, error in
            var buffer = buffer
            if let data {
                guard data.count <= maximumRequestBytes - buffer.count else {
                    reply(connection, status: 413)
                    return
                }
                buffer.append(data)
            }
            switch Request.parse(buffer) {
            case .incomplete where error == nil && !isComplete:
                receive(connection, buffer: buffer, handler: handler)
            case .incomplete:
                connection.cancel()
            case let .failed(status):
                reply(connection, status: status)
            case let .complete(request):
                Task {
                    let status = await respond(to: request, handler: handler)
                    reply(connection, status: status)
                }
            }
        }
    }

    private static func respond(to request: Request, handler: Handler) async -> Int {
        guard request.method == "POST" else { return 405 }
        guard request.path.hasPrefix("/v1/"), let signal = OTLPSignal(rawValue: String(request.path.dropFirst(4))) else { return 404 }
        guard request.headers["content-type"]?.hasPrefix("application/x-protobuf") == true,
              (request.headers["content-encoding"] ?? "identity") == "identity" else { return 415 }
        return await handler(signal, request.headers["authorization"], request.body)
    }

    private static func reply(_ connection: NWConnection, status: Int) {
        // An empty ExportServiceResponse: no partial success to report.
        let head = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))\r\n"
            + "Content-Type: application/x-protobuf\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    struct Request: Equatable {
        enum Parsed: Equatable {
            case incomplete
            case failed(Int)
            case complete(Request)
        }

        var method: String
        var path: String
        /// Lowercased names.
        var headers: [String: String]
        var body: Data

        static func parse(_ data: Data) -> Parsed {
            guard data.count <= maximumRequestBytes else { return .failed(413) }
            guard let end = data.firstRange(of: Data("\r\n\r\n".utf8)) else {
                return data.count > maximumHeaderBytes ? .failed(431) : .incomplete
            }
            guard end.lowerBound <= maximumHeaderBytes,
                  let head = String(data: data[data.startIndex ..< end.lowerBound], encoding: .utf8) else { return .failed(431) }
            let lines = head.components(separatedBy: "\r\n")
            let requestLine = lines[0].split(separator: " ")
            guard requestLine.count == 3 else { return .failed(400) }
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { return .failed(400) }
                headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] = line[line.index(after: colon)...]
                    .trimmingCharacters(in: .whitespaces)
            }
            let rest = data[end.upperBound...]
            let request = { (body: Data) in Self(method: String(requestLine[0]), path: String(requestLine[1]), headers: headers, body: body) }
            if headers["transfer-encoding"]?.lowercased() == "chunked" {
                return chunked(Data(rest)).map(request)
            }
            guard let length = Int(headers["content-length"] ?? "0"), length >= 0 else { return .failed(400) }
            guard length <= maximumBodyBytes else { return .failed(413) }
            return rest.count < length ? .incomplete : .complete(request(Data(rest.prefix(length))))
        }

        /// Decodes `Transfer-Encoding: chunked`; trailers are ignored.
        private static func chunked(_ data: Data) -> ChunkedResult {
            var body = Data()
            var index = data.startIndex
            let crlf = Data("\r\n".utf8)
            while true {
                guard let line = data[index...].firstRange(of: crlf) else { return .incomplete }
                let sizeText = String(decoding: data[index ..< line.lowerBound], as: UTF8.self).split(separator: ";").first ?? ""
                guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size >= 0 else { return .failed(400) }
                if size == 0 { return .complete(body) }
                guard size <= maximumBodyBytes - body.count else { return .failed(413) }
                let start = line.upperBound
                guard data.distance(from: start, to: data.endIndex) >= size + 2 else { return .incomplete }
                let stop = data.index(start, offsetBy: size)
                body.append(data[start ..< stop])
                index = data.index(stop, offsetBy: 2)
            }
        }

        private enum ChunkedResult {
            case incomplete
            case failed(Int)
            case complete(Data)

            func map(_ transform: (Data) -> Request) -> Parsed {
                switch self {
                case .incomplete: .incomplete
                case let .failed(status): .failed(status)
                case let .complete(body): .complete(transform(body))
                }
            }
        }
    }
}

/// Resumes a continuation from the first of several callbacks only.
private final class ResumeOnce<T: Sendable>: Sendable {
    private let continuation: Mutex<CheckedContinuation<T, any Error>?>

    init(_ continuation: CheckedContinuation<T, any Error>) {
        self.continuation = Mutex(continuation)
    }

    func resume(with result: Result<T, any Error>) {
        continuation.withLock { value in
            defer { value = nil }
            return value
        }?.resume(with: result)
    }
}

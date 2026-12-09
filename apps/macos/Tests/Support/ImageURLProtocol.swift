import Foundation
import Synchronization

#if canImport(Testing)
    /// URLProtocol callbacks are synchronous here; handler registration is protected across parallel tests.
    final class ImageURLProtocol: URLProtocol, @unchecked Sendable {
        nonisolated static func requestJSON(_ request: URLRequest) -> [String: Any]? {
            var bytes = request.httpBody ?? Data()
            if let stream = request.httpBodyStream, request.httpBody == nil {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 1024)
                while true {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    bytes.append(buffer, count: count)
                }
            }
            return (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any]
        }

        typealias Handler = @Sendable (URLRequest) -> (Int, [String: String], Data)
        private static let handlers = Mutex<[String: Handler]>([:])

        static func register(origin: String, handler: @escaping Handler) { handlers.withLock { $0[URL(string: origin)!.host!] = handler } }
        static func remove(origin: String) { _ = handlers.withLock { $0.removeValue(forKey: URL(string: origin)!.host!) } }
        override static func canInit(with _: URLRequest) -> Bool { true }
        override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            guard let url = request.url, let host = url.host, let handler = Self.handlers.withLock({ $0[host] }) else {
                client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
                return
            }
            do {
                let (status, headers, bytes) = try handler(PublicIDTestClient.internalRequest(request))
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
                let publicBytes = try PublicIDTestClient.publicResponse(bytes, request: request, status: status)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: publicBytes)
                client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self, didFailWithError: error) }
        }

        override func stopLoading() {}
    }
#endif

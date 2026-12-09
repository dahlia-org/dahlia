import DahliaFoundation
import Foundation
@testable import DahliaDomain

#if canImport(Testing)
    /// Domain fixtures remain UUID-based while requests and responses cross the production wire codec.
    enum PublicIDTestClient {
        static func internalRequest(_ request: URLRequest) throws -> URLRequest {
            guard let url = request.url, let route = PublicIDWire.route(path: url.path, method: request.httpMethod ?? "GET") else { return request }
            var result = request
            result.url = try URL(string: PublicIDWire.url(url.absoluteString, direction: .decode, method: request.httpMethod ?? "GET"))
            for (name, shape) in route.headers ?? [:] {
                if let value = request.value(forHTTPHeaderField: name) {
                    try result.setValue(PublicIDWire.transform(value, shape: shape, direction: .decode) as? String, forHTTPHeaderField: name)
                }
            }
            if let shape = route.request, let body = request.httpBody ?? request.httpBodyStream.map(read) {
                result.httpBody = try PublicIDWire.data(body, shape: shape, direction: .decode)
            }
            return result
        }

        static func publicResponse(_ data: Data, request: URLRequest, status: Int) throws -> Data {
            guard !data.isEmpty, let url = request.url,
                  let shape = PublicIDWire.route(path: url.path, method: request.httpMethod ?? "GET")?.response else { return data }
            let screenshotSearch = shape == "textSearch" && URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .contains { $0.name == "kind" && $0.value == "screenshot" } == true
            return try PublicIDWire.data(data, shape: status >= 400 ? "error" : screenshotSearch ? "textScreenshotSearch" : shape, direction: .encode)
        }

        private static func read(_ stream: InputStream) -> Data {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            return data
        }
    }

#endif

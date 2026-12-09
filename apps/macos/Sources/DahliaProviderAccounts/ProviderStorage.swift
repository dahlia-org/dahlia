import DahliaDomain
import DahliaFoundation
import Foundation

/// A provider account's file storage. A directory is one folder name under Dahlia's root there: `My Drive/Dahlia` on
/// Google Drive, the user's volume on Databricks. Backups use `backup`.
package protocol ProviderStorage: Sendable {
    func validate() async throws
    func list(directory: String) async throws -> [ProviderStorageFile]
    func upload(_ file: URL, to directory: String, name: String) async throws
    /// Downloads to a temporary file the caller removes.
    func download(_ file: ProviderStorageFile) async throws -> URL
    func delete(_ file: ProviderStorageFile) async throws
}

package extension ProviderStorage {
    func validate() async throws { try Task.checkCancellation() }
}

package struct ProviderStorageFile: Identifiable, Equatable, Sendable {
    package init(id: String, name: String, size: Int64?, modifiedAt: Date?) {
        self.id = id
        self.name = name
        self.size = size
        self.modifiedAt = modifiedAt
    }

    /// Opaque to callers: a Drive file ID or a volume path. Two files may share a name, never an ID.
    package let id: String
    package let name: String
    package let size: Int64?
    package let modifiedAt: Date?
}

/// One operation's fixed bearer and the source owner's check that its sign-in is still current.
package struct ProviderStorageAuthorization: Sendable {
    package init(accessToken: String, validate: @escaping @Sendable () throws -> Void) {
        self.accessToken = accessToken
        self.validate = validate
    }

    package let accessToken: String
    package let validate: @Sendable () throws -> Void
}

/// The HTTP plumbing both storages share: a bearer token per request and 2xx checking.
package struct ProviderStorageHTTP: Sendable {
    package init(session: URLSession, accessToken: @escaping @Sendable () async throws -> String) {
        self.session = session
        self.accessToken = accessToken
    }

    package let session: URLSession
    package let accessToken: @Sendable () async throws -> String

    package func data(_ request: URLRequest, allowing allowed: Set<Int> = []) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: authorized(request))
        return try (data, check(response, body: data, allowing: allowed))
    }

    package func upload(_ request: URLRequest, fromFile file: URL) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.upload(for: authorized(request), fromFile: file)
        return try (data, check(response, body: data))
    }

    package func download(_ request: URLRequest) async throws -> URL {
        let (url, response) = try await session.download(for: authorized(request))
        do {
            guard let http = response as? HTTPURLResponse else { throw ProviderStorageError.invalidResponse }
            guard (200 ... 299).contains(http.statusCode) else {
                // An error body is small; a successful archive may not fit in memory, so only failures are read.
                let body = (try? FileHandle(forReadingFrom: url)).flatMap { try? $0.read(upToCount: 64 * 1024) } ?? Data()
                throw Self.failure(statusCode: http.statusCode, body: body)
            }
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private func authorized(_ request: URLRequest) async throws -> URLRequest {
        try Task.checkCancellation()
        let token = try await accessToken()
        try Task.checkCancellation()
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func check(_ response: URLResponse, body: Data, allowing allowed: Set<Int> = []) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else { throw ProviderStorageError.invalidResponse }
        guard (200 ... 299).contains(http.statusCode) || allowed.contains(http.statusCode) else {
            throw Self.failure(statusCode: http.statusCode, body: body)
        }
        return http
    }

    /// Google nests the message under `error`; Databricks puts it at the top level.
    package static func failure(statusCode: Int, body: Data) -> ProviderStorageError {
        struct Body: Decodable {
            struct Nested: Decodable { let message: String? }
            let message: String?
            let error: Nested?
        }
        let decoded = try? JSONDecoder().decode(Body.self, from: body)
        let message = decoded?.message ?? decoded?.error?.message ?? String(decoding: body.prefix(300), as: UTF8.self)
        return .requestFailed(statusCode: statusCode, message: message)
    }

    package static func jsonRequest(_ url: URL, method: String, body: some Encodable, encoder: JSONEncoder = JSONEncoder()) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        return request
    }
}

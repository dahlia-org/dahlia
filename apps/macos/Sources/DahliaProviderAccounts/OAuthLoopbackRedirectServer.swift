import CryptoKit
import DahliaDomain
import DahliaFoundation
import Foundation
import Network

package enum GoogleOAuthLoopbackRequest: Equatable {
    case callback(URL)
    case unrelated
    case invalid
}

package enum GoogleOAuthLoopbackRequestParser {
    package static func parse(_ request: String) -> GoogleOAuthLoopbackRequest {
        OAuthLoopbackRequestParser.parse(request, callbackPath: "/oauth2redirect")
    }
}

package enum OAuthLoopbackRequestParser {
    package static func parse(_ request: String, callbackPath: String) -> GoogleOAuthLoopbackRequest {
        guard let firstLine = request.split(separator: "\r\n").first else { return .invalid }
        let components = firstLine.split(separator: " ")
        guard components.count >= 2, components[0] == "GET" else { return .invalid }
        guard let url = URL(string: "http://127.0.0.1\(components[1])") else { return .invalid }
        guard url.path == callbackPath else { return .unrelated }
        return .callback(url)
    }
}

package final class OAuthLoopbackRedirectServer: @unchecked Sendable {
    private let callbackPage: @Sendable (Bool) -> String
    private let callbackTimeout: TimeInterval
    private static let maximumRequestLength = 16384
    private static let headerTerminator = Data("\r\n\r\n".utf8)

    package internal(set) var redirectURL: URL

    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.dahlia.google-oauth-loopback")
    private var callbackContinuation: CheckedContinuation<URL, Error>?
    private var pendingCallbackResult: Result<URL, Error>?
    private var callbackCompleted = false
    private var callbackTimeoutWorkItem: DispatchWorkItem?
    private var readinessContinuation: CheckedContinuation<Void, Error>?
    private let callbackPath: String

    package init(
        port: NWEndpoint.Port = .any,
        callbackPath: String = "/oauth2redirect",
        callbackTimeout: TimeInterval = 300,
        callbackPage: @escaping @Sendable (Bool) -> String = { OAuthCallbackHTML.html(succeeded: $0) }
    ) async throws {
        self.callbackPage = callbackPage
        self.callbackTimeout = callbackTimeout
        self.callbackPath = callbackPath
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        redirectURL = URL(string: "http://127.0.0.1")!

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            readinessContinuation = continuation

            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.readinessContinuation?.resume()
                    self?.readinessContinuation = nil
                case let .waiting(error):
                    if let continuation = self?.readinessContinuation {
                        self?.readinessContinuation = nil
                        continuation.resume(throwing: error)
                    }
                case let .failed(error):
                    if let continuation = self?.readinessContinuation {
                        self?.readinessContinuation = nil
                        continuation.resume(throwing: error)
                    } else {
                        self?.completeCallback(with: .failure(error))
                    }
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }

            listener.start(queue: queue)
        }

        guard let port = listener.port?.rawValue else {
            throw GoogleSignInError.invalidAuthorizationResponse
        }

        redirectURL = URL(string: "http://127.0.0.1:\(port)\(callbackPath)")!
    }

    deinit {
        listener.cancel()
    }

    package func waitForCallback() async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                queue.async { [weak self] in
                    guard let self else {
                        continuation.resume(throwing: GoogleSignInError.invalidAuthorizationResponse)
                        return
                    }
                    if let result = pendingCallbackResult {
                        pendingCallbackResult = nil
                        callbackCompleted = true
                        continuation.resume(with: result)
                    } else if callbackCompleted || callbackContinuation != nil {
                        continuation.resume(throwing: GoogleSignInError.invalidAuthorizationResponse)
                    } else {
                        callbackContinuation = continuation
                        let timeoutWorkItem = DispatchWorkItem { [weak self] in
                            self?.completeCallback(with: .failure(GoogleSignInError.authorizationTimedOut))
                        }
                        callbackTimeoutWorkItem = timeoutWorkItem
                        queue.asyncAfter(deadline: .now() + callbackTimeout, execute: timeoutWorkItem)
                    }
                }
            }
        } onCancel: { [weak self] in
            self?.queue.async { [weak self] in
                self?.completeCallback(with: .failure(CancellationError()))
            }
        }
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(on: connection, accumulatedData: Data())
    }

    private func receiveRequest(on connection: NWConnection, accumulatedData: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maximumRequestLength) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                connection.cancel()
                completeCallback(with: .failure(error))
                return
            }

            var requestData = accumulatedData
            if let data { requestData.append(data) }
            guard requestData.count <= Self.maximumRequestLength else {
                reply(to: connection, status: "413 Payload Too Large")
                completeCallback(with: .failure(GoogleSignInError.invalidAuthorizationResponse))
                return
            }
            guard requestData.contains(Self.headerTerminator) || isComplete else {
                receiveRequest(on: connection, accumulatedData: requestData)
                return
            }
            guard let request = String(data: requestData, encoding: .utf8) else {
                reply(to: connection, status: "400 Bad Request")
                completeCallback(with: .failure(GoogleSignInError.invalidAuthorizationResponse))
                return
            }

            switch OAuthLoopbackRequestParser.parse(request, callbackPath: callbackPath) {
            case let .callback(url):
                reply(to: connection, status: "200 OK", body: Self.callbackResponseBody(for: url, callbackPage: callbackPage))
                completeCallback(with: .success(url))
            case .unrelated:
                reply(to: connection, status: "404 Not Found")
            case .invalid:
                reply(to: connection, status: "400 Bad Request")
                completeCallback(with: .failure(GoogleSignInError.invalidAuthorizationResponse))
            }
        }
    }

    package static func callbackResponseBody(
        for url: URL,
        callbackPage: @Sendable (Bool) -> String = { OAuthCallbackHTML.html(succeeded: $0) }
    ) -> String {
        let failed = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .contains(where: { $0.name == "error" }) == true
        return callbackPage(!failed)
    }

    private func completeCallback(with result: Result<URL, Error>) {
        guard !callbackCompleted, pendingCallbackResult == nil else { return }
        callbackTimeoutWorkItem?.cancel()
        callbackTimeoutWorkItem = nil
        if let continuation = callbackContinuation {
            callbackContinuation = nil
            callbackCompleted = true
            continuation.resume(with: result)
        } else {
            pendingCallbackResult = result
        }
        shutdown()
    }

    private func reply(to connection: NWConnection, status: String, body: String? = nil) {
        let body = body ?? callbackPage(false)
        let response = """
        HTTP/1.1 \(status)
        Content-Type: text/html; charset=utf-8
        Cache-Control: no-store
        Referrer-Policy: no-referrer
        Content-Length: \(body.utf8.count)
        Connection: close

        \(body)
        """
        connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func shutdown() {
        listener.cancel()
    }
}

package extension Notification.Name {
    /// The Google provider account's sign-in changed.
    static let googleSessionDidChange = Notification.Name("GoogleSessionDidChangeNotification")
}

/// Builds the authorization URL for a loopback redirect URI, then returns the callback and the redirect URI it used.
package typealias OAuthLoopbackAuthorization = @Sendable (_ authorizationURL: @Sendable (_ redirectURI: String) throws -> URL) async throws
    -> (callback: URL, redirectURI: String)

package extension OAuthLoopbackRedirectServer {
    /// The shared `databricks-cli` public client accepts a localhost redirect URI on each of these ports.
    static let databricksCallbackPorts: ClosedRange<UInt16> = 8020 ... 8040

    /// Listens on the first free Databricks callback port, or returns nil when every port is taken.
    static func listenOnFreeDatabricksPort(callbackPage: @escaping @Sendable (Bool) -> String = { OAuthCallbackHTML.html(succeeded: $0) }) async
        -> (server: OAuthLoopbackRedirectServer, redirectURI: String)? {
        for port in databricksCallbackPorts {
            if let server = try? await OAuthLoopbackRedirectServer(
                port: NWEndpoint.Port(rawValue: port)!,
                callbackPath: "/",
                callbackPage: callbackPage
            ) {
                return (server, "http://localhost:\(port)")
            }
        }
        return nil
    }
}

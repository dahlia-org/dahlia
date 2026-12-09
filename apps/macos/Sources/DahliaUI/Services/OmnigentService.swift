import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation

/// Databricks-hosted Omnigent (`https://<workspace>/api/2.0/omnigent`), called with the Databricks account's own sign-in.
/// Chat reaches it through the `omni_*` tools, and the Chat sidebar lists its sessions.
package enum OmnigentService {
    package struct Session: Decodable, Identifiable, Equatable, Sendable {
        package let id: String
        package let title: String?
        package let status: String?

        package init(id: String, title: String? = nil, status: String? = nil) {
            self.id = id
            self.title = title
            self.status = status
        }
    }

    package struct Message: Identifiable, Equatable, Sendable {
        package let id: String
        package let role: String
        package let text: String

        package init(id: String, role: String, text: String) {
            self.id = id
            self.role = role
            self.text = text
        }
    }

    package struct Snapshot: Sendable {
        package let title: String?
        package let status: String?
        package let messages: [Message]

        package init(title: String? = nil, status: String? = nil, messages: [Message]) {
            self.title = title
            self.status = status
            self.messages = messages
        }
    }

    package struct RequestError: LocalizedError {
        package let status: Int
        package let body: String
        package var errorDescription: String? { "Omnigent returned HTTP \(status): \(body)" }

        package init(status: Int, body: String) {
            self.status = status
            self.body = body
        }
    }

    /// The one connection Omnigent is on for. Omnigent cannot be on for two, so there is no alias for it.
    package nonisolated static func connectionKey(_ account: String) -> String { "omnigentConnection.\(account)" }
    /// Released settings' switch, which meant the oldest connection.
    package nonisolated static func legacyEnabledKey(_ account: String) -> String { "omnigentEnabled.\(account)" }

    /// The Databricks workspace to call, while Omnigent is on for a connection that exists (it is off by default).
    package nonisolated static func connectionID(
        defaults: UserDefaults,
        connections: [UUID]
    ) -> UUID? {
        connectionID(preferences: PreferencesAccess(defaults: defaults), connections: connections)
    }

    package nonisolated static func connectionID(preferences: PreferencesAccess, connections: [UUID]) -> UUID? {
        let selected = UUID(uuidString: preferences.value(for: PreferenceKey<String>(connectionKey(AppAccount.key)), default: ""))
            ?? (preferences.value(for: PreferenceKey<Bool>(legacyEnabledKey(AppAccount.key)), default: false) ? connections.first : nil)
        return selected.flatMap { connections.contains($0) ? $0 : nil }
    }

    /// Turns Omnigent on for one connection, which turns it off for any other, or off with nil.
    package nonisolated static func setConnectionID(_ id: UUID?, defaults: UserDefaults) {
        setConnectionID(id, preferences: PreferencesAccess(defaults: defaults))
    }

    package nonisolated static func setConnectionID(_ id: UUID?, preferences: PreferencesAccess) {
        let key = PreferenceKey<String>(connectionKey(AppAccount.key))
        if let id { preferences.set(id.uuidString, for: key) } else { preferences.remove(for: key) }
        preferences.remove(for: PreferenceKey<Bool>(legacyEnabledKey(AppAccount.key)))
    }

    package static func sessions(connectionID: UUID, oauth: DatabricksOAuthService = .browser()) async throws -> [Session] {
        struct Page: Decodable { let data: [Session] }
        let data = try await request(connectionID, path: "v1/sessions", query: ["limit": "30", "sort_by": "updated_at"], oauth: oauth)
        return try JSONDecoder().decode(Page.self, from: data).data
    }

    /// The session in the workspace's Omnigent web UI.
    package nonisolated static func webURL(host: String, workspaceID: String?, sessionID: String) -> URL? {
        guard var components = URLComponents(string: host) else { return nil }
        components.path = "/omnigent/c/\(sessionID)"
        components.queryItems = workspaceID.map { [URLQueryItem(name: "o", value: $0)] }
        return components.url
    }

    /// Session IDs come from the model and become URL path segments.
    package nonisolated static func isValidSessionID(_ id: String) -> Bool {
        (1 ... 128).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    nonisolated static func startRequests(_ args: [String: JSONValue]) throws -> (session: JSONValue, input: JSONValue) {
        guard let agentID = args["agent_id"]?.stringValue?.nilIfBlank, let input = args["input"]?.stringValue?.nilIfBlank else {
            throw PiRuntimeError.rpcError(code: nil, message: "agent_id and input are required")
        }
        var body: [String: JSONValue] = [
            "agent_id": .string(agentID),
            // The server provisions a sandbox for the session.
            "host_type": .string("managed"),
            // Initial items are history-only until a runner is bound. Dispatch through /events after creation.
            "initial_items": .array([]),
        ]
        if let title = args["title"]?.stringValue?.nilIfBlank { body["title"] = .string(String(title.prefix(256))) }
        if let repository = args["repository"]?.stringValue?.nilIfBlank { body["workspace"] = .string(repository) }
        return (.object(body), .object([
            "type": .string("message"),
            "data": .object([
                "role": .string("user"),
                "content": .array([.object(["type": .string("input_text"), "text": .string(input)])]),
            ]),
        ]))
    }

    static func startSession(
        _ args: [String: JSONValue],
        post: (String, JSONValue) async throws -> JSONValue
    ) async throws -> JSONValue {
        let requests = try startRequests(args)
        let session = try await post("v1/sessions", requests.session)
        guard let id = session.objectValue?["id"]?.stringValue, isValidSessionID(id) else {
            throw PiRuntimeError.invalidProtocolResponse
        }
        do {
            let result = try await post("v1/sessions/\(id)/events", requests.input)
            guard result.objectValue?["queued"]?.boolValue == true, result.objectValue?["denied"]?.boolValue != true else {
                throw PiRuntimeError.rpcError(code: nil, message: "Omnigent did not accept the task input")
            }
        } catch {
            // The server may have accepted a timed-out POST. Never resend or create another billed sandbox automatically.
            throw PiRuntimeError.rpcError(
                code: nil,
                message: "Omnigent session \(id) was created, but task submission could not be confirmed: \(error.localizedDescription). Inspect this session before retrying; do not automatically create another session."
            )
        }
        return session
    }

    /// A message item's text; tool calls and resource events are not messages.
    nonisolated static func message(_ item: JSONValue) -> Message? {
        guard let item = item.objectValue, item["type"]?.stringValue == "message", let id = item["id"]?.stringValue else { return nil }
        let text = (item["content"]?.arrayValue ?? []).compactMap { $0.objectValue?["text"]?.stringValue }.joined(separator: "\n")
        return Message(id: id, role: item["role"]?.stringValue ?? "assistant", text: text)
    }

    /// The messages of an items page read newest first, returned oldest first.
    nonisolated static func messages(_ items: JSONValue) -> [Message] {
        (items.objectValue?["data"]?.arrayValue ?? []).reversed().compactMap(message)
    }

    /// The session's title, status, and latest messages.
    package static func snapshot(connectionID: UUID, sessionID: String, oauth: DatabricksOAuthService = .browser()) async throws -> Snapshot {
        guard isValidSessionID(sessionID) else { throw PiRuntimeError.rpcError(code: nil, message: "Invalid session_id") }
        async let session = json(connectionID, path: "v1/sessions/\(sessionID)", oauth: oauth)
        // shortcut: only the newest 200 items (messages, tool calls, and events); add paging when long sessions need older messages.
        async let items = json(connectionID, path: "v1/sessions/\(sessionID)/items", query: ["limit": "200", "order": "desc"], oauth: oauth)
        let object = try await session.objectValue ?? [:]
        return try await Snapshot(title: object["title"]?.stringValue, status: object["status"]?.stringValue, messages: messages(items))
    }

    /// The session's live SSE events (`data:` payloads), until the server ends the stream. It replays nothing:
    /// the server sends a heartbeat once subscribed, after which a snapshot misses no event.
    static func events(
        connectionID: UUID,
        sessionID: String,
        oauth: DatabricksOAuthService = .browser()
    ) async throws -> AsyncThrowingStream<JSONValue, any Error> {
        guard isValidSessionID(sessionID) else { throw PiRuntimeError.rpcError(code: nil, message: "Invalid session_id") }
        // The server sends a heartbeat every 15 seconds, so a quiet minute means a dead connection.
        var request = try await urlRequest(connectionID, path: "v1/sessions/\(sessionID)/stream", timeout: 60, oauth: oauth)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
        guard (200 ..< 300).contains(status) else { throw RequestError(status: status, body: "") }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines where line.hasPrefix("data:") {
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        if let event = try? JSONDecoder().decode(JSONValue.self, from: Data(payload.utf8)) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func tool(
        _ method: String,
        arguments args: [String: JSONValue],
        connectionID: UUID,
        oauth: DatabricksOAuthService = .browser()
    ) async throws -> JSONValue {
        let connection = try await oauth.connection(id: connectionID)
        func url(_ id: String) -> JSONValue {
            webURL(host: connection.host, workspaceID: connection.workspaceID, sessionID: id).map { .string($0.absoluteString) } ?? .null
        }
        switch method {
        case "omni_list_agents":
            let page = try await json(connectionID, path: "v1/agents", query: ["limit": "100"], oauth: oauth)
            return .object(["agents": .array(rows(page, keys: ["id", "name", "description", "harness"]))])
        case "omni_list_sessions":
            var query = ["limit": String(min(max(args["limit"]?.intValue ?? 20, 1), 100)), "sort_by": "updated_at"]
            query["search_query"] = args["query"]?.stringValue?.nilIfBlank.map { String($0.prefix(1024)) }
            query["after"] = args["cursor"]?.stringValue?.nilIfBlank
            let page = try await json(connectionID, path: "v1/sessions", query: query, oauth: oauth)
            let hasMore = page.objectValue?["has_more"]?.boolValue == true
            return .object([
                "sessions": .array(rows(page, keys: ["id", "title", "status", "agent_name", "workspace", "updated_at"])),
                "next_cursor": hasMore ? page.objectValue?["last_id"] ?? .null : .null,
            ])
        case "omni_create_session":
            let session = try await startSession(args) { path, body in
                // The input POST waits for managed provisioning (up to 240 s on the server).
                try await json(connectionID, method: "POST", path: path, body: body, timeout: 300, oauth: oauth)
            }
            guard let id = session.objectValue?["id"]?.stringValue else { throw PiRuntimeError.invalidProtocolResponse }
            return .object([
                "session_id": .string(id),
                "status": session.objectValue?["status"] ?? .null,
                "input_queued": .bool(true),
                "url": url(id),
            ])
        case "omni_get_session":
            guard let id = args["session_id"]?.stringValue, isValidSessionID(id) else {
                throw PiRuntimeError.rpcError(code: nil, message: "Invalid session_id")
            }
            let limit = String(min(max(args["limit"]?.intValue ?? 10, 1), 50))
            let session = try await json(connectionID, path: "v1/sessions/\(id)", oauth: oauth).objectValue ?? [:]
            // Items include tool calls and resource events; read a wider page to find `limit` messages.
            let items = try await json(connectionID, path: "v1/sessions/\(id)/items", query: ["limit": "200", "order": "desc"], oauth: oauth)
            return .object([
                "session_id": .string(id),
                "title": session["title"] ?? .null,
                "status": session["status"] ?? .null,
                "last_task_error": session["last_task_error"] ?? .null,
                "pending_approvals": .number(Double(session["pending_elicitations"]?.arrayValue?.count ?? 0)),
                "url": url(id),
                "messages": .array(messages(items).suffix(Int(limit) ?? 10).map {
                    .object(["role": .string($0.role), "text": .string(String($0.text.prefix(8000)))])
                }),
            ])
        default:
            throw PiRuntimeError.invalidProtocolResponse
        }
    }

    private static func rows(_ page: JSONValue, keys: [String]) -> [JSONValue] {
        (page.objectValue?["data"]?.arrayValue ?? []).map { row in
            .object(Dictionary(uniqueKeysWithValues: keys.map { ($0, row.objectValue?[$0] ?? .null) }))
        }
    }

    private static func json(
        _ connectionID: UUID,
        method: String = "GET",
        path: String,
        query: [String: String] = [:],
        body: JSONValue? = nil,
        timeout: TimeInterval = 30,
        oauth: DatabricksOAuthService = .browser()
    ) async throws -> JSONValue {
        try await JSONDecoder().decode(
            JSONValue.self,
            from: request(connectionID, method: method, path: path, query: query, body: body, timeout: timeout, oauth: oauth)
        )
    }

    private static func request(
        _ connectionID: UUID,
        method: String = "GET",
        path: String,
        query: [String: String] = [:],
        body: JSONValue? = nil,
        timeout: TimeInterval = 30,
        oauth: DatabricksOAuthService = .browser()
    ) async throws -> Data {
        let request = try await urlRequest(connectionID, method: method, path: path, query: query, body: body, timeout: timeout, oauth: oauth)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
        guard (200 ..< 300).contains(status) else { throw RequestError(status: status, body: String(decoding: data.prefix(500), as: UTF8.self)) }
        return data
    }

    private static func urlRequest(
        _ connectionID: UUID,
        method: String = "GET",
        path: String,
        query: [String: String] = [:],
        body: JSONValue? = nil,
        timeout: TimeInterval = 30,
        oauth: DatabricksOAuthService = .browser()
    ) async throws -> URLRequest {
        let service = oauth
        let connection = try await service.connection(id: connectionID)
        // Chat and the sidebar never open a browser sign-in; an expired sign-in is repaired in Settings.
        let token = try await service.accessToken(connectionID: connectionID, interactive: false)
        let base = try service.normalizedWorkspaceURL(connection.host).appending(path: "api/2.0/omnigent/\(path)")
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let workspaceID = connection.workspaceID { request.setValue(workspaceID, forHTTPHeaderField: "X-Databricks-Org-Id") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return request
    }
}

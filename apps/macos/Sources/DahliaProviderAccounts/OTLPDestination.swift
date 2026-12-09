import DahliaDomain
import DahliaFoundation
import Foundation

/// Where a provider account receives OTLP/HTTP protobuf: an endpoint per signal it accepts, and its bearer token.
package struct OTLPDestination: Sendable {
    package struct Endpoint: Equatable, Sendable {
        package let url: URL
        package let headers: [String: String]

        package init(url: URL, headers: [String: String]) {
            self.url = url
            self.headers = headers
        }
    }

    /// The provider account; a change of account or of its settings starts a new generation in the collector.
    package let account: ProviderAccount
    package let endpoints: [OTLPSignal: Endpoint]
    /// `forceRefresh` skips a cached token, for the one retry after a 401.
    package let accessToken: @Sendable (_ forceRefresh: Bool) async throws -> String
    /// Resource attributes every signal carries, such as the Databricks user ID (`user.id`).
    package let resource: [String: String]
    /// Shown in Settings, such as the Databricks tables.
    package let summary: String?

    package init(
        account: ProviderAccount,
        endpoints: [OTLPSignal: Endpoint],
        accessToken: @escaping @Sendable (_ forceRefresh: Bool) async throws -> String,
        resource: [String: String],
        summary: String? = nil
    ) {
        self.account = account
        self.endpoints = endpoints
        self.accessToken = accessToken
        self.resource = resource
        self.summary = summary
    }
}

/// The provider account the OTel collector sends to, or none. Saved on this Mac.
package enum OTelDestinationSetting {
    package static let userDefaultsKey = "tracingAccount"

    package static func current(defaults: UserDefaults, accounts: [ProviderAccount]) -> ProviderAccount? {
        PreferencesAccess(defaults: defaults).tracingDestination(accounts: accounts)
    }

    package static func save(_ account: ProviderAccount?, defaults: UserDefaults) {
        PreferencesAccess(defaults: defaults).setTracingDestination(account)
    }
}

package extension PreferencesAccess {
    func tracingDestination(accounts: [ProviderAccount]) -> ProviderAccount? {
        guard let id = UUID(uuidString: value(for: PreferenceKey<String>(OTelDestinationSetting.userDefaultsKey), default: "")) else { return nil }
        return accounts.first { $0.connectionID == id && $0.capabilities.contains(.tracing) }
    }

    func setTracingDestination(_ account: ProviderAccount?) {
        let key = PreferenceKey<String>(OTelDestinationSetting.userDefaultsKey)
        if let account { set(account.connectionID.uuidString, for: key) } else { remove(for: key) }
    }

    var tracingContent: Set<OTelContent> {
        get { Set(OTelContent.allCases.filter { value(for: $0.preferenceKey, default: false) }) }
        set {
            for item in OTelContent.allCases {
                set(newValue.contains(item), for: item.preferenceKey)
            }
        }
    }
}

/// Content that Pi's traces carry besides metadata. Each is off until the user turns it on; saved on this Mac.
package enum OTelContent: String, CaseIterable, Sendable {
    /// The user's prompts. Off, they are `<REDACTED>`.
    case userPrompts
    /// The agent's answers. Off, they are `<REDACTED>`.
    case assistantResponses
    /// The arguments of tool calls.
    case toolDetails
    /// The results of tool calls.
    case toolContent

    /// The `pi-otel-exporter` variable that turns it on, named as in Claude Code.
    package var environmentKey: String {
        switch self {
        case .userPrompts: "OTEL_LOG_USER_PROMPTS"
        case .assistantResponses: "OTEL_LOG_ASSISTANT_RESPONSES"
        case .toolDetails: "OTEL_LOG_TOOL_DETAILS"
        case .toolContent: "OTEL_LOG_TOOL_CONTENT"
        }
    }

    fileprivate var preferenceKey: PreferenceKey<Bool> { PreferenceKey("tracingContent.\(rawValue)") }

    package static func current(defaults: UserDefaults) -> Set<Self> {
        PreferencesAccess(defaults: defaults).tracingContent
    }

    package static func save(_ content: Set<Self>, defaults: UserDefaults) {
        PreferencesAccess(defaults: defaults).tracingContent = content
    }
}

package enum OTelDestinationError: LocalizedError, Equatable {
    case schemaNotConfigured
    case warehouseRequired
    case unsupportedUserID
    case experimentConflict(String)
    case experimentDeleted(String)
    case notSignedIn

    package var errorDescription: String? {
        switch self {
        case .schemaNotConfigured: L10n.backupStorageSchemaNotConfigured
        case .warehouseRequired: L10n.tracingWarehouseRequired
        case .unsupportedUserID: L10n.tracingUnsupportedUserID
        case let .experimentConflict(name): L10n.tracingExperimentConflict(name)
        case let .experimentDeleted(name): L10n.tracingExperimentDeleted(name)
        case .notSignedIn: L10n.tracingNotSignedIn
        }
    }
}

package extension ProviderAccount {
    /// The account's OTLP destination; Databricks creates its tables the first time. Nil when it receives none.
    func otlpDestination(
        session: URLSession = .shared,
        repository: ProviderAccountSettingsStore? = nil,
        oauth: DatabricksOAuthService
    ) async throws -> OTLPDestination? {
        switch self {
        case let .databricks(id):
            guard let host = oauth.directory.databricksConnections().first(where: { $0.id == id })?.workspaceURL else {
                throw OTelDestinationError.notSignedIn
            }
            guard let location = try await DatabricksCatalogSchema.load(connectionID: id, repository: repository) else {
                throw OTelDestinationError.schemaNotConfigured
            }
            let token: @Sendable (Bool) async throws -> String = {
                try await oauth.accessToken(connectionID: id, forceRefresh: $0, interactive: false)
            }
            let prepared = try await DatabricksTraceLocation.prepare(host: host, location: location, session: session) { try await token(false) }
            return OTLPDestination(
                account: self,
                // The workspace's OTLP receiver takes the user's own token; Zerobus takes only a token scoped to the
                // table, which a user's sign-in cannot get.
                endpoints: Dictionary(uniqueKeysWithValues: prepared.tables.map { signal, table in
                    (signal, .init(url: host.appending(path: "api/2.0/otel/v1/\(signal.rawValue)"), headers: ["X-Databricks-UC-Table-Name": table]))
                }),
                accessToken: token,
                resource: ["user.id": prepared.userID],
                summary: prepared.tables.values.sorted().joined(separator: "\n")
            )
        case .google:
            return nil
        }
    }
}

/// The tables `<catalog>.<schema>.dahlia_v0_otel_{spans,logs,metrics}`, shared by everyone who sends to that
/// schema, and the shared MLflow experiment that shows them. MLflow creates the tables (`/api/5.0/mlflow/tracing`,
/// which its client also calls) and they are reused once they exist. The experiment sits outside personal folders
/// under `/Shared`; since it cannot be linked to a second location, one workspace sends to one schema. Dahlia's tag
/// lets a setup that stopped halfway resume.
package struct DatabricksTraceLocation: Equatable, Sendable {
    package static let tablePrefix = "dahlia_v0"
    package static let destinationTag = "dahlia.desktop.traceDestination"
    package static let mlflowDestinationTag = "mlflow.experiment.databricksTraceDestinationPath"

    package let tables: [OTLPSignal: String]
    package let userID: String

    package static func tables(_ location: DatabricksCatalogSchema) -> [OTLPSignal: String] {
        let prefix = "\(location.catalog).\(location.schema).\(tablePrefix)_otel_"
        return [.traces: prefix + "spans", .logs: prefix + "logs", .metrics: prefix + "metrics"]
    }

    package static let experimentName = "/Shared/dahlia-traces-v0"

    package static func prepare(
        host: URL,
        location: DatabricksCatalogSchema,
        session: URLSession,
        accessToken: @escaping @Sendable () async throws -> String
    ) async throws -> Self {
        let http = ProviderStorageHTTP(session: session, accessToken: accessToken)
        let user = try await DatabricksUser.current(host: host, http: http)
        guard let userID = DatabricksUser.numericID(user.id) else { throw OTelDestinationError.unsupportedUserID }
        let destination = "\(location.catalog).\(location.schema).\(tablePrefix)"
        let name = experimentName
        let result = Self(tables: tables(location), userID: userID)
        var experiment = try await fetchExperiment(name: name, host: host, http: http)
        if experiment == nil {
            experiment = try await createExperiment(name: name, destination: destination, host: host, http: http)
            if experiment == nil { experiment = try await fetchExperiment(name: name, host: host, http: http) }
        }
        guard let experiment else { throw ProviderStorageError.invalidResponse }
        if try experiment.isLinked(to: destination) { return result }
        let experimentID = experiment.experimentId
        do {
            let warehouse = try await runningWarehouse(host: host, http: http)
            struct Prefix: Codable, Equatable {
                let catalogName: String
                let schemaName: String
                let tablePrefix: String
                var spansTableName: String?
                var logsTableName: String?
                var metricsTableName: String?
            }
            struct Location: Codable { let ucTablePrefix: Prefix }
            struct CreateLocation: Encodable {
                let ucTablePrefix: Prefix
                let sqlWarehouseId: String
            }
            struct Link: Encodable {
                let experimentId: String
                let ucTablePrefix: Prefix
            }
            let (data, _) = try await http.data(ProviderStorageHTTP.jsonRequest(
                host.appending(path: "api/5.0/mlflow/tracing/locations"),
                method: "POST",
                body: CreateLocation(
                    ucTablePrefix: .init(catalogName: location.catalog, schemaName: location.schema, tablePrefix: tablePrefix),
                    sqlWarehouseId: warehouse
                ),
                encoder: snakeEncoder
            ))
            let created = try snakeDecoder.decode(Location.self, from: data).ucTablePrefix
            guard [created.spansTableName, created.logsTableName, created.metricsTableName]
                == [result.tables[.traces], result.tables[.logs], result.tables[.metrics]] else { throw ProviderStorageError.invalidResponse }
            _ = try await http.data(ProviderStorageHTTP.jsonRequest(
                host.appending(path: "api/5.0/mlflow/experiments/\(experimentID)/trace-location:link"),
                method: "POST",
                body: Link(experimentId: experimentID, ucTablePrefix: created),
                encoder: snakeEncoder
            ))
        } catch let setupError {
            if setupError is CancellationError || (setupError as? URLError)?.code == .cancelled { throw setupError }
            try Task.checkCancellation()
            // Another client may have completed this shared setup while our create or link failed.
            let current: Experiment?
            do {
                current = try await fetchExperiment(name: name, host: host, http: http)
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
                try Task.checkCancellation()
                throw setupError
            }
            try Task.checkCancellation()
            if let current, try current.isLinked(to: destination) { return result }
            throw setupError
        }
        return result
    }

    private struct Experiment: Decodable {
        package struct Tag: Decodable {
            package let key: String
            package let value: String?

            package init(key: String, value: String? = nil) {
                self.key = key
                self.value = value
            }
        }

        package let experimentId: String
        package let lifecycleStage: String
        package var tags: [Tag]?

        package func isLinked(to destination: String) throws -> Bool {
            guard lifecycleStage != "deleted" else { throw OTelDestinationError.experimentDeleted(experimentName) }
            guard lifecycleStage == "active" else { throw ProviderStorageError.invalidResponse }
            if tag(mlflowDestinationTag) == destination { return true }
            // Only an experiment Dahlia created for this location and left unlinked may be finished.
            guard tag(mlflowDestinationTag) == nil, tag(destinationTag) == destination else {
                throw OTelDestinationError.experimentConflict(experimentName)
            }
            return false
        }

        package func tag(_ key: String) -> String? {
            tags?.first { $0.key == key }?.value
        }

        package init(experimentId: String, lifecycleStage: String, tags: [Tag]? = nil) {
            self.experimentId = experimentId
            self.lifecycleStage = lifecycleStage
            self.tags = tags
        }
    }

    private static func fetchExperiment(name: String, host: URL, http: ProviderStorageHTTP) async throws -> Experiment? {
        struct Response: Decodable { let experiment: Experiment }
        var components = URLComponents(url: host.appending(path: "api/2.0/mlflow/experiments/get-by-name"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "experiment_name", value: name)]
        let (data, response) = try await http.data(URLRequest(url: components.url!), allowing: [404])
        return response.statusCode == 404 ? nil : try snakeDecoder.decode(Response.self, from: data).experiment
    }

    private static func createExperiment(name: String, destination: String, host: URL, http: ProviderStorageHTTP) async throws -> Experiment? {
        struct Tag: Encodable {
            let key: String
            let value: String
        }
        struct Create: Encodable {
            let name: String
            let tags: [Tag]
        }
        struct Response: Decodable { let experimentId: String }
        let (data, response) = try await http.data(ProviderStorageHTTP.jsonRequest(
            host.appending(path: "api/2.0/mlflow/experiments/create"),
            method: "POST",
            body: Create(name: name, tags: [Tag(key: destinationTag, value: destination)]),
            encoder: snakeEncoder
        ), allowing: [400, 409])
        if !(200 ... 299).contains(response.statusCode) {
            struct Failure: Decodable { let errorCode: String }
            let code = try? snakeDecoder.decode(Failure.self, from: data).errorCode
            guard code == "RESOURCE_ALREADY_EXISTS" || code == "ALREADY_EXISTS" else {
                throw ProviderStorageHTTP.failure(statusCode: response.statusCode, body: data)
            }
            return nil
        }
        return try Experiment(
            experimentId: snakeDecoder.decode(Response.self, from: data).experimentId,
            lifecycleStage: "active", tags: [.init(key: destinationTag, value: destination)]
        )
    }

    /// A running warehouse first, then a serverless one, which is started and waited for (MLflow creates the tables
    /// with SQL). Dahlia never creates a warehouse.
    private static func runningWarehouse(host: URL, http: ProviderStorageHTTP) async throws -> String {
        struct Warehouse: Decodable {
            let id: String
            let state: String?
            let enableServerlessCompute: Bool?

            var rank: Int { (state == "RUNNING" ? 0 : 2) + (enableServerlessCompute == true ? 0 : 1) }
        }
        struct List: Decodable { let warehouses: [Warehouse]? }
        let (data, _) = try await http.data(URLRequest(url: host.appending(path: "api/2.0/sql/warehouses")))
        let candidates = try (snakeDecoder.decode(List.self, from: data).warehouses ?? [])
            .filter { !["DELETED", "DELETING"].contains($0.state ?? "") }
            .sorted { $0.rank < $1.rank }
        guard let warehouse = candidates.first else { throw OTelDestinationError.warehouseRequired }
        guard warehouse.state != "RUNNING" else { return warehouse.id }
        var start = URLRequest(url: host.appending(path: "api/2.0/sql/warehouses/\(warehouse.id)/start"))
        start.httpMethod = "POST"
        _ = try await http.data(start)
        for _ in 0 ..< 60 {
            try await Task.sleep(for: .seconds(5))
            let (data, _) = try await http.data(URLRequest(url: host.appending(path: "api/2.0/sql/warehouses/\(warehouse.id)")))
            if try snakeDecoder.decode(Warehouse.self, from: data).state == "RUNNING" { return warehouse.id }
        }
        throw OTelDestinationError.warehouseRequired
    }

    private static let snakeDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private static let snakeEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()

    package init(tables: [OTLPSignal: String], userID: String) {
        self.tables = tables
        self.userID = userID
    }
}

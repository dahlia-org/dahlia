import Foundation

/// Where a provider account receives OTLP/HTTP protobuf: an endpoint per signal it accepts, and its bearer token.
struct OTLPDestination: Sendable {
    struct Endpoint: Equatable, Sendable {
        let url: URL
        let headers: [String: String]
    }

    /// The provider account; a change of account or of its settings starts a new generation in the collector.
    let account: ProviderAccount
    let endpoints: [OTLPSignal: Endpoint]
    /// `forceRefresh` skips a cached token, for the one retry after a 401.
    let accessToken: @Sendable (_ forceRefresh: Bool) async throws -> String
    /// Resource attributes every signal carries, such as the Databricks user ID (`user.id`).
    let resource: [String: String]
    /// Shown in Settings, such as the Databricks tables.
    let summary: String?
}

/// The provider account the OTel collector sends to, or none. Saved on this Mac.
enum OTelDestinationSetting {
    static let userDefaultsKey = "tracingAccount"

    static func current(defaults: UserDefaults = .standard, accounts: [ProviderAccount]) -> ProviderAccount? {
        guard let id = defaults.string(forKey: userDefaultsKey).flatMap(UUID.init(uuidString:)) else { return nil }
        return accounts.first { $0.connectionID == id && $0.capabilities.contains(.tracing) }
    }

    static func save(_ account: ProviderAccount?, defaults: UserDefaults = .standard) {
        defaults.set(account?.connectionID.uuidString, forKey: userDefaultsKey)
    }
}

/// Content that Pi's traces carry besides metadata. Each is off until the user turns it on; saved on this Mac.
enum OTelContent: String, CaseIterable, Sendable {
    /// The user's prompts. Off, they are `<REDACTED>`.
    case userPrompts
    /// The agent's answers. Off, they are `<REDACTED>`.
    case assistantResponses
    /// The arguments of tool calls.
    case toolDetails
    /// The results of tool calls.
    case toolContent

    /// The `pi-otel-exporter` variable that turns it on, named as in Claude Code.
    var environmentKey: String {
        switch self {
        case .userPrompts: "OTEL_LOG_USER_PROMPTS"
        case .assistantResponses: "OTEL_LOG_ASSISTANT_RESPONSES"
        case .toolDetails: "OTEL_LOG_TOOL_DETAILS"
        case .toolContent: "OTEL_LOG_TOOL_CONTENT"
        }
    }

    private var defaultsKey: String { "tracingContent.\(rawValue)" }

    static func current(defaults: UserDefaults = .standard) -> Set<Self> {
        Set(allCases.filter { defaults.bool(forKey: $0.defaultsKey) })
    }

    static func save(_ content: Set<Self>, defaults: UserDefaults = .standard) {
        for item in allCases {
            defaults.set(content.contains(item), forKey: item.defaultsKey)
        }
    }
}

enum OTelDestinationError: LocalizedError, Equatable {
    case schemaNotConfigured
    case warehouseRequired
    case unsupportedUserID
    case experimentConflict(String)
    case experimentDeleted(String)
    case notSignedIn

    var errorDescription: String? {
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

extension ProviderAccount {
    /// The account's OTLP destination; Databricks creates its tables the first time. Nil when it receives none.
    func otlpDestination(session: URLSession = .shared, repository: MeetingRepository? = nil) async throws -> OTLPDestination? {
        switch self {
        case let .dahlia(id):
            guard let origin = try await (repository ?? MeetingRepository.providerAccounts()).fetchDahliaAccountConnection(id: id)
                .flatMap({ URL(string: $0.origin) }) else { throw OTelDestinationError.notSignedIn }
            // The Server forwards only the signals it has an endpoint for; the others are answered 404 and dropped.
            return OTLPDestination(
                account: self,
                endpoints: Dictionary(uniqueKeysWithValues: OTLPSignal.allCases.map { signal in
                    (signal, .init(url: origin.appending(path: "api/v1/\(signal.rawValue)"), headers: [:]))
                }),
                accessToken: { try await DahliaCloudTokenServiceRegistry.shared.validAccessToken(connectionID: id, forceRefresh: $0) },
                resource: [:],
                summary: nil
            )
        case let .databricks(id):
            guard let host = ProviderAccountDirectory.databricksConnections().first(where: { $0.id == id })?.workspaceURL else {
                throw OTelDestinationError.notSignedIn
            }
            guard let location = try await DatabricksCatalogSchema.load(connectionID: id, repository: repository) else {
                throw OTelDestinationError.schemaNotConfigured
            }
            let token: @Sendable (Bool) async throws -> String = {
                try await DatabricksOAuthService.shared.accessToken(connectionID: id, forceRefresh: $0, interactive: false)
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
struct DatabricksTraceLocation: Equatable, Sendable {
    static let tablePrefix = "dahlia_v0"
    static let destinationTag = "dahlia.desktop.traceDestination"
    static let mlflowDestinationTag = "mlflow.experiment.databricksTraceDestinationPath"

    let tables: [OTLPSignal: String]
    let userID: String

    static func tables(_ location: DatabricksCatalogSchema) -> [OTLPSignal: String] {
        let prefix = "\(location.catalog).\(location.schema).\(tablePrefix)_otel_"
        return [.traces: prefix + "spans", .logs: prefix + "logs", .metrics: prefix + "metrics"]
    }

    static let experimentName = "/Shared/dahlia-traces-v0"

    static func prepare(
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
        struct Tag: Decodable {
            let key: String
            let value: String?
        }

        let experimentId: String
        let lifecycleStage: String
        var tags: [Tag]?

        func isLinked(to destination: String) throws -> Bool {
            guard lifecycleStage != "deleted" else { throw OTelDestinationError.experimentDeleted(experimentName) }
            guard lifecycleStage == "active" else { throw ProviderStorageError.invalidResponse }
            if tag(mlflowDestinationTag) == destination { return true }
            // Only an experiment Dahlia created for this location and left unlinked may be finished.
            guard tag(mlflowDestinationTag) == nil, tag(destinationTag) == destination else {
                throw OTelDestinationError.experimentConflict(experimentName)
            }
            return false
        }

        func tag(_ key: String) -> String? {
            tags?.first { $0.key == key }?.value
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
}

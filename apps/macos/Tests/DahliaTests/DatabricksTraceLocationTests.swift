import DahliaAI
import DahliaFoundation
import Foundation
import Synchronization
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaProviderAccounts
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct DatabricksTraceLocationTests {
        private let host = "trace-\(UUID().uuidString.lowercased()).example"
        private static let location = DatabricksCatalogSchema("main.ops")!
        private static let destination = "main.ops.dahlia_v0"
        private static let experiment = "/Shared/dahlia-traces-v0"
        private static let tables: [OTLPSignal: String] = [
            .traces: "main.ops.dahlia_v0_otel_spans", .logs: "main.ops.dahlia_v0_otel_logs",
            .metrics: "main.ops.dahlia_v0_otel_metrics",
        ]
        private static let created = StorageStubURLProtocol.Response.json("""
        {"uc_table_prefix":{"catalog_name":"main","schema_name":"ops","table_prefix":"dahlia_v0",
        "spans_table_name":"main.ops.dahlia_v0_otel_spans","logs_table_name":"main.ops.dahlia_v0_otel_logs",
        "metrics_table_name":"main.ops.dahlia_v0_otel_metrics","location_id":"l1"}}
        """)

        /// Answers the setup's requests; `experiment` is the get-by-name response, nil for none.
        private func prepare(
            experiment: String?,
            subsequentExperiment: String? = nil,
            subsequentResponse: StorageStubURLProtocol.Response? = nil,
            createResponse: StorageStubURLProtocol.Response = .json(#"{"experiment_id":"7"}"#),
            locationResponse: StorageStubURLProtocol.Response = Self.created,
            linkResponse: StorageStubURLProtocol.Response = .json("{}"),
            warehouses: String =
                #"{"warehouses":[{"id":"w-stopped","state":"STOPPED","enable_serverless_compute":true},{"id":"w-run","state":"RUNNING"}]}"#,
            me: String = #"{"id":"42","userName":"me@example.com"}"#
        ) async throws -> DatabricksTraceLocation {
            let lookups = Mutex(0)
            let session = StorageStubURLProtocol.session(host: host) { request in
                switch (request.httpMethod, request.url!.path) {
                case ("GET", "/api/2.0/preview/scim/v2/Me"): .json(me)
                case ("GET", "/api/2.0/mlflow/experiments/get-by-name"):
                    lookups.withLock { count in
                        defer { count += 1 }
                        if count > 0, let subsequentResponse { return subsequentResponse }
                        let value = count == 0 ? experiment : subsequentExperiment ?? experiment
                        return value.map { .json($0) } ?? .json(#"{"error_code":"RESOURCE_DOES_NOT_EXIST"}"#, status: 404)
                    }
                case ("POST", "/api/2.0/mlflow/experiments/create"): createResponse
                case ("GET", "/api/2.0/sql/warehouses"): .json(warehouses)
                case ("POST", "/api/5.0/mlflow/tracing/locations"): locationResponse
                case ("POST", "/api/5.0/mlflow/experiments/7/trace-location:link"): linkResponse
                default: .init(status: 500)
                }
            }
            defer { session.invalidateAndCancel() }
            return try await DatabricksTraceLocation.prepare(
                host: URL(string: "https://\(host)")!, location: Self.location, session: session
            ) { "databricks-token" }
        }

        private var paths: [String] {
            StorageStubURLProtocol.requests(host: host).map { "\($0.httpMethod!) \($0.url!.path)" }
        }

        private func request(_ path: String) -> URLRequest? {
            StorageStubURLProtocol.requests(host: host).first { $0.url?.path == path }
        }

        @Test
        func aNewSchemaGetsTheSharedTablesAndTheSharedTaggedExperiment() async throws {
            defer { StorageStubURLProtocol.reset(host: host) }
            let prepared = try await prepare(experiment: nil)
            #expect(prepared == DatabricksTraceLocation(tables: Self.tables, userID: "42"))
            #expect(request("/api/2.0/mlflow/experiments/get-by-name")?.query("experiment_name") == Self.experiment)
            let create = try #require(request("/api/2.0/mlflow/experiments/create")).jsonBody
            #expect(create["name"] as? String == Self.experiment)
            #expect(create["tags"] as? [[String: String]] == [["key": "dahlia.desktop.traceDestination", "value": Self.destination]])
            let location = try #require(request("/api/5.0/mlflow/tracing/locations")).jsonBody
            #expect(location["sql_warehouse_id"] as? String == "w-run")
            #expect(location["uc_table_prefix"] as? [String: String] == [
                "catalog_name": "main",
                "schema_name": "ops",
                "table_prefix": "dahlia_v0",
            ])
            let link = try #require(request("/api/5.0/mlflow/experiments/7/trace-location:link")).jsonBody
            #expect(link["experiment_id"] as? String == "7")
            #expect((link["uc_table_prefix"] as? [String: String])?["spans_table_name"] == Self.tables[.traces])
            #expect(StorageStubURLProtocol.requests(host: host)
                .allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer databricks-token" })
        }

        @Test
        func aLinkedExperimentIsUsedWithoutCreatingAnything() async throws {
            defer { StorageStubURLProtocol.reset(host: host) }
            let prepared =
                try await prepare(
                    experiment: #"{"experiment":{"experiment_id":"7","lifecycle_stage":"active","tags":[{"key":"mlflow.experiment.databricksTraceDestinationPath","value":"main.ops.dahlia_v0"}]}}"#
                )
            #expect(prepared.tables == Self.tables)
            #expect(paths == ["GET /api/2.0/preview/scim/v2/Me", "GET /api/2.0/mlflow/experiments/get-by-name"])
        }

        @Test
        func aSetupThatStoppedHalfwayResumesWithTheSameExperiment() async throws {
            defer { StorageStubURLProtocol.reset(host: host) }
            _ =
                try await prepare(
                    experiment: #"{"experiment":{"experiment_id":"7","lifecycle_stage":"active","tags":[{"key":"dahlia.desktop.traceDestination","value":"main.ops.dahlia_v0"}]}}"#
                )
            #expect(!paths.contains("POST /api/2.0/mlflow/experiments/create"))
            #expect(paths.contains("POST /api/5.0/mlflow/tracing/locations"))
            #expect(paths.contains("POST /api/5.0/mlflow/experiments/7/trace-location:link"))
        }

        @Test(arguments: [
            #"{"experiment":{"experiment_id":"7","lifecycle_stage":"active","tags":[{"key":"mlflow.experiment.databricksTraceDestinationPath","value":"other.ops.dahlia_v0"}]}}"#,
            #"{"experiment":{"experiment_id":"7","lifecycle_stage":"active","tags":[]}}"#,
            #"{"experiment":{"experiment_id":"7","lifecycle_stage":"active","tags":[{"key":"dahlia.desktop.traceDestination","value":"other.ops.dahlia_v0"}]}}"#,
        ])
        func anExperimentLinkedElsewhereOrNotDahliasStopsTheSetup(experiment: String) async {
            defer { StorageStubURLProtocol.reset(host: host) }
            await #expect(throws: OTelDestinationError.experimentConflict(Self.experiment)) { try await prepare(experiment: experiment) }
            #expect(!paths.contains { $0.hasPrefix("POST") })
        }

        @Test
        func withoutAWarehouseNothingIsCreated() async {
            defer { StorageStubURLProtocol.reset(host: host) }
            await #expect(throws: OTelDestinationError.warehouseRequired) {
                try await prepare(
                    experiment: #"{"experiment":{"experiment_id":"7","lifecycle_stage":"active","tags":[{"key":"dahlia.desktop.traceDestination","value":"main.ops.dahlia_v0"}]}}"#,
                    warehouses: #"{"warehouses":[{"id":"gone","state":"DELETED"}]}"#
                )
            }
            #expect(!paths.contains("POST /api/5.0/mlflow/tracing/locations"))
        }

        private static func experimentJSON(tag: String = mlflowTag, destination: String = Self.destination, lifecycle: String = "active") -> String {
            """
            {"experiment":{"experiment_id":"7","lifecycle_stage":"\(lifecycle)","tags":[{"key":"\(tag)","value":"\(destination)"}]}}
            """
        }

        private static let mlflowTag = "mlflow.experiment.databricksTraceDestinationPath"
        private static let dahliaTag = "dahlia.desktop.traceDestination"

        @Test(arguments: ["RESOURCE_ALREADY_EXISTS", "ALREADY_EXISTS"], [mlflowTag, dahliaTag])
        func concurrentCreationReusesOrResumesTheWinner(code: String, tag: String) async throws {
            defer { StorageStubURLProtocol.reset(host: host) }
            let prepared = try await prepare(
                experiment: nil, subsequentExperiment: Self.experimentJSON(tag: tag),
                createResponse: .json("{\"error_code\":\"\(code)\"}", status: 400)
            )
            #expect(prepared.tables == Self.tables)
            #expect(paths.filter { $0.contains("get-by-name") }.count == 2)
            #expect(paths.filter { $0.contains("experiments/create") }.count == 1)
            #expect(paths.contains("POST /api/5.0/mlflow/tracing/locations") == (tag == Self.dahliaTag))
        }

        @Test(arguments: [Self.mlflowTag, Self.dahliaTag, "unrelated"])
        func concurrentCreationStillRejectsConflictingWinners(tag: String) async {
            defer { StorageStubURLProtocol.reset(host: host) }
            await #expect(throws: OTelDestinationError.experimentConflict(Self.experiment)) {
                try await prepare(
                    experiment: nil, subsequentExperiment: Self.experimentJSON(tag: tag, destination: "other.ops.dahlia_v0"),
                    createResponse: .json(#"{"error_code":"RESOURCE_ALREADY_EXISTS"}"#, status: 409)
                )
            }
            #expect(!paths.contains("POST /api/5.0/mlflow/tracing/locations"))
        }

        @Test(arguments: [400, 409, 500])
        func unrelatedCreateFailuresAreNotRetried(status: Int) async {
            defer { StorageStubURLProtocol.reset(host: host) }
            let body = #"{"error_code":"INTERNAL_ERROR","message":"unavailable"}"#
            await #expect(throws: ProviderStorageError.requestFailed(statusCode: status, message: "unavailable")) {
                try await prepare(experiment: nil, createResponse: .json(body, status: status))
            }
            #expect(paths.filter { $0.contains("get-by-name") }.count == 1)
        }

        @Test(arguments: [true, false])
        func concurrentLinkCompletionRecoversProvisioningFailure(atLocation: Bool) async throws {
            defer { StorageStubURLProtocol.reset(host: host) }
            let failure = StorageStubURLProtocol.Response.json(#"{"error_code":"ALREADY_EXISTS"}"#, status: 409)
            let prepared = try await prepare(
                experiment: Self.experimentJSON(tag: Self.dahliaTag), subsequentExperiment: Self.experimentJSON(),
                locationResponse: atLocation ? failure : Self.created,
                linkResponse: atLocation ? .json("{}") : failure
            )
            #expect(prepared.tables == Self.tables)
            #expect(paths.filter { $0.contains("get-by-name") }.count == 2)
        }

        @Test
        func failedProvisioningWithoutAMatchingLinkStillFails() async {
            defer { StorageStubURLProtocol.reset(host: host) }
            await #expect(throws: ProviderStorageError.requestFailed(statusCode: 409, message: "not linked")) {
                try await prepare(
                    experiment: Self.experimentJSON(tag: Self.dahliaTag),
                    linkResponse: .json(#"{"message":"not linked"}"#, status: 409)
                )
            }
            #expect(paths.filter { $0.contains("trace-location:link") }.count == 1)
        }

        @Test(arguments: [URLError.timedOut, URLError.cannotConnectToHost])
        func aFailedRecoveryLookupPreservesTheSetupError(code: URLError.Code) async {
            defer { StorageStubURLProtocol.reset(host: host) }
            await #expect(throws: OTelDestinationError.warehouseRequired) {
                try await prepare(
                    experiment: Self.experimentJSON(tag: Self.dahliaTag),
                    subsequentResponse: .init(error: URLError(code)), warehouses: #"{"warehouses":[]}"#
                )
            }
            #expect(paths.filter { $0.contains("get-by-name") }.count == 2)
        }

        @Test
        func recoveryLookupCancellationIsPropagated() async {
            defer { StorageStubURLProtocol.reset(host: host) }
            do {
                _ = try await prepare(
                    experiment: Self.experimentJSON(tag: Self.dahliaTag),
                    subsequentResponse: .init(error: URLError(.cancelled)), warehouses: #"{"warehouses":[]}"#
                )
                Issue.record("Expected recovery lookup cancellation")
            } catch {
                #expect((error as? URLError)?.code == .cancelled)
            }
        }

        @Test
        func aFetchedRecoveryConflictStillTakesPrecedence() async {
            defer { StorageStubURLProtocol.reset(host: host) }
            await #expect(throws: OTelDestinationError.experimentConflict(Self.experiment)) {
                try await prepare(
                    experiment: Self.experimentJSON(tag: Self.dahliaTag),
                    subsequentExperiment: Self.experimentJSON(destination: "other.ops.dahlia_v0"),
                    warehouses: #"{"warehouses":[]}"#
                )
            }
        }

        @Test(arguments: [Self.mlflowTag, Self.dahliaTag])
        func deletedExperimentsAreNotReusedOrResumed(tag: String) async {
            defer { StorageStubURLProtocol.reset(host: host) }
            await #expect(throws: OTelDestinationError.experimentDeleted(Self.experiment)) {
                try await prepare(experiment: Self.experimentJSON(tag: tag, lifecycle: "deleted"))
            }
            #expect(!paths.contains { $0.hasPrefix("POST") })
        }

        @Test
        func aDeletedConcurrentWinnerIsNotReused() async {
            defer { StorageStubURLProtocol.reset(host: host) }
            await #expect(throws: OTelDestinationError.experimentDeleted(Self.experiment)) {
                try await prepare(
                    experiment: nil, subsequentExperiment: Self.experimentJSON(lifecycle: "deleted"),
                    createResponse: .json(#"{"error_code":"RESOURCE_ALREADY_EXISTS"}"#, status: 409)
                )
            }
            #expect(!paths.contains("POST /api/5.0/mlflow/tracing/locations"))
        }

        @Test
        func deletionDuringProvisioningIsNotReportedAsReady() async {
            defer { StorageStubURLProtocol.reset(host: host) }
            await #expect(throws: OTelDestinationError.experimentDeleted(Self.experiment)) {
                try await prepare(
                    experiment: Self.experimentJSON(tag: Self.dahliaTag),
                    subsequentExperiment: Self.experimentJSON(lifecycle: "deleted"),
                    linkResponse: .json(#"{"error_code":"INVALID_STATE"}"#, status: 400)
                )
            }
        }

        @Test
        func aUserIDThatIsNotDigitsStopsBeforeAnyChange() async {
            defer { StorageStubURLProtocol.reset(host: host) }
            await #expect(throws: OTelDestinationError.unsupportedUserID) {
                try await prepare(experiment: nil, me: #"{"id":"abc","userName":"me@example.com"}"#)
            }
            #expect(paths == ["GET /api/2.0/preview/scim/v2/Me"])
        }
    }
#endif

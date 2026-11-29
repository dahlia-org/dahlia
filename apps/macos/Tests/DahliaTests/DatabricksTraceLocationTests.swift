import Foundation
import Synchronization
@testable import Dahlia

#if canImport(Testing)
    import Testing

    struct DatabricksTraceLocationTests {
        private let host = "trace-\(UUID().uuidString.lowercased()).example"
        private static let location = DatabricksCatalogSchema("main.ops")!
        private static let destination = "main.ops.dahlia_desktop"
        private static let experiment = "/Users/me@example.com/dahlia-desktop-traces-main.ops"
        private static let tables: [OTLPSignal: String] = [
            .traces: "main.ops.dahlia_desktop_otel_spans", .logs: "main.ops.dahlia_desktop_otel_logs",
            .metrics: "main.ops.dahlia_desktop_otel_metrics",
        ]
        private static let created = StorageStubURLProtocol.Response.json("""
        {"uc_table_prefix":{"catalog_name":"main","schema_name":"ops","table_prefix":"dahlia_desktop",
        "spans_table_name":"main.ops.dahlia_desktop_otel_spans","logs_table_name":"main.ops.dahlia_desktop_otel_logs",
        "metrics_table_name":"main.ops.dahlia_desktop_otel_metrics","location_id":"l1"}}
        """)

        /// Answers the setup's requests; `experiment` is the get-by-name response, nil for none.
        private func prepare(
            experiment: String?,
            warehouses: String =
                #"{"warehouses":[{"id":"w-stopped","state":"STOPPED","enable_serverless_compute":true},{"id":"w-run","state":"RUNNING"}]}"#,
            me: String = #"{"id":"42","userName":"me@example.com"}"#
        ) async throws -> DatabricksTraceLocation {
            let session = StorageStubURLProtocol.session(host: host) { request in
                switch (request.httpMethod, request.url!.path) {
                case ("GET", "/api/2.0/preview/scim/v2/Me"): .json(me)
                case ("GET", "/api/2.0/mlflow/experiments/get-by-name"):
                    experiment.map { .json($0) } ?? .json(#"{"error_code":"RESOURCE_DOES_NOT_EXIST"}"#, status: 404)
                case ("POST", "/api/2.0/mlflow/experiments/create"): .json(#"{"experiment_id":"7"}"#)
                case ("GET", "/api/2.0/sql/warehouses"): .json(warehouses)
                case ("POST", "/api/5.0/mlflow/tracing/locations"): Self.created
                case ("POST", "/api/5.0/mlflow/experiments/7/trace-location:link"): .json("{}")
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
        func aNewSchemaGetsTheSharedTablesAndTheUsersTaggedExperiment() async throws {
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
                "table_prefix": "dahlia_desktop",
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
                    experiment: #"{"experiment":{"experiment_id":"7","tags":[{"key":"mlflow.experiment.databricksTraceDestinationPath","value":"main.ops.dahlia_desktop"}]}}"#
                )
            #expect(prepared.tables == Self.tables)
            #expect(paths == ["GET /api/2.0/preview/scim/v2/Me", "GET /api/2.0/mlflow/experiments/get-by-name"])
        }

        @Test
        func aSetupThatStoppedHalfwayResumesWithTheSameExperiment() async throws {
            defer { StorageStubURLProtocol.reset(host: host) }
            _ =
                try await prepare(
                    experiment: #"{"experiment":{"experiment_id":"7","tags":[{"key":"dahlia.desktop.traceDestination","value":"main.ops.dahlia_desktop"}]}}"#
                )
            #expect(!paths.contains("POST /api/2.0/mlflow/experiments/create"))
            #expect(paths.contains("POST /api/5.0/mlflow/tracing/locations"))
            #expect(paths.contains("POST /api/5.0/mlflow/experiments/7/trace-location:link"))
        }

        @Test(arguments: [
            #"{"experiment":{"experiment_id":"7","tags":[{"key":"mlflow.experiment.databricksTraceDestinationPath","value":"other.ops.dahlia_desktop"}]}}"#,
            #"{"experiment":{"experiment_id":"7","tags":[]}}"#,
            #"{"experiment":{"experiment_id":"7","tags":[{"key":"dahlia.desktop.traceDestination","value":"other.ops.dahlia_desktop"}]}}"#,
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
                    experiment: #"{"experiment":{"experiment_id":"7","tags":[{"key":"dahlia.desktop.traceDestination","value":"main.ops.dahlia_desktop"}]}}"#,
                    warehouses: #"{"warehouses":[{"id":"gone","state":"DELETED"}]}"#
                )
            }
            #expect(!paths.contains("POST /api/5.0/mlflow/tracing/locations"))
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

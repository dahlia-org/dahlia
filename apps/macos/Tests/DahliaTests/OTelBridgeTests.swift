import DahliaAI
import DahliaFoundation
import Foundation
@testable import Dahlia
@testable import DahliaProviderAccounts
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct OTelBridgeTests {
        static func collector() -> OTelCollector {
            OTelCollector(prepare: { account in
                OTLPDestination(
                    account: account, endpoints: [:], accessToken: { _ in "token" }, resource: [:], summary: nil
                )
            }, exportInterval: .seconds(3600))
        }

        @Test(arguments: [false, true], ["start", "message"])
        func unsupportedContextDoesNotFailTheTurn(cancelled: Bool, kind: String) async throws {
            let transport = TestPiTransport()
            let collector = Self.collector()
            await collector.apply(.databricks(connectionID: UUID()))
            await collector.waitForPreparation()
            let pi = TestPiRuntime(collector: collector) { _ in transport }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let connection = try await pi.service.connect(.init(mode: .chat, cwd: pi.rootURL), chatBridge: { _, _ in
                if cancelled { throw CancellationError() }
                throw PiRuntimeError.invalidProtocolResponse
            })
            await transport.emit(TestPiTransport.bridgeRequest(
                id: "otel-context", method: "otel_context", payload: .object(["kind": .string(kind)])
            ))
            let answer = await transport.command("extension_ui_response")
            #expect(answer["cancelled"] != .bool(true))
            #expect(await connection.takeBridgeError() == nil)
            await pi.service.close(connection)
            await collector.apply(nil)
        }

        @Test(arguments: [false, true])
        func supportedContextStillReachesTheExporter(switched: Bool) async throws {
            let transport = TestPiTransport()
            let collector = Self.collector()
            await collector.apply(.databricks(connectionID: UUID()))
            await collector.waitForPreparation()
            let pi = TestPiRuntime(collector: collector) { _ in transport }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let parent = "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01"
            let connection = try await pi.service.connect(.init(mode: .chat, cwd: pi.rootURL), chatBridge: { _, _ in
                .object(["traceparent": .string(parent)])
            })
            if switched {
                await collector.apply(.databricks(connectionID: UUID()))
                await collector.waitForPreparation()
            }
            await transport.emit(TestPiTransport.bridgeRequest(id: "otel-context", method: "otel_context", payload: .object([:])))
            let answer = await transport.command("extension_ui_response")
            #expect((answer["value"]?.stringValue?.contains(parent) == true) == !switched)
            #expect(await connection.takeBridgeError() == nil)
            await pi.service.close(connection)
            await collector.apply(nil)
        }
    }
#endif

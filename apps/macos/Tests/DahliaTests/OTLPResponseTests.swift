import DahliaFoundation
import Foundation
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaProviderAccounts
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct OTLPResponseTests {
        @Test
        func requestFramingHasItsOwnBudget() {
            let head = "POST /v1/traces HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"
            var request = Data(head.utf8)
            request.append(Data(repeating: 0x31, count: OTLPReceiver.maximumRequestBytes))
            #expect(OTLPReceiver.Request.parse(request) == .failed(413))
            let declared = String(OTLPReceiver.maximumBodyBytes + 1, radix: 16)
            #expect(OTLPReceiver.Request.parse(Data((head + declared + "\r\n").utf8)) == .failed(413))
        }

        @Test
        func responseDecodesPartialSuccessWithoutServerText() throws {
            #expect(try !OTLPExportResponse.hasRejectedRecords(Data()))
            #expect(try !OTLPExportResponse.hasRejectedRecords(Data([0x0A, 0x02, 0x08, 0x00])))
            #expect(try OTLPExportResponse.hasRejectedRecords(Data([0x0A, 0x02, 0x08, 0x03])))
            #expect(throws: (any Error).self) {
                try OTLPExportResponse.hasRejectedRecords(Data([0x0A, 0x04, 0x08]))
            }
        }

        @Test(arguments: [403, 404, 500], [false, true])
        func oversizedErrorBodiesPreserveHTTPStatus(code: Int, announced: Bool) async throws {
            let host = "otel-error-\(UUID().uuidString.lowercased()).example"
            let errorBody = Data(repeating: 1, count: 64 * 1024 + 1)
            let session = StorageStubURLProtocol.session(host: host) { _ in
                .init(status: code, headers: announced ? ["Content-Length": String(errorBody.count)] : [:], body: errorBody)
            }
            let collector = OTelCollector(session: session, prepare: { account in
                OTLPDestination(
                    account: account, endpoints: [.traces: .init(url: URL(string: "https://\(host)/v1/traces")!, headers: [:])],
                    accessToken: { _ in "token" }, resource: [:], summary: nil
                )
            }, exportInterval: .seconds(3600))
            await collector.apply(.databricks(connectionID: UUID()))
            await collector.waitForPreparation()
            let launch = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            _ = await collector.receive(.traces, authorization: "Bearer \(launch.secret)", body: Data([1]))
            await collector.exportNow()
            let status = await collector.status.signals[.traces]
            let expected = switch code {
            case 403: L10n.tracingPermissionDenied
            case 404: L10n.tracingSignalNotAccepted
            default: L10n.tracingRequestFailed(code)
            }
            #expect(status?.lastFailure == expected)
            #expect(status?.lastSuccess == nil)
            #expect(status?.dropped == 1)
            #expect(StorageStubURLProtocol.requests(host: host).count == 1)
            await collector.apply(nil)
            session.invalidateAndCancel()
            StorageStubURLProtocol.reset(host: host)
        }

        @Test(arguments: OTLPSignal.allCases, [false, true])
        func partialRejectionsAndOversizedResponsesAreVisible(signal: OTLPSignal, oversized: Bool) async throws {
            let host = "otel-response-\(UUID().uuidString.lowercased()).example"
            let session = StorageStubURLProtocol.session(host: host) { _ in
                .init(body: oversized ? Data(repeating: 1, count: 64 * 1024 + 1) : Data([0x0A, 0x02, 0x08, 0x03]))
            }
            let account = ProviderAccount.databricks(connectionID: UUID())
            let collector = OTelCollector(session: session, prepare: { account in
                OTLPDestination(
                    account: account, endpoints: [signal: .init(url: URL(string: "https://\(host)/v1/\(signal.rawValue)")!, headers: [:])],
                    accessToken: { _ in "token" }, resource: [:], summary: nil
                )
            }, exportInterval: .seconds(3600))
            await collector.apply(account)
            await collector.waitForPreparation()
            let launch = try #require(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false))
            _ = await collector.receive(signal, authorization: "Bearer \(launch.secret)", body: Data([1]))
            await collector.exportNow()
            let status = await collector.status.signals[signal]
            #expect(status?.lastSuccess == nil)
            #expect(status?.lastFailure != nil)
            if !oversized { #expect(status?.lastFailure == L10n.tracingPartiallyRejected) }
            #expect(status?.dropped == 1)
            #expect(StorageStubURLProtocol.requests(host: host).count == 1)
            await collector.apply(nil)
            session.invalidateAndCancel()
            StorageStubURLProtocol.reset(host: host)
        }
    }
#endif

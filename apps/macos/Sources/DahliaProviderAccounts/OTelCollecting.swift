import DahliaDomain
import DahliaFoundation
import Foundation

package struct OTelSignalStatus: Equatable, Sendable {
    package var lastSuccess: Date?
    package var lastFailure: String?
    package var dropped = 0

    package init(lastSuccess: Date? = nil, lastFailure: String? = nil, dropped: Int = 0) {
        self.lastSuccess = lastSuccess
        self.lastFailure = lastFailure
        self.dropped = dropped
    }
}

package struct OTelStatus: Equatable, Sendable {
    package var account: ProviderAccount?
    package var isPreparing = false
    package var error: String?
    /// The Databricks account has no catalog and schema yet, which Settings offers to choose.
    package var needsCatalogSchema = false
    package var summary: String?
    package var signals: [OTLPSignal: OTelSignalStatus] = [:]

    package init(
        account: ProviderAccount? = nil,
        isPreparing: Bool = false,
        error: String? = nil,
        needsCatalogSchema: Bool = false,
        summary: String? = nil,
        signals: [OTLPSignal: OTelSignalStatus] = [:]
    ) {
        self.account = account
        self.isPreparing = isPreparing
        self.error = error
        self.needsCatalogSchema = needsCatalogSchema
        self.summary = summary
        self.signals = signals
    }
}

package protocol OTelCollecting: Sendable {
    var status: OTelStatus { get async }
    func setContent(_ item: OTelContent, isOn: Bool)
    func apply(_ account: ProviderAccount?, prepare: (@Sendable (ProviderAccount) async throws -> OTLPDestination?)?) async
}

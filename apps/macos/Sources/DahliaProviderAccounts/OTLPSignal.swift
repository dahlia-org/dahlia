import Foundation

package enum OTLPSignal: String, CaseIterable, Sendable {
    case traces
    case logs
    case metrics
}

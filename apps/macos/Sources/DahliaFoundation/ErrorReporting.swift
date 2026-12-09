/// A best-effort diagnostic sink; adapters sanitize errors and sources before external delivery.
package protocol ErrorReporting: Sendable {
    func capture(_ error: any Error, source: String)
}

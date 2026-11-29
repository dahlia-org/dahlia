import Foundation

protocol AgentTransport: Sendable {
    func sendLine(_ data: Data) async throws
    func receiveLine() async throws -> Data?
    func close() async
}

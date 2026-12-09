import DahliaDomain

package extension ChatSessionEngine {
    func configureHistory(dbQueue: any WriteDatabase) async throws {
        try await configureHistory(ChatThreadStore(dbQueue: dbQueue))
    }
}

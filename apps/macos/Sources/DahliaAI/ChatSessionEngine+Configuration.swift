import DahliaDomain

package extension ChatSessionEngine {
    func configureHistory(dbQueue: AppDataStore) async throws {
        try await configureHistory(ChatThreadStore(dbQueue: dbQueue))
    }
}

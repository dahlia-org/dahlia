package extension ChatSessionModel {
    func publishStreamingOutput(
        itemID: String,
        using updateLimiter: ChatStreamingUpdateLimiter
    ) {
        activeOutputItemIDs.insert(itemID)
        turnOutputGeneration &+= 1
        let wasAwaitingOutput = isAwaitingTurnOutput
        updateLimiter.submit(force: wasAwaitingOutput)
        if wasAwaitingOutput {
            isAwaitingTurnOutput = false
        }
    }

    func completeStreamingOutput(
        itemID: String,
        using updateLimiter: ChatStreamingUpdateLimiter
    ) {
        activeOutputItemIDs.remove(itemID)
        updateLimiter.submit(force: true)
        isAwaitingTurnOutput = activeOutputItemIDs.isEmpty
    }
}

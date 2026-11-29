import Foundation

struct AgentRequest {
    let model: String?
    let requiresExactModel: Bool
    let requiresImageInput: Bool
    let reasoningEffort: String
    let developerInstructions: String
    let inputs: [AgentInput]
    let outputSchema: Data

    init(
        model: String?,
        requiresExactModel: Bool = false,
        requiresImageInput: Bool = false,
        reasoningEffort: String = ReasoningEffortOption.defaultValue,
        developerInstructions: String,
        inputs: [AgentInput],
        outputSchema: Data
    ) {
        self.model = model
        self.requiresExactModel = requiresExactModel
        self.requiresImageInput = requiresImageInput
        self.reasoningEffort = reasoningEffort
        self.developerInstructions = developerInstructions
        self.inputs = inputs
        self.outputSchema = outputSchema
    }
}

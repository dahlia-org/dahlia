import DahliaFoundation
import Foundation

package struct AgentRequest {
    package let model: String?
    package let requiresExactModel: Bool
    package let requiresImageInput: Bool
    package let reasoningEffort: String
    package let developerInstructions: String
    package let inputs: [AgentInput]
    package let outputSchema: Data

    package init(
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

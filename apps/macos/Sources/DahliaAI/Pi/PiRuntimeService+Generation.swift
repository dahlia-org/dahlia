import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import os

package extension PiRuntimeService {

    // MARK: Structured generation

    /// Returns one JSON object that matches `request.outputSchema`. Refusals, Markdown, truncated, and empty
    /// replies fail instead of reaching a Markdown fallback.
    func generate(
        _ request: AgentRequest,
        beforeSend: @escaping @Sendable () async throws -> Void = {}
    ) async throws -> String {
        let model: AIModel
        do {
            model = try await Self.resolvedModel(for: request, in: models(forceRefresh: false), directory: directory)
        } catch PiRuntimeError.requestedModelUnavailable {
            // The account may have gained the model since the catalog was cached.
            model = try await Self.resolvedModel(for: request, in: models(forceRefresh: true), directory: directory)
        }
        let inputs = model.supportsImages ? request.inputs : request.inputs.filter { !$0.isImageRelated }
        let workURL = FileManager.default.temporaryDirectory.appending(path: "dahlia-pi-\(UUID().uuidString)", directoryHint: .isDirectory)
        try PiAgentDirectoryLocator.createPrivateDirectory(workURL)
        defer { try? FileManager.default.removeItem(at: workURL) }
        let schemaURL = workURL.appending(path: "output-schema.json")
        try request.outputSchema.write(to: schemaURL)

        let instructions = request.developerInstructions + """


        # Output
        Do not call tools. Reply with only one JSON object, without Markdown fences, that matches this JSON Schema:
        \(String(decoding: request.outputSchema, as: UTF8.self))
        """
        let arguments = [
            "--no-session", "--no-tools",
            "--model", model.model, "--thinking", Self.thinkingLevel(request.reasoningEffort),
        ]
        var environment = ["PI_OUTPUT_JSON_SCHEMA": schemaURL.path]
        if Self.supportsStrictSchema(model: model.model) { environment["PI_OUTPUT_STRICT_SCHEMA"] = "1" }

        let connection = try await connect(
            .init(mode: .summary, cwd: workURL, arguments: arguments, environment: environment, privateSystemPrompt: instructions)
        )
        let prompt = Self.prompt(inputs)
        let result = await Result {
            try await PiRPCConnection.withTimeout(Self.summaryTimeout) {
                try await beforeSend()
                try Task.checkCancellation()
                _ = try await connection.request("prompt", prompt)
                return try await Self.finalAssistantText(connection.events)
            }
        }
        // A failed sign-in or token refresh explains the failure better than the provider error it caused.
        let bridgeError = await connection.takeBridgeError()
        await close(connection)
        if case .failure = result, let bridgeError { throw bridgeError }
        try Task.checkCancellation()
        return try Self.jsonObjectText(result.get())
    }

    /// A model to run instead of saved ones that could not run: the first listed on the account's own providers,
    /// that is none of them and on no provider whose sign-in failed. The saved settings stay as they are.
    func substituteModel(for failures: [GenerationModelFallback.Failure], requiresImageInput: Bool) async -> String? {
        guard let listedModels = try? await models() else { return nil }
        let models = listedModels.filter { !requiresImageInput || $0.supportsImages }
        let failures = failures.map {
            GenerationModelFallback.Failure(
                model: Self.matchingModel($0.model, in: models, directory: directory)?.model ?? $0.model,
                signInFailed: $0.signInFailed
            )
        }
        let signedOut = Set(failures.filter(\.signInFailed).map { $0.model.prefix { $0 != "/" } })
        return models.first { model in
            PiProviderConfiguration.isOwnProvider(model.model.prefix { $0 != "/" }, directory: directory)
                && !failures.contains { $0.model == model.model }
                && !signedOut.contains(model.model.prefix { $0 != "/" })
        }?.model
    }

    /// Matches a `provider/id` reference exactly, or a Codex-era bare model name by its ID suffix
    /// (`gpt-6-luna` → `openai/gpt-6-luna` or `…/system.ai.gpt-6-luna`). An exact-model request whose model is
    /// missing fails as unavailable; any other request falls back to the first suitable model.
    /// Picks a model the user did not name: among the account's own providers whenever one fits, and only then among the
    /// workspaces added in Agents settings, which serve another organization's gateway.
    nonisolated static func ownProvidersFirst<Value>(
        _ models: [AIModel],
        directory: ProviderAccountDirectory = ProviderAccountDirectory(),
        _ pick: ([AIModel]) -> Value?
    ) -> Value? {
        pick(models.filter { PiProviderConfiguration.isOwnProvider($0.model.prefix { $0 != "/" }, directory: directory) }) ?? pick(models)
    }

    nonisolated static func resolvedModel(
        for request: AgentRequest,
        in models: [AIModel],
        directory: ProviderAccountDirectory = ProviderAccountDirectory()
    ) throws -> AIModel {
        let suitable = request.requiresImageInput ? models.filter(\.supportsImages) : models
        if let requested = request.model?.nilIfBlank {
            if let match = matchingModel(requested, in: suitable, directory: directory) { return match }
            if request.requiresExactModel { throw PiRuntimeError.requestedModelUnavailable(requested) }
        }
        guard let fallback = ownProvidersFirst(suitable, directory: directory, \.first) else {
            throw PiRuntimeError.requestedModelUnavailable(request.model ?? "")
        }
        return fallback
    }

    /// The model a saved value names: the exact `provider/id`, or for a Codex-era bare name the model whose ID ends with it.
    nonisolated static func matchingModel(
        _ saved: String,
        in models: [AIModel],
        directory: ProviderAccountDirectory = ProviderAccountDirectory()
    ) -> AIModel? {
        let saved = saved.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !saved.isEmpty else { return nil }
        if let exact = models.first(where: { $0.model == saved }) { return exact }
        guard !saved.contains("/") else { return nil }
        return ownProvidersFirst(models.filter { $0.model.hasSuffix("/\(saved)") || $0.model.hasSuffix(".\(saved)") }, directory: directory, \.first)
    }

    /// Models whose API the extension can make enforce the schema (OpenAI Responses, Claude Messages, Gemini).
    nonisolated static func supportsStrictSchema(model: String) -> Bool {
        if ["openai/", "anthropic/", "dahlia/"].contains(where: { model.hasPrefix($0) }) { return true }
        // A Unity AI Gateway (named by its workspace host) also serves other models (GLM, Kimi) as OpenAI Responses on
        // its MLflow route, which takes no strict schema.
        let parts = model.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, PiProviderConfiguration.isAddedWorkspace(parts[0]) else { return false }
        return ["system.ai.gpt-", "system.ai.claude-", "system.ai.gemini-"].contains { parts[1].hasPrefix($0) }
    }

    nonisolated static func thinkingLevel(_ effort: String) -> String { PiMessageCodec.thinkingLevel(effort) }
    nonisolated static func prompt(_ inputs: [AgentInput]) -> [String: JSONValue] { PiMessageCodec.prompt(inputs) }
    nonisolated static func piImage(dataURI: String) -> JSONValue? { PiMessageCodec.piImage(dataURI: dataURI) }
    nonisolated static func finalAssistantText(_ events: AsyncThrowingStream<JSONValue, any Error>) async throws -> String {
        try await PiMessageCodec.finalAssistantText(events)
    }

    nonisolated static func assistantText(_ message: [String: JSONValue]?, allowEmpty: Bool = false) throws -> String {
        try PiMessageCodec.assistantText(message, allowEmpty: allowEmpty)
    }

    nonisolated static func signInError(provider: String?) -> PiRuntimeError { PiMessageCodec.signInError(provider: provider) }
    nonisolated static func isAuthenticationFailure(_ detail: String?) -> Bool { PiMessageCodec.isAuthenticationFailure(detail) }
    nonisolated static func jsonObjectText(_ text: String) throws -> String { try PiMessageCodec.jsonObjectText(text) }

    // MARK: Defaults
}

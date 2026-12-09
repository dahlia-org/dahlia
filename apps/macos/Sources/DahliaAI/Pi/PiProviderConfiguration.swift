import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation

/// Writes the account's `models.json` and `mcp.json`. Subscription providers use Pi's built-in catalog.
package enum PiProviderConfiguration {
    /// Pi provider IDs whose models Dahlia offers. Pi lists only those with credentials.
    package static func providerIDs(in directory: ProviderAccountDirectory) -> [String] {
        PiSubscription.allCases.map(\.rawValue) + bridgedProviderIDs(in: directory)
    }

    /// Providers whose credential the app holds, which the extension resolves through the bridge for each use.
    package static func bridgedProviderIDs(in directory: ProviderAccountDirectory) -> [String] {
        directory.modelAccounts.map { directory.piProviderID(for: $0) }
    }

    /// The Pi provider ID every Databricks account used before each connection was named by its host. Saved settings
    /// that name it move to the host once (`ProviderIDMigration`).
    package static let legacyDatabricksProviderID = ProviderAccount.legacyDatabricksProviderID
    /// Whether a Pi provider ID names a workspace added in Agents settings: its host, the only provider IDs with a dot
    /// (Pi's own and Dahlia's, such as `openai` and `databricks`, have none; Agents settings refuses dotless hosts).
    package static func isAddedWorkspace(_ providerID: some StringProtocol) -> Bool {
        providerID.contains(".")
    }

    /// Pi's own providers and the account's provider accounts, which model choices prefer over a workspace added
    /// before every Databricks connection was a provider account.
    package static func isOwnProvider(_ providerID: some StringProtocol, directory: ProviderAccountDirectory) -> Bool {
        !isAddedWorkspace(providerID)
            || directory.databricksConnections().contains { $0.piProviderID == String(providerID) }
    }

    /// The model a Databricks connection starts with, and the image analysis default it offers, by its name in any
    /// gateway.
    package static let databricksDefaultModel = "system.ai.claude-haiku-5-5"

    /// Writes these providers to `models.json`, keeping the others (such as the workspaces added in Agents settings).
    package static func write(_ providers: [String: JSONValue], agentURL: URL) throws {
        try updateProviders(agentURL: agentURL) { $0.merge(providers) { $1 } }
    }

    package static func updateProviders(agentURL: URL, _ change: (inout [String: JSONValue]) -> Void) throws {
        var providers = recordedProviders(agentURL: agentURL)
        change(&providers)
        try write(.object(["providers": .object(providers)]), to: agentURL.appending(path: "models.json"))
    }

    /// The account's MCP servers for Pi. They hold no credentials; an entry's `auth.provider` takes a bridged provider's.
    package static func writeMCPServers(_ servers: [String: JSONValue], agentURL: URL) throws {
        try write(.object(["mcpServers": .object(servers)]), to: agentURL.appending(path: "mcp.json"))
    }

    private static func write(_ value: JSONValue, to url: URL) throws {
        // Sorted keys keep the providers' order, and so Pi's model list, the same for the same content.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(value)
        guard FileManager.default.contents(atPath: url.path) != data else { return }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// A Unity AI Gateway model that Pi can run, as Agents settings lists it. Only the models turned on go to
    /// `models.json`, which has no per-model switch of its own.
    package struct DatabricksModel: Equatable, Sendable {
        /// The Pi provider: the gateway's workspace host.
        package let providerID: String
        /// Whether the app holds the gateway's credential (a provider account), rather than Pi (a workspace added
        /// before every Databricks connection was a provider account).
        package var isProviderAccount = false
        package let id: String
        package let name: String
        /// Every model starts off except a provider account's `onByDefault` one (its first model when the gateway does
        /// not serve that one, so a new connection starts with a model); the account's choice wins.
        package var isOnByDefault: Bool
        /// The Pi model entry.
        package let definition: [String: JSONValue]

        /// How Pi and the saved settings name the model.
        package var reference: String {
            "\(providerID)/\(id)"
        }

        package func isOn(_ choices: [String: Bool]) -> Bool {
            choices[reference] ?? isOnByDefault
        }

        package init(
            providerID: String,
            isProviderAccount: Bool = false,
            id: String,
            name: String,
            isOnByDefault: Bool,
            definition: [String: JSONValue]
        ) {
            self.providerID = providerID
            self.isProviderAccount = isProviderAccount
            self.id = id
            self.name = name
            self.isOnByDefault = isOnByDefault
            self.definition = definition
        }
    }

    /// The gateway's models built from the bundled `databricks-models.json`. `services` is the gateway's model list
    /// from Unity Catalog (`PiRuntimeService.modelServices`, saved by `saveGatewayServices`); without it, before the gateway first
    /// answers, the bundled `models` stand in.
    ///
    /// A model's fields are its generated name, then every template whose `match` glob fits its name without
    /// `system.ai.` in file order, then the image input the gateway reports, then its own `models` entry; each replaces
    /// whole top-level fields. A model needs a route (`baseUrl`) whose `gatewayApi` the service serves. The list follows
    /// the first matching template, then the `models` order, then the ID in descending numeric order.
    /// A workspace added in Agents settings names its models with its host's first label, since another gateway can
    /// serve the same model.
    package static func databricksModels(
        workspaceURL: URL,
        services: [JSONValue]? = nil,
        providerID: String,
        isProviderAccount: Bool = false,
        catalogData data: Data
    ) throws -> [DatabricksModel] {
        guard let catalog = try JSONDecoder().decode(JSONValue.self, from: data).objectValue,
              let templates = catalog["templates"]?.arrayValue?.compactMap(\.objectValue),
              let entries = catalog["models"]?.arrayValue?.compactMap(\.objectValue)
        else { throw PiRuntimeError.invalidProtocolResponse }
        let listed = entries.compactMap { $0["id"]?.stringValue }
        let overrides = Dictionary(zip(listed, entries), uniquingKeysWith: { first, _ in first })
        let order = Dictionary(zip(listed, listed.indices), uniquingKeysWith: { first, _ in first })
        let available: [(id: String, apiTypes: Set<String>?, imageInput: Bool?)] = services?.compactMap { value in
            guard let service = value.objectValue, let name = service["name"]?.stringValue?.split(separator: "/").last,
                  // Pi's agent calls tools.
                  service["capabilities"]?.objectValue?["function_calling"]?.boolValue != false
            else { return nil }
            return (
                String(name),
                // A service that leaves its API types out serves any route, as one that leaves out `function_calling` calls tools.
                service["supported_api_types"]?.arrayValue.map { Set($0.compactMap(\.stringValue)) },
                service["capabilities"]?.objectValue?["image_input"]?.boolValue
            )
        } ?? listed.map { ($0, nil, nil) }

        let origin = workspaceURL.absoluteString
        var models = available.compactMap { service -> (rank: Int, model: DatabricksModel)? in
            let name = String(service.id.split(separator: ".").last ?? "")
            let matching = templates.indices.filter { templates[$0]["match"]?.stringValue.map { fnmatch($0, name, 0) == 0 } == true }
            guard let rank = matching.first else { return nil }
            var model: [String: JSONValue] = ["id": .string(service.id), "name": .string(displayName(name))]
            for index in matching {
                model.merge(templates[index]) { $1 }
            }
            if let imageInput = service.imageInput {
                model["input"] = .array(imageInput ? [.string("text"), .string("image")] : [.string("text")])
            }
            model.merge(overrides[service.id] ?? [:]) { $1 }
            guard let route = model["baseUrl"]?.stringValue,
                  let gatewayAPI = model["gatewayApi"]?.stringValue,
                  service.apiTypes?.contains(gatewayAPI) ?? true
            else { return nil }
            let isOnByDefault = isProviderAccount && model["onByDefault"]?.boolValue == true
            let modelName = model["name"]?.stringValue ?? service.id
            if !isProviderAccount {
                model["name"] = .string("\(modelName) (\(workspaceURL.host()?.split(separator: ".").first ?? ""))")
            }
            model["baseUrl"] = .string(origin + route)
            for key in ["match", "gatewayApi", "onByDefault"] {
                model[key] = nil
            }
            return (rank, DatabricksModel(
                providerID: providerID,
                isProviderAccount: isProviderAccount,
                id: service.id,
                name: modelName,
                isOnByDefault: isOnByDefault,
                definition: model
            ))
        }.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            let (left, right) = (order[lhs.model.id] ?? .max, order[rhs.model.id] ?? .max)
            if left != right { return left < right }
            return lhs.model.id.compare(rhs.model.id, options: .numeric) == .orderedDescending
        }.map(\.model)
        if isProviderAccount, !models.isEmpty, !models.contains(where: \.isOnByDefault) {
            models[0].isOnByDefault = true
        }
        return models
    }

    /// The account's choices with each provider account's gateway kept usable: when none of a gateway's listed models
    /// is on (the gateway stopped serving the one the account kept on), its default comes back on. Agents settings and
    /// `models.json` read the same result.
    package static func effectiveChoices(_ choices: [String: Bool], for models: [DatabricksModel]) -> [String: Bool] {
        guard models.first?.isProviderAccount == true, !models.contains(where: { $0.isOn(choices) }),
              let fallback = models.first(where: \.isOnByDefault) ?? models.first
        else { return choices }
        return choices.merging([fallback.reference: true]) { $1 }
    }

    /// A Unity AI Gateway provider with the models the account keeps on: a provider account, whose credential is
    /// bridged, or a workspace added before, whose OAuth sign-in Pi keeps. Each model names its gateway route
    /// (Anthropic, codex, MLflow, or Gemini); the provider's `baseUrl` records the workspace.
    package static func databricksProviders(
        _ models: [DatabricksModel],
        choices: [String: Bool],
        workspaceURL: URL,
        providerID: String
    ) -> [String: JSONValue] {
        [providerID: .object([
            "name": .string(providerID),
            "baseUrl": .string(workspaceURL.absoluteString),
            "authHeader": .bool(true),
            "headers": .object(["Databricks-Ai-Gateway-Request-Tags": .string(#"{"source": "dahlia"}"#)]),
            "models": .array(models.filter { $0.isOn(effectiveChoices(choices, for: models)) }.map { .object($0.definition) }),
        ])]
    }

    /// `claude-opus-5-5` reads `Claude Opus 5.5`, and `kimi-k3-1-pro` reads `Kimi K3.1 Pro`.
    package static func displayName(_ name: String) -> String {
        name.split(separator: "-").reduce(into: [String]()) { words, part in
            if part.allSatisfy(\.isNumber), let last = words.last, last.last?.isNumber == true {
                words[words.count - 1] += "." + part
            } else {
                words.append(["gpt", "glm"].contains(part) ? part.uppercased() : part.prefix(1).uppercased() + part.dropFirst())
            }
        }.joined(separator: " ")
    }

    /// Each Unity AI Gateway's model services as it last answered, by provider ID: the source `models.json` is built
    /// from, so activation and model switches need no network. Kept beside `models.json` in the account's directory.
    package static func gatewayServices(agentURL: URL) -> [String: [JSONValue]] {
        guard let data = FileManager.default.contents(atPath: agentURL.appending(path: "gateway-models.json").path),
              let saved = (try? JSONDecoder().decode(JSONValue.self, from: data))?.objectValue
        else { return [:] }
        return saved.compactMapValues(\.arrayValue)
    }

    /// Saves a gateway's answer, unless it yields no model Pi can run (nothing listed, or only services the templates
    /// cannot route): the saved list, or before it the bundled stand-in, keeps serving, so an answer from a sign-in that
    /// cannot browse `system.ai` never leaves the account with no model.
    package static func saveGatewayServices(_ services: [JSONValue], providerID: String, agentURL: URL, catalogData: Data) throws {
        guard let probe = URL(string: "https://\(providerID)"),
              try !databricksModels(workspaceURL: probe, services: services, providerID: providerID, catalogData: catalogData).isEmpty
        else { return }
        var saved = gatewayServices(agentURL: agentURL)
        saved[providerID] = services
        try write(.object(saved.mapValues(JSONValue.array)), to: agentURL.appending(path: "gateway-models.json"))
    }

    private static func recordedProviders(agentURL: URL) -> [String: JSONValue] {
        guard let data = FileManager.default.contents(atPath: agentURL.appending(path: "models.json").path) else { return [:] }
        return (try? JSONDecoder().decode(JSONValue.self, from: data))?.objectValue?["providers"]?.objectValue ?? [:]
    }

    /// Reasoning levels Pi accepts for a model object from `get_available_models`. Pi's `off` keeps Codex's
    /// name `none`, so saved settings still match; `PiRuntimeService.thinkingLevel` maps it back.
    package static func reasoningEfforts(model: [String: JSONValue]) -> [String] {
        guard model["reasoning"]?.boolValue == true else { return [] }
        let map = model["thinkingLevelMap"]?.objectValue ?? [:]
        return ["off", "minimal", "low", "medium", "high", "xhigh", "max"].filter { level in
            if let value = map[level] { return value != .null }
            // Pi exposes xhigh and max only when the model maps them.
            return level != "xhigh" && level != "max"
        }.map { $0 == "off" ? "none" : $0 }
    }

    package static func aiModel(_ model: [String: JSONValue]) -> AIModel? {
        guard let id = model["id"]?.stringValue, let provider = model["provider"]?.stringValue else { return nil }
        let efforts = reasoningEfforts(model: model)
        let reference = "\(provider)/\(id)"
        return AIModel(
            id: reference,
            model: reference,
            displayName: model["name"]?.stringValue ?? id,
            description: "",
            hidden: false,
            isDefault: false,
            supportedReasoningEfforts: efforts.map { ReasoningEffortOption(reasoningEffort: $0, description: "") },
            defaultReasoningEffort: efforts.contains(ReasoningEffortOption.defaultValue)
                ? ReasoningEffortOption.defaultValue
                : efforts.last ?? ReasoningEffortOption.defaultValue,
            inputModalities: model["input"]?.arrayValue?.compactMap(\.stringValue)
        )
    }
}

import Foundation
import FreefallKit
import PiSwiftAI
import PokiCore

/// Which of the two auxiliary models a third-party model backend serves.
enum ThirdPartyModelUse: String, CaseIterable, Identifiable, Sendable {
    case decision, senses

    var id: String { rawValue }

    /// The same names the Models page uses in its pickers: Decisions and Senses.
    var title: String {
        switch self {
        case .decision: AppLocalization.text(LocalizedStringResource("Decisions"))
        case .senses: AppLocalization.text(LocalizedStringResource("Senses"))
        }
    }
}

/// Per-use model settings. Connection details (base URL, API key, API style) are never stored here:
/// both uses read the currently selected chat model's connection at request time.
struct ThirdPartyModelConfig: Codable, Equatable, Sendable {
    var model: String = ""
    /// nil follows the model catalog; true/false is the owner's explicit choice.
    var reasoning: Bool?
    /// Only used by the decision model; nil means Chat Completions (legacy saved configs included).
    var decisionFormat: DecisionAPIFormat?
    var maxRetries: Int = 0
    var timeoutMs: Int = 10_000
    var maxTokens: Int = 400

    var trimmedModel: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isValid: Bool { !trimmedModel.isEmpty }
    var effectiveDecisionFormat: DecisionAPIFormat { decisionFormat ?? .chatCompletions }
}

/// The chat connection the decision and perception models share: the chat's primary base URL, its
/// API key and API style. Built-in providers use their fixed endpoint and own key; Custom Endpoints
/// (including OpenCode Go) use their first address only.
struct SharedChatConnection: Sendable {
    let provider: ModelProvider
    let selectedModelID: String
    let customProvider: CustomProvider?
    let chatModel: Model?
    let baseURL: String
    let apiDescription: String
    let displayName: String
}

enum SharedChatConfig {
    /// Resolves the currently selected chat model's connection. No network and no key read here.
    static func current(in storage: PokiStorage = .live) -> SharedChatConnection? {
        let provider = ModelKeys.selectedProvider(in: storage)
        let selected = ModelKeys.selectedModel(in: storage).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty else { return nil }
        if provider == .custom {
            guard let parsed = CustomProviders.parse(selected),
                  let custom = CustomProviders.provider(parsed.provider, storage: storage),
                  let endpoint = custom.primary else { return nil }
            return SharedChatConnection(provider: .custom, selectedModelID: selected, customProvider: custom,
                                        chatModel: nil, baseURL: endpoint.normalized,
                                        apiDescription: endpoint.sent.name, displayName: custom.displayName)
        }
        guard let model = provider.piModel(selected, storage: storage) else { return nil }
        return SharedChatConnection(provider: provider, selectedModelID: selected, customProvider: nil,
                                    chatModel: model, baseURL: model.baseUrl,
                                    apiDescription: apiName(model.api), displayName: provider.name)
    }

    /// The key or sign-in token of the shared chat connection, read at call time. Never logged.
    @MainActor static func credential(for connection: SharedChatConnection, storage: PokiStorage = .live) async -> String? {
        if let custom = connection.customProvider {
            return CustomProviders.key(custom.id, storage: storage)
        }
        return await credential(provider: connection.provider, piProvider: connection.chatModel?.provider, storage: storage)
    }

    @MainActor static func credential(provider: ModelProvider, piProvider: String?, storage: PokiStorage) async -> String? {
        if provider == .custom { return nil }
        return await ModelCredential.apiKey(for: provider, piProvider: piProvider,
                                            codexService: storage.codexService, codexHome: storage.codexHome,
                                            modelKeysService: storage.keychainService)
    }

    private static func apiName(_ api: Api) -> String {
        switch api {
        case .openAICompletions: AppLocalization.text("Chat Completions")
        case .openAIResponses, .openAICodexResponses, .azureOpenAIResponses: AppLocalization.text("Responses")
        case .anthropicMessages: AppLocalization.text("Messages")
        case .googleGenerativeAI, .googleGeminiCli, .googleVertex: AppLocalization.text("Gemini")
        default: api.rawValue
        }
    }
}

/// Human-readable names for the decision wire formats, shared by the settings rows and logs.
enum DecisionFormatText {
    static func title(_ format: DecisionAPIFormat) -> String {
        switch format {
        case .chatCompletions: AppLocalization.text("Chat Completions (prompt JSON)")
        case .systemOne: AppLocalization.text("System One (Jev)")
        case .openAIDecisions: AppLocalization.text("OpenAI Decisions")
        }
    }

    static func source(automatic: Bool) -> String {
        automatic ? AppLocalization.text("Automatic") : AppLocalization.text("Saved choice")
    }

    static func summary(format: DecisionAPIFormat, automatic: Bool) -> String {
        title(format) + " · " + source(automatic: automatic)
    }
}

/// Storage and requests for the decision and perception models' third-party backends. The model
/// ID and Reasoning are per use; the base URL, API key and API style come from the currently
/// selected chat model. Requests use the same pi model abstraction and SimpleStreamOptions
/// (timeouts, retries, errors) as the chat. Only text is sent.
enum ThirdPartyModels {
    private static func configKey(_ use: ThirdPartyModelUse) -> String { "thirdparty.model.config.\(use.rawValue)" }
    private static func legacyKeyAccount(_ use: ThirdPartyModelUse) -> String { "thirdparty.model.key.\(use.rawValue)" }

    static func defaultConfig(for use: ThirdPartyModelUse) -> ThirdPartyModelConfig {
        ThirdPartyModelConfig(maxRetries: 0, timeoutMs: use == .decision ? 10_000 : 20_000,
                              maxTokens: use == .decision ? 400 : 800)
    }

    static func config(for use: ThirdPartyModelUse, storage: PokiStorage = .live) -> ThirdPartyModelConfig? {
        guard let data = storage.defaults.data(forKey: configKey(use)),
              let config = try? JSONDecoder().decode(ThirdPartyModelConfig.self, from: data) else { return nil }
        return config
    }

    /// The shared chat connection exists and has the credential the request needs.
    static func isConfigured(for use: ThirdPartyModelUse, storage: PokiStorage = .live) -> Bool {
        guard let config = config(for: use, storage: storage), config.isValid,
              let connection = SharedChatConfig.current(in: storage) else { return false }
        if let custom = connection.customProvider {
            return CustomProviders.key(custom.id, storage: storage) != nil
        }
        return connection.chatModel != nil && ModelKeys.hasUsableKey(in: storage)
    }

    /// Saves only the per-use model choices. The pre-refactor per-use Keychain entry is removed;
    /// connection details now always come from the selected chat model.
    static func save(_ config: ThirdPartyModelConfig, for use: ThirdPartyModelUse,
                     storage: PokiStorage = .live) throws {
        var cleaned = config
        cleaned.model = config.trimmedModel
        // nil stays Automatic; only an explicit owner format choice is stored.
        cleaned.decisionFormat = use == .decision ? config.decisionFormat : nil
        guard cleaned.isValid else { throw ThirdPartyModelError.invalidConfig }
        storage.defaults.set(try JSONEncoder().encode(cleaned), forKey: configKey(use))
        Keychain.delete(legacyKeyAccount(use), storage: storage)
        ModelKeys.saved += 1
    }

    /// The decision model: PromptDecider for Chat Completions, SystemOneDecider for System One /
    /// OpenAI Decisions (jev-1.14 and similar). Both use the shared chat endpoint and key.
    static func decider(for use: ThirdPartyModelUse, storage: PokiStorage = .live) -> Decider? {
        guard use == .decision, let config = config(for: use, storage: storage), config.isValid,
              let connection = SharedChatConfig.current(in: storage) else { return nil }
        // The request path, the settings page and the app log all use this one resolution:
        // an explicit typed format wins; otherwise OpenCode decision models use System One and
        // other models use the Chat Completions prompt-JSON path.
        let resolved = DecisionEndpoint.effectiveFormat(saved: config.decisionFormat, model: config.trimmedModel, sharedBaseURL: connection.baseURL)
        let format = resolved.format
        if format == .chatCompletions {
            let logName = config.trimmedModel, logBase = connection.baseURL, logAPI = connection.apiDescription
            Task { @MainActor in
                AppLog.shared.add("decisions", "third-party decision model \(logName) uses Chat Completions (prompt JSON) at \(logBase) via \(logAPI)")
            }
            return PromptDecider(name: config.trimmedModel, maxState: 6000, patience: 8) { prompt, instructions in
                await ask(prompt, instructions: instructions, use: use, storage: storage)
            }
        }
        guard let url = DecisionEndpoint.url(for: format, sharedBaseURL: connection.baseURL) else { return nil }
        let tokenSource: SystemOneDecider.TokenSource = {
            await SharedChatConfig.credential(for: connection, storage: storage)
        }
        let logName = config.trimmedModel, logFormat = format.rawValue, logURL = url.absoluteString
        let logSource = resolved.isAutomatic ? "automatic" : "saved"
        Task { @MainActor in AppLog.shared.add("decisions", "third-party decision model \(logName) uses \(logFormat) (\(logSource)) at \(logURL)") }
        let wireFormat: SystemOneDecider.Format = format == .systemOne ? .systemOne : .openai
        let host = URL(string: connection.baseURL)?.host?.lowercased()
        let headers: [String: String] = host == "opencode.ai"
            ? ["x-opencode-session": UUID().uuidString, "x-opencode-client": "Poki", "User-Agent": "PokiFreeFall/2.0"] : [:]
        return SystemOneDecider(url: url, model: config.trimmedModel, token: "", format: wireFormat,
                                tokenSource: tokenSource, headers: headers,
                                patience: max(2.5, Double(config.timeoutMs) / 1000.0))
    }

    /// Builds the pi model for an auxiliary model ID on the shared chat connection's primary endpoint.
    @MainActor private static func resolveModel(_ config: ThirdPartyModelConfig, use: ThirdPartyModelUse,
                                                 connection: SharedChatConnection, storage: PokiStorage) async -> (model: Model, key: String)? {
        let modelID = config.trimmedModel
        if let custom = connection.customProvider, let endpoint = custom.primary {
            let model = ModelProvider.customModel(modelID, baseUrl: endpoint.normalized,
                                                  api: endpoint.sent.piAPI, reasoning: config.reasoning,
                                                  piProvider: custom.piProvider)
            guard let key = CustomProviders.key(custom.id, storage: storage), !key.isEmpty else { return nil }
            return (model, key)
        }
        guard let chatModel = connection.chatModel else { return nil }
        var resolved: Model?
        if let direct = connection.provider.piModel(modelID, storage: storage) {
            resolved = direct
        } else if [.openai, .deepseek, .openrouter].contains(connection.provider) {
            // OpenAI-compatible built-in providers can serve an auxiliary model ID that is not in
            // their chat picker, using the chat connection's fixed endpoint and protocol.
            resolved = ModelProvider.customModel(modelID, baseUrl: chatModel.baseUrl, api: chatModel.api,
                                                 reasoning: config.reasoning,
                                                 piProvider: connection.provider.piProvider ?? "poki-shared")
        }
        guard let model = resolved,
              let key = await SharedChatConfig.credential(provider: connection.provider, piProvider: model.provider,
                                                          storage: storage), !key.isEmpty else { return nil }
        return (model, key)
    }

    /// One text-only completion through the shared chat connection. nil on any failure; the detail
    /// is logged with the API key redacted and never returned to a caller or written to a file.
    @MainActor static func ask(_ text: String, instructions: String, use: ThirdPartyModelUse,
                    maxTokens: Int? = nil, storage: PokiStorage = .live) async -> String? {
        guard let config = config(for: use, storage: storage), config.isValid else {
            AppLog.shared.add("models", "third-party \(use.rawValue) model is not configured")
            return nil
        }
        guard let connection = SharedChatConfig.current(in: storage),
              let (model, key) = await resolveModel(config, use: use, connection: connection, storage: storage) else {
            AppLog.shared.add("models", "third-party \(use.rawValue) model has no usable shared chat connection")
            return nil
        }
        var options = SimpleStreamOptions()
        options.apiKey = key
        options.maxTokens = maxTokens ?? config.maxTokens
        options.maxRetries = max(0, config.maxRetries)
        options.timeoutMs = max(1_000, config.timeoutMs)
        let sessionID = "poki-freefall-\(use.rawValue)-\(UUID().uuidString)"
        options.headers = openCodeSessionHeaders(model: model, sessionId: sessionID, headers: options.headers)
        options.identity = ClientIdentity(userAgent: .custom("PokiFreeFall/2.0"),
                                          attribution: .value(ClientAttribution(name: "PokiFreeFall",
                                                                                  url: "https://github.com/JosssphZhou/poki")))
        let context = Context(messages: [.user(UserMessage(content: .text(instructions + "\n\n" + text)))])
        func failed(_ why: String) {
            let redacted = why.replacingOccurrences(of: key, with: "…")
            AppLog.shared.add("models", "third-party \(use.rawValue) model gave no answer: \(redacted.prefix(160))")
        }
        do {
            let reply = try await completeSimple(model: model, context: context, options: options)
            guard reply.stopReason != .error, reply.stopReason != .aborted else {
                failed(reply.errorMessage ?? "")
                return nil
            }
            let text = reply.content.compactMap { block -> String? in
                guard case .text(let content) = block else { return nil }
                return content.text
            }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        } catch {
            failed(error.localizedDescription)
            return nil
        }
    }

    /// Model IDs the shared chat connection offers for an auxiliary use. A Custom Endpoint lists
    /// its models live through its `/models` endpoint; built-in providers use their catalog after a
    /// refresh when the key allows. Only IDs are returned; the key stays in Keychain and is sent to
    /// the shared connection's own service.
    @MainActor static func availableModelIDs(storage: PokiStorage = .live) async throws -> [String] {
        guard let connection = SharedChatConfig.current(in: storage) else {
            throw ThirdPartyModelError.noSharedConnection
        }
        if let custom = connection.customProvider, let endpoint = custom.primary {
            let key = CustomProviders.key(custom.id, storage: storage)
            // OpenCode answers different lists on different endpoints (chat base, Go/OpenCode
            // inference catalogs, workspace Console). Read and merge them all so every model
            // the key can use, including its decision models, is offered.
            let host = URLComponents(string: endpoint.normalized)?.host?.lowercased() ?? ""
            if host == "opencode.ai", let merged = await ModelCatalog.openCodeIDs(base: endpoint.normalized, key: key), !merged.isEmpty {
                return merged
            }
            var failure: Error = ModelCatalog.DiscoveryError.invalidAddress
            for address in modelListAddresses(endpoint.normalized) {
                do {
                    let ids = try await ModelCatalog.fetchCustomIDs(address: address, key: key)
                    let sorted = Array(Set(ids.filter { !$0.isEmpty })).sorted()
                    if !sorted.isEmpty { return sorted }
                    failure = ModelCatalog.DiscoveryError.malformed
                } catch is CancellationError { throw CancellationError() }
                catch let error as ModelCatalog.DiscoveryError {
                    failure = error
                    switch error {
                    case .network, .server, .transport: continue
                    default: break
                    }
                    break
                } catch { failure = error; break }
            }
            throw failure
        }
        guard connection.chatModel != nil else { throw ThirdPartyModelError.noSharedConnection }
        // Built-in providers: ask the provider for a fresh list when the key allows; even when the
        // refresh is refused, the models already kept for the provider remain selectable.
        _ = try? await ModelCatalog.refresh(connection.provider, storage: storage)
        let ids = ModelCatalog.all(connection.provider, storage: storage).map(\.id)
        return Array(Set(ids)).sorted()
    }

    /// The shared chat base URL, plus OpenCode Go's `/v1` model list when the shared chat base is
    /// its `/openai/v1` address (Go serves its list beside, not under, that prefix).
    static func modelListAddresses(_ base: String) -> [String] {
        var addresses = [base]
        if let range = base.range(of: "/openai/v1", options: [.backwards, .caseInsensitive]) {
            let alternate = String(base[..<range.lowerBound]) + "/v1"
            if alternate != base { addresses.append(alternate) }
        }
        return addresses
    }

    /// A one-request health check for the settings page; the key is never shown.
    @MainActor static func test(_ use: ThirdPartyModelUse, storage: PokiStorage = .live) async -> String {
        guard let config = config(for: use, storage: storage), config.isValid else {
            return AppLocalization.text("Enter a model ID first.")
        }
        guard let connection = SharedChatConfig.current(in: storage) else {
            return AppLocalization.text("Choose a chat model and add its API key first.")
        }
        let effective = DecisionEndpoint.effectiveFormat(saved: config.decisionFormat, model: config.trimmedModel, sharedBaseURL: connection.baseURL)
        if use == .decision, effective.format != .chatCompletions {
            guard let decider = decider(for: .decision, storage: storage) else {
                return AppLocalization.text("The shared chat Base URL cannot derive this decision endpoint.")
            }
            if let system = decider as? SystemOneDecider {
                switch await system.check(timeout: 20) {
                case .success:
                    return AppLocalization.text("Connection check passed.")
                case .failure(let error):
                    return AppLocalization.text("Connection check failed.") + " " + error.description
                }
            }
        }
        let answer = await ask("Reply with OK only.", instructions: "You are a connection check. Reply with OK only.",
                               use: use, maxTokens: 16, storage: storage)
        return answer == nil
            ? AppLocalization.text("Connection check failed. Check the chat model's URL, API key, model ID and network.")
            : AppLocalization.text("Connection check passed.")
    }
}

enum ThirdPartyModelError: LocalizedError {
    case invalidConfig
    case noSharedConnection

    var errorDescription: String? {
        switch self {
        case .invalidConfig: AppLocalization.text("Enter a model ID.")
        case .noSharedConnection: AppLocalization.text("Choose a chat model and add its API key first.")
        }
    }
}

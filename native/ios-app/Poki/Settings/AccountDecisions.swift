import Foundation
import FreefallKit
import PiSwiftAI
import PokiCore
import SwiftUI

/// A model account as the decision model. Any account the chat can run on can decide: its model is
/// asked in one prompt and its JSON answer is read strictly (PokiCore's `PromptDecider`). An OpenAI
/// API key also offers Luna on OpenAI's Decisions API, which is made for this. The request goes from
/// the iPhone straight to the account's provider, as text only.
enum AccountDecisions {
    /// OpenAI's decision model, on its Decisions API.
    static let luna = "gpt-6-luna"

    /// Custom providers can decide too (each one's models are offered under its own section of the
    /// Decisions picker); custom providers are set up when at least one is saved.
    static func canDecide(_ provider: ModelProvider) -> Bool { provider == .custom || ModelAccounts.canChat(provider) }

    /// The account's models that can decide: Luna first for an OpenAI API key, then its chat models,
    /// the fast ones first.
    static func models(_ provider: ModelProvider) -> [ChatModelChoice] {
        let own = provider == .openai ? [ChatModelChoice(id: luna, name: "GPT-6 Luna")] : []
        return own + ModelCatalog.all(provider).filter { $0.id != luna }
    }

    static func name(_ provider: ModelProvider, _ model: String) -> String {
        models(provider).first { $0.id == model }?.name ?? CustomProviders.parse(model)?.model ?? model
    }

    /// The decider for an account's model. An account that is gone gives no answer when asked, which
    /// is an error for the run and never a guess.
    static func decider(_ provider: ModelProvider, model: String) -> Decider? {
        guard canDecide(provider), !model.isEmpty else { return nil }
        if provider == .openai, model == luna {
            let settings = DeciderSettings(provider: .openai, model: luna)
            if let url = settings.url {
                Task { @MainActor in AppLog.shared.add("decisions", "OpenAI / \(luna) uses openAIDecisions at \(url.absoluteString)") }
            }
            return settings.decider(token: ModelKeys.key(.openai) ?? "")
        }
        if provider == .custom {
            guard let parsed = CustomProviders.parse(model),
                  let custom = CustomProviders.provider(parsed.provider),
                  let endpoint = custom.primary else { return nil }
            // OpenCode Go decision models (jev-1.14, gemini-decision-1, gpt-6-luna-decision) only
            // speak System One on /inference/go/systemone/v1/systemone. The generic prompt path
            // below would post them to the chat completions endpoint, fail, and silently fall back
            // to the chat/planner model. Route them to the typed endpoint with the provider key.
            let resolved = DecisionEndpoint.effectiveFormat(saved: nil, model: parsed.model, sharedBaseURL: endpoint.normalized)
            if resolved.format != .chatCompletions,
               let url = DecisionEndpoint.url(for: resolved.format, sharedBaseURL: endpoint.normalized) {
                let keyProvider = custom.id
                let tokenSource: SystemOneDecider.TokenSource = {
                    await MainActor.run { CustomProviders.key(keyProvider) }
                }
                let headers = ["x-opencode-session": UUID().uuidString,
                               "x-opencode-client": "Poki",
                               "User-Agent": "PokiFreeFall/2.0"]
                let logName = parsed.model, logProvider = custom.displayName, logURL = url.absoluteString
                let wire: SystemOneDecider.Format = resolved.format == .systemOne ? .systemOne : .openai
                let logFormat = resolved.format.rawValue
                Task { @MainActor in AppLog.shared.add("decisions", "custom provider \(logProvider) / \(logName) uses \(logFormat) (automatic) at \(logURL)") }
                return SystemOneDecider(url: url, model: parsed.model, token: "", format: wire,
                                        tokenSource: tokenSource, headers: headers, patience: 8)
            }
            let logName = parsed.model, logProvider = custom.displayName, logBase = endpoint.normalized
            Task { @MainActor in AppLog.shared.add("decisions", "custom provider \(logProvider) / \(logName) uses Chat Completions (prompt JSON) at \(logBase)") }
            return PromptDecider(name: parsed.model, maxState: 6000, patience: 8) { prompt, instructions in
                await askCustom(custom, model: parsed.model, prompt: prompt, instructions: instructions)
            }
        }
        let logProvider = provider.name, logModel = model
        Task { @MainActor in AppLog.shared.add("decisions", "\(logProvider) / \(logModel) uses Chat Completions (prompt JSON)") }
        return PromptDecider(name: model, maxState: 6000, patience: 8) { prompt, instructions in
            await ask(provider, model: model, prompt: prompt, instructions: instructions)
        }
    }

    /// One prompt to a custom provider's chosen model through pi, on its primary address and key.
    /// `id` is the model part of that provider's chat choice (no `custom:<uuid>:` prefix).
    @MainActor
    static func askCustom(_ custom: CustomProvider, model id: String, prompt: String, instructions: String) async -> String? {
        guard let endpoint = custom.primary,
              let key = CustomProviders.key(custom.id), !key.isEmpty else { return nil }
        let model = ModelProvider.customModel(id, baseUrl: endpoint.normalized, api: endpoint.sent.piAPI,
                                              reasoning: nil, piProvider: custom.piProvider)
        var options = SimpleStreamOptions()
        options.apiKey = key
        options.maxTokens = 400
        options.maxRetries = 0
        options.timeoutMs = 10_000
        options.headers = openCodeSessionHeaders(model: model, sessionId: UUID().uuidString, headers: options.headers)
        options.identity = ClientIdentity(userAgent: .custom("PokiFreeFall/2.0"),
                                          attribution: .value(ClientAttribution(name: "PokiFreeFall",
                                                                                  url: "https://github.com/JosssphZhou/poki")))
        let context = Context(messages: [.user(UserMessage(content: .text(instructions + "\n\n" + prompt)))])
        do {
            let reply = try await completeSimple(model: model, context: context, options: options)
            guard reply.stopReason != .error, reply.stopReason != .aborted else {
                AppLog.shared.add("decisions", "\(custom.displayName) gave no decision: \(String((reply.errorMessage ?? "").prefix(160)))")
                return nil
            }
            let text = reply.content.compactMap { block -> String? in
                guard case .text(let content) = block else { return nil }
                return content.text
            }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        } catch {
            AppLog.shared.add("decisions", "\(custom.displayName) gave no decision: \(String(error.localizedDescription.prefix(160)))")
            return nil
        }
    }

    /// One prompt to the account's model through pi, the code the chat runs on. nil when there is no
    /// answer, which is an error for the decider and never a guess. The key is never logged.
    @MainActor
    static func ask(_ provider: ModelProvider, model id: String, prompt: String, instructions: String) async -> String? {
        guard let model = provider.piModel(id), let key = await ModelCredential.apiKey(for: provider, piProvider: model.provider) else { return nil }
        var options = SimpleStreamOptions()
        options.apiKey = key
        options.headers = openCodeSessionHeaders(model: model, sessionId: UUID().uuidString, headers: options.headers)
        options.maxTokens = 400
        options.maxRetries = 0
        options.timeoutMs = 10_000
        let context = Context(messages: [.user(UserMessage(content: .text(instructions + "\n\n" + prompt)))])
        func failed(_ why: String) {
            AppLog.shared.add("decisions", "\(provider.name) gave no decision: \(why.replacingOccurrences(of: key, with: "…").prefix(160))")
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
            }.joined()
            return text.isEmpty ? nil : text
        } catch {
            failed(error.localizedDescription)
            return nil
        }
    }
}

import Foundation
import FreefallKit
import PokiCore

/// What the next Chat request will use, for the Models page's Effective Now section. Read from the
/// same connection helper the request path uses, so the page cannot drift from the actual model.
struct ModelRoutingChat {
    let modelName: String
    let providerName: String
    let baseURL: String?
    let apiStyle: String?
}

/// What the next Decisions request will use. Format and endpoint come from the same
/// DecisionEndpoint.effectiveFormat / url helpers used by ThirdPartyModels and AccountDecisions.
struct ModelRoutingDecision {
    let isOff: Bool
    let isLocal: Bool
    let isConfigured: Bool
    let modelName: String?
    let providerName: String?
    let format: DecisionAPIFormat?
    let formatIsAutomatic: Bool
    let endpoint: String?
    let endpointNote: String?
}

@MainActor
enum ModelRoutingSummary {
    static func chat(storage: PokiStorage = .live) -> ModelRoutingChat? {
        guard ModelKeys.hasUsableKey(in: storage) else { return nil }
        let provider = ModelKeys.selectedProvider(in: storage)
        let selected = ModelKeys.selectedModel(in: storage)
        let connection = SharedChatConfig.current(in: storage)
        if provider == .custom, let parsed = CustomProviders.parse(selected),
           let custom = CustomProviders.provider(parsed.provider, storage: storage) {
            return ModelRoutingChat(modelName: parsed.model, providerName: custom.displayName,
                                    baseURL: connection?.baseURL ?? custom.primary?.normalized,
                                    apiStyle: connection?.apiDescription)
        }
        return ModelRoutingChat(modelName: selected, providerName: provider.name,
                                baseURL: connection?.baseURL, apiStyle: connection?.apiDescription)
    }

    static func decisions(storage: PokiStorage = .live) -> ModelRoutingDecision {
        let pick = ModelPicks.current(.decision, storage: storage)
        switch pick {
        case .off:
            return ModelRoutingDecision(isOff: true, isLocal: false, isConfigured: true, modelName: nil, providerName: nil,
                                        format: nil, formatIsAutomatic: false, endpoint: nil, endpointNote: nil)
        case .local:
            let name = ModelPicks.groups(.decision, storage: storage).flatMap { $0.items }.first { $0.pick == pick }?.name
            return ModelRoutingDecision(isOff: false, isLocal: true, isConfigured: true, modelName: name ?? AppLocalization.text("Local"),
                                        providerName: AppLocalization.text("Local"), format: nil, formatIsAutomatic: false,
                                        endpoint: nil, endpointNote: AppLocalization.text("On this iPhone"))
        case .account(let provider, let id):
            if provider == .custom {
                guard let parsed = CustomProviders.parse(id),
                      let custom = CustomProviders.provider(parsed.provider, storage: storage),
                      let endpoint = custom.primary else {
                    return ModelRoutingDecision(isOff: false, isLocal: false, isConfigured: false, modelName: CustomProviders.parse(id)?.model,
                                                providerName: AppLocalization.text("Auxiliary API"), format: nil, formatIsAutomatic: false,
                                                endpoint: nil, endpointNote: AppLocalization.text("Provider not configured"))
                }
                let effective = DecisionEndpoint.effectiveFormat(saved: nil, model: parsed.model, sharedBaseURL: endpoint.normalized)
                let url = effective.format == .chatCompletions ? endpoint.normalized
                    : DecisionEndpoint.url(for: effective.format, sharedBaseURL: endpoint.normalized)?.absoluteString
                return ModelRoutingDecision(isOff: false, isLocal: false, isConfigured: true, modelName: parsed.model,
                                            providerName: custom.displayName, format: effective.format, formatIsAutomatic: effective.isAutomatic,
                                            endpoint: url, endpointNote: nil)
            }
            if provider == .openai, id == AccountDecisions.luna {
                let settings = DeciderSettings(provider: .openai, model: id)
                return ModelRoutingDecision(isOff: false, isLocal: false, isConfigured: true, modelName: id,
                                            providerName: provider.name, format: .openAIDecisions, formatIsAutomatic: true,
                                            endpoint: settings.url?.absoluteString, endpointNote: nil)
            }
            let base = provider.piModel(id)?.baseUrl
            return ModelRoutingDecision(isOff: false, isLocal: false, isConfigured: true, modelName: id,
                                        providerName: provider.name, format: .chatCompletions, formatIsAutomatic: true,
                                        endpoint: base, endpointNote: nil)
        case .thirdParty:
            guard let config = ThirdPartyModels.config(for: .decision, storage: storage), config.isValid,
                  let connection = SharedChatConfig.current(in: storage) else {
                return ModelRoutingDecision(isOff: false, isLocal: false, isConfigured: false, modelName: nil,
                                            providerName: AppLocalization.text("Auxiliary API"), format: nil, formatIsAutomatic: false,
                                            endpoint: nil, endpointNote: AppLocalization.text("Not configured"))
            }
            let effective = DecisionEndpoint.effectiveFormat(saved: config.decisionFormat, model: config.trimmedModel, sharedBaseURL: connection.baseURL)
            let url = effective.format == .chatCompletions ? connection.baseURL
                : DecisionEndpoint.url(for: effective.format, sharedBaseURL: connection.baseURL)?.absoluteString
            return ModelRoutingDecision(isOff: false, isLocal: false, isConfigured: true, modelName: config.trimmedModel,
                                        providerName: connection.displayName, format: effective.format, formatIsAutomatic: effective.isAutomatic,
                                        endpoint: url, endpointNote: nil)
        default:
            return ModelRoutingDecision(isOff: true, isLocal: false, isConfigured: true, modelName: nil, providerName: nil,
                                        format: nil, formatIsAutomatic: false, endpoint: nil, endpointNote: nil)
        }
    }
}

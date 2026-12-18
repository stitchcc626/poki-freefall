import Foundation

/// The wire format a third-party decision model speaks. Chat Completions uses the prompt-based
/// decision path; System One and OpenAI Decisions use the typed decision APIs.
public enum DecisionAPIFormat: String, CaseIterable, Codable, Sendable, Identifiable {
    case chatCompletions
    case systemOne
    case openAIDecisions

    public var id: String { rawValue }
}

/// Derives a typed decision endpoint from the shared chat model's base URL. No separate decision
/// URL is stored: OpenCode Go's chat base (`…/inference/go`, `…/inference/go/v1` or
/// `…/inference/go/openai/v1`) maps to its System One endpoint
/// (`https://opencode.ai/inference/go/systemone/v1/systemone`) and its OpenAI Decisions endpoint
/// (`https://opencode.ai/inference/go/openai/v1/decisions`).
public enum DecisionEndpoint {
    public static func url(for format: DecisionAPIFormat, sharedBaseURL: String) -> URL? {
        let base = normalized(sharedBaseURL)
        guard !base.isEmpty, let components = URLComponents(string: base),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil else { return nil }
        if let openCode = openCodeURL(format: format, base: base, host: host, path: components.path) {
            return openCode
        }
        switch format {
        case .chatCompletions:
            return nil
        case .openAIDecisions:
            return URL(string: base + "/decisions")
        case .systemOne:
            if let range = base.range(of: "/openai/v1", options: [.backwards, .caseInsensitive]) {
                return URL(string: String(base[..<range.lowerBound]) + "/systemone/v1/systemone")
            }
            if base.lowercased().hasSuffix("/v1") {
                return URL(string: base + "/systemone")
            }
            return URL(string: base + "/systemone/v1/systemone")
        }
    }

    /// The format the named model speaks on this endpoint when the owner did not choose one.
    /// OpenCode's decision models (jev-*, gemini-decision-*, gpt-6-luna-decision) use System One.
    public static func suggestedFormat(model: String, sharedBaseURL: String) -> DecisionAPIFormat? {
        let base = normalized(sharedBaseURL)
        guard let host = URLComponents(string: base)?.host?.lowercased(),
              host == "opencode.ai" || host.hasSuffix(".opencode.ai") else { return nil }
        let lower = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("jev") || lower.contains("decision") { return .systemOne }
        return nil
    }

    /// The format actually used for one request, shared by the request path, the settings page and
    /// the app log. An explicit typed choice wins; otherwise OpenCode decision models are System One
    /// and everything else uses the Chat Completions prompt-JSON path.
    public struct EffectiveFormat: Equatable, Sendable {
        public let format: DecisionAPIFormat
        /// True when the format follows the model/endpoint instead of an explicit owner choice.
        public let isAutomatic: Bool
        public init(format: DecisionAPIFormat, isAutomatic: Bool) {
            self.format = format
            self.isAutomatic = isAutomatic
        }
    }

    public static func effectiveFormat(saved: DecisionAPIFormat?, model: String, sharedBaseURL: String) -> EffectiveFormat {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let suggested = trimmed.isEmpty ? nil : suggestedFormat(model: trimmed, sharedBaseURL: sharedBaseURL)
        if let saved, saved != .chatCompletions { return EffectiveFormat(format: saved, isAutomatic: false) }
        if let suggested { return EffectiveFormat(format: suggested, isAutomatic: true) }
        if let saved { return EffectiveFormat(format: saved, isAutomatic: false) }
        return EffectiveFormat(format: .chatCompletions, isAutomatic: true)
    }

    private static func openCodeURL(format: DecisionAPIFormat, base: String, host: String, path: String) -> URL? {
        guard host == "opencode.ai" || host.hasSuffix(".opencode.ai") else { return nil }
        // OpenCode served Go under both /zen/go and /inference/go (and paygo under /zen or
        // /inference). Its model metadata names the /inference endpoints as canonical, so accept
        // every official Base URL spelling and derive the canonical typed endpoint.
        guard let found = openCodeBase(base) else { return nil }
        let root = found.root
        switch format {
        case .chatCompletions:
            return nil
        case .systemOne:
            return URL(string: root + "/systemone/v1/systemone")
        case .openAIDecisions:
            return URL(string: root + "/openai/v1/decisions")
        }
    }

    /// Returns the canonical plan root for an OpenCode base: /inference (paygo) or
    /// /inference/go (Go). Legacy /zen bases normalize to /inference.
    private static func openCodeBase(_ base: String) -> (root: String, isGo: Bool)? {
        for marker in ["/inference", "/zen"] {
            guard let range = base.range(of: marker, options: .caseInsensitive) else { continue }
            let after = base[range.upperBound...].lowercased()
            guard after == "" || after.hasPrefix("/") else { continue }
            let isGo = after == "/go" || after.hasPrefix("/go/")
            let root = String(base[..<range.lowerBound]) + "/inference" + (isGo ? "/go" : "")
            return (root, isGo)
        }
        return nil
    }

    private static func normalized(_ address: String) -> String {
        var value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }
}

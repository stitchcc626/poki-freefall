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
/// URL is stored: OpenCode Go's chat base (`…/go/openai/v1`) maps to its System One endpoint
/// (`…/go/systemone/v1/systemone`) and its OpenAI Decisions endpoint (`…/go/openai/v1/decisions`).
public enum DecisionEndpoint {
    public static func url(for format: DecisionAPIFormat, sharedBaseURL: String) -> URL? {
        let base = normalized(sharedBaseURL)
        guard !base.isEmpty, let components = URLComponents(string: base),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil else { return nil }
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

    private static func normalized(_ address: String) -> String {
        var value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }
}

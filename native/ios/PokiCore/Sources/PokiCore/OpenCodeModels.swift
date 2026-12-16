import Foundation

/// OpenCode's model catalogs: how their answers are read and merged for the chat, decision and
/// perception model lists.
///
/// OpenCode answers in two shapes: the inference catalogs (`/inference/go/v1/models`,
/// `/inference/v1/models`, and a chat base's own `/models`) use OpenAI's list shape with a
/// `type` per model; the workspace Console list (`/console/api/v1/models`) is keyed by
/// provider, with `models` keyed by id and a `type` per model. Only chat and decision models
/// belong in the decision/perception pickers.
public enum OpenCodeModels {
    /// The workspace Console list: every provider and model the key can use.
    public static let consoleAddress = "https://opencode.ai/console/api/v1"
    /// Go's own catalog.
    public static let goAddress = "https://opencode.ai/inference/go/v1"
    /// OpenCode Models' catalog.
    public static let inferenceAddress = "https://opencode.ai/inference/v1"

    /// Addresses whose `/models` lists together make up every model an OpenCode key can use:
    /// the chat base, its sibling inference catalog when the base ends in `/openai/v1`
    /// (for example `/inference/go/openai/v1` → `/inference/go/v1`), both inference
    /// catalogs, and the workspace Console list. Unique, in that order.
    public static func catalogAddresses(forBase base: String) -> [String] {
        var addresses: [String] = []
        var trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if !trimmed.isEmpty {
            addresses.append(trimmed)
            if let range = trimmed.range(of: "/openai/v1", options: [.backwards, .caseInsensitive]) {
                addresses.append(String(trimmed[..<range.lowerBound]) + "/v1")
            }
        }
        addresses.append(contentsOf: [goAddress, inferenceAddress, consoleAddress])
        var seen = Set<String>()
        return addresses.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Whether a model's `type` can serve as a decision or perception model. Missing types are kept.
    public static func isPickerType(_ type: String?) -> Bool {
        guard let type = type?.lowercased(), !type.isEmpty else { return true }
        return type == "chat" || type == "decision"
    }

    /// Model ids from an OpenAI-shaped `/models` answer (`data` or `models`), keeping chat and
    /// decision models only.
    public static func ids(fromModelsJSON data: Data) -> [String] {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = (json["data"] ?? json["models"]) as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard isPickerType(item["type"] as? String) else { return nil }
            guard let raw = (item["id"] as? String) ?? (item["name"] as? String) else { return nil }
            var id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if id.hasPrefix("models/") { id = String(id.dropFirst(7)) }
            return id.isEmpty ? nil : id
        }
    }

    /// Model ids from OpenCode's Console answer (`/console/api/v1/models`): an object keyed by
    /// provider, each with a `models` object keyed by model id and a `type` per model. Keeps
    /// chat and decision models only.
    public static func ids(fromConsoleJSON data: Data) -> [String] {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        var ids: [String] = []
        for (_, value) in json {
            guard let provider = value as? [String: Any], let models = provider["models"] as? [String: Any] else { continue }
            for (id, raw) in models {
                let item = raw as? [String: Any] ?? [:]
                guard isPickerType(item["type"] as? String) else { continue }
                let clean = id.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { ids.append(clean) }
            }
        }
        return ids
    }

    /// The union of several catalog answers: unique and sorted.
    public static func merged(_ lists: [[String]]) -> [String] {
        var seen = Set<String>()
        return lists.flatMap { $0 }.filter { seen.insert($0).inserted }.sorted()
    }
}

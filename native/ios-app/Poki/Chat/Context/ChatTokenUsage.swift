import Foundation
import Observation
import PiSwiftAI

/// Token counts in provider-reported tokens. Every field is a token count, not characters.
///
/// - `input`: prompt tokens the provider did not serve from its prompt cache.
/// - `output`: completion tokens, including any reasoning tokens the provider counts there.
/// - `cacheRead`: prompt tokens read from the provider's prompt cache.
/// - `cacheWrite`: prompt tokens written to the provider's prompt cache.
/// - `total`: the provider's reported total when it is above zero; otherwise input + output + cacheRead + cacheWrite.
/// - `reasoning`: the subset of `output` spent on reasoning when the provider reports it separately.
struct ChatTokenCounts: Codable, Equatable, Sendable {
    var input: Int
    var output: Int
    var cacheRead: Int
    var cacheWrite: Int
    var total: Int
    var reasoning: Int

    init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0, total: Int = 0, reasoning: Int = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.total = total
        self.reasoning = reasoning
    }

    init(_ usage: Usage) {
        let sum = usage.input + usage.output + usage.cacheRead + usage.cacheWrite
        self.init(input: usage.input, output: usage.output, cacheRead: usage.cacheRead, cacheWrite: usage.cacheWrite,
                  total: usage.totalTokens > 0 ? usage.totalTokens : sum, reasoning: usage.reasoning ?? 0)
    }

    var isEmpty: Bool {
        input == 0 && output == 0 && cacheRead == 0 && cacheWrite == 0 && total == 0 && reasoning == 0
    }

    static func + (lhs: ChatTokenCounts, rhs: ChatTokenCounts) -> ChatTokenCounts {
        ChatTokenCounts(input: lhs.input + rhs.input,
                        output: lhs.output + rhs.output,
                        cacheRead: lhs.cacheRead + rhs.cacheRead,
                        cacheWrite: lhs.cacheWrite + rhs.cacheWrite,
                        total: lhs.total + rhs.total,
                        reasoning: lhs.reasoning + rhs.reasoning)
    }
}

/// Token usage of one chat session: cumulative over every recorded response and the most recent one.
struct ChatSessionUsage: Codable, Equatable, Sendable {
    var cumulative = ChatTokenCounts()
    var latest: ChatTokenCounts?
    var requests = 0
    var updatedAt: Date?

    mutating func record(_ usage: Usage) {
        let counts = ChatTokenCounts(usage)
        guard !counts.isEmpty else { return }
        cumulative = cumulative + counts
        latest = counts
        requests += 1
        updatedAt = Date()
    }

    mutating func add(_ other: ChatSessionUsage) {
        cumulative = cumulative + other.cumulative
        requests += other.requests
    }
}

/// Token usage per chat session, shared by the model loop and the token usage view.
///
/// `sessionID` is the chat session ID (`PiLoop.sessionID`); an empty ID is stored as `default`.
/// Counts are persisted in UserDefaults so the panel survives a relaunch. It keeps the 64 most
/// recently updated sessions.
@MainActor
@Observable
final class ChatMetricsStore {
    static let shared = ChatMetricsStore()
    static let storageKey = "chat.metrics.sessions"
    private static let maximumSessions = 64

    private(set) var sessions: [String: ChatSessionUsage]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storageKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = "chat.metrics.sessions") {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: ChatSessionUsage].self, from: data) {
            sessions = decoded
        } else {
            sessions = [:]
        }
    }

    /// Records one provider response. A response without any token count is ignored.
    func record(_ usage: Usage, sessionID: String) {
        let counts = ChatTokenCounts(usage)
        guard !counts.isEmpty else { return }
        let key = Self.sessionKey(sessionID)
        var entry = sessions[key] ?? ChatSessionUsage()
        entry.record(usage)
        sessions[key] = entry
        trim()
        persist()
    }

    func usage(for sessionID: String) -> ChatSessionUsage {
        sessions[Self.sessionKey(sessionID)] ?? ChatSessionUsage()
    }

    /// Sum over every recorded session; `latest` is nil because there is no single last request.
    var allSessions: ChatSessionUsage {
        var total = ChatSessionUsage()
        for entry in sessions.values { total.add(entry) }
        return total
    }

    var mostRecentSessionID: String? {
        sessions.max { ($0.value.updatedAt ?? .distantPast) < ($1.value.updatedAt ?? .distantPast) }?.key
    }

    func reset(sessionID: String) {
        sessions.removeValue(forKey: Self.sessionKey(sessionID))
        persist()
    }

    func resetAll() {
        sessions.removeAll()
        persist()
    }

    nonisolated static func sessionKey(_ sessionID: String) -> String {
        sessionID.isEmpty ? "default" : sessionID
    }

    private func trim() {
        guard sessions.count > Self.maximumSessions else { return }
        let ordered = sessions.sorted { ($0.value.updatedAt ?? .distantPast) > ($1.value.updatedAt ?? .distantPast) }
        for old in ordered.dropFirst(Self.maximumSessions) {
            sessions.removeValue(forKey: old.key)
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(sessions) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

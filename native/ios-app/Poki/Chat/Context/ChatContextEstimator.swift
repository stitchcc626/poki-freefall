import Foundation
import PiSwiftAgent
import PiSwiftAI

/// A snapshot of how full the model's context window is for one conversation.
///
/// `estimatedTokens` is an estimate in tokens, not an exact tokenizer count: PiSwiftAI reuses the
/// last assistant response's provider-reported usage and estimates the messages after it
/// (about 2 characters per token, images counted as a fixed block).
struct ChatContextSnapshot: Equatable, Sendable {
    var sessionID: String
    var modelID: String
    var estimatedTokens: Int
    var contextWindow: Int
    var messageCount: Int
    var updatedAt: Date

    init(sessionID: String = "", modelID: String = "", estimatedTokens: Int = 0,
         contextWindow: Int = 0, messageCount: Int = 0, updatedAt: Date = .distantPast) {
        self.sessionID = sessionID
        self.modelID = modelID
        self.estimatedTokens = estimatedTokens
        self.contextWindow = contextWindow
        self.messageCount = messageCount
        self.updatedAt = updatedAt
    }

    /// Fraction of the context window in use (0 when the model reports no window).
    var occupancy: Double {
        guard contextWindow > 0 else { return 0 }
        return Double(estimatedTokens) / Double(contextWindow)
    }

    /// `occupancy` as a rounded whole percentage; can exceed 100 when the transcript is over the window.
    var occupancyPercent: Int { Int((occupancy * 100).rounded()) }

    var hasMeasurement: Bool { updatedAt != .distantPast }
}

enum ChatContextEstimator {
    /// Estimated tokens of the transcript as sent to the model, using PiSwiftAI's estimator.
    static func estimatedTokens(for messages: [AgentMessage]) -> Int {
        let llmMessages = messages.compactMap { $0.asMessage }
        guard !llmMessages.isEmpty else { return 0 }
        return max(0, estimateContextTokens(llmMessages).tokens)
    }

    static func snapshot(sessionID: String, modelID: String, messages: [AgentMessage],
                         contextWindow: Int, now: Date = Date()) -> ChatContextSnapshot {
        ChatContextSnapshot(sessionID: sessionID, modelID: modelID,
                            estimatedTokens: estimatedTokens(for: messages),
                            contextWindow: max(0, contextWindow),
                            messageCount: messages.count, updatedAt: now)
    }
}

/// Threshold rules shared by PiLoop's auto-compaction check and the settings view.
enum ChatContextPolicy {
    /// Auto-compaction triggers at this fraction of the context window unless the owner changes it.
    static let defaultThreshold = 0.85
    static let minimumThreshold = 0.50
    static let maximumThreshold = 0.95
    /// Recent owner turns kept verbatim after compaction when the conversation has enough turns.
    static let defaultKeepRecentTurns = 2
    /// Recent messages kept verbatim when the whole conversation is one long owner turn.
    static let defaultKeepRecentMessages = 6

    static func clampedThreshold(_ value: Double) -> Double {
        min(max(value, minimumThreshold), maximumThreshold)
    }

    /// True when the estimate has reached `threshold` of the window. No window or no tokens never triggers.
    static func shouldAutoCompact(estimatedTokens: Int, contextWindow: Int, threshold: Double) -> Bool {
        guard contextWindow > 0, estimatedTokens > 0 else { return false }
        return Double(estimatedTokens) / Double(contextWindow) >= clampedThreshold(threshold)
    }
}

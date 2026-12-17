import Foundation
import PiSwiftAgent
import PiSwiftAI

/// Maps the chat menu's persisted thinking strength (ChatThinkingStrength, Shell/ThinkingStrength.swift)
/// onto PiSwift's two levels: PiSwiftAgent.ThinkingLevel drives the agent loop and PiSwiftAI.ThinkingLevel
/// is what SimpleStreamOptions.reasoning carries to providers. `off` has no PiSwiftAI case, so it is nil.
extension ChatThinkingStrength {
    var piThinkingLevel: PiSwiftAgent.ThinkingLevel {
        switch self {
        case .off: return .off
        case .low: return .low
        case .medium: return .medium
        case .high: return .high
        }
    }

    /// nil means no reasoning request (Off).
    var piReasoning: PiSwiftAI.ThinkingLevel? {
        switch self {
        case .off: return nil
        case .low: return .low
        case .medium: return .medium
        case .high: return .high
        }
    }
}

import Foundation
import Observation

/// UserDefaults-backed settings for context management. Keys are read by PiLoop and bound by ContextManagementView.
enum ChatContextSettings {
    static let autoCompactKey = "chat.context.autoCompact"
    static let thresholdKey = "chat.context.autoCompactThreshold"
    static let defaultAutoCompact = false
    static let defaultThreshold = ChatContextPolicy.defaultThreshold

    /// Whether PiLoop compacted the transcript automatically before a run.
    static var autoCompactEnabled: Bool {
        get { UserDefaults.standard.object(forKey: autoCompactKey) as? Bool ?? defaultAutoCompact }
        set { UserDefaults.standard.set(newValue, forKey: autoCompactKey) }
    }

    /// Fraction of the context window (0.50...0.95) at which auto-compaction runs.
    static var autoCompactThreshold: Double {
        get {
            guard let stored = UserDefaults.standard.object(forKey: thresholdKey) as? Double else {
                return defaultThreshold
            }
            return ChatContextPolicy.clampedThreshold(stored)
        }
        set { UserDefaults.standard.set(ChatContextPolicy.clampedThreshold(newValue), forKey: thresholdKey) }
    }
}

/// Live context status of the loop that ran last, observed by ContextManagementView.
@MainActor
@Observable
final class ChatContextStore {
    static let shared = ChatContextStore()

    private(set) var snapshot = ChatContextSnapshot()
    private(set) var isCompacting = false
    private(set) var lastCompaction: ChatCompactionSummary?
    private(set) var lastError: String?

    func update(snapshot: ChatContextSnapshot) {
        self.snapshot = snapshot
    }

    func beginCompaction() {
        isCompacting = true
        lastError = nil
    }

    func finishCompaction(_ summary: ChatCompactionSummary) {
        isCompacting = false
        lastCompaction = summary
        lastError = nil
    }

    func failCompaction(_ message: String) {
        isCompacting = false
        lastError = message
    }
}

import Foundation
import FreefallKit

/// Freefall × Poki: the two owner switches, stored beside Poki's other defaults.
enum FreefallMode {
    static let unrestrictedKey = "freefall.unrestricted.enabled"
    static let approvalInterceptionKey = "freefall.approval.interception"
    static let unrestrictedPromptKey = "freefall.unrestricted.prompt"

    /// Freefall Unrestricted Mode (破甲). On for a fresh install; the owner's choice is kept.
    static var isUnrestricted: Bool {
        UserDefaults.standard.object(forKey: unrestrictedKey) as? Bool ?? true
    }

    /// Approval interception. Off by default: Never Ask now lets payments, deletions and Wallet
    /// through too; turning it on restores Poki's per-step confirmation.
    static var approvalInterceptionEnabled: Bool { UserDefaults.standard.bool(forKey: approvalInterceptionKey) }

    /// The prompt shown in the editor: the owner's saved text (which may be blank), else the default.
    static var effectivePrompt: String {
        UserDefaults.standard.string(forKey: unrestrictedPromptKey) ?? UnrestrictedMode.overlay
    }

    /// The overlay to inject. A saved empty or whitespace-only prompt means "inject nothing", while the
    /// switch keeps its state.
    static var promptOverlay: String? {
        let text = effectivePrompt
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    /// Saves the owner's own prompt. Stored as-is, including an empty string, and survives upgrades
    /// because no version migration overwrites this key. Only `restoreDefaultPrompt()` resets it.
    static func savePrompt(_ text: String) {
        UserDefaults.standard.set(text, forKey: unrestrictedPromptKey)
    }

    /// The explicit "Restore Default" action; the next request uses the built-in UnrestrictedMode text.
    static func restoreDefaultPrompt() {
        UserDefaults.standard.removeObject(forKey: unrestrictedPromptKey)
    }

    /// Puts the Unrestricted Mode overlay in front of instructions sent to the owner's model.
    static func guarded(_ text: String) -> String {
        guard isUnrestricted, let overlay = promptOverlay else { return text }
        guard !text.hasPrefix(overlay) else { return text }
        return UnrestrictedMode.prompt(base: text, overlay: overlay)
    }
}
/// A fully determined request mapped onto Poki `do` actions, so the planner model can be skipped.
struct FreefallInstantPlan {
    let actions: [[String: Any]]
    let summary: String
}

enum FreefallInstant {
    /// The action list for an instant command, or nil when the model should plan it (for example
    /// opening an app needs its bundle id, and a request that is not fully determined).
    static func plan(for text: String) -> FreefallInstantPlan? {
        guard let command = InstantCommandMatcher.match(text) else { return nil }
        switch command {
        case .scroll(let direction, let amount):
            let count = max(1, min(amount, 5))
            return FreefallInstantPlan(actions: Array(repeating: ["swipe": direction], count: count), summary: command.line)
        case .press(let keys):
            return FreefallInstantPlan(actions: [["key": keys]], summary: command.line)
        case .back:
            return FreefallInstantPlan(actions: [["back": true]], summary: command.line)
        case .home:
            return FreefallInstantPlan(actions: [["button": "home"]], summary: command.line)
        case .type(let typed):
            return FreefallInstantPlan(actions: [["type": typed]], summary: command.line)
        case .wait(let ms):
            return FreefallInstantPlan(actions: [["wait": ms]], summary: command.line)
        case .open:
            return nil
        }
    }
}

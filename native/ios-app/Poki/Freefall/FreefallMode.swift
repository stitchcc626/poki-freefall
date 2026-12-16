import Foundation
import FreefallKit

/// Freefall × Poki: the two owner switches, stored beside Poki's other defaults.
enum FreefallMode {
    static let unrestrictedKey = "freefall.unrestricted.enabled"
    static let approvalInterceptionKey = "freefall.approval.interception"

    /// Freefall Unrestricted Mode (破甲). Off unless the owner turns it on.
    static var isUnrestricted: Bool { UserDefaults.standard.bool(forKey: unrestrictedKey) }

    /// Approval interception. Off by default: Never Ask now lets payments, deletions and Wallet
    /// through too; turning it on restores Poki's per-step confirmation.
    static var approvalInterceptionEnabled: Bool { UserDefaults.standard.bool(forKey: approvalInterceptionKey) }

    /// Puts the Unrestricted Mode overlay in front of instructions sent to the owner's model.
    static func guarded(_ text: String) -> String {
        isUnrestricted ? UnrestrictedMode.prompt(base: text) : text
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

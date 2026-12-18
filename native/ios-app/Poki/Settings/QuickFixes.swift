#if canImport(FoundationModels)
import FoundationModels
#endif
import PokiCore
import SwiftUI

/// The decision model: a small, fast model which a skill or a path asks how to go on where it would
/// otherwise stop (a prompt in the way, a button renamed or moved). It is a model on this iPhone
/// (Apple Intelligence or a downloaded model, under Settings › Models › Local) or a model of one of the
/// owner's model accounts (under the account, Decisions). There is no other switch: it is in use
/// from the moment it is picked, and only one is in use at a time. An account's call goes from this
/// iPhone straight to its provider, never through Poki's relay, and holds the task's goal and the
/// screen's elements as text: no screenshot, and nothing a password field holds.
enum QuickFixes {
    /// Which model decides.
    enum Choice: Hashable {
        case none
        /// Apple's own model, where Apple Intelligence is on the iPhone.
        case apple
        /// The model downloaded to this iPhone (BacktapeModel).
        case downloaded
        /// A model of one of the owner's model accounts (`accountPick`).
        case account
        /// A third-party OpenAI-compatible API (ThirdPartyModels), configured for Decisions.
        case thirdParty

        var raw: String {
            switch self {
            case .none: "none"
            case .apple: "apple"
            case .downloaded: "downloaded"
            case .account: "account"
            case .thirdParty: "thirdParty"
            }
        }

        init?(raw: String) {
            switch raw {
            case "none": self = .none
            case "apple": self = .apple
            case "downloaded": self = .downloaded
            case "account": self = .account
            case "thirdParty": self = .thirdParty
            default: return nil
            }
        }
    }

    private static let choiceKey = "quickFixes.choice"

    /// The pick; Off until one is made. A pick from the separate providers' page of an earlier build
    /// (Cloudflare, TypeSafe, a custom address) reads as Off: that page is gone, and its token goes
    /// from the keychain with it.
    static var choice: Choice {
        get {
            guard let raw = UserDefaults.standard.string(forKey: choiceKey) else { return .none }
            if let kept = Choice(raw: raw) { return kept }
            UserDefaults.standard.set(Choice.none.raw, forKey: choiceKey)
            UserDefaults.standard.removeObject(forKey: "quickFixes.settings")
            Keychain.delete("quick-fixes.token")
            return .none
        }
        set {
            UserDefaults.standard.set(newValue.raw, forKey: choiceKey)
            // The Models page and the pages under it show the pick: they redraw on this.
            ModelKeys.saved += 1
        }
    }

    private static let accountProviderKey = "quickFixes.account.provider"
    private static let accountModelKey = "quickFixes.account.model"

    /// The account and its model that decide while the pick is an account's (set on the account's
    /// own page, Settings › Models › the account › Decisions).
    static var accountPick: (provider: ModelProvider, model: String)? {
        guard let raw = UserDefaults.standard.string(forKey: accountProviderKey), let provider = ModelProvider(rawValue: raw),
              let model = UserDefaults.standard.string(forKey: accountModelKey), !model.isEmpty else { return nil }
        return (provider, model)
    }

    /// The model of `provider` that is the decision model now, if one of its models is.
    static func accountModel(_ provider: ModelProvider) -> String? {
        guard choice == .account, let pick = accountPick, pick.provider == provider else { return nil }
        return pick.model
    }

    /// Picks an account's model as the decision model; nil turns it off when this account's was.
    static func pickAccount(_ provider: ModelProvider, model: String?) {
        if let model {
            UserDefaults.standard.set(provider.rawValue, forKey: accountProviderKey)
            UserDefaults.standard.set(model, forKey: accountModelKey)
            choice = .account
        } else if accountModel(provider) != nil {
            choice = .none
        }
    }

    /// The decision model's name, for the In Use card; nil while there is none, or the one picked is
    /// gone (its account deleted, its model removed).
    @MainActor
    static var name: String? {
        switch choice {
        case .none: return nil
        case .apple: return OnDeviceDecisions.appleAvailable ? AppLocalization.text("Apple Intelligence") : nil
        case .downloaded: return OnDeviceDecisions.downloadedName
        case .account:
            guard let pick = accountPick, ModelAccounts.isSetUp(pick.provider), AccountDecisions.canDecide(pick.provider) else { return nil }
            return AccountDecisions.name(pick.provider, pick.model)
        case .thirdParty:
            guard let config = ThirdPartyModels.config(for: .decision), config.isValid,
                  ThirdPartyModels.isConfigured(for: .decision) else { return nil }
            return config.trimmedModel
        }
    }

    private static let thirdPartyActivationMigratedKey = "quickFixes.thirdPartyActivationMigrated"

    /// One-time migration: earlier builds let the Decisions API page save a model without ever
    /// selecting it under Models > Decisions, so the model was configured but never called. If
    /// nothing else is active, activate that saved API model once. The flag keeps an explicit Off
    /// from being overridden again later.
    @MainActor
    static func migrateThirdPartyActivationIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: thirdPartyActivationMigratedKey) else { return }
        defaults.set(true, forKey: thirdPartyActivationMigratedKey)
        guard choice == .none, ThirdPartyModels.isConfigured(for: .decision),
              let config = ThirdPartyModels.config(for: .decision), config.isValid else { return }
        choice = .thirdParty
        AppLog.shared.add("decisions", "activated saved Decisions API model \(config.trimmedModel): no decision model was selected")
    }

    /// The decider PokiCore asks, read at each run: nil while the pick is Off or cannot run.
    static var decider: Decider? {
        switch choice {
        case .none: return nil
        case .apple: return OnDeviceDecisions.apple.map { LoggingDecider(base: $0) }
        case .downloaded: return OnDeviceDecisions.downloaded.map { LoggingDecider(base: $0) }
        case .account: return accountPick.flatMap { AccountDecisions.decider($0.provider, model: $0.model) }.map { LoggingDecider(base: $0) }
        case .thirdParty: return ThirdPartyModels.decider(for: .decision).map { LoggingDecider(base: $0) }
        }
    }
}

/// Wraps the configured decider so every real decision and its failure reason appear in the app
/// log. The model name, answers and probabilities are logged; the prompt, screen and keys are not.
private struct LoggingDecider: Decider {
    let base: Decider
    var name: String { base.name }
    var patience: Double? { base.patience }

    func decide(state: JSON, questions: [DecisionQuestion], timeout: Double) async throws -> [String: DecisionAnswer] {
        do {
            let answers = try await base.decide(state: state, questions: questions, timeout: timeout)
            let summary = questions.map { q -> String in
                let answer = answers[q.id]
                let value: String
                if let choice = answer?.choice {
                    value = "\(choice) (\(String(format: "%.2f", answer?.confidence ?? 0)))"
                } else if let p = answer?.confidence {
                    value = "yes-probability \(String(format: "%.2f", p))"
                } else {
                    value = "no answer"
                }
                return "\(q.id)=\(value)"
            }.joined(separator: ", ")
            let line = "\(base.name) decided: \(summary)"
            await MainActor.run { AppLog.shared.add("decisions", line) }
            return answers
        } catch {
            let safe = DeciderError.safe(error, timeout: timeout)
            let detail = safe.detail.map { " — \($0)" } ?? ""
            let line = "\(base.name) gave no decision: \(safe.description)\(detail)"
            await MainActor.run { AppLog.shared.add("decisions", line) }
            throw error
        }
    }
}

/// The models on this iPhone that can decide: nothing of the task or the screen leaves the phone.
enum OnDeviceDecisions {
    /// Apple's own model, where Apple Intelligence is on the iPhone.
    static var appleAvailable: Bool { BacktapeWriter.apple }

    static var apple: PromptDecider? {
        guard appleAvailable else { return nil }
        return PromptDecider(name: "Apple Intelligence", maxState: 5000) { prompt, instructions in await askApple(prompt, instructions: instructions) }
    }

    /// The downloaded model's name once it is on the phone and can run; nil until then.
    @MainActor
    static var downloadedName: String? {
        BacktapeModel.supported && BacktapeModel.shared.ready ? BacktapeModel.shared.choice.name : nil
    }

    /// The downloaded model as the decider. Its files are checked when it is asked: a model removed
    /// since gives no answer, which is an error and never a guess.
    static var downloaded: PromptDecider? {
        guard BacktapeModel.supported else { return nil }
        return PromptDecider(name: "downloaded model", maxState: 5000, patience: 15) { prompt, instructions in
            await BacktapeModel.shared.respond(to: prompt, instructions: instructions, maxTokens: 160, temperature: 0)
        }
    }

    private static func askApple(_ prompt: String, instructions: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            do {
                let session = LanguageModelSession(instructions: instructions)
                return try await session.respond(to: prompt).content
            } catch {
                await AppLog.shared.add("decisions", "Apple Intelligence gave no decision: \(error.localizedDescription)")
                return nil
            }
        }
        #endif
        return nil
    }
}

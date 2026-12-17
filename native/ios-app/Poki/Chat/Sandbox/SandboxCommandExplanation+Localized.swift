import Foundation

extension SandboxCommandExplainer {
    /// The explanation localized with the app's chosen UI language.
    static func explain(_ command: SandboxCommand) -> SandboxCommandExplanation {
        explain(command, localize: { key in
            AppLocalization.text(LocalizedStringResource(stringLiteral: key))
        })
    }
}

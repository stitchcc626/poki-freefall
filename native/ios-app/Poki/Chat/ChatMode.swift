import Foundation

/// How the next message from the composer is handled: by automating the iPhone, or inside the
/// on-device Linux sandbox. The owner picks it beside the message field; the choice is kept with
/// the app's settings like the other composer choices and is read again at every send.
enum ChatMode: String, CaseIterable, Identifiable, Sendable {
    /// Operate the iPhone with the phone tools (look, do, …), as before modes existed.
    case automation
    /// Handle the request in the local Linux sandbox with the `shell` tool.
    case sandbox
    /// Let the model choose per step: phone automation tools and the sandbox shell are both
    /// available, so it can switch between iOS automation and the Linux sandbox freely.
    case auto

    var id: String { rawValue }

    /// UserDefaults key of the chosen mode. Absent means Automation, the behaviour before modes.
    static let key = "chat.mode"

    static var current: ChatMode {
        get { ChatMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .automation }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// The short name on the composer's mode button.
    var shortTitle: String {
        switch self {
        case .automation: AppLocalization.text(LocalizedStringResource("iOS Automation"))
        case .sandbox: AppLocalization.text(LocalizedStringResource("Sandbox"))
        case .auto: AppLocalization.text(LocalizedStringResource("AI Decides"))
        }
    }

    /// The full choice in the mode menu.
    var title: String {
        switch self {
        case .automation: AppLocalization.text(LocalizedStringResource("Run automation on iOS"))
        case .sandbox: AppLocalization.text(LocalizedStringResource("Handle the request in the sandbox"))
        case .auto: AppLocalization.text(LocalizedStringResource("Let AI decide: iOS automation or sandbox"))
        }
    }

    var symbol: String {
        switch self {
        case .automation: "iphone"
        case .sandbox: "terminal"
        case .auto: "sparkles"
        }
    }
}
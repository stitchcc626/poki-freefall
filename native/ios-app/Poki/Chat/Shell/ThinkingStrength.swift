import Foundation

/// The thinking strength chosen in the chat's More menu. Persisted like the other composer
/// choices and read by the model loop when it builds a stream request.
enum ChatThinkingStrength: String, CaseIterable, Identifiable, Sendable {
    case off, low, medium, high

    var id: String { rawValue }

    static let key = "chat.thinkingStrength"

    static var current: ChatThinkingStrength {
        get { ChatThinkingStrength(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .medium }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    var title: String {
        switch self {
        case .off: AppLocalization.text(LocalizedStringResource("Off"))
        case .low: AppLocalization.text(LocalizedStringResource("Low"))
        case .medium: AppLocalization.text(LocalizedStringResource("Medium"))
        case .high: AppLocalization.text(LocalizedStringResource("High"))
        }
    }

    /// The provider-facing reasoning effort string; nil for Off.
    var effort: String? { self == .off ? nil : rawValue }
}

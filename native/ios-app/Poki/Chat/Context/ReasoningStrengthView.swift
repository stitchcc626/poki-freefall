import SwiftUI

/// Picks the chat's thinking strength. It reads and writes the same UserDefaults key as
/// ChatThinkingStrength.current; PiLoop reads it before every model request.
struct ReasoningStrengthView: View {
    /// Called after the stored strength changes.
    var onChange: ((ChatThinkingStrength) -> Void)? = nil

    @AppStorage(ChatThinkingStrength.key) private var stored = ChatThinkingStrength.medium.rawValue

    private var selection: ChatThinkingStrength {
        ChatThinkingStrength(rawValue: stored) ?? .medium
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Thinking strength")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(ChatThinkingStrength.allCases) { strength in
                    option(strength)
                }
            }
            Text("Higher strength lets the model think longer before answering. Off sends no reasoning request.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("context.reasoning")
    }

    private func option(_ strength: ChatThinkingStrength) -> some View {
        let selected = strength == selection
        return Button {
            stored = strength.rawValue
            onChange?(strength)
        } label: {
            Text(verbatim: strength.title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .padding(.horizontal, 4)
                .background(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppLocalization.text(LocalizedStringResource("Thinking strength")))
        .accessibilityValue(Text(verbatim: strength.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("context.reasoning.\(strength.rawValue)")
    }
}

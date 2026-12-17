import SwiftUI

/// Token usage for one chat session: cumulative over the conversation and the latest request.
/// Reads ChatMetricsStore (shared by default). Place it in a sheet or menu section as is; it has no
/// navigation chrome of its own. All numbers are provider-reported tokens.
struct TokenUsageView: View {
    /// The chat session to show; nil shows the most recently updated session.
    var sessionID: String? = nil
    /// The metrics store to read; nil uses ChatMetricsStore.shared.
    var store: ChatMetricsStore? = nil

    @MainActor private var metrics: ChatMetricsStore { store ?? .shared }
    @MainActor private var resolvedSessionID: String? { sessionID ?? metrics.mostRecentSessionID }
    @MainActor private var usage: ChatSessionUsage {
        guard let resolvedSessionID else { return ChatSessionUsage() }
        return metrics.usage(for: resolvedSessionID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Token usage")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            if usage.requests > 0 {
                counts(title: "This conversation", counts: usage.cumulative)
                if let latest = usage.latest {
                    Divider()
                    counts(title: "Last request", counts: latest)
                }
            } else {
                Text("No token usage recorded for this conversation yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("context.tokenUsage")
    }

    private func counts(title: LocalizedStringKey, counts: ChatTokenCounts) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            row("Input", counts.input)
            row("Output", counts.output)
            if counts.reasoning > 0 { row("Reasoning", counts.reasoning) }
            row("Cache read", counts.cacheRead)
            row("Cache write", counts.cacheWrite)
            row("Total", counts.total)
                .fontWeight(.semibold)
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: Int) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Text(verbatim: value.formatted())
                .monospacedDigit()
        }
        .font(.subheadline)
    }
}

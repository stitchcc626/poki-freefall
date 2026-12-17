import SwiftUI

/// Context management panel: estimated occupancy of the current conversation, auto-compaction
/// switch and threshold, and a button that runs the caller's compaction closure.
struct ContextManagementView: View {
    /// Live context status; nil uses ChatContextStore.shared.
    var store: ChatContextStore? = nil
    /// Runs the manual compaction (for example `{ Task { try? await loop.compactContext() } }`).
    var onCompact: (() -> Void)? = nil

    @AppStorage(ChatContextSettings.autoCompactKey) private var autoCompact = ChatContextSettings.defaultAutoCompact
    @AppStorage(ChatContextSettings.thresholdKey) private var threshold = ChatContextSettings.defaultThreshold

    @MainActor private var state: ChatContextStore { store ?? .shared }
    private var thresholds: [Double] {
        let base = [0.50, 0.60, 0.70, 0.80, 0.85, 0.90, 0.95]
        let current = ChatContextPolicy.clampedThreshold(threshold)
        return base.contains(current) ? base : (base + [current]).sorted()
    }

    private var thresholdBinding: Binding<Double> {
        Binding(get: { ChatContextPolicy.clampedThreshold(threshold) },
                set: { threshold = ChatContextPolicy.clampedThreshold($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if state.snapshot.hasMeasurement {
                usageGauge
            } else {
                Text("Send a message to measure context usage.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Divider()
            Toggle("Auto-compact", isOn: $autoCompact)
                .accessibilityIdentifier("context.autoCompact")
            HStack {
                Text("Threshold")
                Spacer(minLength: 12)
                Picker("Threshold", selection: thresholdBinding) {
                    ForEach(thresholds, id: \.self) { value in
                        Text(verbatim: "\(Int((value * 100).rounded()))%").tag(value)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityIdentifier("context.threshold")
            }
            Text("Auto-compact summarizes earlier turns when usage reaches this share of the context window.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                onCompact?()
            } label: {
                HStack(spacing: 8) {
                    if state.isCompacting {
                        ProgressView().controlSize(.small)
                    }
                    Text(state.isCompacting ? LocalizedStringKey("Compacting…") : LocalizedStringKey("Compact Now"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(state.isCompacting)
            .accessibilityIdentifier("context.compactNow")
            if let last = state.lastCompaction {
                Text("Last compaction: \(last.summarizedMessageCount) summarized, \(last.keptMessageCount) kept, \(last.tokensBefore) → \(last.tokensAfter) tokens.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let error = state.lastError {
                Text(verbatim: error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("context.management")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Context")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(verbatim: "\(state.snapshot.occupancyPercent)%")
                .font(.subheadline.monospacedDigit().weight(.semibold))
        }
    }

    private var usageGauge: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: min(max(state.snapshot.occupancy, 0), 1))
                .tint(gaugeColor)
            Text(verbatim: usageLine)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
            Text("Estimated from the provider's last reported usage plus newer messages.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var usageLine: String {
        let used = state.snapshot.estimatedTokens.formatted()
        guard state.snapshot.contextWindow > 0 else { return used }
        return "\(used) / \(state.snapshot.contextWindow.formatted())"
    }

    private var gaugeColor: Color {
        let occupancy = state.snapshot.occupancy
        if occupancy >= 0.9 { return .red }
        if occupancy >= 0.75 { return .orange }
        return .accentColor
    }
}

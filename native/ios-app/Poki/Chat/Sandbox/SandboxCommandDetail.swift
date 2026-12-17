import SwiftUI
import UIKit

/// The full record of one sandbox command, shown in a sheet from the chat card or the Console room:
/// the command line, its status, duration and working directory, the whole output (styled and
/// selectable), the truncation note when the stored output was cut, and buttons to copy the
/// command or the output. It closes itself with Close.
struct SandboxCommandDetail: View {
    var command: SandboxCommand

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                titleRow
                explanationHeader
                commandBox
                metaSection
                outputSection
                actionRow
            }
            .padding(16)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .accessibilityIdentifier("sandbox.detail")
    }

    // MARK: Title

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("Command Box")
                .font(Prominent.font(size: 22, relativeTo: .title2, .semibold))
                .foregroundStyle(Color(.label))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button {
                dismiss()
            } label: {
                Text("Close")
                    .font(.allo(.subheadline, .semibold))
                    .foregroundStyle(Color(.label))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color(.secondarySystemBackground)))
                    .overlay(Capsule().strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sandbox.detail.close")
        }
    }

    @ViewBuilder private var explanationHeader: some View {
        let info = SandboxCommandExplainer.explain(command)
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: info.title)
                .font(.allo(.headline, .semibold))
                .foregroundStyle(Color(.label))
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: info.detail)
                .font(.allo(.subheadline))
                .foregroundStyle(Color(.secondaryLabel))
                .fixedSize(horizontal: false, vertical: true)
            if let result = info.resultLine(for: command) {
                Text(verbatim: result)
                    .font(.allo(.subheadline))
                    .foregroundStyle(Tint.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("sandbox.detail.explain")
    }

    // MARK: Command

    private var commandBox: some View {
        let line = Text(verbatim: "$ ").foregroundColor(Tint.blueText) + Text(verbatim: command.command)
        return line
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemBackground))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
            }
            .accessibilityIdentifier("sandbox.detail.command")
    }

    // MARK: Meta

    @ViewBuilder private var metaSection: some View {
        if command.isRunning {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                metaChips(now: context.date)
            }
        } else {
            metaChips(now: Date())
        }
    }

    private func metaChips(now: Date) -> some View {
        ChipFlow(spacing: 6) {
            statusChip(now: now)
            if let duration = currentDuration(now: now) {
                durationChip(duration)
            }
            cwdChip
        }
    }

    private func currentDuration(now: Date) -> TimeInterval? {
        if let duration = command.duration { return duration }
        if let ended = command.endedAt { return ended.timeIntervalSince(command.startedAt) }
        if command.isRunning { return max(0, now.timeIntervalSince(command.startedAt)) }
        return nil
    }

    private func statusChip(now: Date) -> some View {
        let tint = SandboxStatusLook.color(command.status)
        return Text(verbatim: SandboxStatusLook.statusText(command))
            .font(.system(.caption2, design: .monospaced))
            .fontWeight(.medium)
            .monospacedDigit()
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(tint.opacity(0.12)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.5))
            .accessibilityIdentifier("sandbox.detail.status")
    }

    private func durationChip(_ duration: TimeInterval) -> some View {
        HStack(spacing: 4) {
            Text("Duration")
                .font(.allo(.caption2, .medium))
                .foregroundStyle(Color(.secondaryLabel))
            Text(verbatim: "· " + SandboxStatusLook.durationText(duration))
                .font(.system(.caption2, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Color(.label))
        }
        .lineLimit(1)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color(.tertiarySystemFill)))
    }

    private var cwdChip: some View {
        HStack(spacing: 4) {
            Text("cwd")
                .font(.allo(.caption2, .medium))
                .foregroundStyle(Color(.secondaryLabel))
            Text(verbatim: command.cwd)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(Color(.secondaryLabel))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .lineLimit(1)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color(.tertiarySystemFill)))
    }

    // MARK: Output

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Output")
                .font(.allo(.subheadline, .semibold))
                .foregroundStyle(Color(.label))
                .accessibilityAddTraits(.isHeader)
            if command.truncated {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11, weight: .medium))
                    Text("Output is long; showing the first and last 32 KB.")
                        .font(.allo(.caption))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color(.secondaryLabel))
                .accessibilityIdentifier("sandbox.detail.truncated")
            }
            outputBox
        }
    }

    private var outputBox: some View {
        Group {
            if command.output.isEmpty, !command.isRunning {
                Text(verbatim: "—")
                    .foregroundColor(.secondary)
            } else {
                outputText
            }
        }
        .font(.system(.footnote, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
        }
        .accessibilityIdentifier("sandbox.detail.output")
    }

    private var outputText: Text {
        var text = SandboxOutputText.styled(ANSIText.segments(command.output))
        if command.isRunning {
            text = text + Text(verbatim: SandboxOutputText.cursor)
                .fontWeight(.regular)
                .foregroundColor(.secondary)
        }
        return text
    }

    // MARK: Actions

    private var actionRow: some View {
        HStack(spacing: 10) {
            actionButton("Copy Command", symbol: "doc.on.doc", identifier: "sandbox.detail.copyCommand") {
                UIPasteboard.general.string = command.command
            }
            actionButton("Copy Output", symbol: "doc.on.clipboard", identifier: "sandbox.detail.copyOutput") {
                UIPasteboard.general.string = ANSIText.plain(command.output)
            }
        }
    }

    private func actionButton(_ title: LocalizedStringResource, symbol: String, identifier: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.allo(.subheadline, .semibold))
                Text(AppLocalization.text(title))
                    .font(.allo(.subheadline, .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(.label))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 10)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemBackground))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

/// Chips laid left to right and wrapped onto as many lines as they need.
private struct ChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        let limit = maxWidth.isFinite ? rule(maxWidth) : nil
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: limit, height: nil))
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if x > bounds.minX, x + size.width > bounds.minX + maxWidth {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: size.width, height: size.height))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }

    private func rule(_ width: CGFloat) -> CGFloat {
        min(width, 100_000)
    }
}

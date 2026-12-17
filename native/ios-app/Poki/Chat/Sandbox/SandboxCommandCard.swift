import SwiftUI
import UIKit

// MARK: - Shared output look

/// One ANSI run as SwiftUI text: the semantic colour for its SGR code, semibold for bold and 55 %
/// opacity for dim. Named colours follow the system (red, green, ...), white falls back to the
/// label so it stays readable in light and dark.
enum SandboxOutputText {
    static func color(_ color: ANSIColor?) -> Color {
        switch color {
        case .none: return Color(.label)
        case .some(.red), .some(.brightRed): return .red
        case .some(.green), .some(.brightGreen): return .green
        case .some(.yellow), .some(.brightYellow): return .yellow
        case .some(.blue), .some(.brightBlue): return .blue
        case .some(.magenta), .some(.brightMagenta): return .purple
        case .some(.cyan), .some(.brightCyan): return .teal
        case .some(.white), .some(.brightWhite): return Color(.label)
        }
    }

    static func styled(_ raw: String) -> Text {
        styled(ANSIText.segments(raw))
    }

    static func styled(_ segments: [ANSISegment]) -> Text {
        var text = Text(verbatim: "")
        for segment in segments {
            let piece = Text(verbatim: segment.text)
                .fontWeight(segment.style.bold ? .semibold : .regular)
                .foregroundColor(color(segment.style.color).opacity(segment.style.dim ? 0.55 : 1))
            text = text + piece
        }
        return text
    }

    /// The block cursor a running command shows at the end of its output.
    static let cursor = "▌"
}

/// The colour, label and badge wording a command status shares between the explanation row and the
/// command box (detail sheet).
enum SandboxStatusLook {
    static func color(_ status: SandboxCommand.Status) -> Color {
        switch status {
        case .running, .timedOut: return Tint.amber
        case .succeeded: return Tint.green
        case .failed: return Tint.red
        case .cancelled, .interrupted: return Color(.systemGray)
        }
    }

    static func durationText(_ seconds: TimeInterval) -> String {
        String(format: "%.1fs", max(0, seconds))
    }

    /// The readable badge in an explanation row: "Running · 12s", "Done · 2.4s", "Failed · exit 2",
    /// "Timed Out", "Cancelled" or "Interrupted".
    static func badge(_ command: SandboxCommand, now: Date = Date()) -> String {
        switch command.status {
        case .running:
            let seconds = Int(max(0, now.timeIntervalSince(command.startedAt)))
            return "\(AppLocalization.text(LocalizedStringResource("Running"))) · \(seconds)s"
        case .succeeded:
            let done = AppLocalization.text(LocalizedStringResource("Done"))
            if let duration = command.displayDuration { return "\(done) · \(durationText(duration))" }
            return done
        case .failed:
            let code = command.exitCode.map(String.init) ?? "?"
            return "\(AppLocalization.text(LocalizedStringResource("Failed"))) · exit \(code)"
        case .timedOut:
            return AppLocalization.text(LocalizedStringResource("Timed Out"))
        case .cancelled:
            return AppLocalization.text(LocalizedStringResource("Cancelled"))
        case .interrupted:
            return AppLocalization.text(LocalizedStringResource("Interrupted"))
        }
    }

    /// The status chip in the command box: "Running", "Done · exit 0", "Failed · exit 2",
    /// "Timed Out", "Cancelled" or "Interrupted".
    static func statusText(_ command: SandboxCommand) -> String {
        switch command.status {
        case .running:
            return AppLocalization.text(LocalizedStringResource("Running"))
        case .succeeded, .failed:
            let code = command.exitCode.map(String.init) ?? "?"
            let word = AppLocalization.text(LocalizedStringResource(command.status == .succeeded ? "Done" : "Failed"))
            return "\(word) · exit \(code)"
        case .timedOut:
            return AppLocalization.text(LocalizedStringResource("Timed Out"))
        case .cancelled:
            return AppLocalization.text(LocalizedStringResource("Cancelled"))
        case .interrupted:
            return AppLocalization.text(LocalizedStringResource("Interrupted"))
        }
    }
}

// MARK: - Explanation row

/// One shell command in a Poki conversation as a readable explanation: a status dot, an icon, a
/// title, a sentence of detail and, once it succeeds, its result. The raw command line and the
/// output are not shown here any more: the whole row is a button that opens the command box (the
/// detail sheet with `$ command`, its meta, the full output and the copy actions).
struct SandboxCommandCard: View {
    enum Context { case chat, console }

    var command: SandboxCommand
    /// The room the row is in (chat or Console); both show the same explanation row.
    var context: Context = .chat
    /// Opens the command box; nil disables the row.
    var showDetail: (() -> Void)? = nil

    var body: some View {
        Button {
            showDetail?()
        } label: {
            row
        }
        .buttonStyle(.plain)
        .disabled(showDetail == nil)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(Text("Opens the command box"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("sandbox.card")
    }

    private var accessibilityLabel: Text {
        let info = SandboxCommandExplainer.explain(command)
        var text = info.title + ", " + info.detail
        if let result = info.resultLine(for: command) { text += ", " + result }
        text += ", " + SandboxStatusLook.badge(command)
        return Text(verbatim: text)
    }

    private var row: some View {
        let info = SandboxCommandExplainer.explain(command)
        return HStack(alignment: .top, spacing: 8) {
            StatusDot(status: command.status)
                .padding(.top, 4)
            icon(info.icon)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: info.title)
                        .font(.allo(.subheadline, .semibold))
                        .foregroundStyle(Color(.label))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    badge
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(.secondaryLabel))
                        .accessibilityHidden(true)
                }
                Text(verbatim: info.detail)
                    .font(.allo(.footnote))
                    .foregroundStyle(Color(.secondaryLabel))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let result = info.resultLine(for: command) {
                    Text(verbatim: result)
                        .font(.allo(.footnote))
                        .foregroundStyle(Tint.green)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var borderColor: Color {
        command.isRunning ? Tint.blue.opacity(0.28) : Color(.separator).opacity(0.35)
    }

    @ViewBuilder private var badge: some View {
        if command.isRunning {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                badgeLabel(now: context.date)
            }
        } else {
            badgeLabel(now: Date())
        }
    }

    private func badgeLabel(now: Date) -> some View {
        let tint = SandboxStatusLook.color(command.status)
        return Text(verbatim: SandboxStatusLook.badge(command, now: now))
            .font(.system(.caption2, design: .monospaced))
            .fontWeight(.medium)
            .monospacedDigit()
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.12)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.5))
            .fixedSize(horizontal: true, vertical: true)
    }

    private func icon(_ icon: SandboxCommandExplanation.Icon) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Tint.blue.opacity(0.10))
            Image(systemName: icon.symbolName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Tint.blueText)
        }
        .frame(width: 30, height: 30)
        .accessibilityHidden(true)
    }
}

private struct StatusDot: View {
    let status: SandboxCommand.Status
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        let tint = SandboxStatusLook.color(status)
        ZStack {
            Circle()
                .fill(tint.opacity(0.16))
                .frame(width: 15, height: 15)
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
        }
        .frame(width: 15, height: 15)
        .opacity(pulsing ? 0.45 : 1)
        .onAppear { updatePulse() }
        .onChange(of: status) { _, _ in updatePulse() }
        .onChange(of: reduceMotion) { _, _ in updatePulse() }
        .accessibilityHidden(true)
    }

    private func updatePulse() {
        if status == .running, !reduceMotion {
            pulsing = false
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.15)) {
                pulsing = false
            }
        }
    }
}

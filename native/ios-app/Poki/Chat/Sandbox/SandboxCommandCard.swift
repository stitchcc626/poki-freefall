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

/// The colour, label and badge wording a command status shares between the inline card and the
/// detail sheet.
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

    /// The badge: "Running · 12s", "exit 0 · 2.4s", "exit 2 · 0.8s", "Timed Out", "Cancelled" or
    /// "Interrupted".
    static func badge(_ command: SandboxCommand, now: Date = Date()) -> String {
        switch command.status {
        case .running:
            let seconds = Int(max(0, now.timeIntervalSince(command.startedAt)))
            return "\(AppLocalization.text(LocalizedStringResource("Running"))) · \(seconds)s"
        case .succeeded, .failed:
            let code = command.exitCode.map(String.init) ?? "?"
            var text = "exit \(code)"
            if let duration = command.displayDuration {
                text += " · " + durationText(duration)
            }
            return text
        case .timedOut:
            return AppLocalization.text(LocalizedStringResource("Timed Out"))
        case .cancelled:
            return AppLocalization.text(LocalizedStringResource("Cancelled"))
        case .interrupted:
            return AppLocalization.text(LocalizedStringResource("Interrupted"))
        }
    }
}

// MARK: - Card

/// One shell command in a Poki conversation: the command line and its status on top, the streamed
/// output in a monospaced box at most twelve lines high, and a footer that opens the full output or
/// copies it. In the chat it is the inline terminal card; in the Console room it is one entry of
/// the conversation's command stream, and its header opens the detail sheet.
struct SandboxCommandCard: View {
    enum Context { case chat, console }

    var command: SandboxCommand
    var context: Context = .chat
    /// Chat: opens the Console room on this command. Nil hides the footer button.
    var showConsole: (() -> Void)? = nil
    /// Console: opens the detail sheet. Also called by tapping the header line.
    var showDetail: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var lineHeight: CGFloat = 16
    @State private var contentHeight: CGFloat = 0
    @State private var isFollowing = true
    @State private var userScrolling = false

    private static let bottomID = "sandbox.output.bottom"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if showsOutput {
                output.padding(.top, 8)
            }
            footer.padding(.top, 8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.07), radius: 12, y: 4)
        .accessibilityIdentifier("sandbox.card")
    }

    private var borderColor: Color {
        command.isRunning ? Tint.blue.opacity(0.28) : Color(.separator).opacity(0.4)
    }

    private var showsOutput: Bool {
        command.isRunning || !command.output.isEmpty
    }

    // MARK: Header

    @ViewBuilder private var header: some View {
        if context == .console, let showDetail {
            headerLine
                .contentShape(Rectangle())
                .onTapGesture(perform: showDetail)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("sandbox.head")
        } else {
            headerLine
        }
    }

    private var headerLine: some View {
        HStack(spacing: 7) {
            StatusDot(status: command.status)
            Text(verbatim: "$ ")
                .font(.system(.caption, design: .monospaced))
                .fontWeight(.semibold)
                .foregroundStyle(Tint.blueText)
            Text(verbatim: singleLineCommand)
                .font(.system(.caption, design: .monospaced))
                .fontWeight(.semibold)
                .foregroundStyle(Color(.label))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            badge
        }
        .frame(minHeight: 20)
    }

    private var singleLineCommand: String {
        command.command.split(whereSeparator: \.isNewline).joined(separator: " ")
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
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.opacity(0.12)))
            .accessibilityIdentifier("sandbox.badge")
    }

    // MARK: Output

    private var maximumOutputHeight: CGFloat { lineHeight * 12 + 18 }

    private var outputHeight: CGFloat {
        min(max(contentHeight, lineHeight + 18), maximumOutputHeight)
    }

    private var output: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView(.vertical) {
                    outputText
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background {
                            GeometryReader { geometry in
                                Color.clear.preference(key: SandboxOutputHeightKey.self, value: geometry.size.height)
                            }
                        }
                    Color.clear.frame(height: 0).id(Self.bottomID)
                }
                .frame(height: outputHeight)
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentSize.height - geometry.containerSize.height - geometry.contentOffset.y
                } action: { _, distance in
                    if distance <= 24 {
                        isFollowing = true
                    } else if userScrolling {
                        isFollowing = false
                    }
                }
                .onScrollPhaseChange { _, phase, _ in
                    userScrolling = phase == .interacting
                }
                .onAppear {
                    isFollowing = true
                    scrollToBottom(proxy, animated: false)
                }
                .onChange(of: command.output) { _, _ in
                    if command.isRunning, isFollowing {
                        scrollToBottom(proxy, animated: false)
                    }
                }
                .onChange(of: command.status) { _, status in
                    if status != .running {
                        isFollowing = true
                        scrollToBottom(proxy, animated: false)
                    }
                }

                if command.isRunning, !isFollowing {
                    jumpButton(proxy)
                        .padding(8)
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.systemGray6))
        }
        .onPreferenceChange(SandboxOutputHeightKey.self) { height in
            if abs(height - contentHeight) > 0.5 { contentHeight = height }
        }
        .accessibilityIdentifier("sandbox.output")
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

    private func jumpButton(_ proxy: ScrollViewProxy) -> some View {
        Button {
            isFollowing = true
            scrollToBottom(proxy, animated: true)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                Text("Jump to latest")
                    .font(.allo(.caption2, .semibold))
            }
            .foregroundStyle(Color(.label))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(.ultraThinMaterial))
            .overlay(Capsule().strokeBorder(Color(.separator).opacity(0.45), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sandbox.jump")
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        // Let the new text lay out first, then pin the bottom anchor.
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(Self.bottomID, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if context == .chat, let showConsole {
                Button(action: showConsole) {
                    footerLabel("View full output in Console")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sandbox.openConsole")
            } else if context == .console, let showDetail {
                Button(action: showDetail) {
                    footerLabel("Details")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sandbox.detail")
            }
            Spacer(minLength: 8)
            Button(action: copy) {
                if context == .chat {
                    footerLabel("Copy")
                } else {
                    footerLabel("Copy Output")
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sandbox.copy")
        }
    }

    private func footerLabel(_ text: LocalizedStringResource) -> some View {
        Text(AppLocalization.text(text))
            .font(.allo(.caption2, .medium))
            .foregroundStyle(Color(.secondaryLabel))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func copy() {
        let plain = ANSIText.plain(command.output)
        switch context {
        case .chat:
            let trimmed = plain.trimmingCharacters(in: .newlines)
            UIPasteboard.general.string = trimmed.isEmpty ? "$ " + command.command : "$ " + command.command + "\n" + trimmed
        case .console:
            UIPasteboard.general.string = plain
        }
    }
}

// MARK: - Pieces

private struct SandboxOutputHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// The status dot: orange, pulsing while the command runs (unless Reduce Motion is on); green when
/// it succeeded; red when it failed; orange on time-out; grey when cancelled or interrupted.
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

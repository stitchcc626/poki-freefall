import SwiftUI

/// The Console room: this conversation's sandbox command stream, newest at the bottom. Each command
/// is a {@link SandboxCommandCard} in its console context — timings tick while it runs, the output
/// streams in place, and the header or Details opens the full record in the detail sheet. The room
/// draws no background of its own so the host's shows through, and leaves room at the bottom for
/// the floating tab bar.
struct ConsoleRoom: View {
    var commands: [SandboxCommand]
    var sessionTitle: String? = nil
    var showDetail: (SandboxCommand) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                cwdChip
                if commands.isEmpty {
                    emptyState
                } else {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(commands) { command in
                            SandboxCommandCard(command: command, context: .console, showDetail: { showDetail(command) })
                        }
                    }
                    Text("Commands are listed as plain descriptions; tap any description to open the command box with the raw command and output.")
                        .font(.allo(.caption2))
                        .foregroundStyle(Color(.secondaryLabel))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("console.footnote")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 110)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("console.room")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Console")
                    .font(Prominent.font(size: 22, relativeTo: .title2, .semibold))
                    .foregroundStyle(Color(.label))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let sessionTitle, !sessionTitle.isEmpty {
                    Text(verbatim: sessionTitle)
                        .font(.allo(.footnote, .medium))
                        .foregroundStyle(Color(.secondaryLabel))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Text("This conversation's sandbox command stream · read-only")
                .font(.allo(.footnote))
                .foregroundStyle(Color(.secondaryLabel))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var cwdChip: some View {
        HStack(spacing: 6) {
            Text("cwd")
                .font(.allo(.caption2, .semibold))
                .foregroundStyle(Color(.secondaryLabel))
            Text(verbatim: SandboxCommand.workspacePath)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(Color(.secondaryLabel))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.systemGray6)))
        .accessibilityIdentifier("console.cwd")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Tint.blue.opacity(0.1))
                Image(systemName: "terminal")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Tint.blueText)
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
            Text("No sandbox commands yet")
                .font(.allo(.subheadline, .semibold))
                .foregroundStyle(Color(.label))
                .multilineTextAlignment(.center)
            Text("Choose Sandbox mode when you send a message; the commands the model runs in the Linux sandbox stream here live.")
                .font(.allo(.footnote))
                .foregroundStyle(Color(.secondaryLabel))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 300)
        .frame(maxWidth: .infinity)
        .padding(.top, 44)
        .accessibilityIdentifier("console.empty")
    }
}

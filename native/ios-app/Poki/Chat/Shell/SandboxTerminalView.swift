import SwiftUI

/// A simple interactive terminal for this conversation's Linux sandbox. Each command runs in the
/// session's own /var/poki/workspace through LinuxSandbox, the same environment the shell tool
/// uses, and its output is shown below the prompt. Opened from the chat's More menu.
struct SandboxTerminalView: View {
    let sessionID: String
    @Environment(\.dismiss) private var dismiss
    @State private var command = ""
    @State private var transcript: [TerminalBlock] = []
    @State private var running = false
    @State private var booted = false
    @FocusState private var fieldFocused: Bool

    private let sandbox = LinuxSandbox.shared

    struct TerminalBlock: Identifiable {
        let id = UUID()
        var text: String
        var isCommand: Bool
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(transcript) { block in
                                Text(verbatim: block.text)
                                    .font(.system(.footnote, design: .monospaced))
                                    .foregroundStyle(block.isCommand ? Color.accentColor : Color(.label))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(block.id)
                            }
                            if running {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("Running…").font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(14)
                    }
                    .background(Color(.secondarySystemBackground))
                    .onChange(of: transcript.count) { _, _ in
                        if let last = transcript.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }
                Divider()
                HStack(alignment: .top, spacing: 8) {
                    Text(verbatim: "$")
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                    TextField("Command", text: $command, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(1...4)
                        .focused($fieldFocused)
                        .onSubmit(run)
                    Button {
                        run()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }
                    .disabled(running || command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel(Text("Run"))
                }
                .padding(12)
            }
            .navigationTitle("Sandbox Terminal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Clear") { transcript.removeAll() } }
            }
        }
        .task { await boot() }
    }

    private func boot() async {
        guard !booted else { return }
        booted = true
        running = true
        let result = await sandbox.run(session: sessionID, command: "printf 'Poki Linux sandbox\\n'; uname -a; pwd; ls -la", timeout: 60)
        append(result.output)
        if result.exitCode != 0 && result.output.isEmpty { append("The sandbox exited with code \(result.exitCode).") }
        running = false
        fieldFocused = true
    }

    private func run() {
        let line = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !running else { return }
        command = ""
        transcript.append(TerminalBlock(text: "$ " + line, isCommand: true))
        running = true
        Task {
            let result = await sandbox.run(session: sessionID, command: line, timeout: 180)
            append(result.output)
            if result.timedOut { append("Command timed out.") }
            running = false
        }
    }

    private func append(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else { return }
        transcript.append(TerminalBlock(text: trimmed, isCommand: false))
    }
}

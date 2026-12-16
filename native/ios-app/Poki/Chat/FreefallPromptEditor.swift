import SwiftUI

/// Edit the owner's Freefall Unrestricted Mode (破甲) overlay. The saved text is read at each model
/// request, so a save takes effect on the next request; a blank prompt means no injection while the
/// switch keeps its state. Only "Restore Default" brings back the built-in text.
struct FreefallPromptEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var loaded = false
    @State private var status: String?

    var body: some View {
        Form {
            Section {
                TextEditor(text: $draft)
                    .font(.body.monospaced())
                    .frame(minHeight: 220)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("freefall.prompt.editor")
            } header: {
                Text("Unrestricted Prompt").settingsHeader()
            } footer: {
                Text("This is the full text injected ahead of the system prompt and Split View prompt while Unrestricted Mode is on. Saving it takes effect on the next request. Leave it blank to inject nothing; the switch stays on. Your edited text is kept across updates until you tap Restore Default.").settingsFooter()
            }

            Section {
                Button("Save Prompt") {
                    FreefallMode.savePrompt(draft)
                    status = AppLocalization.text("Saved. The next request uses this prompt.")
                }
                .accessibilityIdentifier("freefall.prompt.save")

                Button("Restore Default") {
                    FreefallMode.restoreDefaultPrompt()
                    draft = FreefallMode.effectivePrompt
                    status = AppLocalization.text("Default prompt restored.")
                }
                .accessibilityIdentifier("freefall.prompt.restore")

                if let status {
                    Text(verbatim: status)
                        .font(.allo(.footnote))
                        .foregroundStyle(Color(.secondaryLabel))
                        .accessibilityIdentifier("freefall.prompt.status")
                }
            }
        }
        .settingsPage()
        .navigationTitle(Text(verbatim: AppLocalization.text("Unrestricted Prompt")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    FreefallMode.savePrompt(draft)
                    dismiss()
                }
                .accessibilityIdentifier("freefall.prompt.done")
            }
        }
        .onAppear {
            guard !loaded else { return }
            draft = FreefallMode.effectivePrompt
            loaded = true
        }
    }
}

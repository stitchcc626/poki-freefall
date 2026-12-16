import FreefallKit
import SwiftUI

/// Settings for one third-party model use. There are no Base URL or API Key fields: both come
/// from the currently selected chat model, read again on every request. Only the per-use model ID
/// and Reasoning are kept here; the decision model also picks its decision wire format.
struct ThirdPartyModelSettingsView: View {
    let use: ThirdPartyModelUse

    @State private var modelName = ""
    @State private var reasoningMode = 0
    @State private var decisionFormat: DecisionAPIFormat = .chatCompletions
    @State private var loaded = false
    @State private var status: String?
    @State private var testing = false
    @State private var version = ModelKeys.saved

    var body: some View {
        let _ = version
        Form {
            sharedSection
            modelSection
            actionSection
        }
        .settingsPage()
        .navigationTitle(Text(verbatim: "\(use.title) API"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            let config = ThirdPartyModels.config(for: use) ?? ThirdPartyModels.defaultConfig(for: use)
            modelName = config.model
            reasoningMode = config.reasoning == true ? 1 : (config.reasoning == false ? 2 : 0)
            decisionFormat = config.effectiveDecisionFormat
            loaded = true
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelKeys.changed)) { _ in
            version = ModelKeys.saved
        }
    }

    @ViewBuilder private var sharedSection: some View {
        Section {
            if let connection = SharedChatConfig.current(in: .live) {
                LabeledContent("Chat Model", value: connection.displayName)
                LabeledContent("Base URL", value: connection.baseURL)
                LabeledContent("API Style", value: connection.apiDescription)
            } else {
                Text("Choose a chat model and add its API key first.")
                    .foregroundStyle(Color(.secondaryLabel))
            }
        } header: {
            Text("Shared with Chat Model").settingsHeader()
        } footer: {
            Text("Base URL, API key and API style come from the currently selected chat model. Switch chat models and these settings follow automatically; the API key stays in this iPhone’s Keychain and is never shown here.").settingsFooter()
        }
        .accessibilityIdentifier("thirdparty.\(use.rawValue).shared")
    }

    private var modelSection: some View {
        Section {
            TextField("Model ID", text: $modelName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("thirdparty.\(use.rawValue).model")
            Picker("Reasoning", selection: $reasoningMode) {
                Text("Automatic").tag(0)
                Text("On").tag(1)
                Text("Off").tag(2)
            }
            .accessibilityIdentifier("thirdparty.\(use.rawValue).reasoning")
            if use == .decision {
                Picker("Decision API", selection: $decisionFormat) {
                    ForEach(DecisionAPIFormat.allCases) { format in
                        Text(verbatim: formatTitle(format)).tag(format)
                    }
                }
                .accessibilityIdentifier("thirdparty.decision.format")
            }
        } header: {
            Text(use == .decision ? "Decision Model" : "Perception Model").settingsHeader()
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Enter the model ID as the chat provider names it. Reasoning is independent for this use.")
                if use == .decision {
                    Text(formatFooter)
                }
            }
            .settingsFooter()
        }
    }

    private var actionSection: some View {
        Section {
            Button("Save") { _ = save(announce: true) }
                .accessibilityIdentifier("thirdparty.\(use.rawValue).save")
            Button(testing ? "Testing…" : "Test Connection") {
                testing = true
                status = nil
                guard save(announce: false) else { testing = false; return }
                Task {
                    let result = await ThirdPartyModels.test(use)
                    await MainActor.run {
                        testing = false
                        status = result
                    }
                }
            }
            .disabled(testing)
            .accessibilityIdentifier("thirdparty.\(use.rawValue).test")
            if let status {
                Text(verbatim: status)
                    .font(.allo(.footnote))
                    .foregroundStyle(Color(.secondaryLabel))
                    .accessibilityIdentifier("thirdparty.\(use.rawValue).status")
            }
        }
    }

    private var formatFooter: String {
        switch decisionFormat {
        case .chatCompletions:
            return AppLocalization.text("Chat Completions sends the decision prompt as text and expects a JSON answer. Use this for chat models such as gpt-6-luna.")
        case .systemOne:
            return AppLocalization.text("System One uses the shared chat Base URL to derive the provider’s System One endpoint (OpenCode Go: …/systemone/v1/systemone). Use this for jev-1.14.")
        case .openAIDecisions:
            return AppLocalization.text("OpenAI Decisions posts to the shared chat Base URL plus /decisions. Use this for a Decisions-API model such as gpt-6-luna-decision.")
        }
    }

    private func formatTitle(_ format: DecisionAPIFormat) -> String {
        switch format {
        case .chatCompletions: AppLocalization.text("Chat Completions (prompt JSON)")
        case .systemOne: AppLocalization.text("System One (Jev)")
        case .openAIDecisions: AppLocalization.text("OpenAI Decisions")
        }
    }

    @discardableResult
    private func save(announce: Bool) -> Bool {
        var config = ThirdPartyModels.config(for: use) ?? ThirdPartyModels.defaultConfig(for: use)
        config.model = modelName
        config.reasoning = reasoningMode == 0 ? nil : reasoningMode == 1
        config.decisionFormat = use == .decision ? decisionFormat : nil
        do {
            try ThirdPartyModels.save(config, for: use)
            modelName = config.trimmedModel
            status = announce ? AppLocalization.text("Saved. The decision and perception models reuse the chat model’s connection.") : nil
            return true
        } catch {
            status = error.localizedDescription
            return false
        }
    }
}

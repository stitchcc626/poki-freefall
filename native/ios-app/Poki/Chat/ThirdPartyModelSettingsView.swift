import Foundation
import FreefallKit
import SwiftUI

/// Settings for the Decisions and Senses auxiliary models. Connection details are never stored
/// here: both reuse the currently selected Chat model's provider, Base URL, API key and API style.
/// Only the model ID, reasoning preference and (for Decisions) the format override live here.
struct ThirdPartyModelSettingsView: View {
    let use: ThirdPartyModelUse

    @State private var modelName = ""
    @State private var reasoningMode = 0
    /// nil means Automatic: the format follows the model and shared Base URL.
    @State private var formatOverride: DecisionAPIFormat?
    @State private var loaded = false
    @State private var status: String?
    @State private var testing = false
    @State private var version = ModelKeys.saved
    @State private var models: [String] = []
    @State private var loadingModels = false
    @State private var modelsProblem: String?
    @State private var showingModelPicker = false
    @State private var manualEntry = false
    @State private var manualName = ""

    var body: some View {
        let _ = version
        Form {
            sharedSection
            if use == .decision {
                effectiveSection
            }
            modelSection
            actionSection
        }
        .settingsPage()
        .navigationTitle(Text(verbatim: use == .decision ? AppLocalization.text("Decisions API") : AppLocalization.text("Senses API")))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            let config = ThirdPartyModels.config(for: use) ?? ThirdPartyModels.defaultConfig(for: use)
            modelName = config.model
            reasoningMode = config.reasoning == true ? 1 : (config.reasoning == false ? 2 : 0)
            if use == .decision {
                // Old builds always saved chatCompletions explicitly. When the model and endpoint
                // imply System One, show Automatic instead of the misleading saved default.
                let base = SharedChatConfig.current()?.baseURL ?? ""
                let effective = DecisionEndpoint.effectiveFormat(saved: config.decisionFormat, model: config.trimmedModel, sharedBaseURL: base)
                formatOverride = effective.isAutomatic ? nil : config.decisionFormat
            } else {
                formatOverride = nil
            }
            loaded = true
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelKeys.changed)) { _ in
            version = ModelKeys.saved
        }
        .sheet(isPresented: $showingModelPicker) {
            CustomModelPicker(models: models, selection: $modelName)
        }
        .alert("Enter Model ID", isPresented: $manualEntry) {
            TextField("Model ID", text: $manualName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Use") { modelName = manualName.trimmingCharacters(in: .whitespacesAndNewlines) }
        } message: {
            Text("Enter the model’s ID as the service names it.")
        }
        .task { await loadModels() }
    }

    // MARK: Shared Chat connection

    @ViewBuilder private var sharedSection: some View {
        Section {
            if let connection = SharedChatConfig.current(in: .live) {
                LabeledContent("Chat provider", value: connection.displayName)
                LabeledContent("Chat model", value: chatModelName(connection))
                LabeledContent("Chat Base URL", value: connection.baseURL)
                LabeledContent("Chat API style", value: connection.apiDescription)
            } else {
                Text("Choose a Chat model and add its API key first.")
                    .foregroundStyle(Color(.secondaryLabel))
            }
        } header: {
            Text("Shared Chat Connection").settingsHeader()
        } footer: {
            Text("The provider, model, Base URL, API key and API style come from the currently selected Chat model. Switch the Chat model and these follow automatically; the API key stays in this iPhone’s Keychain and is never shown here.").settingsFooter()
        }
        .accessibilityIdentifier("thirdparty.\(use.rawValue).shared")
    }

    private func chatModelName(_ connection: SharedChatConnection) -> String {
        if connection.provider == .custom, let parsed = CustomProviders.parse(connection.selectedModelID) {
            return parsed.model
        }
        return connection.selectedModelID
    }

    // MARK: Effective Values

    private var effectiveInfo: (format: DecisionEndpoint.EffectiveFormat, endpoint: String?, note: String) {
        let base = SharedChatConfig.current()?.baseURL ?? ""
        let effective = DecisionEndpoint.effectiveFormat(saved: formatOverride, model: modelName, sharedBaseURL: base)
        if effective.format == .chatCompletions {
            return (effective, base.isEmpty ? nil : base, AppLocalization.text("Sent through the shared Chat connection using Chat Completions JSON"))
        }
        let url = DecisionEndpoint.url(for: effective.format, sharedBaseURL: base)?.absoluteString
        return (effective, url, effective.isAutomatic ? AppLocalization.text("Derived automatically from the model and Chat Base URL") : AppLocalization.text("From the saved format and Chat Base URL"))
    }

    @ViewBuilder private var effectiveSection: some View {
        let info = effectiveInfo
        let config = ThirdPartyModels.config(for: .decision) ?? ThirdPartyModels.defaultConfig(for: .decision)
        Section {
            effectiveRow("Decision model", value: modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AppLocalization.text("Not set") : modelName)
            effectiveRow("Effective format", value: DecisionFormatText.summary(format: info.format.format, automatic: info.format.isAutomatic))
            effectiveRow("Effective endpoint", value: info.endpoint ?? AppLocalization.text("Cannot derive from the Chat Base URL"), note: info.note)
            Text(verbatim: AppLocalization.text("Request defaults") + ": " + String(format: "%.0f s", Double(config.timeoutMs) / 1000.0) + " · " + String(format: AppLocalization.text(LocalizedStringResource("Retries: %d")), config.maxRetries) + " · " + String(format: AppLocalization.text(LocalizedStringResource("Max tokens: %d")), config.maxTokens))
                .font(.allo(.caption))
                .foregroundStyle(Color(.secondaryLabel))
        } header: {
            Text("Effective Values").settingsHeader()
        } footer: {
            Text("These are the values the next Decisions request uses after Save. The same model, format and endpoint are written to the app log (models / decisions); API keys are never shown.").settingsFooter()
        }
        .accessibilityIdentifier("thirdparty.decision.effective")
    }

    private func effectiveRow(_ title: String, value: String, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: AppLocalization.text(LocalizedStringResource(stringLiteral: title)))
                    .font(.allo(.subheadline))
                Spacer(minLength: 8)
                Text(verbatim: value)
                    .font(.allo(.subheadline, .medium))
                    .foregroundStyle(Color(.label))
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
            if let note, !note.isEmpty {
                Text(verbatim: note)
                    .font(.allo(.caption))
                    .foregroundStyle(Color(.secondaryLabel))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    // MARK: Model

    private var modelSection: some View {
        Section {
            Button { showingModelPicker = true } label: {
                HStack {
                    Text("Model")
                    Spacer()
                    if loadingModels {
                        ProgressView()
                    } else {
                        Text(verbatim: modelName.isEmpty ? AppLocalization.text("Choose a Model") : modelName)
                            .foregroundStyle(modelName.isEmpty ? Color(.secondaryLabel) : Color(.label))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            .disabled(loadingModels || models.isEmpty)
            .accessibilityIdentifier("thirdparty.\(use.rawValue).model")
            if let modelsProblem {
                Text(verbatim: modelsProblem)
                    .font(.allo(.footnote))
                    .foregroundStyle(Color(.secondaryLabel))
                    .accessibilityIdentifier("thirdparty.\(use.rawValue).modelsProblem")
            }
            Button(loadingModels ? "Reading the Model List…" : "Refresh Model List") {
                Task { await loadModels() }
            }
            .disabled(loadingModels)
            .accessibilityIdentifier("thirdparty.\(use.rawValue).refreshModels")
            Button("Enter Model ID Manually…") {
                manualName = modelName
                manualEntry = true
            }
            .accessibilityIdentifier("thirdparty.\(use.rawValue).manualModel")
            Picker("Reasoning", selection: $reasoningMode) {
                Text("Automatic").tag(0)
                Text("On").tag(1)
                Text("Off").tag(2)
            }
            .accessibilityIdentifier("thirdparty.\(use.rawValue).reasoning")
            if use == .decision {
                Picker("Decision API format", selection: $formatOverride) {
                    if suggestedFormat == nil {
                        Text("Automatic (recommended)").tag(DecisionAPIFormat?.none)
                    } else {
                        Text("Automatic — System One (recommended)").tag(DecisionAPIFormat?.none)
                    }
                    ForEach(availableFormats, id: \.self) { format in
                        Text(verbatim: formatTitle(format)).tag(Optional(format))
                    }
                }
                .accessibilityIdentifier("thirdparty.decision.format")
            }
        } header: {
            Text(use == .decision ? "Decisions Model" : "Senses Model").settingsHeader()
        } footer: {
            Group {
                Text("The model is chosen from the list the shared Chat connection offers. Refresh after switching the Chat model or its key; enter an ID manually only when the service offers no model list.")
                if use == .decision {
                    Text(formatFooter)
                }
            }
            .settingsFooter()
        }
    }

    /// The format the model and Chat Base URL imply on their own (System One for OpenCode Go's
    /// decision models). When present, the contradictory Chat Completions choice is not offered.
    private var suggestedFormat: DecisionAPIFormat? {
        DecisionEndpoint.suggestedFormat(model: modelName, sharedBaseURL: SharedChatConfig.current()?.baseURL ?? "")
    }

    private var availableFormats: [DecisionAPIFormat] {
        if suggestedFormat != nil {
            return DecisionAPIFormat.allCases.filter { $0 != .chatCompletions }
        }
        return DecisionAPIFormat.allCases
    }

    private var formatFooter: String {
        guard let formatOverride else {
            switch effectiveInfo.format.format {
            case .systemOne:
                return AppLocalization.text("Automatic: for this model and Chat Base URL, Decisions uses System One (Jev). OpenCode Go jev-1.14 and *-decision models always follow this typed endpoint.")
            case .openAIDecisions:
                return AppLocalization.text("Automatic: for this model and Chat Base URL, Decisions uses the OpenAI Decisions API.")
            case .chatCompletions:
                return AppLocalization.text("Automatic: this model has no typed decision format, so Decisions sends the prompt as Chat Completions JSON through the shared Chat connection.")
            }
        }
        switch formatOverride {
        case .chatCompletions:
            return AppLocalization.text("Chat Completions sends the decision prompt as text and expects a JSON answer. Use this for chat models such as gpt-6-luna.")
        case .systemOne:
            return AppLocalization.text("System One derives the typed endpoint from the shared Chat Base URL. OpenCode Go bases …/inference/go, …/inference/go/v1 and …/inference/go/openai/v1 all map to https://opencode.ai/inference/go/systemone/v1/systemone.")
        case .openAIDecisions:
            return AppLocalization.text("OpenAI Decisions posts to the provider’s OpenAI Decisions endpoint (OpenCode Go: https://opencode.ai/inference/go/openai/v1/decisions). Use this for a Decisions-API model such as gpt-6-luna-decision.")
        }
    }

    private func formatTitle(_ format: DecisionAPIFormat) -> String {
        DecisionFormatText.title(format)
    }

    // MARK: Actions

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

    @MainActor private func loadModels() async {
        guard !loadingModels else { return }
        loadingModels = true
        modelsProblem = nil
        defer { loadingModels = false }
        do {
            let ids = try await ThirdPartyModels.availableModelIDs()
            models = ids
            if ids.isEmpty { modelsProblem = AppLocalization.text("The service returned no models. Enter a model ID manually.") }
        } catch is CancellationError {
            return
        } catch let error as ModelCatalog.DiscoveryError {
            models = []
            modelsProblem = error.message
        } catch {
            models = []
            modelsProblem = error.localizedDescription
        }
    }

    @discardableResult
    private func save(announce: Bool) -> Bool {
        var config = ThirdPartyModels.config(for: use) ?? ThirdPartyModels.defaultConfig(for: use)
        config.model = modelName
        config.reasoning = reasoningMode == 0 ? nil : reasoningMode == 1
        config.decisionFormat = use == .decision ? formatOverride : nil
        do {
            try ThirdPartyModels.save(config, for: use)
            modelName = config.trimmedModel
            status = announce ? AppLocalization.text("Saved. Decisions and Senses reuse the Chat model’s connection for their requests.") : nil
            return true
        } catch {
            status = error.localizedDescription
            return false
        }
    }
}

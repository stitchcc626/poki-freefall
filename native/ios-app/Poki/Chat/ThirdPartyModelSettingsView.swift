import Foundation
import FreefallKit
import SwiftUI

/// Settings for the Decisions and Senses auxiliary models. Connection details are never stored
/// here: both reuse the currently selected Chat model's provider, Base URL, API key and API style.
/// The default screen shows only the Decisions switch, the model and a plain-language status;
/// connection details, formats, endpoints and request defaults sit under a collapsed Advanced
/// Settings disclosure.
struct ThirdPartyModelSettingsView: View {
    let use: ThirdPartyModelUse

    @State private var modelName = ""
    @State private var reasoningMode = 0
    /// nil means Automatic: the format follows the model and shared Base URL.
    @State private var formatOverride: DecisionAPIFormat?
    @State private var showAdvanced = false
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
            primarySection
            actionSection
            advancedSection
        }
        .settingsPage()
        .navigationTitle(Text(verbatim: use.title))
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
            // A configured Decisions API model must not sit idle just because the old two-step
            // flow never picked it in Models > Decisions. If nothing else is chosen, enable it.
            if use == .decision, ThirdPartyModels.isConfigured(for: .decision), QuickFixes.choice == .none {
                QuickFixes.choice = .thirdParty
            }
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

    // MARK: Primary: enable + model

    @ViewBuilder private var primarySection: some View {
        Section {
            if use == .decision {
                Toggle("用于 Decisions", isOn: decisionEnabled)
                    .accessibilityIdentifier("thirdparty.decision.enabled")
            }
            Button { showingModelPicker = true } label: {
                HStack {
                    Text("模型")
                    Spacer()
                    if loadingModels {
                        ProgressView()
                    } else {
                        Text(verbatim: modelName.isEmpty ? AppLocalization.text("选择模型") : modelName)
                            .foregroundStyle(modelName.isEmpty ? Color(.secondaryLabel) : Color(.label))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            .disabled(loadingModels)
            .accessibilityIdentifier("thirdparty.\(use.rawValue).model")
            if let modelsProblem {
                Text(verbatim: modelsProblem)
                    .font(.allo(.footnote))
                    .foregroundStyle(Color(.secondaryLabel))
                    .accessibilityIdentifier("thirdparty.\(use.rawValue).modelsProblem")
            }
            if use == .decision {
                Text(verbatim: decisionStatusLine)
                    .font(.allo(.footnote))
                    .foregroundStyle(Color(.secondaryLabel))
                    .accessibilityIdentifier("thirdparty.decision.statusLine")
            }
        } header: {
            Text(use.title).settingsHeader()
        } footer: {
            Text(use == .decision
                 ? AppLocalization.text("Decisions 是可选的小模型，只在 iOS 自动化需要快速判断时使用（例如控件移动或改名、判断步骤是否完成）。关闭、超时或置信不足时由 Chat 模型继续。")
                 : AppLocalization.text("Senses 模型用于屏幕洞察与笔记；它和其他请求一样复用当前 Chat 模型的连接。"))
                .settingsFooter()
        }
    }

    private var decisionEnabled: Binding<Bool> {
        Binding(get: {
            use == .decision && QuickFixes.choice == .thirdParty && ThirdPartyModels.isConfigured(for: .decision)
        }, set: { on in
            guard use == .decision else { return }
            if on {
                guard save(announce: false) else { return }
                QuickFixes.choice = .thirdParty
                status = AppLocalization.text("已启用用于 Decisions。")
            } else if QuickFixes.choice == .thirdParty {
                QuickFixes.choice = .none
                status = AppLocalization.text("已关闭 Decisions；iOS 自动化快速判断改由 Chat 模型处理。")
            }
        })
    }

    private var decisionStatusLine: String {
        let trimmed = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return AppLocalization.text("还没有可用模型：请选择模型并保存。") }
        let saved = ThirdPartyModels.config(for: .decision)
        if saved?.trimmedModel != trimmed { return AppLocalization.text("尚未保存：点击保存后生效。") }
        guard ThirdPartyModels.isConfigured(for: .decision) else {
            return AppLocalization.text("当前 Chat 连接缺少可用 API Key，暂时无法启用。")
        }
        if QuickFixes.choice == .thirdParty {
            let format = AppLocalization.text("已启用：需要快速判断时先调用 %@；只有失败、超时或置信不足才回退 Chat 模型。")
            return String(format: format, trimmed)
        }
        if QuickFixes.choice == .none {
            return AppLocalization.text("未启用；保存有效模型后会自动启用。")
        }
        let other = QuickFixes.name ?? AppLocalization.text("其他模型")
        let format = AppLocalization.text("未启用；当前 Decisions 使用 %@。打开开关可切换为 %@。")
        return String(format: format, other, trimmed)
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

    // MARK: Advanced (collapsed by default)

    private var advancedSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showAdvanced) {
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
                            Text(verbatim: DecisionFormatText.title(format)).tag(Optional(format))
                        }
                    }
                    .accessibilityIdentifier("thirdparty.decision.format")
                    if let connection = SharedChatConfig.current(in: .live) {
                        Divider()
                        technicalRow("Chat provider", value: connection.displayName)
                        technicalRow("Chat model", value: chatModelName(connection))
                        technicalRow("Chat Base URL", value: connection.baseURL)
                        technicalRow("Chat API style", value: connection.apiDescription)
                    }
                    Divider()
                    technicalRow("Effective format", value: effectiveSummary)
                    technicalRow("Effective endpoint", value: effectiveEndpoint, note: effectiveEndpointNote)
                    Text(verbatim: requestDefaultsLine)
                        .font(.allo(.caption))
                        .foregroundStyle(Color(.secondaryLabel))
                        .accessibilityIdentifier("thirdparty.decision.effective")
                    Text(formatFooter)
                        .font(.allo(.caption))
                        .foregroundStyle(Color(.secondaryLabel))
                } else if let connection = SharedChatConfig.current(in: .live) {
                    Divider()
                    technicalRow("Chat provider", value: connection.displayName)
                    technicalRow("Chat model", value: chatModelName(connection))
                    technicalRow("Chat Base URL", value: connection.baseURL)
                    technicalRow("Chat API style", value: connection.apiDescription)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("高级设置")
                    Text("连接、格式、端点与默认值")
                        .font(.allo(.caption))
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
            .accessibilityIdentifier("thirdparty.\(use.rawValue).advanced")
        }
    }

    private func chatModelName(_ connection: SharedChatConnection) -> String {
        if connection.provider == .custom, let parsed = CustomProviders.parse(connection.selectedModelID) {
            return parsed.model
        }
        return connection.selectedModelID
    }

    private func technicalRow(_ title: String, value: String, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: AppLocalization.text(LocalizedStringResource(stringLiteral: title)))
                    .font(.allo(.subheadline))
                Spacer(minLength: 8)
                Text(verbatim: value)
                    .font(.allo(.subheadline, .medium))
                    .foregroundStyle(Color(.label))
                    .multilineTextAlignment(.trailing)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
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

    // MARK: Effective values

    private var effectiveInfo: (format: DecisionEndpoint.EffectiveFormat, endpoint: String?, note: String) {
        let base = SharedChatConfig.current()?.baseURL ?? ""
        let effective = DecisionEndpoint.effectiveFormat(saved: formatOverride, model: modelName, sharedBaseURL: base)
        if effective.format == .chatCompletions {
            return (effective, base.isEmpty ? nil : base, AppLocalization.text("Sent through the shared Chat connection using Chat Completions JSON"))
        }
        let url = DecisionEndpoint.url(for: effective.format, sharedBaseURL: base)?.absoluteString
        return (effective, url, effective.isAutomatic ? AppLocalization.text("Derived automatically from the model and Chat Base URL") : AppLocalization.text("From the saved format and Chat Base URL"))
    }

    private var effectiveSummary: String {
        let info = effectiveInfo
        return DecisionFormatText.summary(format: info.format.format, automatic: info.format.isAutomatic)
    }

    private var effectiveEndpoint: String {
        effectiveInfo.endpoint ?? AppLocalization.text("Cannot derive from the Chat Base URL")
    }

    private var effectiveEndpointNote: String {
        effectiveInfo.note
    }

    private var requestDefaultsLine: String {
        let config = ThirdPartyModels.config(for: .decision) ?? ThirdPartyModels.defaultConfig(for: .decision)
        return AppLocalization.text("Request defaults") + ": " + String(format: "%.0f s", Double(config.timeoutMs) / 1000.0) + " · " + String(format: AppLocalization.text(LocalizedStringResource("Retries: %d")), config.maxRetries) + " · " + String(format: AppLocalization.text(LocalizedStringResource("Max tokens: %d")), config.maxTokens)
    }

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
            if use == .decision, config.isValid, QuickFixes.choice == .none || QuickFixes.choice == .thirdParty {
                QuickFixes.choice = .thirdParty
                status = announce ? AppLocalization.text("已保存并用于 Decisions。") : nil
            } else if use == .decision, announce {
                status = AppLocalization.text("已保存。未切换当前 Decisions 模型。")
            } else {
                status = announce ? AppLocalization.text("已保存。") : nil
            }
            return true
        } catch {
            status = error.localizedDescription
            return false
        }
    }
}

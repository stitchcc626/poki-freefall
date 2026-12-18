import PokiCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Settings › Skills & Plugins: manage SKILL.md instruction skills and JavaScriptCore plugins.
/// Both libraries are file-backed; changes take effect immediately and survive relaunch.
struct SkillsPluginsView: View {
    @State private var library = SkillLibrary.shared
    @State private var manager = PluginManager.shared
    @State private var tab = 0
    @State private var sheet: SkillsPluginsSheet?
    @State private var importing = false
    @State private var alertMessage: String?

    var body: some View {
        List {
            Section {
                Picker("Section", selection: $tab) {
                    Text("Skills").tag(0)
                    Text("Plugins").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if tab == 0 {
                skillSections
            } else {
                pluginSections
            }
        }
        .navigationTitle(AppLocalization.text("Skills & Plugins"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if tab == 0 {
                        Button("Create Skill", systemImage: "square.and.pencil") { sheet = .createSkill }
                        Button("Paste SKILL.md", systemImage: "doc.on.clipboard") { sheet = .pasteSkill }
                        Button("Install from URL", systemImage: "link") { sheet = .urlSkill }
                        Button("Import File", systemImage: "folder") { importing = true }
                    } else {
                        Button("Create Plugin", systemImage: "square.and.pencil") { sheet = .createPlugin }
                        Button("Paste Plugin JSON", systemImage: "doc.on.clipboard") { sheet = .pastePlugin }
                        Button("Install from URL", systemImage: "link") { sheet = .urlPlugin }
                        Button("Import File", systemImage: "folder") { importing = true }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(AppLocalization.text("Add"))
            }
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .createSkill: SkillEditorSheet(mode: .create)
            case .pasteSkill: SkillPasteSheet()
            case .urlSkill: InstallURLSheet(kind: .skill)
            case .createPlugin: PluginCreateSheet()
            case .pastePlugin: PluginPasteSheet()
            case .urlPlugin: InstallURLSheet(kind: .plugin)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip, .plainText, .json], allowsMultipleSelection: false) { result in
            handleImport(result)
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) { alertMessage = nil }
        } message: {
            Text(verbatim: alertMessage ?? "")
        }
    }

    @ViewBuilder private var skillSections: some View {
        if library.skills.isEmpty {
            Section {
                Text("No skills yet. Add a SKILL.md with the + button.")
                    .font(.footnote)
                    .foregroundStyle(Color(.secondaryLabel))
            }
        } else {
            Section {
                ForEach(library.skills) { skill in
                    NavigationLink {
                        SkillDetailView(skillID: skill.id, library: library)
                    } label: {
                        SkillRow(skill: skill)
                    }
                }
                .onDelete { offsets in
                    for index in offsets {
                        let skill = library.skills[index]
                        do { try library.delete(skill.id) } catch { alertMessage = error.localizedDescription }
                    }
                }
            } header: {
                Group { Text("Installed Skills") }.settingsHeader()
            } footer: {
                Group {
                    Text("Skills are SKILL.md instruction files. Enabled skills that match a task are added to the model's instructions.")
                }
                .settingsFooter()
            }
        }
        if let issue = library.loadError {
            Section {
                Text(verbatim: issue).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder private var pluginSections: some View {
        if manager.plugins.isEmpty {
            Section {
                Text("No plugins yet. Create one or import a plugin package with the + button.")
                    .font(.footnote)
                    .foregroundStyle(Color(.secondaryLabel))
            }
        } else {
            Section {
                ForEach(manager.plugins) { plugin in
                    NavigationLink {
                        PluginDetailView(pluginID: plugin.id, manager: manager)
                    } label: {
                        PluginRow(plugin: plugin)
                    }
                }
                .onDelete { offsets in
                    for index in offsets {
                        let plugin = manager.plugins[index]
                        do { try manager.delete(plugin.id) } catch { alertMessage = error.localizedDescription }
                    }
                }
            } header: {
                Group { Text("Installed Plugins") }.settingsHeader()
            } footer: {
                Group {
                    Text("Plugins run JavaScript in JavaScriptCore and add tools the model can call. Supported host APIs: host.log, host.storage, host.notify. Node.js modules and Cordis lifecycle APIs are not available.")
                }
                .settingsFooter()
            }
        }
        if !manager.issues.isEmpty {
            Section {
                ForEach(manager.issues, id: \.self) { issue in
                    Text(verbatim: issue).font(.footnote).foregroundStyle(.red)
                }
            }
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            alertMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                if tab == 0 {
                    _ = try library.installFromFile(url)
                } else {
                    _ = try manager.installFromFile(url)
                }
            } catch {
                alertMessage = error.localizedDescription
            }
        }
    }
}

private enum SkillsPluginsSheet: String, Identifiable {
    case createSkill, pasteSkill, urlSkill, createPlugin, pastePlugin, urlPlugin
    var id: String { rawValue }
}

// MARK: - Skills

struct SkillRow: View {
    var skill: SkillDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(verbatim: skill.name)
                    .font(.allo(.body, .semibold))
                    .foregroundStyle(skill.enabled ? Color(.label) : Color(.secondaryLabel))
                if skill.builtIn {
                    Text("Built-in")
                        .font(.caption2)
                        .foregroundStyle(Color(.secondaryLabel))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color(.secondarySystemFill), in: Capsule())
                }
                if skill.validationError != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Text(verbatim: skill.summary)
                .font(.footnote)
                .foregroundStyle(Color(.secondaryLabel))
                .lineLimit(2)
            if !skill.triggers.isEmpty {
                Text(verbatim: skill.triggers.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(Color(.tertiaryLabel))
                    .lineLimit(1)
            }
        }
        .opacity(skill.enabled ? 1 : 0.65)
    }
}

struct SkillDetailView: View {
    var skillID: String
    var library: SkillLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var confirmingDelete = false
    @State private var alertMessage: String?

    private var skill: SkillDocument? { library.skill(withID: skillID) }

    var body: some View {
        Group {
            if let skill {
                content(skill)
                    .sheet(isPresented: $editing) {
                        SkillEditorSheet(mode: .edit(skillID))
                    }
                    .confirmationDialog("Delete this skill?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { deleteSkill() }
                        Button("Cancel", role: .cancel) { }
                    }
            } else {
                Text("This skill was removed.")
                    .font(.footnote)
                    .foregroundStyle(Color(.secondaryLabel))
            }
        }
        .navigationTitle(Text(skill?.name ?? "Skill"))
        .navigationBarTitleDisplayMode(.inline)
        .alert("Something Went Wrong", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) { alertMessage = nil }
        } message: {
            Text(verbatim: alertMessage ?? "")
        }
    }

    @ViewBuilder private func content(_ skill: SkillDocument) -> some View {
        Form {
            Section {
                Toggle("Enabled", isOn: Binding(
                    get: { skill.enabled },
                    set: { library.setEnabled(skillID, $0) }
                ))
                if let error = skill.validationError {
                    Text(verbatim: error).font(.footnote).foregroundStyle(.red)
                }
                LabeledContent("Source") {
                    Text(verbatim: SkillDetailView.sourceText(skill.source))
                }
                if let updated = skill.updatedAt {
                    LabeledContent("Updated") { Text(updated, style: .date) }
                }
                if !skill.triggers.isEmpty {
                    LabeledContent("Triggers") {
                        Text(verbatim: skill.triggers.joined(separator: ", "))
                    }
                }
                if !skill.allowedTools.isEmpty {
                    LabeledContent("Allowed Tools") {
                        Text(verbatim: skill.allowedTools.joined(separator: ", "))
                    }
                }
            } header: {
                Group { Text("Details") }.settingsHeader()
            }

            Section {
                Text(verbatim: skill.summary)
                    .font(.footnote)
                    .foregroundStyle(Color(.secondaryLabel))
                Text(verbatim: skill.body)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
            } header: {
                Group { Text("SKILL.md") }.settingsHeader()
            }

            if !skill.builtIn {
                Section {
                    Button("Edit Skill", systemImage: "pencil") { editing = true }
                    Button("Delete Skill", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                }
            } else {
                Section {
                    Text("Built-in skills are read-only. Create a custom skill to keep your own version.")
                        .font(.footnote)
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
        }
    }

    private func deleteSkill() {
        do {
            try library.delete(skillID)
            dismiss()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    static func sourceText(_ source: SkillSource) -> String {
        switch source {
        case .builtin: return AppLocalization.text("Built-in")
        case .created: return AppLocalization.text("Created in Poki")
        case .pasted: return AppLocalization.text("Pasted")
        case .url: return AppLocalization.text("From URL")
        case .file: return AppLocalization.text("Imported file")
        }
    }
}

struct SkillEditorSheet: View {
    enum Mode: Equatable {
        case create
        case edit(String)
    }

    var mode: Mode
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var summary = ""
    @State private var triggers = ""
    @State private var instructions = ""
    @State private var loaded = false
    @State private var errorText: String?

    private var isCreate: Bool {
        if case .create = mode { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if isCreate {
                        TextField("Name", text: $name)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else if let skill = editingSkill {
                        LabeledContent("Name") { Text(verbatim: skill.name) }
                    }
                    TextField("Description", text: $summary, axis: .vertical)
                        .lineLimit(2...5)
                    TextField("Triggers, comma separated", text: $triggers)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Group { Text("Skill") }.settingsHeader()
                } footer: {
                    Group {
                        Text("The description tells the model when the skill applies. Triggers are words or phrases that make the skill match a task.")
                    }
                    .settingsFooter()
                }

                Section {
                    TextEditor(text: $instructions)
                        .frame(minHeight: 220)
                        .font(.system(.footnote, design: .monospaced))
                } header: {
                    Group { Text("Instructions") }.settingsHeader()
                } footer: {
                    Group { Text("Markdown steps the model follows when this skill is matched.") }.settingsFooter()
                }

                if let errorText {
                    Section {
                        Text(verbatim: errorText).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(Text(LocalizedStringKey(isCreate ? "New Skill" : "Edit Skill")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { loadIfNeeded() }
        }
    }

    private var editingSkill: SkillDocument? {
        if case .edit(let id) = mode { return SkillLibrary.shared.skill(withID: id) }
        return nil
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if case .edit(let id) = mode, let skill = SkillLibrary.shared.skill(withID: id) {
            name = skill.name
            summary = skill.summary
            triggers = skill.triggers.joined(separator: ", ")
            instructions = skill.body
        }
    }

    private func save() {
        let triggerList = triggers.split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        do {
            switch mode {
            case .create:
                _ = try SkillLibrary.shared.create(name: name, summary: summary, body: instructions, triggers: triggerList)
            case .edit(let id):
                _ = try SkillLibrary.shared.update(id: id, summary: summary, body: instructions, triggers: triggerList)
            }
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct SkillPasteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var errorText: String?
    @State private var loadedClipboard = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 260)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Group { Text("SKILL.md") }.settingsHeader()
                } footer: {
                    Group { Text("Paste a SKILL.md with YAML front matter (name and description) followed by Markdown instructions.") }.settingsFooter()
                }
                if let errorText {
                    Section {
                        Text(verbatim: errorText).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(AppLocalization.text("Paste SKILL.md"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Install") { install() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                guard !loadedClipboard else { return }
                loadedClipboard = true
                if text.isEmpty, let pasted = UIPasteboard.general.string, !pasted.isEmpty, pasted.contains("---") {
                    text = pasted
                }
            }
        }
    }

    private func install() {
        do {
            _ = try SkillLibrary.shared.installFromText(text, source: .pasted)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Plugins

struct PluginRow: View {
    var plugin: PluginPackage

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(verbatim: plugin.name)
                    .font(.allo(.body, .semibold))
                    .foregroundStyle(plugin.enabled ? Color(.label) : Color(.secondaryLabel))
                Text(verbatim: plugin.version)
                    .font(.caption2)
                    .foregroundStyle(Color(.tertiaryLabel))
                if plugin.isDSHShaped {
                    Text("DSH")
                        .font(.caption2)
                        .foregroundStyle(Color(.secondaryLabel))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color(.secondarySystemFill), in: Capsule())
                }
            }
            Text(verbatim: plugin.summary)
                .font(.footnote)
                .foregroundStyle(Color(.secondaryLabel))
                .lineLimit(2)
            HStack(spacing: 6) {
                Text(verbatim: PluginDetailView.statusText(plugin.status))
                    .font(.caption2)
                    .foregroundStyle(PluginDetailView.statusColor(plugin.status))
                if plugin.status == .ready {
                    Text(verbatim: plugin.toolDeclarations.map(\.name).joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(Color(.tertiaryLabel))
                        .lineLimit(1)
                }
            }
        }
        .opacity(plugin.enabled ? 1 : 0.65)
    }
}

struct PluginDetailView: View {
    var pluginID: String
    var manager: PluginManager
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    @State private var selectedTool = ""
    @State private var argumentsText = "{}"
    @State private var output: String?
    @State private var outputIsError = false
    @State private var running = false
    @State private var alertMessage: String?

    private var plugin: PluginPackage? { manager.plugin(withID: pluginID) }

    var body: some View {
        Group {
            if let plugin {
                content(plugin)
                    .confirmationDialog("Delete this plugin?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { deletePlugin() }
                        Button("Cancel", role: .cancel) { }
                    }
            } else {
                Text("This plugin was removed.")
                    .font(.footnote)
                    .foregroundStyle(Color(.secondaryLabel))
            }
        }
        .navigationTitle(Text(plugin?.name ?? "Plugin"))
        .navigationBarTitleDisplayMode(.inline)
        .alert("Something Went Wrong", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) { alertMessage = nil }
        } message: {
            Text(verbatim: alertMessage ?? "")
        }
        .onAppear {
            if selectedTool.isEmpty, let first = plugin?.toolDeclarations.first?.name {
                selectedTool = first
            }
        }
    }

    @ViewBuilder private func content(_ plugin: PluginPackage) -> some View {
        Form {
            Section {
                Toggle("Enabled", isOn: Binding(
                    get: { plugin.enabled },
                    set: { manager.setEnabled(pluginID, $0) }
                ))
                LabeledContent("Status") {
                    Text(verbatim: Self.statusText(plugin.status))
                        .foregroundStyle(Self.statusColor(plugin.status))
                }
                if let message = plugin.status.message {
                    Text(verbatim: message).font(.footnote).foregroundStyle(.red)
                }
                LabeledContent("Version") { Text(verbatim: plugin.version) }
                LabeledContent("Source") { Text(verbatim: Self.sourceText(plugin.source)) }
                LabeledContent("Manifest") { Text(verbatim: plugin.manifest.manifestFileName) }
                if !plugin.notes.isEmpty {
                    ForEach(plugin.notes, id: \.self) { note in
                        Text(verbatim: note)
                            .font(.footnote)
                            .foregroundStyle(Color(.secondaryLabel))
                    }
                }
            } header: {
                Group { Text("Plugin") }.settingsHeader()
            } footer: {
                Group {
                    if plugin.isDSHShaped {
                        Text("This package uses the DeepSeek Harness manifest shape.")
                    }
                }
                .settingsFooter()
            }

            if !plugin.toolDeclarations.isEmpty {
                Section {
                    ForEach(plugin.toolDeclarations, id: \.name) { tool in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: tool.name)
                                .font(.system(.footnote, design: .monospaced))
                            Text(verbatim: tool.description)
                                .font(.footnote)
                                .foregroundStyle(Color(.secondaryLabel))
                        }
                    }
                } header: {
                    Group { Text("Tools") }.settingsHeader()
                }
            }

            if plugin.status == .ready && !plugin.toolDeclarations.isEmpty {
                Section {
                    Picker("Tool", selection: $selectedTool) {
                        ForEach(plugin.toolDeclarations, id: \.name) { tool in
                            Text(verbatim: tool.name).tag(tool.name)
                        }
                    }
                    TextField("Arguments (JSON)", text: $argumentsText)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        runTool()
                    } label: {
                        HStack {
                            if running { ProgressView() }
                            Text("Run Tool")
                        }
                    }
                    .disabled(running)
                    if let output {
                        Text(verbatim: output)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(outputIsError ? Color.red : Color(.label))
                            .textSelection(.enabled)
                    }
                } header: {
                    Group { Text("Try Tool") }.settingsHeader()
                } footer: {
                    Group { Text("Runs the tool on this iPhone with the arguments above. The result stays in this panel.") }.settingsFooter()
                }
            }

            let logs = manager.recentLogs(for: pluginID)
            if !logs.isEmpty {
                Section {
                    ForEach(Array(logs.suffix(20).enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Color(.secondaryLabel))
                    }
                } header: {
                    Group { Text("Recent Logs") }.settingsHeader()
                }
            }

            Section {
                Button("Delete Plugin", systemImage: "trash", role: .destructive) { confirmingDelete = true }
            }
        }
    }

    private func runTool() {
        let tool = selectedTool
        guard !tool.isEmpty else { return }
        running = true
        output = nil
        Task {
            let answer = await manager.callTool(name: tool, arguments: argumentsText)
            running = false
            output = answer.text
            outputIsError = answer.isError
        }
    }

    private func deletePlugin() {
        do {
            try manager.delete(pluginID)
            dismiss()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    static func statusText(_ status: PluginStatus) -> String {
        switch status {
        case .ready: return AppLocalization.text("Ready")
        case .disabled: return AppLocalization.text("Disabled")
        case .incompatible: return AppLocalization.text("Incompatible")
        case .failed: return AppLocalization.text("Failed")
        }
    }

    static func statusColor(_ status: PluginStatus) -> Color {
        switch status {
        case .ready: return .green
        case .disabled: return Color(.secondaryLabel)
        case .incompatible: return .orange
        case .failed: return .red
        }
    }

    static func sourceText(_ source: PluginSource) -> String {
        switch source {
        case .created: return AppLocalization.text("Created in Poki")
        case .pasted: return AppLocalization.text("Pasted")
        case .url: return AppLocalization.text("From URL")
        case .file: return AppLocalization.text("Imported file")
        }
    }
}

struct PluginCreateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var summary = ""
    @State private var code = ""
    @State private var prepared = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Description", text: $summary, axis: .vertical)
                        .lineLimit(2...4)
                } header: {
                    Group { Text("Plugin") }.settingsHeader()
                } footer: {
                    Group { Text("The name becomes the package name (letters, digits, dots, dashes or underscores).") }.settingsFooter()
                }

                Section {
                    TextEditor(text: $code)
                        .frame(minHeight: 240)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Group { Text("index.js") }.settingsHeader()
                } footer: {
                    Group { Text("Define apply(ctx, config) and call ctx.tools.register(spec, handler). host.log, host.storage and host.notify are available; Node.js modules are not.") }.settingsFooter()
                }

                if let errorText {
                    Section {
                        Text(verbatim: errorText).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(AppLocalization.text("New Plugin"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { create() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                guard !prepared else { return }
                prepared = true
                if code.isEmpty {
                    code = PluginManager.templateCode(forPluginName: "my-plugin")
                }
            }
        }
    }

    private func create() {
        do {
            _ = try PluginManager.shared.create(name: name, description: summary, code: code)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct PluginPasteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var errorText: String?
    @State private var loadedClipboard = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 260)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Group { Text("Plugin JSON") }.settingsHeader()
                } footer: {
                    Group { Text("Paste a JSON object with name, version, description, code and optionally poki.tools. The code string holds the JavaScript entry.") }.settingsFooter()
                }
                if let errorText {
                    Section {
                        Text(verbatim: errorText).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(AppLocalization.text("Paste Plugin JSON"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Install") { install() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                guard !loadedClipboard else { return }
                loadedClipboard = true
                if text.isEmpty, let pasted = UIPasteboard.general.string, !pasted.isEmpty, pasted.contains("\"code\"") {
                    text = pasted
                }
            }
        }
    }

    private func install() {
        do {
            _ = try PluginManager.shared.installFromText(text, source: .pasted)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Install from URL

struct InstallURLSheet: View {
    enum Kind {
        case skill
        case plugin
    }

    var kind: Kind
    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var busy = false
    @State private var errorText: String?

    private var trimmed: String { urlText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://example.com/package.zip", text: $urlText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Group { Text("Address") }.settingsHeader()
                } footer: {
                    Group {
                        if kind == .skill {
                            Text("A SKILL.md file or a .zip archive containing SKILL.md.")
                        } else {
                            Text("A .zip plugin package, or JSON plugin text with a code field.")
                        }
                    }
                    .settingsFooter()
                }
                if busy {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Installing…")
                        }
                    }
                }
                if let errorText {
                    Section {
                        Text(verbatim: errorText).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(Text(LocalizedStringKey(kind == .skill ? "Install Skill from URL" : "Install Plugin from URL")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Install") { install() }
                        .disabled(busy || trimmed.isEmpty)
                }
            }
        }
    }

    private func install() {
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            errorText = AppLocalization.text("Enter a valid http or https URL.")
            return
        }
        busy = true
        errorText = nil
        Task {
            do {
                switch kind {
                case .skill:
                    _ = try await SkillLibrary.shared.installFromURL(url)
                case .plugin:
                    _ = try await PluginManager.shared.installFromURL(url)
                }
                busy = false
                dismiss()
            } catch {
                busy = false
                errorText = error.localizedDescription
            }
        }
    }
}

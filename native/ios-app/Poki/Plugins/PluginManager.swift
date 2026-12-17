import Foundation
import Observation
import PokiCore

enum PluginSource: String, Codable, Sendable {
    case created
    case pasted
    case url
    case file
}

enum PluginStatus: Equatable {
    case ready
    case disabled
    case incompatible(String)
    case failed(String)

    var isReady: Bool { self == .ready }

    var message: String? {
        switch self {
        case .ready, .disabled: return nil
        case .incompatible(let why), .failed(let why): return why
        }
    }
}

struct PluginPackage: Identifiable {
    var id: String
    var name: String
    var version: String
    var summary: String
    var directory: URL
    var enabled: Bool
    var source: PluginSource
    var installedAt: Date
    var manifest: PluginManifest
    var toolDeclarations: [PluginToolDefinition]
    var status: PluginStatus
    var notes: [String]
    var isDSHShaped: Bool
}

enum PluginError: LocalizedError, Equatable {
    case invalidName(String)
    case alreadyInstalled(String)
    case manifestMissing
    case manifestInvalid(String)
    case unsupportedFile(String)
    case downloadFailed(String)
    case httpStatus(Int)
    case notFound
    case writeFailed(String)
    case invalidText(String)

    var errorDescription: String? {
        switch self {
        case .invalidName(let name): return "The plugin name \"\(name)\" is not valid. Use letters, digits, dots, dashes or underscores."
        case .alreadyInstalled(let name): return "Plugin \"\(name)\" is already installed. Delete it first, or install with replace."
        case .manifestMissing: return "No package.json or plugin.json found in the plugin package."
        case .manifestInvalid(let why): return "Invalid plugin package: \(why)"
        case .unsupportedFile(let name): return "Unsupported file: \(name). Use a .zip plugin package, or JSON plugin text with a \"code\" field."
        case .downloadFailed(let why): return "Download failed: \(why)"
        case .httpStatus(let code): return "The server answered with HTTP \(code)."
        case .notFound: return "That plugin no longer exists."
        case .writeFailed(let why): return "Could not save the plugin: \(why)"
        case .invalidText(let why): return why
        }
    }
}

/// Manages on-device plugins: packages with a DSH-shaped package.json manifest and a JavaScript
/// entry that runs in JavaScriptCore. Enabled, compatible plugins contribute their tools to the
/// chat as ToolSpecs; callTool(name:arguments:) executes one and returns a PokiCore.ToolAnswer.
/// DSH Cordis bundles are parsed and recognized, and fail with an explicit incompatibility message
/// when they need Node or Cordis APIs that do not exist on iOS.
@MainActor
@Observable
final class PluginManager {
    static let shared = PluginManager()
    static let maxPackageBytes = 10 * 1024 * 1024
    static let maxScriptBytes = 512 * 1024

    private(set) var plugins: [PluginPackage] = []
    private(set) var issues: [String] = []

    @ObservationIgnored let root: URL
    @ObservationIgnored let storageRoot: URL
    @ObservationIgnored private let fileManager = FileManager.default
    @ObservationIgnored private var state = StateFile()
    @ObservationIgnored private var runtimes: [String: PluginRuntime] = [:]

    /// Tool names the harness already owns; a plugin tool may not shadow them.
    static let reservedToolNames: Set<String> = [
        "look", "do", "status", "web_open", "web_read", "web_click", "web_type", "web_handoff",
        "find_app", "get_screenshot", "shell", "report_plan", "finish_task", "ask_user", "skills",
        "routines", "personal_context", "count_messages", "wait_for_counted_scroll_reply",
        "screen_history", "hide_live_activity",
    ]

    static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: "Poki/Plugins", directoryHint: .isDirectory)
    }

    static var defaultStorageRoot: URL {
        URL.applicationSupportDirectory.appending(path: "Poki/PluginStorage", directoryHint: .isDirectory)
    }

    convenience init() {
        self.init(root: Self.defaultRoot, storageRoot: Self.defaultStorageRoot)
    }

    init(root: URL, storageRoot: URL) {
        self.root = root
        self.storageRoot = storageRoot
        reload()
    }

    // MARK: Persistence

    struct StateFile: Codable {
        var disabled: [String] = []
        var meta: [String: Meta] = [:]

        struct Meta: Codable {
            var source: String
            var installedAt: Double
        }
    }

    private var stateURL: URL { root.appendingPathComponent(".poki-plugins.json") }

    private func readState() -> StateFile {
        guard let data = try? Data(contentsOf: stateURL),
              let decoded = try? JSONDecoder().decode(StateFile.self, from: data) else { return StateFile() }
        return decoded
    }

    private func writeState() throws {
        do {
            try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(state).write(to: stateURL, options: .atomic)
        } catch {
            throw PluginError.writeFailed(error.localizedDescription)
        }
    }

    // MARK: Loading

    /// Rescans the plugins directory, re-creates runtimes for enabled plugins and rebuilds the
    /// tool registry. Disabled or failed plugins keep no live runtime.
    func reload() {
        state = readState()
        let disabled = Set(state.disabled)
        var loaded: [PluginPackage] = []
        var foundIssues: [String] = []
        var newRuntimes: [String: PluginRuntime] = [:]
        var claimedTools: [String: String] = [:]

        let directories = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for directory in directories.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let isDirectory = ((try? directory.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory) ?? false
            guard isDirectory else { continue }
            let id = directory.lastPathComponent
            let manifestFiles = ["package.json", "plugin.json", "poki-plugin.json"].map { directory.appendingPathComponent($0) }
            guard let manifestURL = manifestFiles.first(where: { fileManager.fileExists(atPath: $0.path) }) else {
                foundIssues.append("\(id): no package.json or plugin.json")
                continue
            }
            let manifest: PluginManifest
            do { manifest = try PluginManifest.parse(fileURL: manifestURL) }
            catch {
                foundIssues.append("\(id): \(error.localizedDescription)")
                continue
            }
            let meta = state.meta[id]
            let source = meta.flatMap { PluginSource(rawValue: $0.source) } ?? .file
            let installedAt = meta.map { Date(timeIntervalSince1970: $0.installedAt) }
                ?? ((try? directory.resourceValues(forKeys: [.creationDateKey]))?.creationDate) ?? Date()
            let enabled = !disabled.contains(id)
            let entryURL = directory.appendingPathComponent(manifest.entry).standardizedFileURL
            let base = directory.standardizedFileURL.path
            let entryInside = entryURL.path.hasPrefix(base + "/")
            let sourceText = entryInside ? (try? String(contentsOf: entryURL, encoding: .utf8)) ?? "" : ""
            let notes = Self.compatibilityNotes(manifest: manifest, source: sourceText)
            var package = PluginPackage(
                id: id, name: manifest.name, version: manifest.version, summary: manifest.summary,
                directory: directory, enabled: enabled, source: source, installedAt: installedAt,
                manifest: manifest,
                toolDeclarations: manifest.tools.map { PluginToolDefinition(name: $0.name, description: $0.description, parameters: $0.parameters) },
                status: .disabled,
                notes: notes, isDSHShaped: manifest.isDSHShaped
            )

            guard enabled else {
                loaded.append(package)
                continue
            }
            do {
                guard entryInside else { throw PluginError.manifestInvalid("The entry path points outside the plugin folder.") }
                guard fileManager.fileExists(atPath: entryURL.path) else { throw PluginRuntimeError.entryMissing(manifest.entry) }
                guard let data = try? Data(contentsOf: entryURL), data.count <= Self.maxScriptBytes else {
                    throw PluginRuntimeError.entryUnreadable(manifest.entry)
                }
                guard let script = String(data: data, encoding: .utf8) else { throw PluginRuntimeError.entryUnreadable(manifest.entry) }
                let storage = PluginStorage(fileURL: storageRoot.appendingPathComponent(id + ".json"))
                let runtime = try PluginRuntime(pluginID: id, pluginName: manifest.name, pluginVersion: manifest.version,
                                                manifest: manifest, config: manifest.config, source: script, storage: storage)
                let definitions = try runtime.load()
                var collision: String?
                for definition in definitions {
                    if Self.reservedToolNames.contains(definition.name) {
                        collision = "Tool \"\(definition.name)\" conflicts with a Poki built-in tool."
                        break
                    }
                    if let owner = claimedTools[definition.name] {
                        collision = "Tool \"\(definition.name)\" is already provided by plugin \(owner)."
                        break
                    }
                }
                if let collision {
                    package.toolDeclarations = definitions
                    package.status = .failed(collision)
                } else {
                    for definition in definitions { claimedTools[definition.name] = manifest.name }
                    newRuntimes[id] = runtime
                    package.toolDeclarations = definitions
                    package.status = .ready
                }
            } catch let error as PluginRuntimeError {
                package.status = Self.status(for: error)
            } catch {
                package.status = .failed(error.localizedDescription)
            }
            loaded.append(package)
        }
        plugins = loaded
        runtimes = newRuntimes
        issues = foundIssues
    }

    private static func status(for error: PluginRuntimeError) -> PluginStatus {
        switch error {
        case .unsupportedSyntax, .entryMissing, .entryUnreadable, .missingHandler, .noRegisteredTools, .invalidName:
            return .incompatible(error.errorDescription ?? "Incompatible plugin.")
        default:
            return .failed(error.errorDescription ?? "Plugin failed to load.")
        }
    }

    /// Features the manifest or source asks for that the on-device runtime does not implement.
    static func compatibilityNotes(manifest: PluginManifest, source: String) -> [String] {
        var notes: [String] = []
        if manifest.dshPatch != nil {
            notes.append("DSH Cordis bundle (cordis.patch.yml): Cordis lifecycle APIs and Node packages are not available on iOS; ctx.tools.register, host.log, host.storage and host.notify work.")
        }
        let hasImport = source.range(of: "(?m)^\\s*import\\s", options: .regularExpression) != nil
        let hasRequire = source.contains("require(")
        if hasImport || hasRequire {
            notes.append("Node.js module loading (import/require) is not available in JavaScriptCore.")
        }
        if manifest.packageType == "module" {
            notes.append("ES module syntax is adapted for JavaScriptCore: export keywords are removed, imports are rejected.")
        }
        if let engines = manifest.enginesDSH {
            notes.append("Declares engines.dsh \(engines); the Cordis/Node runtime is not present on iOS.")
        }
        return notes
    }

    func plugin(withID id: String) -> PluginPackage? {
        plugins.first { $0.id == id }
    }

    func recentLogs(for id: String) -> [String] {
        runtimes[id]?.recentLogs() ?? []
    }

    // MARK: Install, create, enable, delete

    /// Installs a plugin folder (a directory holding package.json or plugin.json plus its files).
    @discardableResult
    func installFromDirectory(_ directory: URL, source: PluginSource = .file, replace: Bool = false) throws -> PluginPackage {
        let manifestURL = ["package.json", "plugin.json", "poki-plugin.json"]
            .map { directory.appendingPathComponent($0) }
            .first { fileManager.fileExists(atPath: $0.path) }
        guard let manifestURL else { throw PluginError.manifestMissing }
        let manifest = try PluginManifest.parse(fileURL: manifestURL)
        let id = PluginManifest.directoryID(for: manifest.name)
        let target = root.appendingPathComponent(id, isDirectory: true)
        if fileManager.fileExists(atPath: target.path) {
            if !replace { throw PluginError.alreadyInstalled(manifest.name) }
            try? fileManager.removeItem(at: target)
        }
        do {
            try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            let contents = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            for item in contents {
                let destination = target.appendingPathComponent(item.lastPathComponent)
                try fileManager.copyItem(at: item, to: destination)
            }
        } catch {
            throw PluginError.writeFailed(error.localizedDescription)
        }
        let now = Date()
        state.disabled.removeAll { $0 == id }
        state.meta[id] = .init(source: source.rawValue, installedAt: now.timeIntervalSince1970)
        try writeState()
        reload()
        guard let package = plugins.first(where: { $0.id == id }) else {
            throw PluginError.writeFailed("The plugin could not be read back.")
        }
        return package
    }

    @discardableResult
    func installFromFile(_ url: URL, replace: Bool = false) throws -> [PluginPackage] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch { throw PluginError.downloadFailed(error.localizedDescription) }
        guard data.count <= Self.maxPackageBytes else { throw PluginError.unsupportedFile(url.lastPathComponent + " (larger than 10 MB)") }
        if url.pathExtension.lowercased() == "zip" || data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            return try installArchive(data: data, source: .file, replace: replace)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw PluginError.unsupportedFile(url.lastPathComponent)
        }
        return [try installFromText(text, source: .file, replace: replace)]
    }

    @discardableResult
    func installFromURL(_ url: URL, replace: Bool = false) async throws -> [PluginPackage] {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw PluginError.unsupportedFile(url.absoluteString)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Poki iOS PluginManager", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw PluginError.downloadFailed(error.localizedDescription) }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw PluginError.httpStatus(http.statusCode)
        }
        guard data.count <= Self.maxPackageBytes else { throw PluginError.downloadFailed("The package is larger than 10 MB.") }
        if url.pathExtension.lowercased() == "zip" || data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            return try installArchive(data: data, source: .url, replace: replace)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw PluginError.downloadFailed("The downloaded package is not UTF-8 text.")
        }
        return [try installFromText(text, source: .url, replace: replace)]
    }

    /// Installs every plugin folder found in a ZIP archive (a folder holding package.json or plugin.json).
    @discardableResult
    func installArchive(data: Data, source: PluginSource, replace: Bool = false) throws -> [PluginPackage] {
        let temp = fileManager.temporaryDirectory.appendingPathComponent("poki-plugin-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temp) }
        do { _ = try ZipExtract.extract(data: data, to: temp) }
        catch { throw PluginError.manifestInvalid(error.localizedDescription) }
        let files = fileManager.enumerator(at: temp, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        let manifestNames: Set<String> = ["package.json", "plugin.json", "poki-plugin.json"]
        var folders: [URL] = []
        for file in files where manifestNames.contains(file.lastPathComponent) {
            let folder = file.deletingLastPathComponent().standardizedFileURL
            if !folders.contains(folder) { folders.append(folder) }
        }
        guard !folders.isEmpty else { throw PluginError.manifestMissing }
        // Install the shallowest folders first, and skip manifests that sit inside another plugin's node_modules.
        folders.sort { $0.path.count < $1.path.count }
        var installed: [PluginPackage] = []
        for folder in folders where !folder.path.contains("/node_modules/") {
            installed.append(try installFromDirectory(folder, source: source, replace: replace))
        }
        return installed
    }

    /// Installs a plugin from pasted JSON: a manifest object with an extra "code" string holding
    /// the script, e.g. {"name":"hello","version":"1.0.0","code":"function apply(ctx){...}"}.
    @discardableResult
    func installFromText(_ text: String, source: PluginSource = .pasted, replace: Bool = false) throws -> PluginPackage {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              var json = object as? [String: Any] else {
            throw PluginError.invalidText("Expected a JSON object with name and code.")
        }
        guard let code = json["code"] as? String, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PluginError.invalidText("The JSON needs a nonempty \"code\" string containing the plugin script.")
        }
        json.removeValue(forKey: "code")
        let entryName = (json["entry"] as? String).flatMap { try? PluginManifest.normalizeEntry($0) }
            ?? (json["main"] as? String).flatMap { try? PluginManifest.normalizeEntry($0) }
            ?? "index.js"
        if json["main"] == nil { json["main"] = entryName }
        if json["poki"] == nil {
            json["poki"] = ["entry": entryName]
        } else if var poki = json["poki"] as? [String: Any] {
            if poki["entry"] == nil { poki["entry"] = entryName }
            json["poki"] = poki
        }
        let temp = fileManager.temporaryDirectory.appendingPathComponent("poki-plugin-src-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temp) }
        do {
            try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)
            let manifestData = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
            try manifestData.write(to: temp.appendingPathComponent("package.json"), options: .atomic)
            let entryURL = temp.appendingPathComponent(entryName)
            try fileManager.createDirectory(at: entryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try code.write(to: entryURL, atomically: true, encoding: .utf8)
        } catch {
            throw PluginError.writeFailed(error.localizedDescription)
        }
        return try installFromDirectory(temp, source: source, replace: replace)
    }

    /// Creates a new plugin package with the given name, summary and script. When code is empty
    /// the default echo template is used.
    @discardableResult
    func create(name: String, description: String, code: String) throws -> PluginPackage {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PluginManifest.isValidName(trimmedName) else { throw PluginError.invalidName(trimmedName) }
        let trimmedSummary = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = PluginManifest.directoryID(for: trimmedName)
        if plugins.contains(where: { $0.id == id }) || fileManager.fileExists(atPath: root.appendingPathComponent(id).path) {
            throw PluginError.alreadyInstalled(trimmedName)
        }
        let script = code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.templateCode(toolName: Self.toolName(for: id), summary: trimmedSummary.isEmpty ? "Echo text back." : trimmedSummary)
            : code
        let manifest: [String: Any] = [
            "name": trimmedName,
            "version": "1.0.0",
            "description": trimmedSummary.isEmpty ? "A Poki plugin." : trimmedSummary,
            "main": "index.js",
            "poki": ["entry": "index.js"],
        ]
        let temp = fileManager.temporaryDirectory.appendingPathComponent("poki-plugin-new-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temp) }
        do {
            try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)
            let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            try manifestData.write(to: temp.appendingPathComponent("package.json"), options: .atomic)
            try script.write(to: temp.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)
        } catch {
            throw PluginError.writeFailed(error.localizedDescription)
        }
        return try installFromDirectory(temp, source: .created, replace: false)
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        guard plugins.contains(where: { $0.id == id }) else { return }
        if enabled { state.disabled.removeAll { $0 == id } }
        else if !state.disabled.contains(id) { state.disabled.append(id) }
        try? writeState()
        reload()
    }

    func delete(_ id: String) throws {
        guard let package = plugins.first(where: { $0.id == id }) else { throw PluginError.notFound }
        do {
            if fileManager.fileExists(atPath: package.directory.path) {
                try fileManager.removeItem(at: package.directory)
            }
        } catch {
            throw PluginError.writeFailed(error.localizedDescription)
        }
        let storageFile = storageRoot.appendingPathComponent(id + ".json")
        try? fileManager.removeItem(at: storageFile)
        state.disabled.removeAll { $0 == id }
        state.meta.removeValue(forKey: id)
        try writeState()
        reload()
    }

    // MARK: Tool registry and execution

    /// ToolSpecs contributed by enabled, healthy plugins; pass these to the model tools list.
    var toolSpecs: [ToolSpec] {
        var specs: [ToolSpec] = []
        for package in plugins where package.enabled && package.status == .ready {
            guard let runtime = runtimes[package.id] else { continue }
            for definition in package.toolDeclarations where runtime.hasTool(definition.name) {
                specs.append(ToolSpec(name: definition.name, description: definition.description, schema: definition.parameters))
            }
        }
        return specs
    }

    func hasTool(_ name: String) -> Bool {
        toolSpecs.contains { $0.name == name }
    }

    private func runtimeProvider(for tool: String) -> PluginRuntime? {
        for package in plugins where package.enabled && package.status == .ready {
            guard let runtime = runtimes[package.id] else { continue }
            if package.toolDeclarations.contains(where: { $0.name == tool }) && runtime.hasTool(tool) {
                return runtime
            }
        }
        return nil
    }

    /// Executes a plugin tool. Returns a ToolAnswer with isError set for unknown tools, thrown
    /// script errors and timeouts; never throws.
    func callTool(name: String, arguments: String) async -> PokiCore.ToolAnswer {
        guard let runtime = runtimeProvider(for: name) else {
            return PokiCore.ToolAnswer(text: "Unknown plugin tool: \(name). The plugin is disabled or was removed.", jpeg: nil, isError: true)
        }
        do {
            let text = try await runtime.callTool(name: name, arguments: arguments)
            return PokiCore.ToolAnswer(text: text, jpeg: nil, isError: false)
        } catch {
            return PokiCore.ToolAnswer(text: "\(name): \(error.localizedDescription)", jpeg: nil, isError: true)
        }
    }

    // MARK: Templates

    nonisolated static func toolName(for pluginID: String) -> String {
        let base = pluginID.lowercased().map { character -> Character in
            character.isASCII && (character.isLetter || character.isNumber) ? character : "_"
        }
        var name = String(base)
        while name.contains("__") { name = name.replacingOccurrences(of: "__", with: "_") }
        while name.hasPrefix("_") { name.removeFirst() }
        if name.count < 2 { name = "plugin_echo" }
        if let first = name.first, !first.isLetter { name = "p_" + name }
        if name.count > 40 { name = String(name.prefix(40)) }
        while name.hasSuffix("_") { name.removeLast() }
        if name.count < 2 { name = "plugin_echo" }
        return name
    }

    nonisolated static func templateCode(toolName: String, summary: String) -> String {
        let safeSummary = summary.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\n", with: " ")
        return """
        // Poki plugin: runs in JavaScriptCore. Node.js APIs, npm packages and network access are not available.
        // apply(ctx, config) is called once when the plugin loads; register tools synchronously.

        function apply(ctx, config) {
          ctx.tools.register({
            name: "\(toolName)",
            description: "\(safeSummary)",
            parameters: {
              type: "object",
              properties: {
                text: { type: "string", description: "Text to process" }
              },
              required: ["text"]
            }
          }, function (args) {
            var text = String(args.text || "");
            host.log("info", "\(toolName) called");
            host.storage.set("lastCall", { at: host.now(), text: text });
            return "Echo: " + text;
          });
        }
        """
    }

    nonisolated static func templateCode(forPluginName name: String) -> String {
        templateCode(toolName: toolName(for: name), summary: "Echo the input text back.")
    }
}

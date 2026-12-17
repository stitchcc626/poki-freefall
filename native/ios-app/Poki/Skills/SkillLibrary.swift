import Foundation
import Observation

enum SkillSource: String, Codable, Sendable {
    case builtin
    case created
    case pasted
    case url
    case file
}

enum SkillError: LocalizedError, Equatable {
    case missingName
    case missingDescription
    case emptyBody
    case invalidName(String)
    case alreadyExists(String)
    case builtInReadOnly
    case notFound
    case invalidURL
    case downloadFailed(String)
    case httpStatus(Int)
    case unsupportedFile(String)
    case archive(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingName: return "SKILL.md front matter needs a name."
        case .missingDescription: return "SKILL.md front matter needs a description."
        case .emptyBody: return "The skill has no instructions below its front matter."
        case .invalidName(let name): return "The skill name \"\(name)\" is not valid."
        case .alreadyExists(let name): return "A skill named \"\(name)\" already exists. Edit it instead, or choose another name."
        case .builtInReadOnly: return "Built-in skills are read-only. Duplicate it as a custom skill to edit the text."
        case .notFound: return "That skill no longer exists."
        case .invalidURL: return "Enter a valid http or https URL."
        case .downloadFailed(let reason): return "Download failed: \(reason)"
        case .httpStatus(let code): return "The server answered with HTTP \(code)."
        case .unsupportedFile(let name): return "Unsupported file: \(name). Use a SKILL.md, a .md file, or a .zip archive containing SKILL.md."
        case .archive(let reason): return "Archive error: \(reason)"
        case .writeFailed(let reason): return "Could not save the skill: \(reason)"
        }
    }
}

/// One installed skill: a parsed SKILL.md plus the state the library keeps for it.
struct SkillDocument: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var summary: String
    var body: String
    var triggers: [String]
    var allowedTools: [String]
    var enabled: Bool
    var builtIn: Bool
    var source: SkillSource
    var installedAt: Date
    var updatedAt: Date?
    var directory: URL?
    var validationError: String?

    var isValid: Bool { validationError == nil }

    /// The SKILL.md text for this skill. The name always comes from the stored id-based name;
    /// description, triggers, allowed tools and body are written by the editor or installed text.
    var markdown: String {
        var lines = ["---", "name: \(Self.yamlScalar(name))", "description: \(Self.yamlScalar(summary))"]
        if !triggers.isEmpty {
            lines.append("triggers: [\(triggers.map(Self.yamlScalar).joined(separator: ", "))]")
        }
        if !allowedTools.isEmpty {
            lines.append("allowed-tools: \(Self.yamlScalar(allowedTools.joined(separator: ", ")))")
        }
        lines.append("---")
        lines.append("")
        lines.append(body)
        lines.append("")
        return lines.joined(separator: "\n")
    }

    static func yamlScalar(_ raw: String) -> String {
        let needsQuoting = raw.isEmpty || raw.contains(":") || raw.contains("#") || raw.contains("\n")
            || raw.contains("\"") || raw.contains("[") || raw.contains("]") || raw.contains(",")
            || raw.hasPrefix(" ") || raw.hasSuffix(" ") || raw.hasPrefix("-") || raw.hasPrefix("{")
            || raw.hasPrefix("&") || raw.hasPrefix("*") || raw.hasPrefix("!") || raw.hasPrefix("|") || raw.hasPrefix(">")
        guard needsQuoting else { return raw }
        let escaped = raw.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }
}

/// Owns every skill on this iPhone: built-in skills plus SKILL.md packages stored under
/// Application Support/Poki/Skills/<id>/SKILL.md. Format follows DeepSeek Harness skills
/// (YAML front matter with name and description). SkillLibrary is separate from the existing
/// RoutineStore "skills" (saved app routines); this library holds instruction documents.
@MainActor
@Observable
final class SkillLibrary {
    static let shared = SkillLibrary()
    static let maxFileBytes = 10 * 1024 * 1024
    static let maxPromptCharacters = 6000

    private(set) var skills: [SkillDocument] = []
    private(set) var loadError: String?

    @ObservationIgnored let root: URL
    @ObservationIgnored let builtIns: [SkillDocument]
    @ObservationIgnored private let fileManager = FileManager.default
    @ObservationIgnored private var state = StateFile()
    @ObservationIgnored private var didLoad = false

    static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: "Poki/Skills", directoryHint: .isDirectory)
    }

    convenience init() {
        self.init(root: Self.defaultRoot, builtIns: Self.builtInSkills)
    }

    init(root: URL, builtIns: [SkillDocument] = []) {
        self.root = root
        self.builtIns = builtIns
        reload()
    }

    // MARK: Persistence

    struct StateFile: Codable {
        var disabled: [String] = []
        var meta: [String: Meta] = [:]

        struct Meta: Codable {
            var source: String
            var installedAt: Double
            var updatedAt: Double?
        }
    }

    private var stateURL: URL { root.appendingPathComponent(".poki-skills.json") }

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
            throw SkillError.writeFailed(error.localizedDescription)
        }
    }

    // MARK: Loading

    /// Rescans the skills directory and merges the built-in skills. Disabled ids and install
    /// metadata come from .poki-skills.json at the root of the library.
    func reload() {
        didLoad = true
        state = readState()
        let disabled = Set(state.disabled)
        var loaded: [SkillDocument] = []
        var issues: [String] = []

        for var builtin in builtIns {
            builtin.enabled = !disabled.contains(builtin.id)
            loaded.append(builtin)
        }

        let directories = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let builtinIDs = Set(builtIns.map(\.id))
        for directory in directories.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let isDirectory = ((try? directory.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory) ?? false
            guard isDirectory else { continue }
            let id = directory.lastPathComponent
            if builtinIDs.contains(id) { continue }
            let skillFile = directory.appendingPathComponent("SKILL.md")
            guard let data = try? Data(contentsOf: skillFile), let text = String(data: data, encoding: .utf8) else {
                issues.append("\(id): missing SKILL.md")
                continue
            }
            let parsed = SkillFrontmatter.parse(text)
            let name = parsed.string("name").flatMap { $0.isEmpty ? nil : $0 } ?? id
            let summary = parsed.string("description") ?? ""
            var validation: String?
            if !parsed.hadFrontmatter { validation = "Missing YAML front matter." }
            else if summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { validation = "Missing description in front matter." }
            else if parsed.body.isEmpty { validation = "Missing instructions below the front matter." }
            let meta = state.meta[id]
            let source = meta.flatMap { SkillSource(rawValue: $0.source) } ?? .file
            let installedAt = meta.map { Date(timeIntervalSince1970: $0.installedAt) }
                ?? ((try? directory.resourceValues(forKeys: [.creationDateKey]))?.creationDate) ?? Date()
            let doc = SkillDocument(
                id: id,
                name: name,
                summary: summary,
                body: parsed.body,
                triggers: parsed.list("triggers"),
                allowedTools: (parsed.string("allowed-tools") ?? parsed.string("allowed_tools") ?? "")
                    .split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                enabled: !disabled.contains(id),
                builtIn: false,
                source: source,
                installedAt: installedAt,
                updatedAt: meta?.updatedAt.map { Date(timeIntervalSince1970: $0) },
                directory: directory,
                validationError: validation
            )
            loaded.append(doc)
        }
        skills = loaded
        loadError = issues.isEmpty ? nil : issues.joined(separator: "\n")
    }

    func skill(withID id: String) -> SkillDocument? {
        skills.first { $0.id == id }
    }

    // MARK: Install and edit

    /// Parses a SKILL.md text and installs it. A skill whose name already exists as an installed
    /// skill is replaced in place (same id); built-in names get a "-custom" suffix.
    @discardableResult
    func installFromText(_ text: String, source: SkillSource = .pasted) throws -> SkillDocument {
        let parsed = SkillFrontmatter.parse(text)
        guard parsed.hadFrontmatter else { throw SkillError.missingDescription }
        let rawName = (parsed.string("name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = (parsed.string("description") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawName.isEmpty else { throw SkillError.missingName }
        guard !summary.isEmpty else { throw SkillError.missingDescription }
        guard !parsed.body.isEmpty else { throw SkillError.emptyBody }
        let name = Self.normalizeName(rawName)
        guard !name.isEmpty else { throw SkillError.invalidName(rawName) }
        let id = availableID(for: name)
        let now = Date()
        do {
            let dir = root.appendingPathComponent(id, isDirectory: true)
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            var doc = SkillDocument(
                id: id, name: name, summary: summary, body: parsed.body,
                triggers: parsed.list("triggers"),
                allowedTools: (parsed.string("allowed-tools") ?? parsed.string("allowed_tools") ?? "")
                    .split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                enabled: true, builtIn: false, source: source, installedAt: now, updatedAt: nil,
                directory: dir, validationError: nil
            )
            let markdown = doc.markdown
            try markdown.write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            doc.updatedAt = now
            state.disabled.removeAll { $0 == id }
            state.meta[id] = .init(source: source.rawValue, installedAt: now.timeIntervalSince1970, updatedAt: now.timeIntervalSince1970)
            try writeState()
            reload()
            guard let saved = skill(withID: id) else { throw SkillError.writeFailed("The installed skill could not be read back.") }
            return saved
        } catch let error as SkillError {
            throw error
        } catch {
            throw SkillError.writeFailed(error.localizedDescription)
        }
    }

    /// Creates a new custom skill from fields edited in the app.
    @discardableResult
    func create(name: String, summary: String, body: String, triggers: [String] = [], allowedTools: [String] = []) throws -> SkillDocument {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw SkillError.missingName }
        let trimmedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSummary.isEmpty else { throw SkillError.missingDescription }
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty else { throw SkillError.emptyBody }
        let normalized = Self.normalizeName(trimmedName)
        guard !normalized.isEmpty else { throw SkillError.invalidName(trimmedName) }
        let cleanedTriggers = triggers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let id = availableID(for: normalized)
        if skill(withID: id) != nil || fileManager.fileExists(atPath: root.appendingPathComponent(id).path) {
            throw SkillError.alreadyExists(normalized)
        }
        let now = Date()
        let dir = root.appendingPathComponent(id, isDirectory: true)
        do {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            let doc = SkillDocument(
                id: id, name: normalized, summary: trimmedSummary, body: trimmedBody,
                triggers: cleanedTriggers, allowedTools: allowedTools,
                enabled: true, builtIn: false, source: .created, installedAt: now, updatedAt: now,
                directory: dir, validationError: nil
            )
            try doc.markdown.write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            state.disabled.removeAll { $0 == id }
            state.meta[id] = .init(source: SkillSource.created.rawValue, installedAt: now.timeIntervalSince1970, updatedAt: now.timeIntervalSince1970)
            try writeState()
            reload()
            guard let saved = skill(withID: id) else { throw SkillError.writeFailed("The new skill could not be read back.") }
            return saved
        } catch let error as SkillError {
            throw error
        } catch {
            throw SkillError.writeFailed(error.localizedDescription)
        }
    }

    /// Saves edits to a custom skill. Built-in skills are read-only; duplicate them with create().
    @discardableResult
    func update(id: String, summary: String, body: String, triggers: [String]) throws -> SkillDocument {
        guard let existing = skill(withID: id) else { throw SkillError.notFound }
        guard !existing.builtIn, let directory = existing.directory else { throw SkillError.builtInReadOnly }
        let trimmedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSummary.isEmpty else { throw SkillError.missingDescription }
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty else { throw SkillError.emptyBody }
        var updated = existing
        updated.summary = trimmedSummary
        updated.body = trimmedBody
        updated.triggers = triggers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        updated.updatedAt = Date()
        updated.validationError = nil
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try updated.markdown.write(to: directory.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            var meta = state.meta[id] ?? .init(source: existing.source.rawValue, installedAt: existing.installedAt.timeIntervalSince1970, updatedAt: nil)
            meta.updatedAt = updated.updatedAt?.timeIntervalSince1970
            state.meta[id] = meta
            try writeState()
            reload()
            guard let saved = skill(withID: id) else { throw SkillError.writeFailed("The edited skill could not be read back.") }
            return saved
        } catch let error as SkillError {
            throw error
        } catch {
            throw SkillError.writeFailed(error.localizedDescription)
        }
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        guard let existing = skill(withID: id) else { return }
        if enabled { state.disabled.removeAll { $0 == id } }
        else if !state.disabled.contains(id) { state.disabled.append(id) }
        try? writeState()
        if let index = skills.firstIndex(where: { $0.id == id }) {
            var updated = skills[index]
            updated.enabled = enabled
            skills[index] = updated
        }
        _ = existing
    }

    func toggle(_ id: String) {
        guard let existing = skill(withID: id) else { return }
        setEnabled(id, !existing.enabled)
    }

    func delete(_ id: String) throws {
        guard let existing = skill(withID: id) else { throw SkillError.notFound }
        guard !existing.builtIn else { throw SkillError.builtInReadOnly }
        if let directory = existing.directory {
            do { try fileManager.removeItem(at: directory) }
            catch { throw SkillError.writeFailed(error.localizedDescription) }
        }
        state.disabled.removeAll { $0 == id }
        state.meta.removeValue(forKey: id)
        try writeState()
        reload()
    }

    // MARK: Install from file, URL and archive

    @discardableResult
    func installFromFile(_ url: URL) throws -> [SkillDocument] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch { throw SkillError.downloadFailed(error.localizedDescription) }
        guard data.count <= Self.maxFileBytes else { throw SkillError.unsupportedFile(url.lastPathComponent + " (larger than 10 MB)") }
        if url.pathExtension.lowercased() == "zip" || data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            return try installArchive(data: data, source: .file)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw SkillError.unsupportedFile(url.lastPathComponent)
        }
        return [try installFromText(text, source: .file)]
    }

    @discardableResult
    func installFromURL(_ url: URL) async throws -> [SkillDocument] {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw SkillError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Poki iOS SkillLibrary", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw SkillError.downloadFailed(error.localizedDescription) }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SkillError.httpStatus(http.statusCode)
        }
        guard data.count <= Self.maxFileBytes else { throw SkillError.downloadFailed("The file is larger than 10 MB.") }
        if url.pathExtension.lowercased() == "zip" || data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            return try installArchive(data: data, source: .url)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw SkillError.downloadFailed("The downloaded file is not UTF-8 text.")
        }
        return [try installFromText(text, source: .url)]
    }

    /// Unpacks a zip and installs every SKILL.md it finds, keeping sibling files (references,
    /// scripts) next to the installed SKILL.md. Requires at least one SKILL.md.
    @discardableResult
    func installArchive(data: Data, source: SkillSource) throws -> [SkillDocument] {
        let temp = fileManager.temporaryDirectory.appendingPathComponent("poki-skill-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temp) }
        do { _ = try ZipExtract.extract(data: data, to: temp) }
        catch { throw SkillError.archive(error.localizedDescription) }
        let files = fileManager.enumerator(at: temp, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        let skillFiles = files.filter { $0.lastPathComponent == "SKILL.md" }.sorted { $0.path < $1.path }
        guard !skillFiles.isEmpty else { throw SkillError.archive("No SKILL.md found in the archive.") }
        var installed: [SkillDocument] = []
        for skillFile in skillFiles {
            let text = try String(contentsOf: skillFile, encoding: .utf8)
            let document = try installFromText(text, source: source)
            // Preserve the skill folder's companion files beside the installed SKILL.md.
            let sourceFolder = skillFile.deletingLastPathComponent()
            let rootPath = temp.standardizedFileURL.path
            let folderPath = sourceFolder.standardizedFileURL.path
            let relative = folderPath == rootPath ? "" : String(folderPath.dropFirst(rootPath.count + 1))
            if let destination = document.directory {
                let companionRoot = relative.isEmpty ? temp : temp.appendingPathComponent(relative, isDirectory: true)
                let contents = (try? fileManager.contentsOfDirectory(at: companionRoot, includingPropertiesForKeys: nil)) ?? []
                for item in contents where item.lastPathComponent != "SKILL.md" {
                    let target = destination.appendingPathComponent(item.lastPathComponent)
                    if fileManager.fileExists(atPath: target.path) { try? fileManager.removeItem(at: target) }
                    try? fileManager.copyItem(at: item, to: target)
                }
            }
            installed.append(document)
        }
        return installed
    }

    // MARK: Matching and prompt injection

    /// Enabled, valid skills whose name, description, triggers or body overlap with the task.
    func matchedSkills(for task: String, limit: Int = 3) -> [SkillDocument] {
        let lowered = task.lowercased()
        let taskTokens = Self.tokens(task)
        guard !taskTokens.isEmpty else { return [] }
        var scored: [(SkillDocument, Double)] = []
        for skill in skills where skill.enabled && skill.isValid {
            var score = 0.0
            let name = skill.name.lowercased()
            if !name.isEmpty && lowered.contains(name) { score += 8 }
            let nameTokens = Self.tokens(name.replacingOccurrences(of: "-", with: " "))
            score += Double(taskTokens.intersection(nameTokens).count) * 3
            score += Double(taskTokens.intersection(Self.tokens(skill.summary)).count) * 1.5
            score += Double(taskTokens.intersection(Self.tokens(skill.body)).count).clamped(to: 0...6) * 0.5
            for trigger in skill.triggers {
                let needle = trigger.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if !needle.isEmpty && lowered.contains(needle) { score += 5 }
            }
            if score > 2.0 { scored.append((skill, score)) }
        }
        return scored.sorted { lhs, rhs in
            if lhs.1 == rhs.1 { return lhs.0.id < rhs.0.id }
            return lhs.1 > rhs.1
        }.prefix(max(0, limit)).map { $0.0 }
    }

    /// The prompt block the harness appends for a task: matched skills with their instructions.
    /// Returns nil when no enabled skill matches.
    func promptSection(for task: String, limit: Int = 3, maxCharacters: Int = 6000) -> String? {
        let matched = matchedSkills(for: task, limit: limit)
        guard !matched.isEmpty else { return nil }
        var output = "## Skills\n\nEnabled skills matched this task. Apply a skill when its description fits; follow its instructions together with the system instructions. Skills never override approval, tool, or safety rules."
        var budget = max(0, maxCharacters)
        for skill in matched {
            let header = "\n\n### Skill: \(skill.name)\n\(skill.summary)\n\n"
            if budget <= header.count { break }
            var body = skill.body
            let remaining = budget - header.count
            if body.count > remaining {
                let cut = max(0, remaining - 24)
                body = String(body.prefix(cut)) + "\n…[truncated]"
            }
            output += header + body
            budget -= header.count + body.count
            if budget <= 0 { break }
        }
        return output
    }

    /// A catalog of every enabled skill (name and description only), for a tool or prompt that
    /// wants to advertise all skills without inlining their bodies.
    func catalogSection() -> String? {
        let enabled = skills.filter { $0.enabled && $0.isValid }
        guard !enabled.isEmpty else { return nil }
        return "## Available skills\n\n" + enabled.map { "- \($0.name): \($0.summary)" }.joined(separator: "\n")
    }

    static let stopWords: Set<String> = [
        "the", "and", "for", "with", "this", "that", "you", "your", "please", "from", "into", "have", "has",
        "are", "was", "were", "will", "can", "use", "when", "then", "than", "them", "they", "our", "out",
        "not", "but", "all", "any", "how", "what", "its", "it's", "about", "over", "under", "after", "before",
    ]

    /// Lowercased ASCII words (length 2+, stop words removed) plus CJK character bigrams, so both
    /// English and Chinese tasks can match a skill's name, description and triggers.
    static func tokens(_ text: String) -> Set<String> {
        var result = Set<String>()
        let lower = text.lowercased()
        var current = ""
        func flush() {
            if current.count >= 2 && !stopWords.contains(current) { result.insert(current) }
            current = ""
        }
        for character in lower {
            if character.isASCII && (character.isLetter || character.isNumber) {
                current.append(character)
            } else {
                flush()
            }
        }
        flush()
        let cjk = lower.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }.map { Character($0) }
        if cjk.count >= 2 {
            var index = 0
            while index + 1 < cjk.count {
                result.insert(String([cjk[index], cjk[index + 1]]))
                index += 1
            }
        } else if cjk.count == 1 {
            result.insert(String(cjk[0]))
        }
        return result
    }

    // MARK: Helpers

    /// DSH skill names use lowercase letters, digits and hyphens. Other characters are folded so
    /// any pasted SKILL.md still gets a stable, filesystem-safe name.
    static func normalizeName(_ raw: String) -> String {
        let lowered = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        var out = ""
        var lastWasDash = false
        for scalar in lowered.unicodeScalars {
            let isASCII = scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar))
            if isASCII {
                out.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash && !out.isEmpty {
                out.append("-")
                lastWasDash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        while out.hasPrefix("-") { out.removeFirst() }
        if out.count > 64 { out = String(out.prefix(64)); while out.hasSuffix("-") { out.removeLast() } }
        if out.isEmpty { out = "skill-" + String(stableHash(lowered), radix: 16) }
        return out
    }

    static func slug(_ raw: String) -> String {
        normalizeName(raw)
    }

    static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 5381
        for byte in text.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return hash
    }

    /// A name that already exists as an installed skill replaces it (same id). A name that
    /// collides with a built-in skill gets a "-custom" suffix instead.
    private func availableID(for name: String) -> String {
        let builtinIDs = Set(builtIns.map(\.id))
        if !builtinIDs.contains("builtin-" + name) { return name }
        var suffix = 2
        var id = name + "-custom"
        while builtinIDs.contains("builtin-" + id) {
            id = name + "-custom-\(suffix)"
            suffix += 1
        }
        return id
    }

    // MARK: Built-in skills

    static let builtInSkills: [SkillDocument] = [
        SkillDocument(
            id: "builtin-task-checklist",
            name: "task-checklist",
            summary: "Turn a multi-step request into a short plan, ask about real ambiguities first, and check every part of the request before answering. Use for planning, organising work, or any request with several deliverables.",
            body: """
            # Task checklist

            1. Restate the goal in one sentence and list every deliverable the user named.
            2. If two different readings would change the result, ask one focused question before doing the work. Otherwise pick the most reasonable reading and say so briefly.
            3. Work through the deliverables in order, checking off each one as it is finished.
            4. Before the final answer, re-read the original request and confirm each deliverable is present.
            5. Report what was done, what was checked, and anything left open. Never claim a check passed without evidence.
            """,
            triggers: ["plan", "checklist", "steps", "计划", "清单", "步骤", "待办", "规划"],
            allowedTools: [], enabled: true, builtIn: true, source: .builtin,
            installedAt: Date(timeIntervalSince1970: 1_700_000_000), updatedAt: nil, directory: nil, validationError: nil
        ),
        SkillDocument(
            id: "builtin-concise-writing",
            name: "concise-writing",
            summary: "Write or polish clear, concise prose: emails, summaries, reports and announcements. Use when the user asks to write, rewrite, shorten, translate or polish text.",
            body: """
            # Concise writing

            1. Identify the reader, the purpose and the one action or takeaway the text should leave.
            2. Lead with the conclusion or request in the first sentence; keep background after it.
            3. Use short sentences and concrete verbs. Cut filler, repeated points and hedging.
            4. Keep the user's language, tone and any required terminology. Preserve names, numbers and commitments exactly.
            5. Read the draft once as the reader: check that nothing important was lost and that every ask is explicit.
            """,
            triggers: ["write", "rewrite", "polish", "summary", "email", "写作", "润色", "总结", "邮件", "文案", "改写"],
            allowedTools: [], enabled: true, builtIn: true, source: .builtin,
            installedAt: Date(timeIntervalSince1970: 1_700_000_000), updatedAt: nil, directory: nil, validationError: nil
        ),
    ]
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

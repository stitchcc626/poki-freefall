import Foundation

/// One tool a plugin offers: the model-facing name, description and JSON Schema for its arguments.
struct PluginToolDeclaration {
    var name: String
    var description: String
    var parameters: [String: Any]
}

enum PluginManifestError: LocalizedError, Equatable {
    case invalidJSON(String)
    case missingName
    case missingEntry(String)
    case invalidTool(String)
    case invalidName(String)

    var errorDescription: String? {
        switch self {
        case .invalidJSON(let why): return "The plugin manifest is not valid JSON: \(why)"
        case .missingName: return "The plugin manifest needs a name."
        case .missingEntry(let path): return "The plugin entry path is not allowed: \(path)"
        case .invalidTool(let why): return "Invalid plugin tool: \(why)"
        case .invalidName(let name): return "The plugin name \"\(name)\" is not valid. Use letters, digits, dots, dashes or underscores (an optional @scope/ prefix is allowed)."
        }
    }
}

/// A plugin manifest. The primary format is a DeepSeek Harness style package.json:
///
///     {
///       "name": "hello-plugin", "version": "1.0.0", "description": "...",
///       "type": "module",
///       "exports": { ".": "./index.js" },
///       "dsh": { "bundle": { "patch": "./cordis.patch.yml" } }
///     }
///
/// Poki reads name, version, description, main/exports, engines.dsh and the dsh.bundle.patch
/// marker from that shape. Tools and the entry script come from an optional "poki" section
/// (also accepted as "dsh.poki"), or from the script's own registrations:
///
///     "poki": { "entry": "index.js", "tools": [ { "name": "...", "description": "...", "parameters": {...} } ] }
///
/// A package that only declares a DSH Cordis bundle patch is recognized, reported as DSH-shaped,
/// and then fails at load time with a clear message when it needs Node or Cordis APIs.
struct PluginManifest {
    var name: String
    var version: String
    var summary: String
    var entry: String
    var tools: [PluginToolDeclaration]
    var config: [String: Any]
    var dshPatch: String?
    var enginesDSH: String?
    var packageType: String?
    var isDSHShaped: Bool
    var manifestFileName: String
    var rawText: String

    static func parse(fileURL: URL) throws -> PluginManifest {
        let data: Data
        do { data = try Data(contentsOf: fileURL) }
        catch { throw PluginManifestError.invalidJSON(error.localizedDescription) }
        guard let text = String(data: data, encoding: .utf8) else {
            throw PluginManifestError.invalidJSON("The manifest is not UTF-8 text.")
        }
        return try parse(text: text, fileName: fileURL.lastPathComponent)
    }

    static func parse(text: String, fileName: String = "package.json") throws -> PluginManifest {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let json = object as? [String: Any] else {
            throw PluginManifestError.invalidJSON("Expected a JSON object.")
        }
        let rawName = (json["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawName.isEmpty else { throw PluginManifestError.missingName }
        guard isValidName(rawName) else { throw PluginManifestError.invalidName(rawName) }
        let version = (json["version"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let dsh = json["dsh"] as? [String: Any]
        let poki = json["poki"] as? [String: Any] ?? dsh?["poki"] as? [String: Any] ?? [:]
        let summary = (poki["description"] as? String)
            ?? (json["description"] as? String)
            ?? ""
        let entryRaw = (poki["entry"] as? String)
            ?? (json["main"] as? String)
            ?? exportsEntry(json["exports"])
            ?? "index.js"
        let entry = try normalizeEntry(entryRaw)
        let toolObjects = (poki["tools"] as? [[String: Any]]) ?? (json["tools"] as? [[String: Any]]) ?? []
        var tools: [PluginToolDeclaration] = []
        for object in toolObjects {
            guard let name = (object["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                throw PluginManifestError.invalidTool("every tool needs a name")
            }
            guard isValidToolName(name) else {
                throw PluginManifestError.invalidTool("tool name \"\(name)\" must be 2-48 lowercase letters, digits or underscores, starting with a letter")
            }
            let description = (object["description"] as? String) ?? ""
            let parameters = (object["parameters"] as? [String: Any]) ?? ["type": "object", "properties": [String: Any]()]
            tools.append(PluginToolDeclaration(name: name, description: description, parameters: normalizedSchema(parameters)))
        }
        let config = (poki["config"] as? [String: Any]) ?? [:]
        let dshPatch = ((dsh?["bundle"] as? [String: Any])?["patch"] as? String)
        let enginesDSH = (json["engines"] as? [String: Any])?["dsh"] as? String
        let packageType = json["type"] as? String
        let keywords = json["keywords"] as? [String] ?? []
        let isDSHShaped = dsh != nil || dshPatch != nil || keywords.contains("dsh-plugin") || json["cordis"] != nil
        return PluginManifest(
            name: rawName,
            version: version.isEmpty ? "0.0.0" : version,
            summary: summary.isEmpty ? "No description." : summary,
            entry: entry,
            tools: tools,
            config: config,
            dshPatch: dshPatch,
            enginesDSH: enginesDSH,
            packageType: packageType,
            isDSHShaped: isDSHShaped,
            manifestFileName: fileName,
            rawText: text
        )
    }

    /// Resolves the "." export of a package.json exports field.
    static func exportsEntry(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        guard let dictionary = value as? [String: Any] else { return nil }
        if let dot = dictionary["."] {
            if let string = dot as? String { return string }
            if let nested = dot as? [String: Any] {
                for key in ["import", "default", "require", "node"] {
                    if let string = nested[key] as? String { return string }
                }
            }
        }
        for key in ["import", "default"] {
            if let string = dictionary[key] as? String { return string }
        }
        return nil
    }

    /// Only relative paths inside the plugin directory are accepted.
    static func normalizeEntry(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.replacingOccurrences(of: "\\", with: "/")
        if normalized.isEmpty || normalized.hasPrefix("/") || normalized.contains("://")
            || normalized.split(separator: "/").contains("..") || normalized.hasPrefix("~") {
            throw PluginManifestError.missingEntry(raw)
        }
        var cleaned = normalized
        while cleaned.hasPrefix("./") { cleaned.removeFirst(2) }
        guard !cleaned.isEmpty else { throw PluginManifestError.missingEntry(raw) }
        return cleaned
    }

    static func isValidToolName(_ name: String) -> Bool {
        name.range(of: "^[a-z][a-z0-9_]{1,47}$", options: .regularExpression) != nil
    }

    static func isValidName(_ name: String) -> Bool {
        name.range(of: "^@?[A-Za-z0-9][A-Za-z0-9._-]*(/[A-Za-z0-9][A-Za-z0-9._-]*)?$", options: .regularExpression) != nil && name.count <= 80
    }

    static func normalizedSchema(_ schema: [String: Any]) -> [String: Any] {
        var copy = schema
        if (copy["type"] as? String) != "object" { copy["type"] = "object" }
        if copy["properties"] == nil { copy["properties"] = [String: Any]() }
        return copy
    }

    static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 5381
        for byte in text.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return hash
    }

    /// A filesystem-safe directory id from a package name: "@scope/name" becomes "scope-name".
    static func directoryID(for name: String) -> String {
        var out = ""
        var lastWasDash = false
        for scalar in name.lowercased().unicodeScalars {
            if scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar)) {
                out.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if scalar == "/" || scalar == "@" || scalar == "." || scalar == "_" || scalar == "-" {
                if !lastWasDash && !out.isEmpty { out.append("-"); lastWasDash = true }
            } else if !lastWasDash && !out.isEmpty {
                out.append("-"); lastWasDash = true
            }
        }
        while out.hasPrefix("-") { out.removeFirst() }
        while out.hasSuffix("-") { out.removeLast() }
        if out.isEmpty { out = "plugin-" + String(stableHash(name), radix: 16) }
        if out.count > 64 { out = String(out.prefix(64)); while out.hasSuffix("-") { out.removeLast() } }
        return out
    }
}

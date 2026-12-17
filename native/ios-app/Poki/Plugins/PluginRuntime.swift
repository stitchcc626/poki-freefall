import Foundation
import JavaScriptCore
import UserNotifications

struct PluginToolDefinition {
    var name: String
    var description: String
    var parameters: [String: Any]
}

enum PluginRuntimeError: LocalizedError {
    case entryMissing(String)
    case entryUnreadable(String)
    case unsupportedSyntax(String)
    case scriptError(String)
    case noRegisteredTools
    case missingHandler(String)
    case unknownTool(String)
    case timedOut(String)
    case invalidResult
    case invalidName(String)

    var errorDescription: String? {
        switch self {
        case .entryMissing(let path): return "Plugin entry not found: \(path)"
        case .entryUnreadable(let path): return "Plugin entry is not UTF-8 text: \(path)"
        case .unsupportedSyntax(let why): return why
        case .scriptError(let why): return why
        case .noRegisteredTools: return "The plugin did not register any tools. Call ctx.tools.register(...) inside apply(ctx, config) (or export a tools object)."
        case .missingHandler(let name): return "The manifest declares tool \"\(name)\" but the plugin script registered no handler for it."
        case .unknownTool(let name): return "Unknown plugin tool: \(name)"
        case .timedOut(let what): return "The plugin timed out during \(what). A script may be stuck in a loop; disable the plugin."
        case .invalidResult: return "The plugin returned an invalid result."
        case .invalidName(let name): return "The plugin tool name \"\(name)\" must be 2-48 lowercase letters, digits or underscores, starting with a letter."
        }
    }
}

/// Bounded log lines a plugin wrote through host.log, newest last. Thread-safe.
final class PluginLogBox: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var entries: [String] = []

    init(limit: Int = 200) { self.limit = limit }

    func append(level: String, message: String) {
        let line = "[\(Int(Date().timeIntervalSince1970)) \(level)] \(message)"
        lock.lock()
        entries.append(line)
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
        lock.unlock()
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

/// Per-plugin key-value storage persisted as one JSON file. Values are JSON values; the API used
/// by the JavaScript bridge passes JSON strings so no NSObject bridging is needed. Bounded to 200
/// keys and 64 KB per value.
final class PluginStorage: @unchecked Sendable {
    static let maxKeys = 200
    static let maxValueBytes = 64 * 1024

    private let fileURL: URL
    private var values: [String: Any]
    private let lock = NSLock()

    init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let object = try? JSONSerialization.jsonObject(with: data),
           let dictionary = object as? [String: Any] {
            values = dictionary
        } else {
            values = [:]
        }
    }

    /// The value as standalone JSON, wrapped in a found/not-found box so the JS side can tell an
    /// absent key from a stored null.
    func boxJSON(forKey key: String) -> String {
        lock.lock()
        let value = values[key]
        lock.unlock()
        guard let value, JSONSerialization.isValidJSONObject(["value": value]) else {
            return "{\"found\":false}"
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["found": true, "value": value]),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"found\":false}"
        }
        return text
    }

    /// Stores a JSON fragment. Returns an empty string on success, or a user-facing error text.
    func setJSON(_ json: String, forKey key: String) -> String {
        let cleanedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedKey.isEmpty else { return "host.storage.set: the key is empty." }
        guard cleanedKey.count <= 128 else { return "host.storage.set: the key is longer than 128 characters." }
        guard let data = json.data(using: .utf8), data.count <= Self.maxValueBytes else {
            return "host.storage.set: the value is larger than 64 KB."
        }
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              JSONSerialization.isValidJSONObject(["value": object]) else {
            return "host.storage.set: the value is not valid JSON."
        }
        lock.lock()
        if values[cleanedKey] == nil && values.count >= Self.maxKeys {
            lock.unlock()
            return "host.storage.set: the plugin reached the limit of \(Self.maxKeys) stored keys."
        }
        values[cleanedKey] = object
        let snapshot = values
        lock.unlock()
        return persist(snapshot)
    }

    func remove(key: String) -> String {
        lock.lock()
        values.removeValue(forKey: key)
        let snapshot = values
        lock.unlock()
        return persist(snapshot)
    }

    func keysJSON() -> String {
        lock.lock()
        let keys = Array(values.keys).sorted()
        lock.unlock()
        guard let data = try? JSONSerialization.data(withJSONObject: keys), let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }

    private func persist(_ snapshot: [String: Any]) -> String {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys])
            try data.write(to: fileURL, options: .atomic)
            return ""
        } catch {
            return "host.storage: could not save: \(error.localizedDescription)"
        }
    }
}

/// Local notification + in-app NoticeCenter hook for host.notify().
enum PluginNotifier {
    static let noticeName = Notification.Name("PokiPluginNotice")

    static func deliver(plugin: String, title: String, body: String) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: noticeName, object: nil,
                                            userInfo: ["plugin": plugin, "title": title, "body": body])
            let content = UNMutableNotificationContent()
            content.title = title.isEmpty ? plugin : title
            content.body = body
            content.sound = .default
            let identifier = "poki-plugin-\(plugin)-\(UUID().uuidString)"
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil), withCompletionHandler: nil)
        }
    }
}

/// Runs one plugin's JavaScript in JavaScriptCore. Every JSContext touch happens on the runtime's
/// own serial queue. Calls have a timeout, but JavaScriptCore cannot interrupt a running script,
/// so a plugin stuck in an infinite loop keeps that queue busy until the app restarts; the timed
/// out caller is released and the timeout/result race resumes the continuation only once.
final class PluginRuntime: @unchecked Sendable {
    static let maxOutputCharacters = 20_000
    static let maxArgumentsBytes = 100_000
    static let loadTimeout: TimeInterval = 5

    let pluginID: String
    let pluginName: String
    let pluginVersion: String
    let manifest: PluginManifest
    let timeout: TimeInterval
    let logBox: PluginLogBox
    let storage: PluginStorage

    private let queue: DispatchQueue
    private let context: JSContext
    private let bootstrapScript: String
    private let entryScript: String
    private var loadedDefinitions: [PluginToolDefinition] = []
    private var didLoad = false

    init(pluginID: String, pluginName: String, pluginVersion: String, manifest: PluginManifest,
         config: [String: Any], source: String, storage: PluginStorage, timeout: TimeInterval = 10) throws {
        self.pluginID = pluginID
        self.pluginName = pluginName
        self.pluginVersion = pluginVersion
        self.manifest = manifest
        self.timeout = timeout
        let logBox = PluginLogBox()
        self.logBox = logBox
        self.storage = storage
        self.queue = DispatchQueue(label: "poki.plugin.\(pluginID)", qos: .userInitiated)

        let processed = try Self.preprocess(source)
        self.entryScript = processed

        let context = JSContext()!
        self.context = context

        let logBlock: @convention(block) (String, String) -> Void = { level, message in
            logBox.append(level: level, message: message)
        }
        let storageGet: @convention(block) (String) -> String = { key in storage.boxJSON(forKey: key) }
        let storageSet: @convention(block) (String, String) -> String = { key, json in storage.setJSON(json, forKey: key) }
        let storageRemove: @convention(block) (String) -> String = { key in storage.remove(key: key) }
        let storageKeys: @convention(block) () -> String = { storage.keysJSON() }
        let notifyBlock: @convention(block) (String, String) -> Bool = { title, body in
            PluginNotifier.deliver(plugin: pluginName, title: title, body: body)
            return true
        }
        let uuidBlock: @convention(block) () -> String = { UUID().uuidString }

        context.setObject(unsafeBitCast(logBlock, to: AnyObject.self), forKeyedSubscript: "__host_log" as NSString)
        context.setObject(unsafeBitCast(storageGet, to: AnyObject.self), forKeyedSubscript: "__host_storage_get" as NSString)
        context.setObject(unsafeBitCast(storageSet, to: AnyObject.self), forKeyedSubscript: "__host_storage_set" as NSString)
        context.setObject(unsafeBitCast(storageRemove, to: AnyObject.self), forKeyedSubscript: "__host_storage_remove" as NSString)
        context.setObject(unsafeBitCast(storageKeys, to: AnyObject.self), forKeyedSubscript: "__host_storage_keys" as NSString)
        context.setObject(unsafeBitCast(notifyBlock, to: AnyObject.self), forKeyedSubscript: "__host_notify" as NSString)
        context.setObject(unsafeBitCast(uuidBlock, to: AnyObject.self), forKeyedSubscript: "__host_uuid" as NSString)

        let pluginInfo = Self.jsonString(["id": pluginID, "name": pluginName, "version": pluginVersion]) ?? "{}"
        let configJSON = Self.jsonString(config) ?? "{}"
        self.bootstrapScript = "var __poki_plugin = \(pluginInfo);\nvar __poki_config = \(configJSON);\n" + Self.bootstrapSource + "\n" + Self.invokeSource
    }

    /// Evaluates the plugin on the runtime queue with a bounded wait. Returns the registered tool
    /// definitions (manifest descriptions and schemas win when both declare the same tool).
    @discardableResult
    func load() throws -> [PluginToolDefinition] {
        let box = LoadBox()
        let semaphore = DispatchSemaphore(value: 0)
        queue.async { [self] in
            let result = Result { try self.evaluateAndRegister() }
            box.set(result)
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + Self.loadTimeout) == .timedOut {
            throw PluginRuntimeError.timedOut("plugin load")
        }
        let definitions = try box.get()
        for declaration in manifest.tools where !definitions.contains(where: { $0.name == declaration.name }) {
            throw PluginRuntimeError.missingHandler(declaration.name)
        }
        loadedDefinitions = definitions
        didLoad = true
        return definitions
    }

    func hasTool(_ name: String) -> Bool {
        loadedDefinitions.contains { $0.name == name }
    }

    func toolDefinitions() -> [PluginToolDefinition] { loadedDefinitions }

    func recentLogs() -> [String] { logBox.snapshot() }

    func callTool(name: String, arguments: String) async throws -> String {
        guard hasTool(name) else { throw PluginRuntimeError.unknownTool(name) }
        if arguments.utf8.count > Self.maxArgumentsBytes {
            throw PluginRuntimeError.scriptError("The arguments for \(name) exceed 100 KB.")
        }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            let gate = ToolGate(continuation)
            queue.async { [self] in
                gate.finish(Result { try self.invoke(name: name, arguments: arguments) })
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                gate.finish(.failure(PluginRuntimeError.timedOut("tool call \(name)")))
            }
        }
    }

    // MARK: Private (runtime queue)

    private func evaluateAndRegister() throws -> [PluginToolDefinition] {
        _ = context.evaluateScript(bootstrapScript)
        if let exception = context.exception {
            context.exception = nil
            throw PluginRuntimeError.scriptError(Self.describe(exception))
        }
        _ = context.evaluateScript(entryScript)
        if let exception = context.exception {
            context.exception = nil
            throw PluginRuntimeError.scriptError(Self.describe(exception))
        }
        let value = context.evaluateScript(Self.registrationSource)
        if let exception = context.exception {
            context.exception = nil
            throw PluginRuntimeError.scriptError(Self.describe(exception))
        }
        guard let text = value?.toString(), let data = text.data(using: .utf8),
              let rawDefinitions = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            throw PluginRuntimeError.invalidResult
        }
        var definitions: [PluginToolDefinition] = []
        for raw in rawDefinitions {
            guard let name = raw["name"] as? String, PluginManifest.isValidToolName(name) else { continue }
            let description = (raw["description"] as? String) ?? ""
            let parameters = (raw["parameters"] as? [String: Any]) ?? ["type": "object", "properties": [String: Any]()]
            definitions.append(PluginToolDefinition(
                name: name,
                description: description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Plugin tool \(name)." : description,
                parameters: PluginManifest.normalizedSchema(parameters)
            ))
        }
        var merged: [PluginToolDefinition] = []
        for var definition in definitions {
            if let declared = manifest.tools.first(where: { $0.name == definition.name }) {
                if !declared.description.isEmpty { definition.description = declared.description }
                definition.parameters = declared.parameters
            }
            merged.append(definition)
        }
        guard !merged.isEmpty else { throw PluginRuntimeError.noRegisteredTools }
        return merged
    }

    private func invoke(name: String, arguments: String) throws -> String {
        let argsText = arguments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : arguments
        context.setObject([name, argsText], forKeyedSubscript: "__poki_args" as NSString)
        let value = context.evaluateScript("__pokiInvoke(__poki_args[0], __poki_args[1])")
        if let exception = context.exception {
            context.exception = nil
            throw PluginRuntimeError.scriptError(Self.describe(exception))
        }
        guard let raw = value?.toString(), let data = raw.data(using: .utf8),
              let envelope = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PluginRuntimeError.invalidResult
        }
        if envelope["ok"] as? Bool == true {
            var text = (envelope["result"] as? String) ?? ""
            if text.count > Self.maxOutputCharacters {
                text = String(text.prefix(Self.maxOutputCharacters)) + "\n…[truncated at \(Self.maxOutputCharacters) characters]"
            }
            return text
        }
        throw PluginRuntimeError.scriptError((envelope["error"] as? String) ?? "The plugin tool failed.")
    }

    // MARK: Source processing

    /// Strips ES module syntax that JavaScriptCore cannot parse (export keywords and export
    /// lists) and rejects imports, which cannot be resolved on device. This makes simple DSH-style
    /// "export function apply(ctx, config)" plugins runnable while keeping the failure clear.
    static func preprocess(_ source: String) throws -> String {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var output: [String] = []
        for line in normalized.components(separatedBy: "\n") {
            let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            let body = String(line.dropFirst(indent.count))
            if body.hasPrefix("import ") || body.hasPrefix("import{") || body.hasPrefix("import*") || body.hasPrefix("import(") {
                if body.hasPrefix("import(") {
                    output.append(line)
                    continue
                }
                throw PluginRuntimeError.unsupportedSyntax("ES module imports are not supported on iOS. Bundle the plugin into a single script without import statements.")
            }
            if body.hasPrefix("export ") {
                if body.hasPrefix("export *") {
                    throw PluginRuntimeError.unsupportedSyntax("Re-exports (export * from ...) are not supported on iOS.")
                }
                if body.hasPrefix("export {") || body.hasPrefix("export{") {
                    continue
                }
                let rest = String(body.dropFirst("export ".count)).trimmingCharacters(in: .whitespaces)
                if rest.hasPrefix("default ") {
                    let value = String(rest.dropFirst("default ".count))
                    output.append(indent + "var __poki_default = " + value)
                } else {
                    output.append(indent + rest)
                }
                continue
            }
            output.append(line)
        }
        return output.joined(separator: "\n")
    }

    static func jsonString(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func describe(_ exception: JSValue) -> String {
        if let message = exception.toString(), !message.isEmpty, message != "undefined" { return message }
        return "Unknown JavaScript error."
    }

    // MARK: Scripts

    static let bootstrapSource: String = #"""
var __poki_tools = {};
var __poki_toolDefs = [];
function require(name) {
  throw new Error("require(" + String(name) + ") is not available: Node.js modules and npm packages are not installed in the on-device plugin runtime.");
}
function __pokiRegisterTool(spec, handler) {
  if (!spec || typeof spec !== "object") throw new Error("tools.register needs a tool spec object");
  if (typeof handler !== "function") throw new Error("tools.register needs a handler function for " + String(spec.name));
  var name = String(spec.name || "");
  if (!/^[a-z][a-z0-9_]{1,47}$/.test(name)) throw new Error("Invalid tool name " + JSON.stringify(name) + ": use 2-48 lowercase letters, digits or underscores, starting with a letter.");
  if (Object.prototype.hasOwnProperty.call(__poki_tools, name)) throw new Error("Duplicate tool name: " + name);
  __poki_tools[name] = handler;
  __poki_toolDefs.push({
    name: name,
    description: String(spec.description || ("Plugin tool " + name)),
    parameters: (spec.parameters && typeof spec.parameters === "object") ? spec.parameters : { type: "object", properties: {} }
  });
}
var host = {
  log: function (level, message) {
    if (message === undefined) { message = level; level = "info"; }
    __host_log(String(level), String(message));
  },
  storage: {
    get: function (key) {
      try {
        var box = JSON.parse(__host_storage_get(String(key)));
        if (!box || box.found !== true) return undefined;
        return box.value;
      } catch (e) { return undefined; }
    },
    set: function (key, value) {
      var text;
      try { text = JSON.stringify(value === undefined ? null : value); }
      catch (e) { throw new Error("host.storage.set: the value is not JSON-serializable"); }
      var problem = __host_storage_set(String(key), text);
      if (problem && problem.length) throw new Error(problem);
      return true;
    },
    remove: function (key) {
      var problem = __host_storage_remove(String(key));
      if (problem && problem.length) throw new Error(problem);
      return true;
    },
    keys: function () {
      try { return JSON.parse(__host_storage_keys()); } catch (e) { return []; }
    }
  },
  notify: function (title, body) {
    return __host_notify(String(title), String(body === undefined ? "" : body));
  },
  now: function () { return new Date().toISOString(); },
  randomUUID: function () { return __host_uuid(); },
  plugin: __poki_plugin
};
var module = { exports: {} };
var exports = module.exports;
var __poki_hostContext = {
  tools: { register: __pokiRegisterTool },
  log: function (level, message) { host.log(level, message); },
  storage: host.storage,
  notify: host.notify,
  plugin: host.plugin,
  config: __poki_config,
  logger: {
    info: function (m) { host.log("info", String(m)); },
    warn: function (m) { host.log("warn", String(m)); },
    error: function (m) { host.log("error", String(m)); },
    debug: function (m) { host.log("debug", String(m)); }
  }
};
"""#

    static let registrationSource: String = #"""
(function () {
  function invokeApply(fn, label) {
    try {
      fn(__poki_hostContext, __poki_config);
    } catch (e) {
      throw new Error(label + " failed: " + ((e && e.stack) ? String(e.stack) : String(e)));
    }
  }
  var applied = false;
  if (typeof apply === "function") { invokeApply(apply, "apply"); applied = true; }
  if (!applied && module && module.exports && typeof module.exports.apply === "function") { invokeApply(module.exports.apply, "module.exports.apply"); applied = true; }
  if (!applied && typeof __poki_default !== "undefined" && __poki_default && typeof __poki_default.apply === "function") { invokeApply(__poki_default.apply, "__poki_default.apply"); applied = true; }
  var objects = [];
  if (typeof tools === "object" && tools) objects.push(tools);
  if (module && module.exports && typeof module.exports.tools === "object" && module.exports.tools) objects.push(module.exports.tools);
  if (typeof __poki_default !== "undefined" && __poki_default && typeof __poki_default.tools === "object" && __poki_default.tools) objects.push(__poki_default.tools);
  for (var i = 0; i < objects.length; i++) {
    var table = objects[i];
    for (var key in table) {
      if (!Object.prototype.hasOwnProperty.call(table, key)) continue;
      if (typeof table[key] !== "function") continue;
      if (Object.prototype.hasOwnProperty.call(__poki_tools, key)) continue;
      if (!/^[a-z][a-z0-9_]{1,47}$/.test(key)) continue;
      __pokiRegisterTool({ name: key, description: "Plugin tool " + key + ".", parameters: { type: "object", properties: {} } }, table[key]);
    }
  }
  return JSON.stringify(__poki_toolDefs);
})();
"""#

    static let invokeSource: String = #"""
function __pokiInvoke(toolName, argsJSON) {
  try {
    var handler = __poki_tools[toolName];
    if (typeof handler !== "function") return JSON.stringify({ ok: false, error: "Unknown plugin tool: " + toolName });
    var args = {};
    if (argsJSON && argsJSON.length) {
      args = JSON.parse(argsJSON);
      if (args === null || typeof args !== "object") args = { value: args };
    }
    var out = handler(args, __poki_hostContext);
    if (out && typeof out === "object" && typeof out.then === "function") {
      return JSON.stringify({ ok: false, error: "Async (Promise) tool handlers are not supported. Return a value synchronously." });
    }
    var text;
    if (out === undefined || out === null) text = "OK";
    else if (typeof out === "string") text = out;
    else if (typeof out === "object") text = JSON.stringify(out);
    else text = String(out);
    return JSON.stringify({ ok: true, result: text });
  } catch (e) {
    return JSON.stringify({ ok: false, error: (e && e.stack) ? String(e.stack) : String(e) });
  }
}
"""#
}

private final class LoadBox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<[PluginToolDefinition], Error>?

    func set(_ value: Result<[PluginToolDefinition], Error>) {
        lock.lock()
        result = value
        lock.unlock()
    }

    func get() throws -> [PluginToolDefinition] {
        lock.lock()
        let stored = result
        lock.unlock()
        guard let stored else { throw PluginRuntimeError.invalidResult }
        return try stored.get()
    }
}

private final class ToolGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?

    init(_ continuation: CheckedContinuation<String, Error>) {
        self.continuation = continuation
    }

    func finish(_ result: Result<String, Error>) {
        lock.lock()
        let current = continuation
        continuation = nil
        lock.unlock()
        if let current { current.resume(with: result) }
    }
}

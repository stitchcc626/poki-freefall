import Foundation
import CryptoKit
import UIKit
import PiSwiftAI
import PiSwiftAgent

/// One user task's full execution log: the owner's instruction, every model request (system,
/// user, assistant and tool-result messages), every model response, every tool call and its
/// full result, screenshot file references, errors and timings.
///
/// Everything is written on a private serial queue: the task only hands over values and returns,
/// so a slow disk, a big transcript or a failed write never blocks or fails the task itself.
/// API keys are never recorded (request headers are not logged) and key-like strings are masked.
final class TaskExecutionLog: @unchecked Sendable {
    static let shared = TaskExecutionLog()
    /// How many task logs stay on the phone; older ones are removed when a new task starts.
    static let keep = 30

    /// How much each task log keeps. Off records nothing; Minimal keeps when a task ran, its
    /// model and how it ended; Standard adds every tool call's arguments and full result; Full
    /// adds every model request and model response text (the default).
    enum Level: String, CaseIterable, Identifiable, Sendable {
        case off, minimal, standard, full
        var id: String { rawValue }
    }
    static let enabledKey = "tasklog.enabled"
    static let levelKey = "tasklog.level"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var level: Level {
        guard isEnabled else { return .off }
        return Level(rawValue: UserDefaults.standard.string(forKey: levelKey) ?? "") ?? .full
    }
    /// Whether a task started now records a log (the setting is on).
    static var isOn: Bool { level != .off }
    static func setEnabled(_ on: Bool) { UserDefaults.standard.set(on, forKey: enabledKey) }
    static func setLevel(_ level: Level) { UserDefaults.standard.set(level.rawValue, forKey: levelKey) }

    struct Handle: Sendable, Equatable {
        let id: String
        let file: URL
        let shots: URL
    }

    struct Summary: Identifiable, Hashable, Sendable {
        let id: String
        let file: URL
        let startedAt: Date
        let task: String
        let bytes: Int
    }

    private let queue = DispatchQueue(label: "nz.zheha.poki.task-execution-log", qos: .utility)
    private var handles: [String: FileHandle] = [:]
    private let fm = FileManager.default
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private var root: URL {
        let url = AppFiles.support.appendingPathComponent("task-logs", isDirectory: true)
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Writing

    /// Starts a task's log. Safe to call from any thread; the file and header are written on the
    /// log queue, and every later record for this handle follows in order.
    func begin(task: String, images: [Data], model: String, session: String?, kind: String) -> Handle {
        let now = Date()
        let id = "\(Self.fileStamp(now))-\(UUID().uuidString.prefix(6).lowercased())"
        let dir = root
        let handle = Handle(id: id,
                            file: dir.appendingPathComponent("task-\(id).log"),
                            shots: dir.appendingPathComponent("shots-\(id)", isDirectory: true))
        let app = Self.appInfo()
        queue.async { [weak self] in
            guard let self else { return }
            self.pruneLocked()
            var header = "PokiFreeFall 任务执行日志\n"
            header += "任务编号：\(id)\n"
            header += "开始时间：\(Self.display(now))\n"
            header += "应用版本：\(app)\n"
            header += "模型：\(Self.redact(model))\n"
            header += "会话：\(session ?? "—")\n"
            header += "类型：\(kind)\n"
            header += "\n===== 用户指令 =====\n\(Self.redact(task))\n"
            if !images.isEmpty {
                try? self.fm.createDirectory(at: handle.shots, withIntermediateDirectories: true)
                for (i, data) in images.enumerated() {
                    let name = "user-\(i + 1).jpg"
                    let url = handle.shots.appendingPathComponent(name)
                    try? data.write(to: url, options: .atomic)
                    header += "[用户附带图片：shots-\(id)/\(name)（\(data.count) 字节）]\n"
                }
            }
            self.appendLocked(handle, header)
        }
        return handle
    }

    /// The full request the model was about to receive.
    func request(_ handle: Handle, messages: [PiSwiftAI.Message]) {
        guard Self.level == .full else { return }
        queue.async { [weak self] in
            guard let self else { return }
            let body = self.renderRequest(messages, handle: handle)
            self.appendLocked(handle, "\n===== 模型请求 · 共 \(messages.count) 条消息 · \(Self.display(Date())) =====\n" + body)
        }
    }

    /// The complete assistant message the model answered with.
    func response(_ handle: Handle, _ message: AssistantMessage) {
        guard Self.level == .full else { return }
        queue.async { [weak self] in
            guard let self else { return }
            var out = "\n===== 模型响应 · \(Self.display(Date())) =====\n"
            out += self.renderAssistant(message, handle: handle)
            if message.stopReason == .error {
                out += "[模型错误] \(Self.redact(message.errorMessage ?? "未知错误"))\n"
            }
            self.appendLocked(handle, out)
        }
    }

    func toolStarted(_ handle: Handle, name: String, id: String, args: [String: AnyCodable]) {
        guard Self.level == .full || Self.level == .standard else { return }
        queue.async { [weak self] in
            guard let self else { return }
            let arguments = Self.json(args)
            self.appendLocked(handle, "\n===== 工具调用 · \(name) · id=\(id) · \(Self.display(Date())) =====\n参数：\n\(arguments)\n")
        }
    }

    func toolFinished(_ handle: Handle, name: String, id: String, result: AgentToolResult, isError: Bool, durationMs: Int?) {
        guard Self.level == .full || Self.level == .standard else { return }
        queue.async { [weak self] in
            guard let self else { return }
            var out = "\n===== 工具结果 · \(name) · id=\(id) =====\n"
            out += "状态：\(isError ? "失败" : "成功")，耗时：\(Self.seconds(durationMs))\n"
            out += self.renderBlocks(result.content, handle: handle)
            self.appendLocked(handle, out)
        }
    }

    /// A line about the task itself: a failure, a stop, the outcome.
    func note(_ handle: Handle, _ line: String) {
        guard Self.level != .off else { return }
        queue.async { [weak self] in
            self?.appendLocked(handle, "[记录 · \(Self.display(Date()))] \(Self.redact(line))\n")
        }
    }

    func end(_ handle: Handle, outcome: String, seconds: TimeInterval) {
        queue.async { [weak self] in
            guard let self else { return }
            let footer = "\n===== 任务结束 · \(Self.display(Date())) =====\n结果：\(Self.redact(outcome))\n总耗时：\(String(format: "%.1f", seconds)) 秒\n"
            self.appendLocked(handle, footer)
            if let h = self.handles.removeValue(forKey: handle.id) {
                try? h.synchronize()
                try? h.close()
            }
        }
    }

    // MARK: - Reading (for the Logs page)

    /// Every kept task log, newest first. Blocks briefly on the log queue so reads never see a
    /// half-written handle change; file reads themselves happen on the caller's thread.
    func summaries() -> [Summary] {
        queue.sync {
            let dir = root
            let files = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? [])
                .filter { $0.pathExtension == "log" }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            return files.map { file in
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let head = (try? String(contentsOf: file, encoding: .utf8).prefix(4000)).map(String.init) ?? ""
                let started = Self.headerValue("开始时间", in: head).flatMap(Self.parseDate) ?? (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                let task = Self.instruction(in: head)
                let base = file.deletingPathExtension().lastPathComponent
                let id = base.hasPrefix("task-") ? String(base.dropFirst(5)) : base
                return Summary(id: id, file: file, startedAt: started, task: task, bytes: size)
            }
        }
    }

    func text(for file: URL) -> String {
        (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }

    /// A copy of the log saved as a standalone text file for the share sheet.
    func exportCopy(of summary: Summary) -> URL? {
        let dir = fm.temporaryDirectory.appendingPathComponent("poki-task-log-export", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = String(summary.task.prefix(24)).replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        let name = "Poki任务日志-\(summary.id)\(safe.isEmpty ? "" : "-\(safe)").txt"
        let url = dir.appendingPathComponent(name)
        do { try text(for: summary.file).write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }

    // MARK: - Rendering

    private func appendLocked(_ handle: Handle, _ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        do {
            let fh: FileHandle
            if let open = handles[handle.id] {
                fh = open
            } else {
                if !fm.fileExists(atPath: handle.file.path) { fm.createFile(atPath: handle.file.path, contents: nil) }
                fh = try FileHandle(forWritingTo: handle.file)
                handles[handle.id] = fh
            }
            try fh.seekToEnd()
            try fh.write(contentsOf: data)
        } catch {
            // A log that cannot be written is dropped; the task carries on.
        }
    }

    private func pruneLocked() {
        let dir = root
        let files = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "log" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard files.count >= Self.keep else { return }
        for old in files.prefix(files.count - Self.keep + 1) {
            let base = old.deletingPathExtension().lastPathComponent
            if base.hasPrefix("task-") {
                try? fm.removeItem(at: dir.appendingPathComponent("shots-\(base.dropFirst(5))", isDirectory: true))
            }
            try? fm.removeItem(at: old)
        }
    }

    private func renderRequest(_ messages: [PiSwiftAI.Message], handle: Handle) -> String {
        var out = ""
        for (i, message) in messages.enumerated() {
            out += renderMessage(message, handle: handle, index: i + 1, total: messages.count)
        }
        return out
    }

    private func renderMessage(_ message: PiSwiftAI.Message, handle: Handle, index: Int, total: Int) -> String {
        switch message {
        case .system(let system):
            let text: String
            switch system.content {
            case .text(let t): text = t
            case .blocks(let blocks): text = blocks.map(\.text).joined(separator: "\n")
            }
            return "--- [\(index)/\(total)] system ---\n\(Self.redact(text))\n"
        case .user(let user):
            switch user.content {
            case .text(let t): return "--- [\(index)/\(total)] user ---\n\(Self.redact(t))\n"
            case .blocks(let blocks): return "--- [\(index)/\(total)] user ---\n" + renderBlocks(blocks, handle: handle)
            }
        case .assistant(let reply):
            return "--- [\(index)/\(total)] assistant ---\n" + renderAssistant(reply, handle: handle)
        case .toolResult(let result):
            return "--- [\(index)/\(total)] toolResult \(result.toolName) id=\(result.toolCallId) isError=\(result.isError) ---\n" + renderBlocks(result.content, handle: handle)
        }
    }

    private func renderAssistant(_ message: AssistantMessage, handle: Handle) -> String {
        var out = renderBlocks(message.content, handle: handle)
        out += "[停止原因：\(message.stopReason.rawValue)；模型：\(message.model)；耗时：\(Self.seconds(message.durationMs))；"
        out += "用量：输入 \(message.usage.input)，输出 \(message.usage.output)，缓存读取 \(message.usage.cacheRead)，缓存写入 \(message.usage.cacheWrite)，总计 \(message.usage.totalTokens)]\n"
        if let error = message.errorMessage, !error.isEmpty { out += "[错误] \(Self.redact(error))\n" }
        return out
    }

    private func renderBlocks(_ blocks: [ContentBlock], handle: Handle) -> String {
        var out = ""
        for block in blocks {
            switch block {
            case .text(let text):
                out += Self.redact(text.text) + "\n"
            case .thinking(let thinking):
                out += "【思考】\n" + (thinking.redacted == true ? "[已隐去]" : Self.redact(thinking.thinking)) + "\n"
            case .image(let image):
                out += saveImage(image.data, mime: image.mimeType, handle: handle) + "\n"
            case .toolCall(let call):
                out += "【工具调用】\(call.name) id=\(call.id)\n\(Self.json(call.arguments))\n"
            }
        }
        return out
    }

    /// Writes one screenshot to the task's shots folder (content-addressed, so the same screen
    /// is stored once) and returns the reference written into the log.
    private func saveImage(_ base64: String, mime: String, handle: Handle) -> String {
        guard let data = Data(base64Encoded: base64) else { return "[图片：数据无法解码]" }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let ext = mime.contains("png") ? "png" : "jpg"
        let name = "\(digest.prefix(16)).\(ext)"
        let url = handle.shots.appendingPathComponent(name)
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: handle.shots, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        return "[图片：shots-\(handle.id)/\(name)（\(mime)，\(data.count) 字节）]"
    }

    // MARK: - Small helpers

    static func redact(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var s = text
        let patterns = [
            #"sk-[A-Za-z0-9_\-]{10,}"#,
            #"(?i)bearer\s+[A-Za-z0-9._\-]{10,}"#,
            #"(?i)(api[_-]?key|authorization|token)([\"']?\s*[:=]\s*[\"']?)[A-Za-z0-9._\-]{12,}"#,
        ]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(s.startIndex..., in: s)
            s = re.stringByReplacingMatches(in: s, range: range, withTemplate: "[已隐去]")
        }
        return s
    }

    private static func json(_ args: [String: AnyCodable]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        guard let data = try? encoder.encode(args), let text = String(data: data, encoding: .utf8) else { return "{}" }
        return redact(text)
    }

    private static func seconds(_ ms: Int?) -> String {
        guard let ms else { return "未知" }
        return String(format: "%.2f 秒", Double(ms) / 1000)
    }

    private static func display(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f.string(from: date)
    }

    private static func fileStamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }

    private static func parseDate(_ value: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f.date(from: value)
    }

    private static func headerValue(_ name: String, in head: String) -> String? {
        let prefix = name + "："
        guard let range = head.range(of: prefix) else { return nil }
        let rest = head[range.upperBound...]
        return rest.split(separator: "\n", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces)
    }

    private static func instruction(in head: String) -> String {
        guard let marker = head.range(of: "===== 用户指令 =====") else { return "" }
        let rest = head[marker.upperBound...].drop(while: { $0 == "\n" || $0 == "\r" })
        let first = rest.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 60 ? String(trimmed.prefix(60)) + "…" : (trimmed.isEmpty ? "（无文字指令）" : trimmed)
    }

    private static func appInfo() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))，\(ProcessInfo.processInfo.operatingSystemVersionString)"
    }
}

/// The log handle of the task currently running on one `PiLoop`, read from the model stream
/// closure (which runs outside the main actor).
final class TaskLogBox: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: TaskExecutionLog.Handle?
    var current: TaskExecutionLog.Handle? { lock.withLock { handle } }
    func set(_ handle: TaskExecutionLog.Handle?) { lock.withLock { self.handle = handle } }
}

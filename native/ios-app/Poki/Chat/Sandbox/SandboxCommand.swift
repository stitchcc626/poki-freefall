//
//  SandboxCommand.swift
//  Poki
//
//  One command the chat's model ran in the Linux sandbox, and how it went: the record behind the
//  inline command card, a Console row and its detail sheet. Saved with its conversation (Codable),
//  so the command and its output stay readable after a relaunch.
//

import Foundation

/// One sandbox command's record. While it runs, `status` is `.running` and `output` grows line by
/// line; `finish` writes how it ended. Long output keeps its first 32 KB and its last 32 KB.
struct SandboxCommand: Codable, Equatable, Identifiable, Sendable {
    enum Status: String, Codable, Sendable { case running, succeeded, failed, timedOut, cancelled, interrupted }

    /// Where the sandbox's shell works: `LinuxShellExecutor.script` changes into this directory first.
    static let workspacePath = "/var/poki/workspace"
    /// The most output a record keeps, in UTF-8 bytes.
    static let outputByteLimit = 64 * 1024
    /// The bytes kept from the start of a longer output.
    static let headByteLimit = 32 * 1024
    /// The bytes kept from the end of a longer output.
    static let tailByteLimit = 32 * 1024
    /// Between the kept head and tail of a long output.
    private static let truncationMarker = "\n…\n"

    var id: UUID
    var command: String
    var cwd: String
    var startedAt: Date
    var endedAt: Date?
    var status: Status
    var exitCode: Int32?
    var duration: TimeInterval?
    var output: String
    var truncated: Bool

    init(command: String, cwd: String = SandboxCommand.workspacePath, startedAt: Date = Date(), id: UUID = UUID()) {
        self.id = id
        self.command = command
        self.cwd = cwd
        self.startedAt = startedAt
        self.endedAt = nil
        self.status = .running
        self.exitCode = nil
        self.duration = nil
        self.output = ""
        self.truncated = false
    }

    var isRunning: Bool { status == .running }
    var displayDuration: TimeInterval? { duration ?? endedAt?.timeIntervalSince(startedAt) }

    /// Adds one line of output, ending it with a newline (the executor hands over lines without one).
    /// The output is saved with the conversation, so it is capped at `outputByteLimit`: past the cap
    /// the first `headByteLimit` bytes and the last `tailByteLimit` bytes are kept, joined by
    /// `truncationMarker`, and `truncated` is set. Every cut falls on a UTF-8 scalar boundary; once
    /// truncated, the head stays as it was and new lines land in the tail.
    mutating func appendLine(_ line: String) {
        let piece = line + "\n"
        if truncated, let kept = Self.splitTruncated(output) {
            let tail = Self.cutTail(kept.tail + piece, bytes: Self.tailByteLimit)
            output = kept.head + Self.truncationMarker + tail
            return
        }
        output += piece
        guard output.utf8.count > Self.outputByteLimit else { return }
        let head = Self.cutHead(output, bytes: Self.headByteLimit)
        let tail = Self.cutTail(output, bytes: Self.tailByteLimit)
        output = head + Self.truncationMarker + tail
        truncated = true
    }

    /// Records how the command ended.
    mutating func finish(status: Status, exitCode: Int32?, duration: TimeInterval?, endedAt: Date = Date()) {
        self.status = status
        self.exitCode = exitCode
        self.duration = duration
        self.endedAt = endedAt
    }

    /// A command saved while still `.running` was cut off with the app (it was killed or suspended):
    /// on restore it shows as `.interrupted`, never as a command still running now.
    mutating func normalizeForRestore() {
        guard status == .running else { return }
        status = .interrupted
    }

    // MARK: - Truncation

    /// The first `limit` UTF-8 bytes of `text`, cut on a scalar boundary (never inside a character).
    private static func cutHead(_ text: String, bytes limit: Int) -> String {
        let utf8 = text.utf8
        guard utf8.count > limit else { return text }
        var end = utf8.index(utf8.startIndex, offsetBy: limit)
        while end > utf8.startIndex && (utf8[end] & 0xC0) == 0x80 {
            end = utf8.index(before: end)
        }
        return String(decoding: utf8[utf8.startIndex..<end], as: UTF8.self)
    }

    /// The last `limit` UTF-8 bytes of `text`, cut on a scalar boundary.
    private static func cutTail(_ text: String, bytes limit: Int) -> String {
        let utf8 = text.utf8
        guard utf8.count > limit else { return text }
        var start = utf8.index(utf8.endIndex, offsetBy: -limit)
        while start < utf8.endIndex && (utf8[start] & 0xC0) == 0x80 {
            start = utf8.index(after: start)
        }
        return String(decoding: utf8[start..<utf8.endIndex], as: UTF8.self)
    }

    /// Splits an output this type truncated back into its head and tail at the inserted marker: the
    /// marker whose head and tail both fit their limits. Nil when there is none (an older or edited
    /// value); the caller then treats the whole output afresh.
    private static func splitTruncated(_ text: String) -> (head: String, tail: String)? {
        let utf8 = text.utf8
        var search = text.startIndex
        while search < text.endIndex,
              let range = text.range(of: truncationMarker, range: search..<text.endIndex) {
            let headBytes = utf8.distance(from: utf8.startIndex, to: range.lowerBound)
            let tailBytes = utf8.distance(from: range.upperBound, to: utf8.endIndex)
            if headBytes <= headByteLimit, tailBytes <= tailByteLimit {
                return (String(text[..<range.lowerBound]), String(text[range.upperBound...]))
            }
            search = range.upperBound
        }
        return nil
    }
}

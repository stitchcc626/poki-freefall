//
//  FilesSandboxScript.swift
//  Poki
//
//  The exact shell text the Files room runs in the conversation's Linux sandbox through
//  LinuxSandbox.shared.run, and the parser for its directory listing. Everything here is
//  Foundation-only and side-effect free, so PokiTests can check the generated commands and the
//  listing parser without booting iSH.
//
//  Commands run with the sandbox's working directory at /var/poki/workspace. Every path is
//  single-quoted, and relative arguments are written "./name" so a leading dash can never read as
//  an option. Names come back from the listing as the last tab-separated field, so spaces, quotes
//  or non-ASCII characters survive; a name containing a newline is the one case the line-based
//  listing cannot carry (the parser then sees an incomplete record and drops it).
//

import Foundation

/// One entry parsed from the sandbox's directory listing.
struct SandboxListEntry: Equatable, Sendable {
    var name: String
    var isDirectory: Bool
    var size: Int64?
    var modified: Date?
}

enum FilesSandboxScript {
    /// The guest path of the session workspace (see PokiFsRouter and SandboxCommand.workspacePath).
    static let workspaceRoot = "/var/poki/workspace"

    /// Printed after the last listing entry; its absence means the listing was cut off.
    static let endMarker = "__FILES_END__"
    /// Printed (and exit 4) when a command refuses to overwrite an existing entry.
    static let existsMarker = "__FILES_EXISTS__"
    /// Printed (and exit 3) when a text read finds a file larger than the caller allows.
    static let tooLargeMarker = "__FILES_TOO_LARGE__"
    /// Printed (and exit 2) when the folder to list does not exist.
    static let missingMarker = "__FILES_MISSING__"

    /// The most text one read may return. LinuxSandbox.run truncates a command's output at 64 KB
    /// (32 KB head + 32 KB tail), so the Files room stays under that cap.
    static let maxTextBytes = 48 * 1024

    /// Base64 characters per write command: keeps each printf argument well under any argument
    /// size limit while still writing a large text file in a few commands.
    private static let writeChunkSize = 24_000

    /// POSIX single-quote quoting: the only character special inside is the quote itself.
    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Workspace-relative path as an argument to a command running in /var/poki/workspace.
    static func guestPath(_ relativePath: String) -> String {
        relativePath.isEmpty ? "." : "./" + relativePath
    }

    /// The absolute guest path of a workspace-relative path.
    static func absoluteGuestPath(_ relativePath: String) -> String {
        relativePath.isEmpty ? workspaceRoot : workspaceRoot + "/" + relativePath
    }

    // MARK: - Commands

    /// Lists one workspace folder: one line per entry,
    /// "t<TAB>size<TAB>mtime<TAB>name", folders as t=d (never following symbolic links) and files
    /// as t=f with their byte size. Ends with endMarker.
    static func list(relativePath: String) -> String {
        let root = quote(workspaceRoot)
        let dir = quote(absoluteGuestPath(relativePath))
        return "cd \(root) && if [ ! -d \(dir) ]; then printf '\(missingMarker)'; exit 2; fi && cd \(dir) || exit 2; for p in * .[!.]* ..?*; do [ -e \"$p\" ] || [ -L \"$p\" ] || continue; if [ -d \"$p\" ] && [ ! -L \"$p\" ]; then t=d; s=0; else t=f; s=$(wc -c < \"$p\" 2>/dev/null | tr -d ' '); fi; m=$(stat -c %Y \"$p\" 2>/dev/null); printf '%s\\t%s\\t%s\\t%s\\n' \"$t\" \"${s:-0}\" \"${m:-0}\" \"$p\"; done; printf '\(endMarker)\\n'"
    }

    /// Parses a list() output. Nil when the listing is incomplete (no end marker) or the folder
    /// was missing. Lines that are not a well-formed entry (merged stderr, the executor's exit
    /// note) are skipped.
    static func parseList(_ output: String) -> [SandboxListEntry]? {
        var entries: [SandboxListEntry] = []
        var completed = false
        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line == endMarker { completed = true; break }
            if line == missingMarker { return nil }
            let parts = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4 else { continue }
            let kind = parts[0]
            guard kind == "d" || kind == "f" else { continue }
            let name = parts[3]
            guard !name.isEmpty, name != ".", name != ".." else { continue }
            let size = Int64(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
            let mtime = TimeInterval(parts[2].trimmingCharacters(in: .whitespaces)) ?? 0
            entries.append(SandboxListEntry(
                name: name,
                isDirectory: kind == "d",
                size: kind == "d" ? nil : size,
                modified: mtime > 0 ? Date(timeIntervalSince1970: mtime) : nil
            ))
        }
        return completed ? entries : nil
    }

    /// Creates one folder; refuses (existsMarker, exit 4) when the name is taken.
    static func makeDirectory(relativePath: String) -> String {
        let root = quote(workspaceRoot)
        let dest = quote(guestPath(relativePath))
        return "cd \(root) && if [ -e \(dest) ] || [ -L \(dest) ]; then printf '\(existsMarker)'; exit 4; fi; mkdir -p \(dest)"
    }

    /// Writes `data` to a workspace file: truncate, then append base64-decoded chunks. With
    /// `overwrite` false an existing entry is refused (existsMarker, exit 4).
    static func writeData(relativePath: String, data: Data, overwrite: Bool) -> String {
        let root = quote(workspaceRoot)
        let dest = quote(guestPath(relativePath))
        var commands: [String] = ["cd \(root)"]
        if !overwrite {
            commands.append("if [ -e \(dest) ] || [ -L \(dest) ]; then printf '\(existsMarker)'; exit 4; fi")
        }
        commands.append(": > \(dest) || exit 1")
        let encoded = data.base64EncodedString()
        var index = encoded.startIndex
        while index < encoded.endIndex {
            let end = encoded.index(index, offsetBy: writeChunkSize, limitedBy: encoded.endIndex) ?? encoded.endIndex
            let chunk = String(encoded[index..<end])
            commands.append("printf '%s' \(quote(chunk)) | base64 -d >> \(dest) || exit 1")
            index = end
        }
        return commands.joined(separator: " && ")
    }

    /// Reads a workspace text file. With `truncate` true a file larger than `maxBytes` returns its
    /// first `maxBytes` bytes (head -c); otherwise it prints tooLargeMarker and exits 3.
    static func readText(relativePath: String, maxBytes: Int = maxTextBytes, truncate: Bool) -> String {
        let root = quote(workspaceRoot)
        let arg = quote(guestPath(relativePath))
        let limit = max(1, maxBytes)
        if truncate {
            return "cd \(root) && p=\(arg) && s=$(wc -c < \"$p\" 2>/dev/null | tr -d ' ') && if [ \"${s:-0}\" -gt \(limit) ]; then head -c \(limit) \"$p\"; else cat \"$p\"; fi"
        }
        return "cd \(root) && p=\(arg) && s=$(wc -c < \"$p\" 2>/dev/null | tr -d ' ') && if [ \"${s:-0}\" -gt \(limit) ]; then printf '\(tooLargeMarker)'; exit 3; fi; cat \"$p\""
    }

    /// Removes one workspace entry (recursively for a folder). Never called for the root itself.
    static func delete(relativePath: String) -> String {
        "cd \(quote(workspaceRoot)) && rm -rf \(quote(guestPath(relativePath)))"
    }

    /// Moves (renames) one entry; refuses (existsMarker, exit 4) when the destination exists.
    static func move(from source: String, to destination: String) -> String {
        let root = quote(workspaceRoot)
        let from = quote(guestPath(source))
        let to = quote(guestPath(destination))
        return "cd \(root) && if [ -e \(to) ] || [ -L \(to) ]; then printf '\(existsMarker)'; exit 4; fi; mv \(from) \(to)"
    }

    /// Copies one entry (recursively for a folder); refuses (existsMarker, exit 4) when the
    /// destination exists.
    static func copy(from source: String, to destination: String) -> String {
        let root = quote(workspaceRoot)
        let from = quote(guestPath(source))
        let to = quote(guestPath(destination))
        return "cd \(root) && if [ -e \(to) ] || [ -L \(to) ]; then printf '\(existsMarker)'; exit 4; fi; cp -R \(from) \(to)"
    }
}

//
//  FilesCore.swift
//  Poki
//
//  Pure, UI-independent rules behind the Files room: where a listed file lives (this iPhone's
//  Documents folder or the conversation's Linux sandbox workspace), how a file is classified by
//  type, how user-typed names are validated and de-duplicated, and what a text read returns.
//  Foundation only, so PokiTests can exercise it without booting iSH.
//

import Foundation

/// Where a listed file lives.
enum FileSource: String, CaseIterable, Identifiable, Hashable, Sendable {
    /// This app's Documents folder on the iPhone.
    case iphone
    /// The conversation's Linux sandbox workspace, /var/poki/workspace.
    case sandbox

    var id: String { rawValue }

    /// The other source, for "copy to ..." actions.
    var other: FileSource { self == .iphone ? .sandbox : .iphone }
}

/// The type filter above the file list. Folders never belong to a type; the room keeps them
/// visible under every filter so they stay navigable.
enum FileCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case documents
    case images
    case videos
    case audio
    case code
    case archives
    case other

    var id: String { rawValue }

    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff", "ico", "svg"
    ]
    static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "avi", "mkv", "webm", "3gp", "ts"
    ]
    static let audioExtensions: Set<String> = [
        "mp3", "wav", "m4a", "aac", "flac", "ogg", "opus", "aiff", "aif", "caf", "amr"
    ]
    static let archiveExtensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst", "lz4", "dmg", "ipa", "apk", "jar", "war"
    ]
    /// Source code, config and data formats.
    static let codeExtensions: Set<String> = [
        "swift", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx", "sh", "bash", "zsh",
        "json", "jsonl", "yaml", "yml", "toml", "ini", "cfg", "conf", "env",
        "c", "h", "cc", "cpp", "hpp", "rs", "go", "java", "kt", "rb", "php", "pl", "lua",
        "sql", "html", "htm", "css", "scss", "xml", "svg", "diff", "patch", "tex", "r", "plist", "gitignore"
    ]
    /// Documents that are plain text and therefore editable in the built-in editor.
    static let documentTextExtensions: Set<String> = [
        "txt", "md", "markdown", "csv", "tsv", "log"
    ]
    /// Documents in general, including formats the editor only shows as "no preview".
    static let documentExtensions: Set<String> = documentTextExtensions.union([
        "rtf", "pdf", "xls", "xlsx", "doc", "docx", "ppt", "pptx", "pages", "numbers", "key", "epub"
    ])
    /// Every extension the built-in editor opens and saves as UTF-8 text.
    static let textExtensions: Set<String> = documentTextExtensions.union(codeExtensions)

    /// The category of a file name, from its extension. Directories are handled by the caller.
    static func of(fileName: String) -> FileCategory {
        let ext = fileExtension(of: fileName)
        guard !ext.isEmpty else { return .other }
        if imageExtensions.contains(ext) { return .images }
        if videoExtensions.contains(ext) { return .videos }
        if audioExtensions.contains(ext) { return .audio }
        if archiveExtensions.contains(ext) { return .archives }
        if codeExtensions.contains(ext) { return .code }
        if documentExtensions.contains(ext) { return .documents }
        return .other
    }

    /// The lower-cased extension of a file name. A dotfile such as ".env" counts as extension
    /// "env"; a name with no dot has none.
    static func fileExtension(of fileName: String) -> String {
        if fileName.hasPrefix(".") {
            let rest = fileName.dropFirst()
            if !rest.contains(".") { return rest.lowercased() }
        }
        guard let dot = fileName.lastIndex(of: "."), dot != fileName.startIndex else { return "" }
        return String(fileName[fileName.index(after: dot)...]).lowercased()
    }
}

/// A failure of one Files-room operation, carrying the name it concerns.
enum FilesOpError: Error, Equatable, Sendable {
    case emptyName
    case invalidName(String)
    case alreadyExists(String)
    case notFound(String)
    case cannotModifyRoot
    case invalidDestination
    case tooLarge
    case unreadable(String)
    case writeFailed(String)
    case sandboxFailed(String)
}

/// What a text read returned.
struct FilesTextContent: Equatable, Sendable {
    var text: String
    /// True when only the first part of the file is in `text`.
    var truncated: Bool
    /// The file's full size in bytes.
    var byteCount: Int64
}

/// Workspace-relative path rules shared by both sources. A relative path is "/"-joined, has no
/// leading or trailing slash, and never contains "." or ".." components.
enum FilesPath {
    static let maxNameBytes = 255

    static func trimmed(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Why `name` (already trimmed) cannot be a file or folder name, or nil when it can.
    static func validate(name: String) -> FilesOpError? {
        if name.isEmpty { return .emptyName }
        if name == "." || name == ".." { return .invalidName(name) }
        if name.utf8.count > maxNameBytes { return .invalidName(name) }
        for scalar in name.unicodeScalars {
            if scalar == "/" || scalar.value == 0 || scalar.value < 0x20 || scalar.value == 0x7F {
                return .invalidName(name)
            }
        }
        return nil
    }

    static func join(_ directory: String, _ name: String) -> String {
        directory.isEmpty ? name : directory + "/" + name
    }

    /// The containing folder of a relative path; "" is the source root.
    static func parent(_ relativePath: String) -> String {
        guard let slash = relativePath.lastIndex(of: "/") else { return "" }
        return String(relativePath[..<slash])
    }

    /// The last component of a relative path.
    static func name(_ relativePath: String) -> String {
        guard let slash = relativePath.lastIndex(of: "/") else { return relativePath }
        return String(relativePath[relativePath.index(after: slash)...])
    }

    /// True when `path` is strictly inside `ancestor` (not equal to it).
    static func isDescendant(_ path: String, of ancestor: String) -> Bool {
        guard !ancestor.isEmpty else { return !path.isEmpty }
        return path.hasPrefix(ancestor + "/")
    }

    /// True when every component of a relative path is a safe name (no "", ".", "..", slash).
    static func isSafeRelativePath(_ relativePath: String) -> Bool {
        relativePath.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { component in
            let part = String(component)
            return !part.isEmpty && part != "." && part != ".." && !part.contains("\0")
        }
    }

    /// A name not yet in `existing`: "photo.jpg" -> "photo 2.jpg", "photo 3.jpg", ...
    static func uniqueName(for name: String, existing: Set<String>) -> String {
        if !existing.contains(name) { return name }
        let ns = name as NSString
        let ext = ns.pathExtension
        let base = ns.deletingPathExtension
        let stem = base.isEmpty ? name : base
        let suffix = (base.isEmpty || ext.isEmpty) ? "" : "." + ext
        var index = 2
        while true {
            let candidate = "\(stem) \(index)\(suffix)"
            if !existing.contains(candidate) { return candidate }
            index += 1
        }
    }
}

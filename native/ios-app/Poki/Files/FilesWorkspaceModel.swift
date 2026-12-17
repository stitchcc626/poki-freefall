//
//  FilesWorkspaceModel.swift
//  Poki
//
//  State and operations behind the Files room. One listing at a time: the source switch picks
//  this app's Documents folder on the iPhone (FileManager) or the conversation's sandbox workspace
//  (/var/poki/workspace, through LinuxSandbox.shared.run and the commands in FilesSandboxScript).
//  Both sources share the same operations: list, enter/leave a folder, create a folder, create a
//  text file, rename, delete, move, copy, import, read/save text, export for sharing, and copy a
//  file to the other source. A type filter narrows the listing; folders stay visible under it.
//
//  Binary transfers between the phone and the sandbox (import, copy to the other source, export)
//  copy through the session's routed host directory (PokiFsRouter.hostURL(forGuest:session:)),
//  which is the same folder /var/poki/workspace maps to, so bytes are never truncated or
//  re-encoded. Text reads and every sandbox mutation go through the sandbox's shell.
//

import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class FilesWorkspaceModel {
    let sessionID: String

    /// Which root the room is looking at.
    var source: FileSource = .iphone
    /// The type filter above the list.
    var category: FileCategory = .all
    /// Every entry of the current folder, folders first, then by name.
    var entries: [FileNode] = []
    var isLoading = false
    /// The last operation error's sentence, shown as a banner until dismissed or replaced.
    var errorMessage: String?

    /// The folder the iPhone source is in, as path components under Documents.
    var iphonePath: [String] = []
    /// The folder the sandbox source is in, as path components under /var/poki/workspace.
    var sandboxPath: [String] = []

    private let documentsURL: URL
    @ObservationIgnored private var loadToken = 0

    /// The most text the preview sheet shows (the first bytes of a larger file).
    static let previewByteLimit = FilesSandboxScript.maxTextBytes
    /// The most text the editor opens and saves. Kept under LinuxSandbox's 64 KB output cap.
    static let editByteLimit = FilesSandboxScript.maxTextBytes

    /// - Parameters:
    ///   - sessionID: the conversation whose sandbox workspace is managed.
    ///   - documentsURL: the iPhone source's root; defaults to this app's Documents folder.
    ///     Tests pass a temporary folder.
    init(sessionID: String, documentsURL: URL? = nil) {
        self.sessionID = sessionID
        self.documentsURL = documentsURL
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    }

    // MARK: - Paths and filtering

    /// The current folder components of the selected source.
    var currentComponents: [String] {
        get { source == .iphone ? iphonePath : sandboxPath }
        set {
            if source == .iphone { iphonePath = newValue } else { sandboxPath = newValue }
        }
    }

    /// The current folder as a source-relative path ("" at the root).
    var currentRelativePath: String { currentComponents.joined(separator: "/") }

    /// Changes whenever the folder or source shown changes; drives the room's reload task.
    var reloadKey: String { source.rawValue + "|" + currentRelativePath }

    /// The path chip's text: verbatim, never localized.
    static func displayPath(source: FileSource, components: [String]) -> String {
        let root = source == .iphone ? "Documents" : FilesSandboxScript.workspaceRoot
        return components.isEmpty ? root : root + "/" + components.joined(separator: "/")
    }

    var displayPath: String { Self.displayPath(source: source, components: currentComponents) }

    /// The entries the room shows: all of them under All, otherwise folders plus files of that type.
    var visibleEntries: [FileNode] {
        guard category != .all else { return entries }
        return entries.filter { $0.isDirectory || $0.category == category }
    }

    // MARK: - Navigation and simple state changes

    func select(source newSource: FileSource) {
        guard newSource != source else { return }
        source = newSource
        entries = []
        errorMessage = nil
    }

    func select(category newCategory: FileCategory) {
        category = newCategory
    }

    /// Opens a folder. The host's reload task picks up the new path.
    func enter(_ node: FileNode) {
        guard node.isDirectory else { return }
        var components = currentComponents
        components.append(node.name)
        currentComponents = components
        errorMessage = nil
    }

    /// Goes to the parent folder; stays at the root when already there.
    func goUp() {
        var components = currentComponents
        guard !components.isEmpty else { return }
        components.removeLast()
        currentComponents = components
        errorMessage = nil
    }

    /// Goes back to the source's root folder.
    func goRoot() {
        guard !currentComponents.isEmpty else { return }
        currentComponents = []
        errorMessage = nil
    }

    func clearError() { errorMessage = nil }

    /// Shows `error` in the room's banner.
    func present(_ error: Error) {
        if let error = error as? FilesOpError {
            errorMessage = error.message
        } else {
            errorMessage = FilesOpError.sandboxFailed(error.localizedDescription).message
        }
    }

    // MARK: - Listing

    /// Re-reads the current folder. A newer reload (the source or folder changed meanwhile)
    /// supersedes an older one, whose result is dropped.
    func reload() async {
        loadToken += 1
        let token = loadToken
        let source = self.source
        let relativePath = self.currentRelativePath
        isLoading = true
        do {
            let nodes = try await Self.list(source: source, relativePath: relativePath, sessionID: sessionID, documentsURL: documentsURL)
            guard token == loadToken else { return }
            entries = Self.sorted(nodes)
            isLoading = false
        } catch {
            guard token == loadToken else { return }
            entries = []
            isLoading = false
            present(error)
        }
    }

    /// Lists a folder of either source (unsorted).
    nonisolated static func list(source: FileSource, relativePath: String, sessionID: String, documentsURL: URL) async throws -> [FileNode] {
        switch source {
        case .iphone:
            return try listIphone(base: documentsURL, relativePath: relativePath)
        case .sandbox:
            let result = await LinuxSandbox.shared.run(
                session: sessionID,
                command: FilesSandboxScript.list(relativePath: relativePath),
                timeout: 60
            )
            try checkSandboxResult(result)
            guard let parsed = FilesSandboxScript.parseList(result.output) else {
                throw FilesOpError.sandboxFailed(cleanSandboxDetail(result.output))
            }
            return parsed.map { entry in
                FileNode(
                    name: entry.name,
                    relativePath: FilesPath.join(relativePath, entry.name),
                    isDirectory: entry.isDirectory,
                    size: entry.size,
                    modified: entry.modified,
                    source: .sandbox
                )
            }
        }
    }

    /// Lists only the folders of a folder, sorted — the choices in the move/copy destination sheet.
    func listDirectories(source: FileSource, relativePath: String) async throws -> [FileNode] {
        let nodes = try await Self.list(source: source, relativePath: relativePath, sessionID: sessionID, documentsURL: documentsURL)
        return Self.sorted(nodes.filter(\.isDirectory))
    }

    /// The iPhone listing: folders first is applied later by sorted(_:). Symbolic links are
    /// listed as plain files and never opened as folders, so the browser stays in Documents.
    nonisolated static func listIphone(base: URL, relativePath: String) throws -> [FileNode] {
        let fm = FileManager.default
        let directory = iphoneURL(base: base, relativePath: relativePath)
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw FilesOpError.notFound(FilesPath.name(relativePath))
        }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let urls: [URL]
        do {
            urls = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: [])
        } catch {
            throw FilesOpError.unreadable(FilesPath.name(relativePath))
        }
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            let isDirectory = values.isDirectory == true && values.isSymbolicLink != true
            let size = isDirectory ? nil : Int64(values.fileSize ?? 0)
            return FileNode(
                name: url.lastPathComponent,
                relativePath: FilesPath.join(relativePath, url.lastPathComponent),
                isDirectory: isDirectory,
                size: size,
                modified: values.contentModificationDate,
                source: .iphone
            )
        }
    }

    /// Folders first, then names in the user's natural order.
    nonisolated static func sorted(_ nodes: [FileNode]) -> [FileNode] {
        nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// The host URL of a path under Documents ("" is Documents itself).
    nonisolated static func iphoneURL(base: URL, relativePath: String) -> URL {
        guard !relativePath.isEmpty else { return base }
        var url = base
        for component in relativePath.split(separator: "/") {
            url.appendPathComponent(String(component))
        }
        return url
    }

    // MARK: - Sandbox plumbing

    /// Runs one sandbox command and turns its outcome into a FilesOpError when it failed.
    /// `conflictName` names the entry an existsMarker refusal is about.
    nonisolated private static func runChecked(_ command: String, sessionID: String, conflictName: String? = nil) async throws -> String {
        let result = await LinuxSandbox.shared.run(session: sessionID, command: command, timeout: 60)
        if result.timedOut {
            throw FilesOpError.sandboxFailed(AppLocalization.text(LocalizedStringResource("Timed out")))
        }
        if result.output.contains(FilesSandboxScript.existsMarker) {
            throw FilesOpError.alreadyExists(conflictName ?? "")
        }
        if result.output.contains(FilesSandboxScript.tooLargeMarker) {
            throw FilesOpError.tooLarge
        }
        if result.exitCode != 0 {
            throw FilesOpError.sandboxFailed(cleanSandboxDetail(result.output))
        }
        return result.output
    }

    nonisolated private static func checkSandboxResult(_ result: LinuxCommandResult) throws {
        if result.timedOut {
            throw FilesOpError.sandboxFailed(AppLocalization.text(LocalizedStringResource("Timed out")))
        }
        if result.exitCode != 0 {
            throw FilesOpError.sandboxFailed(cleanSandboxDetail(result.output))
        }
    }

    /// Shell output without the executor's trailing "(exit code: N)" note or our own markers.
    nonisolated static func cleanSandboxDetail(_ output: String) -> String {
        var lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while let last = lines.last, last.isEmpty || last.hasPrefix("(exit code:") {
            lines.removeLast()
        }
        let markers = [FilesSandboxScript.endMarker, FilesSandboxScript.existsMarker, FilesSandboxScript.tooLargeMarker, FilesSandboxScript.missingMarker]
        lines.removeAll { markers.contains($0) }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "unknown error" : text
    }

    /// The routed host URL of a sandbox folder (creating it if needed) for byte transfers. This is
    /// the same folder /var/poki/workspace maps to for this session.
    func sandboxDirectoryURL(relativePath: String) throws -> URL {
        PokiFsRouter.shared.prepareDirectories(for: sessionID)
        guard let url = PokiFsRouter.shared.hostURL(forGuest: FilesSandboxScript.absoluteGuestPath(relativePath), session: sessionID) else {
            throw FilesOpError.sandboxFailed("workspace unavailable")
        }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw FilesOpError.writeFailed(FilesPath.name(relativePath))
        }
        return url
    }

    /// The routed host URL of any sandbox path, or nil outside the workspace.
    func sandboxHostURL(relativePath: String) -> URL? {
        PokiFsRouter.shared.hostURL(forGuest: FilesSandboxScript.absoluteGuestPath(relativePath), session: sessionID)
    }

    /// A local file URL for previewing a node: the iPhone file itself, or the sandbox file's
    /// routed host URL (the bytes are read, never changed, from there).
    func previewURL(for node: FileNode) -> URL? {
        switch node.source {
        case .iphone:
            let url = Self.iphoneURL(base: documentsURL, relativePath: node.relativePath)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        case .sandbox:
            guard let url = sandboxHostURL(relativePath: node.relativePath) else { return nil }
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    // MARK: - Create

    @discardableResult
    func createFolder(named rawName: String) async -> Bool {
        let name = FilesPath.trimmed(rawName)
        if let error = FilesPath.validate(name: name) { present(error); return false }
        do {
            switch source {
            case .iphone:
                let directory = Self.iphoneURL(base: documentsURL, relativePath: currentRelativePath)
                let target = directory.appendingPathComponent(name, isDirectory: true)
                if FileManager.default.fileExists(atPath: target.path) { throw FilesOpError.alreadyExists(name) }
                do {
                    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
                } catch {
                    throw FilesOpError.writeFailed(name)
                }
            case .sandbox:
                _ = try await Self.runChecked(
                    FilesSandboxScript.makeDirectory(relativePath: FilesPath.join(currentRelativePath, name)),
                    sessionID: sessionID,
                    conflictName: name
                )
            }
            await reload()
            return true
        } catch {
            present(error)
            return false
        }
    }

    @discardableResult
    func createTextFile(named rawName: String, content: String = "") async -> Bool {
        let trimmed = FilesPath.trimmed(rawName)
        if let error = FilesPath.validate(name: trimmed) { present(error); return false }
        let name = FileCategory.fileExtension(of: trimmed).isEmpty ? trimmed + ".txt" : trimmed
        if let error = FilesPath.validate(name: name) { present(error); return false }
        do {
            let data = Data(content.utf8)
            switch source {
            case .iphone:
                let directory = Self.iphoneURL(base: documentsURL, relativePath: currentRelativePath)
                let target = directory.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: target.path) { throw FilesOpError.alreadyExists(name) }
                do {
                    try data.write(to: target, options: .atomic)
                } catch {
                    throw FilesOpError.writeFailed(name)
                }
            case .sandbox:
                _ = try await Self.runChecked(
                    FilesSandboxScript.writeData(relativePath: FilesPath.join(currentRelativePath, name), data: data, overwrite: false),
                    sessionID: sessionID,
                    conflictName: name
                )
            }
            await reload()
            return true
        } catch {
            present(error)
            return false
        }
    }

    // MARK: - Rename, delete, move, copy

    @discardableResult
    func rename(_ node: FileNode, to rawName: String) async -> Bool {
        let name = FilesPath.trimmed(rawName)
        if let error = FilesPath.validate(name: name) { present(error); return false }
        if name == node.name { return true }
        guard node.source == source else { present(FilesOpError.notFound(node.name)); return false }
        let destination = FilesPath.join(FilesPath.parent(node.relativePath), name)
        do {
            switch node.source {
            case .iphone:
                let fm = FileManager.default
                let from = Self.iphoneURL(base: documentsURL, relativePath: node.relativePath)
                let to = Self.iphoneURL(base: documentsURL, relativePath: destination)
                if !fm.fileExists(atPath: from.path) { throw FilesOpError.notFound(node.name) }
                if fm.fileExists(atPath: to.path) { throw FilesOpError.alreadyExists(name) }
                do {
                    try fm.moveItem(at: from, to: to)
                } catch {
                    throw FilesOpError.writeFailed(name)
                }
            case .sandbox:
                _ = try await Self.runChecked(
                    FilesSandboxScript.move(from: node.relativePath, to: destination),
                    sessionID: sessionID,
                    conflictName: name
                )
            }
            await reload()
            return true
        } catch {
            present(error)
            return false
        }
    }

    @discardableResult
    func delete(_ node: FileNode) async -> Bool {
        guard !node.relativePath.isEmpty else { present(FilesOpError.cannotModifyRoot); return false }
        guard node.source == source else { present(FilesOpError.notFound(node.name)); return false }
        do {
            switch node.source {
            case .iphone:
                let url = Self.iphoneURL(base: documentsURL, relativePath: node.relativePath)
                if !FileManager.default.fileExists(atPath: url.path) { throw FilesOpError.notFound(node.name) }
                do {
                    try FileManager.default.removeItem(at: url)
                } catch {
                    throw FilesOpError.writeFailed(node.name)
                }
            case .sandbox:
                _ = try await Self.runChecked(
                    FilesSandboxScript.delete(relativePath: node.relativePath),
                    sessionID: sessionID
                )
            }
            await reload()
            return true
        } catch {
            present(error)
            return false
        }
    }

    /// Moves `node` into `directory` (a source-relative folder path, "" for the root).
    @discardableResult
    func move(_ node: FileNode, toDirectory directory: String) async -> Bool {
        guard node.source == source else { present(FilesOpError.notFound(node.name)); return false }
        if node.isDirectory && (directory == node.relativePath || FilesPath.isDescendant(directory, of: node.relativePath)) {
            present(FilesOpError.invalidDestination)
            return false
        }
        if directory == FilesPath.parent(node.relativePath) { return true }
        let destination = FilesPath.join(directory, node.name)
        do {
            switch node.source {
            case .iphone:
                let fm = FileManager.default
                let from = Self.iphoneURL(base: documentsURL, relativePath: node.relativePath)
                let to = Self.iphoneURL(base: documentsURL, relativePath: destination)
                if !fm.fileExists(atPath: from.path) { throw FilesOpError.notFound(node.name) }
                if fm.fileExists(atPath: to.path) { throw FilesOpError.alreadyExists(node.name) }
                do {
                    try fm.moveItem(at: from, to: to)
                } catch {
                    throw FilesOpError.writeFailed(node.name)
                }
            case .sandbox:
                _ = try await Self.runChecked(
                    FilesSandboxScript.move(from: node.relativePath, to: destination),
                    sessionID: sessionID,
                    conflictName: node.name
                )
            }
            await reload()
            return true
        } catch {
            present(error)
            return false
        }
    }

    /// Copies `node` into `directory` (a source-relative folder path, "" for the root).
    @discardableResult
    func copy(_ node: FileNode, toDirectory directory: String) async -> Bool {
        guard node.source == source else { present(FilesOpError.notFound(node.name)); return false }
        if node.isDirectory && (directory == node.relativePath || FilesPath.isDescendant(directory, of: node.relativePath)) {
            present(FilesOpError.invalidDestination)
            return false
        }
        let destination = FilesPath.join(directory, node.name)
        do {
            switch node.source {
            case .iphone:
                let fm = FileManager.default
                let from = Self.iphoneURL(base: documentsURL, relativePath: node.relativePath)
                let to = Self.iphoneURL(base: documentsURL, relativePath: destination)
                if !fm.fileExists(atPath: from.path) { throw FilesOpError.notFound(node.name) }
                if fm.fileExists(atPath: to.path) { throw FilesOpError.alreadyExists(node.name) }
                do {
                    try fm.copyItem(at: from, to: to)
                } catch {
                    throw FilesOpError.writeFailed(node.name)
                }
            case .sandbox:
                _ = try await Self.runChecked(
                    FilesSandboxScript.copy(from: node.relativePath, to: destination),
                    sessionID: sessionID,
                    conflictName: node.name
                )
            }
            await reload()
            return true
        } catch {
            present(error)
            return false
        }
    }

    // MARK: - Text

    /// Reads a node's text. `forEditing` false returns the first previewByteLimit bytes of a larger
    /// file with `truncated` set; true throws .tooLarge instead. Sandbox reads run `cat` (or
    /// `head -c`) through LinuxSandbox; iPhone reads use FileManager.
    func loadText(_ node: FileNode, forEditing: Bool) async throws -> FilesTextContent {
        let limit = forEditing ? Self.editByteLimit : Self.previewByteLimit
        let knownText = node.canEditText
        switch node.source {
        case .iphone:
            let url = Self.iphoneURL(base: documentsURL, relativePath: node.relativePath)
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                throw FilesOpError.unreadable(node.name)
            }
            let truncated = data.count > limit
            if truncated && forEditing { throw FilesOpError.tooLarge }
            let slice = truncated ? data.prefix(limit) : data
            guard let text = Self.decodeText(slice, knownText: knownText, truncated: truncated) else {
                throw FilesOpError.unreadable(node.name)
            }
            return FilesTextContent(text: text, truncated: truncated, byteCount: Int64(data.count))
        case .sandbox:
            let result = await LinuxSandbox.shared.run(
                session: sessionID,
                command: FilesSandboxScript.readText(relativePath: node.relativePath, maxBytes: limit, truncate: !forEditing),
                timeout: 60
            )
            if result.timedOut {
                throw FilesOpError.sandboxFailed(AppLocalization.text(LocalizedStringResource("Timed out")))
            }
            if result.output.contains(FilesSandboxScript.tooLargeMarker) || result.exitCode == 3 {
                throw FilesOpError.tooLarge
            }
            guard result.exitCode == 0 else { throw FilesOpError.unreadable(node.name) }
            let truncated = !forEditing && (node.size ?? 0) > Int64(limit)
            let text: String
            if knownText || !truncated {
                text = result.output
            } else {
                text = Self.repairTruncatedUTF8(result.output)
            }
            if !knownText {
                // Unknown type: only show it when the bytes look like text (no NUL, valid UTF-8).
                let sample = result.output.utf8.prefix(8192)
                if sample.contains(0) { throw FilesOpError.unreadable(node.name) }
            }
            return FilesTextContent(text: text, truncated: truncated, byteCount: node.size ?? Int64(result.output.utf8.count))
        }
    }

    /// Saves edited text back to the node's source (atomic write on the iPhone; base64 chunks
    /// through the sandbox shell in the sandbox).
    func saveText(_ node: FileNode, text: String) async throws {
        let data = Data(text.utf8)
        guard data.count <= Self.editByteLimit else { throw FilesOpError.tooLarge }
        switch node.source {
        case .iphone:
            let url = Self.iphoneURL(base: documentsURL, relativePath: node.relativePath)
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                throw FilesOpError.writeFailed(node.name)
            }
        case .sandbox:
            _ = try await Self.runChecked(
                FilesSandboxScript.writeData(relativePath: node.relativePath, data: data, overwrite: true),
                sessionID: sessionID
            )
        }
        await reload()
    }

    /// Decodes file bytes as text: a known text file falls back to Latin-1 so legacy encodings
    /// still show; an unknown type is shown only when the bytes are valid UTF-8 without NUL.
    nonisolated static func decodeText(_ data: Data, knownText: Bool, truncated: Bool) -> String? {
        if knownText {
            if let text = String(data: data, encoding: .utf8) { return text }
            // A cut inside a multi-byte character: drop the unfinished tail and retry.
            if truncated {
                for drop in 1...3 where data.count > drop {
                    if let text = String(data: data.dropLast(drop), encoding: .utf8) { return text }
                }
            }
            return String(data: data, encoding: .isoLatin1)
        }
        guard !data.contains(0) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        if truncated {
            for drop in 1...3 where data.count > drop {
                if let text = String(data: data.dropLast(drop), encoding: .utf8) { return text }
            }
        }
        return nil
    }

    /// Drops the replacement characters a byte-cut tail turned into.
    nonisolated static func repairTruncatedUTF8(_ text: String) -> String {
        var result = text
        while result.unicodeScalars.last?.value == 0xFFFD {
            result.removeLast()
        }
        return result
    }

    // MARK: - Import and cross-source copy

    /// Copies files picked by the system importer into the current folder of the selected source.
    /// Names already taken get a " 2", " 3" suffix. In the sandbox source the copy lands in the
    /// session's routed host workspace folder.
    @discardableResult
    func importFiles(from urls: [URL]) async -> Bool {
        guard !urls.isEmpty else { return false }
        do {
            let fm = FileManager.default
            var existing = Set(entries.map(\.name))
            switch source {
            case .iphone:
                let dir = Self.iphoneURL(base: documentsURL, relativePath: currentRelativePath)
                do {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                } catch {
                    throw FilesOpError.writeFailed(FilesPath.name(currentRelativePath))
                }
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let name = FilesPath.uniqueName(for: url.lastPathComponent, existing: existing)
                    do {
                        try fm.copyItem(at: url, to: dir.appendingPathComponent(name))
                    } catch {
                        throw FilesOpError.writeFailed(url.lastPathComponent)
                    }
                    existing.insert(name)
                }
            case .sandbox:
                let dir = try sandboxDirectoryURL(relativePath: currentRelativePath)
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let name = FilesPath.uniqueName(for: url.lastPathComponent, existing: existing)
                    do {
                        try fm.copyItem(at: url, to: dir.appendingPathComponent(name))
                    } catch {
                        throw FilesOpError.writeFailed(url.lastPathComponent)
                    }
                    existing.insert(name)
                }
            }
            await reload()
            return true
        } catch {
            present(error)
            return false
        }
    }

    /// Copies a file or folder to the other source's current folder: iPhone -> sandbox workspace,
    /// or sandbox -> iPhone Documents. An existing name gets a " 2", " 3" suffix. Bytes are copied
    /// through the session's routed host directory.
    @discardableResult
    func copyToOtherSource(_ node: FileNode) async -> Bool {
        do {
            let fm = FileManager.default
            switch node.source {
            case .iphone:
                let from = Self.iphoneURL(base: documentsURL, relativePath: node.relativePath)
                let dir = try sandboxDirectoryURL(relativePath: sandboxPath.joined(separator: "/"))
                let existing = Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
                let name = FilesPath.uniqueName(for: node.name, existing: existing)
                do {
                    try fm.copyItem(at: from, to: dir.appendingPathComponent(name))
                } catch {
                    throw FilesOpError.writeFailed(node.name)
                }
            case .sandbox:
                guard let from = sandboxHostURL(relativePath: node.relativePath), fm.fileExists(atPath: from.path) else {
                    throw FilesOpError.notFound(node.name)
                }
                let dir = Self.iphoneURL(base: documentsURL, relativePath: iphonePath.joined(separator: "/"))
                do {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                } catch {
                    throw FilesOpError.writeFailed(FilesPath.name(iphonePath.joined(separator: "/")))
                }
                let existing = Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
                let name = FilesPath.uniqueName(for: node.name, existing: existing)
                do {
                    try fm.copyItem(at: from, to: dir.appendingPathComponent(name))
                } catch {
                    throw FilesOpError.writeFailed(node.name)
                }
            }
            await reload()
            return true
        } catch {
            present(error)
            return false
        }
    }

    /// A file URL the system share sheet can read. An iPhone file is shared in place; a sandbox
    /// file is copied to a temporary FilesExport folder first.
    func exportURL(for node: FileNode) throws -> URL {
        let fm = FileManager.default
        switch node.source {
        case .iphone:
            let url = Self.iphoneURL(base: documentsURL, relativePath: node.relativePath)
            guard fm.fileExists(atPath: url.path) else { throw FilesOpError.notFound(node.name) }
            return url
        case .sandbox:
            guard let from = sandboxHostURL(relativePath: node.relativePath), fm.fileExists(atPath: from.path) else {
                throw FilesOpError.notFound(node.name)
            }
            let dir = fm.temporaryDirectory.appendingPathComponent("FilesExport", isDirectory: true)
            try? fm.removeItem(at: dir)
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                throw FilesOpError.writeFailed(node.name)
            }
            let to = dir.appendingPathComponent(node.name)
            do {
                try fm.copyItem(at: from, to: to)
            } catch {
                throw FilesOpError.writeFailed(node.name)
            }
            return to
        }
    }
}
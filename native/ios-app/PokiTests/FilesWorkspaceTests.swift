import XCTest
@testable import Poki

/// The Files room's rules: path validation and unique naming, type classification, the sandbox
/// command builders and listing parser, and the FilesWorkspaceModel's iPhone-side operations
/// against a temporary Documents folder (no sandbox boot needed).
final class FilesWorkspaceTests: XCTestCase {
    private func matches(of pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            return ns.substring(with: match.range(at: 1))
        }
    }

    // MARK: - Path rules

    func testValidateNameRejectsEmptyDotsSlashAndControlCharacters() {
        XCTAssertEqual(FilesPath.validate(name: ""), .emptyName)
        XCTAssertEqual(FilesPath.validate(name: "."), .invalidName("."))
        XCTAssertEqual(FilesPath.validate(name: ".."), .invalidName(".."))
        XCTAssertEqual(FilesPath.validate(name: "a/b"), .invalidName("a/b"))
        XCTAssertEqual(FilesPath.validate(name: "a\nb"), .invalidName("a\nb"))
        XCTAssertEqual(FilesPath.validate(name: "a\0b"), .invalidName("a\0b"))
        XCTAssertNil(FilesPath.validate(name: "notes.txt"))
        XCTAssertNil(FilesPath.validate(name: "照片 2026 (1).png"))
        XCTAssertNil(FilesPath.validate(name: "it's fine.md"))
        let longName = String(repeating: "a", count: 256)
        XCTAssertEqual(FilesPath.validate(name: longName), .invalidName(longName))
        XCTAssertEqual(FilesPath.trimmed("  hi.txt \n"), "hi.txt")
    }

    func testJoinParentNameAndDescendant() {
        XCTAssertEqual(FilesPath.join("", "a.txt"), "a.txt")
        XCTAssertEqual(FilesPath.join("docs", "a.txt"), "docs/a.txt")
        XCTAssertEqual(FilesPath.parent("docs/a.txt"), "docs")
        XCTAssertEqual(FilesPath.parent("a.txt"), "")
        XCTAssertEqual(FilesPath.parent("a/b/c"), "a/b")
        XCTAssertEqual(FilesPath.name("docs/a.txt"), "a.txt")
        XCTAssertEqual(FilesPath.name("a.txt"), "a.txt")
        XCTAssertTrue(FilesPath.isDescendant("docs/a.txt", of: "docs"))
        XCTAssertTrue(FilesPath.isDescendant("docs/a/b", of: "docs/a"))
        XCTAssertFalse(FilesPath.isDescendant("docs", of: "docs"))
        XCTAssertFalse(FilesPath.isDescendant("docs2/a", of: "docs"))
        XCTAssertTrue(FilesPath.isDescendant("a", of: ""))
    }

    func testSafeRelativePath() {
        XCTAssertTrue(FilesPath.isSafeRelativePath("docs/a.txt"))
        XCTAssertTrue(FilesPath.isSafeRelativePath(""))
        XCTAssertFalse(FilesPath.isSafeRelativePath("../a"))
        XCTAssertFalse(FilesPath.isSafeRelativePath("a//b"))
        XCTAssertFalse(FilesPath.isSafeRelativePath("./a"))
        XCTAssertFalse(FilesPath.isSafeRelativePath("a/"))
    }

    func testUniqueNameAddsNumberedSuffixBeforeExtension() {
        XCTAssertEqual(FilesPath.uniqueName(for: "photo.jpg", existing: []), "photo.jpg")
        XCTAssertEqual(FilesPath.uniqueName(for: "photo.jpg", existing: ["photo.jpg"]), "photo 2.jpg")
        XCTAssertEqual(FilesPath.uniqueName(for: "photo.jpg", existing: ["photo.jpg", "photo 2.jpg"]), "photo 3.jpg")
        XCTAssertEqual(FilesPath.uniqueName(for: "report", existing: ["report"]), "report 2")
        XCTAssertEqual(FilesPath.uniqueName(for: "archive.tar.gz", existing: ["archive.tar.gz"]), "archive.tar 2.gz")
        XCTAssertEqual(FilesPath.uniqueName(for: "照片.png", existing: ["照片.png"]), "照片 2.png")
    }

    // MARK: - Categories

    func testCategoryClassification() {
        XCTAssertEqual(FileCategory.of(fileName: "a.txt"), .documents)
        XCTAssertEqual(FileCategory.of(fileName: "a.PDF"), .documents)
        XCTAssertEqual(FileCategory.of(fileName: "a.xlsx"), .documents)
        XCTAssertEqual(FileCategory.of(fileName: "a.png"), .images)
        XCTAssertEqual(FileCategory.of(fileName: "a.HEIC"), .images)
        XCTAssertEqual(FileCategory.of(fileName: "a.svg"), .images)
        XCTAssertEqual(FileCategory.of(fileName: "a.mp4"), .videos)
        XCTAssertEqual(FileCategory.of(fileName: "a.m4a"), .audio)
        XCTAssertEqual(FileCategory.of(fileName: "a.flac"), .audio)
        XCTAssertEqual(FileCategory.of(fileName: "a.swift"), .code)
        XCTAssertEqual(FileCategory.of(fileName: "a.json"), .code)
        XCTAssertEqual(FileCategory.of(fileName: "a.zip"), .archives)
        XCTAssertEqual(FileCategory.of(fileName: "a.tar"), .archives)
        XCTAssertEqual(FileCategory.of(fileName: "a.unknownext"), .other)
        XCTAssertEqual(FileCategory.of(fileName: "Makefile"), .other)
        XCTAssertEqual(FileCategory.fileExtension(of: ".env"), "env")
        XCTAssertEqual(FileCategory.fileExtension(of: ".gitignore"), "gitignore")
        XCTAssertEqual(FileCategory.fileExtension(of: ".config.json"), "json")
        XCTAssertEqual(FileCategory.fileExtension(of: "a.tar.gz"), "gz")
        XCTAssertEqual(FileCategory.fileExtension(of: "Makefile"), "")
    }

    // MARK: - Sandbox scripts

    func testQuoteAndGuestPath() {
        XCTAssertEqual(FilesSandboxScript.quote("plain"), "'plain'")
        XCTAssertEqual(FilesSandboxScript.quote("it's"), "'it'\\''s'")
        XCTAssertEqual(FilesSandboxScript.guestPath(""), ".")
        XCTAssertEqual(FilesSandboxScript.guestPath("docs/a.txt"), "./docs/a.txt")
        XCTAssertEqual(FilesSandboxScript.absoluteGuestPath(""), "/var/poki/workspace")
        XCTAssertEqual(FilesSandboxScript.absoluteGuestPath("docs"), "/var/poki/workspace/docs")
    }

    func testListCommandQuotesFolderAndCarriesEndMarker() {
        let command = FilesSandboxScript.list(relativePath: "my docs/it's")
        XCTAssertTrue(command.hasPrefix("cd '/var/poki/workspace' && if [ ! -d '/var/poki/workspace/my docs/it'\\''s' ]"))
        XCTAssertTrue(command.contains(FilesSandboxScript.endMarker))
        XCTAssertTrue(command.contains("stat -c %Y"))
        XCTAssertTrue(command.contains("wc -c"))
        XCTAssertFalse(command.contains("\n"))
    }

    func testParseListReadsFoldersFilesAndMetadata() {
        let output = [
            "d\t0\t1700000000\tphotos",
            "f\t1234\t1700000100\tnotes.txt",
            "f\t0\t0\twith space and \"quotes\".md",
            "f\t7\t1700000200\ttab\tname.txt",
            "garbage line",
            "f\t1\t1700000300\t",
            FilesSandboxScript.endMarker,
            ""
        ].joined(separator: "\n")
        let entries = FilesSandboxScript.parseList(output)
        XCTAssertEqual(entries?.count, 4)
        XCTAssertEqual(entries?[0], SandboxListEntry(name: "photos", isDirectory: true, size: nil, modified: Date(timeIntervalSince1970: 1700000000)))
        XCTAssertEqual(entries?[1].name, "notes.txt")
        XCTAssertEqual(entries?[1].size, 1234)
        XCTAssertEqual(entries?[1].isDirectory, false)
        XCTAssertEqual(entries?[2].name, "with space and \"quotes\".md")
        XCTAssertNil(entries?[2].modified)
        XCTAssertEqual(entries?[3].name, "tab\tname.txt")
    }

    func testParseListRejectsIncompleteOrMissingFolder() {
        XCTAssertNil(FilesSandboxScript.parseList("f\t1\t2\ta.txt\n"))
        XCTAssertNil(FilesSandboxScript.parseList(FilesSandboxScript.missingMarker + "\n"))
        XCTAssertEqual(FilesSandboxScript.parseList(FilesSandboxScript.endMarker + "\n"), [])
    }

    func testWriteDataCommandRoundTripsBase64Chunks() throws {
        let text = String(repeating: "héllo 世界\n", count: 4000)
        let data = Data(text.utf8)
        let command = FilesSandboxScript.writeData(relativePath: "docs/big.txt", data: data, overwrite: false)
        XCTAssertTrue(command.hasPrefix("cd '/var/poki/workspace' && if [ -e './docs/big.txt' ]"))
        XCTAssertTrue(command.contains(FilesSandboxScript.existsMarker))
        XCTAssertTrue(command.contains(": > './docs/big.txt' || exit 1"))
        let chunks = matches(of: "printf '%s' '([A-Za-z0-9+/=]+)' \\| base64 -d >> './docs/big.txt'", in: command)
        XCTAssertGreaterThan(chunks.count, 1, "a large file must be split across write chunks")
        let joined = chunks.joined()
        XCTAssertEqual(Data(base64Encoded: joined), data)

        let empty = FilesSandboxScript.writeData(relativePath: "a.txt", data: Data(), overwrite: true)
        XCTAssertFalse(empty.contains("base64 -d"))
        XCTAssertFalse(empty.contains(FilesSandboxScript.existsMarker))
    }

    func testReadDeleteMoveCopyAndMkdirCommands() {
        let readEdit = FilesSandboxScript.readText(relativePath: "a.txt", maxBytes: 49152, truncate: false)
        XCTAssertTrue(readEdit.contains("p='./a.txt'"))
        XCTAssertTrue(readEdit.contains(FilesSandboxScript.tooLargeMarker))
        XCTAssertTrue(readEdit.contains("cat \"$p\""))
        let readPreview = FilesSandboxScript.readText(relativePath: "a.txt", maxBytes: 49152, truncate: true)
        XCTAssertTrue(readPreview.contains("head -c 49152"))
        XCTAssertFalse(readPreview.contains(FilesSandboxScript.tooLargeMarker))

        let mkdir = FilesSandboxScript.makeDirectory(relativePath: "new folder")
        XCTAssertTrue(mkdir.contains("mkdir -p './new folder'"))
        XCTAssertTrue(mkdir.contains(FilesSandboxScript.existsMarker))

        let del = FilesSandboxScript.delete(relativePath: "docs/a.txt")
        XCTAssertTrue(del.hasSuffix("rm -rf './docs/a.txt'"))
        XCTAssertFalse(FilesSandboxScript.delete(relativePath: "").hasSuffix("rm -rf './'"))

        let move = FilesSandboxScript.move(from: "a.txt", to: "docs/a.txt")
        XCTAssertTrue(move.hasSuffix("mv './a.txt' './docs/a.txt'"))
        let copy = FilesSandboxScript.copy(from: "docs", to: "docs2")
        XCTAssertTrue(copy.hasSuffix("cp -R './docs' './docs2'"))
    }

    func testFileNodeProperties() {
        let node = FileNode(name: "photo.png", relativePath: "docs/photo.png", isDirectory: false, size: 2048, modified: nil, source: .iphone)
        XCTAssertEqual(node.category, .images)
        XCTAssertFalse(node.canEditText)
        XCTAssertTrue(node.isImage)
        XCTAssertEqual(node.symbol, "photo")
        XCTAssertNil(node.dateText)
        let text = FileNode(name: "notes.md", relativePath: "notes.md", isDirectory: false, size: 10, modified: nil, source: .sandbox)
        XCTAssertTrue(text.canEditText)
        XCTAssertFalse(text.isImage)
        let folder = FileNode(name: "docs", relativePath: "docs", isDirectory: true, size: nil, modified: nil, source: .sandbox)
        XCTAssertEqual(folder.category, .all)
        XCTAssertFalse(folder.canEditText)
        XCTAssertNil(folder.sizeText)
    }
}

/// FilesWorkspaceModel's iPhone source, driven against a temporary Documents folder.
@MainActor
final class FilesWorkspaceModelIphoneTests: XCTestCase {
    private func makeModel() throws -> (FilesWorkspaceModel, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FilesWorkspaceTests-" + UUID().uuidString, isDirectory: true)
        let docs = root.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (FilesWorkspaceModel(sessionID: "test-session", documentsURL: docs), docs)
    }

    func testDisplayPathAndVisibleEntriesFilter() throws {
        let (model, _) = try makeModel()
        XCTAssertEqual(model.displayPath, "Documents")
        model.iphonePath = ["docs", "sub"]
        XCTAssertEqual(model.displayPath, "Documents/docs/sub")
        XCTAssertEqual(FilesWorkspaceModel.displayPath(source: .sandbox, components: []), "/var/poki/workspace")
        XCTAssertEqual(FilesWorkspaceModel.displayPath(source: .sandbox, components: ["a"]), "/var/poki/workspace/a")

        let dir = FileNode(name: "folder", relativePath: "folder", isDirectory: true, size: nil, modified: nil, source: .iphone)
        let txt = FileNode(name: "a.txt", relativePath: "a.txt", isDirectory: false, size: 1, modified: nil, source: .iphone)
        let png = FileNode(name: "b.png", relativePath: "b.png", isDirectory: false, size: 1, modified: nil, source: .iphone)
        model.entries = [dir, txt, png]
        XCTAssertEqual(model.visibleEntries.map(\.name), ["folder", "a.txt", "b.png"])
        model.select(category: .images)
        XCTAssertEqual(model.visibleEntries.map(\.name), ["folder", "b.png"])
        model.select(category: .all)
        XCTAssertEqual(model.visibleEntries.count, 3)
    }

    func testCreateFolderAndTextFileThenRenameMoveCopyDelete() async throws {
        let (model, docs) = try makeModel()
        await model.reload()
        XCTAssertTrue(model.entries.isEmpty)

        let madeFolder = await model.createFolder(named: "  notes  ")
        XCTAssertTrue(madeFolder)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.entries.map(\.name), ["notes"])
        let madeAgain = await model.createFolder(named: "notes")
        XCTAssertFalse(madeAgain)
        XCTAssertEqual(model.errorMessage, FilesOpError.alreadyExists("notes").message)
        model.clearError()

        let madeFile = await model.createTextFile(named: "todo", content: "one\ntwo\n")
        XCTAssertTrue(madeFile)
        XCTAssertEqual(model.entries.map(\.name), ["notes", "todo.txt"])
        let fm = FileManager.default
        let todoContent = try String(contentsOf: docs.appendingPathComponent("todo.txt"), encoding: .utf8)
        XCTAssertEqual(todoContent, "one\ntwo\n")
        let duplicateFile = await model.createTextFile(named: "todo.txt")
        XCTAssertFalse(duplicateFile)
        model.clearError()

        // Bad names are refused with the matching error and change nothing.
        let blankFolder = await model.createFolder(named: "   ")
        XCTAssertFalse(blankFolder)
        XCTAssertEqual(model.errorMessage, FilesOpError.emptyName.message)
        let slashFolder = await model.createFolder(named: "a/b")
        XCTAssertFalse(slashFolder)
        XCTAssertEqual(model.errorMessage, FilesOpError.invalidName("a/b").message)
        let dotdotFolder = await model.createFolder(named: "..")
        XCTAssertFalse(dotdotFolder)
        model.clearError()

        // Rename the file.
        let todo = try XCTUnwrap(model.entries.first { $0.name == "todo.txt" })
        let renamedOK = await model.rename(todo, to: "done.md")
        XCTAssertTrue(renamedOK)
        XCTAssertEqual(model.entries.map(\.name), ["notes", "done.md"])
        let renamed = try XCTUnwrap(model.entries.first { $0.name == "done.md" })
        XCTAssertEqual(renamed.relativePath, "done.md")
        XCTAssertEqual(renamed.category, .documents)
        let renameCollision = await model.rename(renamed, to: "notes")
        XCTAssertFalse(renameCollision)
        XCTAssertEqual(model.errorMessage, FilesOpError.alreadyExists("notes").message)
        model.clearError()

        // Move it into the folder.
        let moved = await model.move(renamed, toDirectory: "notes")
        XCTAssertTrue(moved)
        XCTAssertEqual(model.entries.map(\.name), ["notes"])
        XCTAssertTrue(fm.fileExists(atPath: docs.appendingPathComponent("notes/done.md").path))
        let movedAgain = await model.move(renamed, toDirectory: "notes")
        XCTAssertFalse(movedAgain)
        model.clearError()

        // Enter the folder; copy the file back to the root; a duplicate copy is refused.
        let folder = try XCTUnwrap(model.entries.first { $0.name == "notes" })
        model.enter(folder)
        XCTAssertEqual(model.currentRelativePath, "notes")
        await model.reload()
        XCTAssertEqual(model.entries.map(\.name), ["done.md"])
        let inside = try XCTUnwrap(model.entries.first)
        let copied = await model.copy(inside, toDirectory: "")
        XCTAssertTrue(copied)
        XCTAssertTrue(fm.fileExists(atPath: docs.appendingPathComponent("done.md").path))
        let copiedTwice = await model.copy(inside, toDirectory: "notes")
        XCTAssertFalse(copiedTwice)
        XCTAssertEqual(model.errorMessage, FilesOpError.alreadyExists("done.md").message)
        model.clearError()

        // Back to the root: copying or moving the folder into itself or a descendant is refused
        // before touching the disk; moving it to its own parent is a no-op that succeeds.
        model.goUp()
        XCTAssertEqual(model.currentRelativePath, "")
        await model.reload()
        XCTAssertEqual(model.entries.map(\.name), ["notes", "done.md"])
        let copyIntoSelf = await model.copy(folder, toDirectory: "notes")
        XCTAssertFalse(copyIntoSelf)
        XCTAssertEqual(model.errorMessage, FilesOpError.invalidDestination.message)
        model.clearError()
        let moveIntoChild = await model.move(folder, toDirectory: "notes/sub")
        XCTAssertFalse(moveIntoChild)
        XCTAssertEqual(model.errorMessage, FilesOpError.invalidDestination.message)
        model.clearError()
        let moveToSameParent = await model.move(folder, toDirectory: "")
        XCTAssertTrue(moveToSameParent)

        // Delete the copied file and the folder.
        let rootFile = try XCTUnwrap(model.entries.first { $0.name == "done.md" })
        let deletedFile = await model.delete(rootFile)
        XCTAssertTrue(deletedFile)
        XCTAssertFalse(fm.fileExists(atPath: docs.appendingPathComponent("done.md").path))
        let rootFolder = try XCTUnwrap(model.entries.first { $0.name == "notes" })
        let deletedFolder = await model.delete(rootFolder)
        XCTAssertTrue(deletedFolder)
        XCTAssertTrue(model.entries.isEmpty)
        let deletedAgain = await model.delete(rootFile)
        XCTAssertFalse(deletedAgain)
        XCTAssertEqual(model.errorMessage, FilesOpError.notFound("done.md").message)
    }

    func testLoadSaveTextAndPreviewLimit() async throws {
        let (model, docs) = try makeModel()
        let original = "hello 🌍\nsecond line"
        try Data(original.utf8).write(to: docs.appendingPathComponent("note.md"))
        await model.reload()
        let note = try XCTUnwrap(model.entries.first { $0.name == "note.md" })

        let loaded = try await model.loadText(note, forEditing: true)
        XCTAssertEqual(loaded.text, original)
        XCTAssertFalse(loaded.truncated)
        XCTAssertEqual(loaded.byteCount, Int64(Data(original.utf8).count))

        try await model.saveText(note, text: "changed ✅")
        let onDisk = try String(contentsOf: docs.appendingPathComponent("note.md"), encoding: .utf8)
        XCTAssertEqual(onDisk, "changed ✅")
        let reloaded = try XCTUnwrap(model.entries.first { $0.name == "note.md" })
        XCTAssertEqual(reloaded.size, Int64(Data("changed ✅".utf8).count))

        // A file larger than the edit limit reads truncated for preview and throws for editing.
        let big = Data(repeating: 0x61, count: FilesWorkspaceModel.editByteLimit + 10)
        try big.write(to: docs.appendingPathComponent("big.txt"))
        await model.reload()
        let bigNode = try XCTUnwrap(model.entries.first { $0.name == "big.txt" })
        let preview = try await model.loadText(bigNode, forEditing: false)
        XCTAssertTrue(preview.truncated)
        XCTAssertEqual(preview.text.utf8.count, FilesWorkspaceModel.previewByteLimit)
        XCTAssertEqual(preview.byteCount, Int64(big.count))
        do {
            _ = try await model.loadText(bigNode, forEditing: true)
            XCTFail("editing a file over the limit must throw")
        } catch let error as FilesOpError {
            XCTAssertEqual(error, .tooLarge)
        }
        let tooBigText = String(repeating: "b", count: FilesWorkspaceModel.editByteLimit + 1)
        do {
            try await model.saveText(bigNode, text: tooBigText)
            XCTFail("saving over the limit must throw")
        } catch let error as FilesOpError {
            XCTAssertEqual(error, .tooLarge)
        }

        // Unknown types show as text only when the bytes are UTF-8 without NUL; known text falls back to Latin-1.
        XCTAssertNil(FilesWorkspaceModel.decodeText(Data([0x00, 0x01, 0x02]), knownText: false, truncated: false))
        XCTAssertEqual(FilesWorkspaceModel.decodeText(Data("plain".utf8), knownText: false, truncated: false), "plain")
        XCTAssertEqual(FilesWorkspaceModel.decodeText(Data([0xFF, 0xFE, 0x41]), knownText: true, truncated: false)?.isEmpty, false)
    }

    func testImportUniqueNamesExportAndFolderPickerListing() async throws {
        let (model, docs) = try makeModel()
        let incoming = FileManager.default.temporaryDirectory
            .appendingPathComponent("FilesIncoming-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: incoming) }
        let source1 = incoming.appendingPathComponent("photo.png")
        try Data("png".utf8).write(to: source1)

        await model.reload()
        let imported = await model.importFiles(from: [source1])
        XCTAssertTrue(imported)
        XCTAssertEqual(model.entries.map(\.name), ["photo.png"])
        let importedAgain = await model.importFiles(from: [source1])
        XCTAssertTrue(importedAgain)
        XCTAssertEqual(model.entries.map(\.name), ["photo.png", "photo 2.png"])

        // Export of an iPhone file is the file itself.
        let photo = try XCTUnwrap(model.entries.first { $0.name == "photo.png" })
        let exported = try model.exportURL(for: photo)
        XCTAssertEqual(exported.standardizedFileURL, docs.appendingPathComponent("photo.png").standardizedFileURL)
        XCTAssertEqual(model.previewURL(for: photo)?.standardizedFileURL, docs.appendingPathComponent("photo.png").standardizedFileURL)

        // listDirectories returns folders only, sorted folders-first by name.
        try FileManager.default.createDirectory(at: docs.appendingPathComponent("zeta"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: docs.appendingPathComponent("alpha"), withIntermediateDirectories: true)
        let directories = try await model.listDirectories(source: .iphone, relativePath: "")
        XCTAssertEqual(directories.map(\.name), ["alpha", "zeta"])

        // Entering a folder through enter() changes the reload key; a listing reports a missing folder by name.
        model.enter(try XCTUnwrap(directories.first))
        XCTAssertEqual(model.reloadKey, "iphone|alpha")
        await model.reload()
        XCTAssertTrue(model.entries.isEmpty)
        do {
            _ = try await FilesWorkspaceModel.list(source: .iphone, relativePath: "gone", sessionID: "test-session", documentsURL: docs)
            XCTFail("listing a missing folder must throw")
        } catch let error as FilesOpError {
            XCTAssertEqual(error, .notFound("gone"))
        }
    }
}

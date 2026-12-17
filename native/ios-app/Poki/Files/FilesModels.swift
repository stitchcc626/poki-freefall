//
//  FilesModels.swift
//  Poki
//
//  The UI-facing model of the Files room: localized names for sources, categories and errors, and
//  {@link FileNode}, one listed file or folder with its icon, tint and detail line. The pure rules
//  it builds on live in FilesCore.swift.
//

import Foundation
import SwiftUI

// MARK: - Localized names

extension FileSource {
    /// The source switch's label.
    var title: String {
        switch self {
        case .iphone:
            return AppLocalization.text(LocalizedStringResource("iPhone"))
        case .sandbox:
            return AppLocalization.text(LocalizedStringResource("Sandbox"))
        }
    }

    var symbol: String {
        switch self {
        case .iphone:
            return "iphone"
        case .sandbox:
            return "terminal"
        }
    }
}

extension FileCategory {
    /// The filter chip's label.
    var title: String {
        switch self {
        case .all:
            return AppLocalization.text(LocalizedStringResource("All"))
        case .documents:
            return AppLocalization.text(LocalizedStringResource("Documents"))
        case .images:
            return AppLocalization.text(LocalizedStringResource("Images"))
        case .videos:
            return AppLocalization.text(LocalizedStringResource("Videos"))
        case .audio:
            return AppLocalization.text(LocalizedStringResource("Audio"))
        case .code:
            return AppLocalization.text(LocalizedStringResource("Code"))
        case .archives:
            return AppLocalization.text(LocalizedStringResource("Archives"))
        case .other:
            return AppLocalization.text(LocalizedStringResource("Other"))
        }
    }

    var symbol: String {
        switch self {
        case .all:
            return "square.grid.2x2"
        case .documents:
            return "doc.text"
        case .images:
            return "photo"
        case .videos:
            return "video"
        case .audio:
            return "music.note"
        case .code:
            return "chevron.left.forwardslash.chevron.right"
        case .archives:
            return "archivebox"
        case .other:
            return "doc"
        }
    }
}

extension FilesOpError {
    /// The sentence shown in the room's error banner (or in a sheet), in the app's UI language.
    var message: String {
        switch self {
        case .emptyName:
            return AppLocalization.text(LocalizedStringResource("Enter a name"))
        case .invalidName(let name):
            return AppLocalization.text(LocalizedStringResource("“\(name)” can’t be used as a name"))
        case .alreadyExists(let name):
            return AppLocalization.text(LocalizedStringResource("“\(name)” already exists"))
        case .notFound(let name):
            return AppLocalization.text(LocalizedStringResource("“\(name)” was not found"))
        case .cannotModifyRoot:
            return AppLocalization.text(LocalizedStringResource("The root folder can’t be changed"))
        case .invalidDestination:
            return AppLocalization.text(LocalizedStringResource("A folder can’t be moved or copied into itself"))
        case .tooLarge:
            return AppLocalization.text(LocalizedStringResource("This file is too large to open here"))
        case .unreadable(let name):
            return AppLocalization.text(LocalizedStringResource("“\(name)” couldn’t be read"))
        case .writeFailed(let name):
            return AppLocalization.text(LocalizedStringResource("“\(name)” couldn’t be saved"))
        case .sandboxFailed(let detail):
            return AppLocalization.text(LocalizedStringResource("Sandbox command failed: \(detail)"))
        }
    }
}

// MARK: - File model

/// One listed file or folder in either source. `relativePath` is relative to that source's root
/// ("Documents" on the iPhone, /var/poki/workspace in the sandbox) and uses "/" separators.
struct FileNode: Identifiable, Hashable {
    var name: String
    var relativePath: String
    var isDirectory: Bool
    var size: Int64?
    var modified: Date?
    var source: FileSource

    var id: String { source.rawValue + "|" + relativePath }

    /// The lower-cased extension, with a dotfile such as ".env" counting as "env".
    var ext: String { FileCategory.fileExtension(of: name) }

    /// The type filter this file belongs to. Folders report .all and always stay visible.
    var category: FileCategory {
        isDirectory ? .all : FileCategory.of(fileName: name)
    }

    /// True for files in a format the built-in editor can open and save as text.
    var canEditText: Bool {
        !isDirectory && FileCategory.textExtensions.contains(ext)
    }

    /// True for formats the preview sheet shows as an image.
    var isImage: Bool {
        !isDirectory && FileCategory.imageExtensions.contains(ext)
    }

    var symbol: String {
        if isDirectory { return "folder.fill" }
        switch category {
        case .images: return "photo"
        case .videos: return "play.rectangle.fill"
        case .audio: return "music.note"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .documents: return "doc.text"
        case .archives: return "archivebox"
        default: return "doc"
        }
    }

    var iconTint: Color {
        if isDirectory { return Tint.blueText }
        switch category {
        case .images, .archives: return Tint.amber
        case .videos: return Tint.red
        case .audio: return Tint.green
        case .documents: return Tint.green
        case .code: return Tint.blueText
        default: return Color(.secondaryLabel)
        }
    }

    var sizeText: String? {
        guard !isDirectory, let size else { return nil }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var dateText: String? {
        modified?.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    /// The second line of a row: size and modification date, or a dash when neither is known.
    var detail: String {
        var parts: [String] = []
        if let sizeText { parts.append(sizeText) }
        if let dateText { parts.append(dateText) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }
}

import SwiftUI
import UIKit

/// The Files room: a read-only listing of this conversation's sandbox workspace. It asks
/// {@link PokiFsRouter} where /var/poki/workspace lives on the host, lists folders first, lets a
/// folder be opened (with a Back row) and previews a tapped file in a sheet — text as a UTF-8
/// prefix, images with UIImage, anything else by its name, size and path. Nothing is written or
/// deleted, and the room draws no background of its own so the host's shows through.
struct FilesRoom: View {
    var sessionID: String

    /// The guest path of the workspace root; PokiFsRouter maps it to this session's host folder.
    private static let guestRoot = "/var/poki/workspace"

    @State private var components: [String] = []
    @State private var entries: [WorkspaceFile] = []
    @State private var preview: WorkspaceFile?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                pathChip
                if !components.isEmpty {
                    backRow
                }
                if entries.isEmpty {
                    emptyState
                } else {
                    fileList
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 110)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .task(id: reloadKey) { reload() }
        .refreshable { reload() }
        .sheet(item: $preview) { file in
            WorkspaceFilePreview(file: file)
        }
        .accessibilityIdentifier("files.room")
    }

    private var reloadKey: String {
        sessionID + "|" + components.joined(separator: "/")
    }

    private var guestDirectoryPath: String {
        components.reduce(Self.guestRoot) { $0 + "/" + $1 }
    }

    private var hostWorkspace: URL? {
        guard let url = PokiFsRouter.shared.hostURL(forGuest: Self.guestRoot, session: sessionID) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return url
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Files")
                    .font(Prominent.font(size: 22, relativeTo: .title2, .semibold))
                    .foregroundStyle(Color(.label))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Image(systemName: "lock")
                        .font(.system(size: 9, weight: .semibold))
                    Text("Read-only")
                        .font(.allo(.caption2, .semibold))
                }
                .foregroundStyle(Color(.secondaryLabel))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color(.tertiarySystemFill)))
                .accessibilityIdentifier("files.readOnly")
            }
            Text("Read-only listing of this conversation's sandbox workspace")
                .font(.allo(.footnote))
                .foregroundStyle(Color(.secondaryLabel))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var pathChip: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(.secondaryLabel))
            Text(verbatim: guestDirectoryPath)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(Color(.secondaryLabel))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.systemGray6)))
        .accessibilityIdentifier("files.path")
    }

    private var backRow: some View {
        Button {
            if !components.isEmpty { components.removeLast() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                Text("Back")
                    .font(.allo(.caption, .semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Tint.blueText)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
        }
        .accessibilityIdentifier("files.back")
    }

    // MARK: List

    private var fileList: some View {
        VStack(spacing: 0) {
            ForEach(entries) { file in
                row(file)
                if file.id != entries.last?.id {
                    Divider()
                        .padding(.leading, 56)
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
    }

    private func row(_ file: WorkspaceFile) -> some View {
        Button {
            if file.isDirectory {
                components.append(file.name)
            } else {
                preview = file
            }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(file.iconTint.opacity(0.12))
                    Image(systemName: file.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(file.iconTint)
                }
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: file.name)
                        .font(.allo(.subheadline, .medium))
                        .foregroundStyle(Color(.label))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: file.detail)
                        .font(.allo(.caption2))
                        .foregroundStyle(Color(.secondaryLabel))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if file.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(.tertiaryLabel))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("files.row.\(file.name)")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Tint.blue.opacity(0.1))
                Image(systemName: "folder")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Tint.blueText)
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
            Text("The workspace is empty")
                .font(.allo(.subheadline, .semibold))
                .foregroundStyle(Color(.label))
                .multilineTextAlignment(.center)
            Text("Files the model creates in /var/poki/workspace will appear here.")
                .font(.allo(.footnote))
                .foregroundStyle(Color(.secondaryLabel))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 300)
        .frame(maxWidth: .infinity)
        .padding(.top, 44)
        .accessibilityIdentifier("files.empty")
    }

    // MARK: Reading

    private func reload() {
        guard let root = hostWorkspace else {
            entries = []
            return
        }
        let directory = components.reduce(root) { $0.appendingPathComponent($1, isDirectory: true) }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: []) else {
            entries = []
            return
        }
        let directoryGuestPath = guestDirectoryPath
        let files: [WorkspaceFile] = urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            // A symbolic link is listed as a plain file and never opened as a folder, so the
            // browser stays inside this session's workspace.
            let isDirectory = values.isDirectory == true && values.isSymbolicLink != true
            return WorkspaceFile(
                name: url.lastPathComponent,
                url: url,
                guestPath: directoryGuestPath + "/" + url.lastPathComponent,
                isDirectory: isDirectory,
                size: values.fileSize,
                modified: values.contentModificationDate
            )
        }
        entries = files.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

// MARK: - File model

private struct WorkspaceFile: Identifiable, Hashable {
    var name: String
    var url: URL
    var guestPath: String
    var isDirectory: Bool
    var size: Int?
    var modified: Date?

    var id: String { url.path }

    private var ext: String { url.pathExtension.lowercased() }

    var symbol: String {
        if isDirectory { return "folder.fill" }
        if Self.imageExtensions.contains(ext) { return "photo" }
        if ["csv", "tsv", "xls", "xlsx"].contains(ext) { return "doc.text" }
        if Self.textExtensions.contains(ext) { return "doc.plaintext" }
        return "doc"
    }

    var iconTint: Color {
        if isDirectory { return Tint.blueText }
        if Self.imageExtensions.contains(ext) { return Tint.amber }
        if ["csv", "tsv", "xls", "xlsx"].contains(ext) { return Tint.green }
        if Self.textExtensions.contains(ext) { return Tint.blueText }
        return Color(.secondaryLabel)
    }

    var sizeText: String? {
        guard !isDirectory, let size else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    var dateText: String? {
        modified?.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    var detail: String {
        var parts: [String] = []
        if let sizeText { parts.append(sizeText) }
        if let dateText { parts.append(dateText) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff", "ico"]
    static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "py", "swift", "js", "mjs", "cjs", "ts", "tsx", "jsx", "sh", "bash", "zsh",
        "json", "jsonl", "yaml", "yml", "toml", "ini", "cfg", "conf", "env", "c", "h", "cc", "cpp", "hpp",
        "rs", "go", "java", "kt", "rb", "php", "pl", "lua", "sql", "html", "htm", "css", "scss", "xml",
        "svg", "log", "csv", "tsv", "diff", "patch", "tex", "r", "plist", "gitignore"
    ]
}

// MARK: - Preview sheet

/// A read-only preview of one file in the workspace: up to 64 KB of UTF-8 text in a monospaced
/// block, an image fitted to the width, or — for anything else — its name, size and path.
private struct WorkspaceFilePreview: View {
    let file: WorkspaceFile

    @Environment(\.dismiss) private var dismiss
    @State private var content: PreviewContent = .loading

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Text("Preview")
                        .font(.allo(.caption, .semibold))
                        .foregroundStyle(Color(.secondaryLabel))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button {
                        dismiss()
                    } label: {
                        Text("Close")
                            .font(.allo(.subheadline, .semibold))
                            .foregroundStyle(Color(.label))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Color(.secondarySystemBackground)))
                            .overlay(Capsule().strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("files.preview.close")
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: file.name)
                        .font(Prominent.font(size: 20, relativeTo: .title3, .semibold))
                        .foregroundStyle(Color(.label))
                        .lineLimit(2)
                        .truncationMode(.middle)
                    if !file.detail.isEmpty {
                        Text(verbatim: file.detail)
                            .font(.allo(.caption))
                            .foregroundStyle(Color(.secondaryLabel))
                    }
                }
                contentView
            }
            .padding(16)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(Color(.systemBackground).ignoresSafeArea())
        .task(id: file.id) {
            content = Self.load(file)
        }
        .accessibilityIdentifier("files.preview")
    }

    @ViewBuilder private var contentView: some View {
        switch content {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
        case .text(let text):
            Text(verbatim: text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(.secondarySystemBackground))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
                }
                .accessibilityIdentifier("files.preview.text")
        case .image(let image):
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel(Text(verbatim: file.name))
                .accessibilityIdentifier("files.preview.image")
        case .other:
            otherView
        }
    }

    private var otherView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: file.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(.secondaryLabel))
                    .frame(width: 18)
                Text(verbatim: file.name)
                    .font(.allo(.subheadline, .medium))
                    .foregroundStyle(Color(.label))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let sizeText = file.sizeText {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(.secondaryLabel))
                        .frame(width: 18)
                    Text(verbatim: sizeText)
                        .font(.allo(.caption))
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(.secondaryLabel))
                    .frame(width: 18)
                Text(verbatim: file.guestPath)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(Color(.secondaryLabel))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
        }
        .accessibilityIdentifier("files.preview.other")
    }

    // MARK: Loading

    private static let prefixBytes = 64 * 1024

    private static func load(_ file: WorkspaceFile) -> PreviewContent {
        let ext = file.url.pathExtension.lowercased()
        if WorkspaceFile.imageExtensions.contains(ext), let image = UIImage(contentsOfFile: file.url.path) {
            return .image(image)
        }
        guard let data = readPrefix(of: file.url) else {
            return WorkspaceFile.textExtensions.contains(ext) ? .text("") : .other
        }
        if let text = decodeText(data, knownText: WorkspaceFile.textExtensions.contains(ext), truncated: data.count >= prefixBytes) {
            return .text(text)
        }
        return .other
    }

    private static func readPrefix(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            return try handle.read(upToCount: prefixBytes)
        } catch {
            return nil
        }
    }

    private static func decodeText(_ data: Data, knownText: Bool, truncated: Bool) -> String? {
        if knownText {
            if let text = String(data: data, encoding: .utf8) { return text }
            // A prefix cut inside a multi-byte character: drop the unfinished tail and retry.
            if truncated {
                for drop in 1...3 where data.count > drop {
                    if let text = String(data: data.dropLast(drop), encoding: .utf8) { return text }
                }
            }
            return String(data: data, encoding: .isoLatin1)
        }
        // Unknown extension: show it as text only when the bytes look like UTF-8 text.
        guard !data.contains(0) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        if truncated {
            for drop in 1...3 where data.count > drop {
                if let text = String(data: data.dropLast(drop), encoding: .utf8) { return text }
            }
        }
        return nil
    }
}

private enum PreviewContent {
    case loading
    case text(String)
    case image(UIImage)
    case other
}

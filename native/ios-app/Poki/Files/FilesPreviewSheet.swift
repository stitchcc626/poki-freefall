//
//  FilesPreviewSheet.swift
//  Poki
//
//  The Files room's reusable sheets: the file preview (image, text, or a fact card), the text
//  editor that saves back to the file's source, and the system share sheet wrapper used for
//  "Share" from both the room and the preview.
//

import SwiftUI
import UIKit

/// Identifiable wrapper so a share sheet can be presented with .sheet(item:).
struct FilesShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// UIActivityViewController as a SwiftUI sheet: AirDrop, Save to Files, Messages and the rest.
struct FilesShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The result of loading one file for preview.
enum FilesPreviewState {
    case loading
    case text(String, truncated: Bool)
    case image(UIImage)
    case other
}

/// One file opened from the Files room: an image fitted to the width, UTF-8 text in a monospaced
/// block (the first 48 KB of a larger file), or — for anything else — its name, size and path.
/// Text files have Edit (the editor sheet opens on top of this one) and every file has Share.
struct FilesPreviewSheet: View {
    let node: FileNode
    var model: FilesWorkspaceModel

    @Environment(\.dismiss) private var dismiss
    @State private var state: FilesPreviewState = .loading
    @State private var editorShown = false
    @State private var shareItem: FilesShareItem?
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                toolbar
                titleBlock
                if let errorText {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Tint.red)
                        Text(verbatim: errorText)
                            .font(.allo(.caption))
                            .foregroundStyle(Tint.redInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tint.redSoft))
                    .accessibilityIdentifier("files.preview.error")
                }
                contentView
            }
            .padding(16)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(Color(.systemBackground).ignoresSafeArea())
        .task(id: node.id) { await load() }
        .sheet(isPresented: $editorShown) {
            FilesEditorSheet(node: node, model: model)
        }
        .sheet(item: $shareItem) { item in
            FilesShareSheet(items: [item.url]).ignoresSafeArea()
        }
        .accessibilityIdentifier("files.preview")
    }

    // MARK: Header

    private var toolbar: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Preview")
                .font(.allo(.caption, .semibold))
                .foregroundStyle(Color(.secondaryLabel))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if node.canEditText {
                pillButton(title: "Edit", symbol: "pencil", id: "files.preview.edit") { editorShown = true }
            }
            pillButton(title: "Share", symbol: "square.and.arrow.up", id: "files.preview.share") { share() }
            pillButton(title: "Close", symbol: nil, id: "files.preview.close") { dismiss() }
        }
    }

    private func pillButton(title: LocalizedStringKey, symbol: String?, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title)
                    .font(.allo(.subheadline, .semibold))
            }
            .foregroundStyle(Color(.label))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Capsule().fill(Color(.secondarySystemBackground)))
            .overlay(Capsule().strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: node.name)
                .font(Prominent.font(size: 20, relativeTo: .title3, .semibold))
                .foregroundStyle(Color(.label))
                .lineLimit(2)
                .truncationMode(.middle)
            if !node.detail.isEmpty {
                Text(verbatim: node.detail)
                    .font(.allo(.caption))
                    .foregroundStyle(Color(.secondaryLabel))
            }
        }
    }

    // MARK: Content

    @ViewBuilder private var contentView: some View {
        switch state {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
        case .text(let text, let truncated):
            VStack(alignment: .leading, spacing: 8) {
                if text.isEmpty {
                    Text("This file is empty")
                        .font(.allo(.footnote))
                        .foregroundStyle(Color(.secondaryLabel))
                } else {
                    Text(verbatim: text)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                if truncated {
                    Text("Showing the beginning of this file. Edit opens at most 48 KB.")
                        .font(.allo(.caption2))
                        .foregroundStyle(Color(.secondaryLabel))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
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
                .accessibilityLabel(Text(verbatim: node.name))
                .accessibilityIdentifier("files.preview.image")
        case .other:
            otherView
        }
    }

    private var otherView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: node.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(.secondaryLabel))
                    .frame(width: 18)
                Text(verbatim: node.name)
                    .font(.allo(.subheadline, .medium))
                    .foregroundStyle(Color(.label))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let sizeText = node.sizeText {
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
                Text(verbatim: FilesWorkspaceModel.displayPath(source: node.source, components: node.relativePath.split(separator: "/").map(String.init)))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(Color(.secondaryLabel))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("No preview for this file type. Use Share to open it in another app.")
                .font(.allo(.caption2))
                .foregroundStyle(Color(.secondaryLabel))
                .fixedSize(horizontal: false, vertical: true)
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

    // MARK: Loading and actions

    private func load() async {
        errorText = nil
        state = .loading
        if node.isImage, let url = model.previewURL(for: node), let image = UIImage(contentsOfFile: url.path) {
            state = .image(image)
            return
        }
        if node.canEditText || node.isImage {
            do {
                let content = try await model.loadText(node, forEditing: false)
                state = .text(content.text, truncated: content.truncated)
            } catch {
                state = .other
                errorText = (error as? FilesOpError)?.message ?? error.localizedDescription
            }
            return
        }
        // Unknown file type: show it as text only when the bytes look like UTF-8 text.
        if let url = model.previewURL(for: node),
           let handle = try? FileHandle(forReadingFrom: url) {
            let sample = (try? handle.read(upToCount: 8192)) ?? Data()
            try? handle.close()
            if !sample.isEmpty, !sample.contains(0), String(data: sample, encoding: .utf8) != nil {
                do {
                    let content = try await model.loadText(node, forEditing: false)
                    state = .text(content.text, truncated: content.truncated)
                    return
                } catch {
                    // Fall through to the fact card.
                }
            }
        }
        state = .other
    }

    private func share() {
        do {
            let url = try model.exportURL(for: node)
            shareItem = FilesShareItem(url: url)
        } catch {
            errorText = (error as? FilesOpError)?.message ?? error.localizedDescription
        }
    }
}

/// A reusable text editor sheet: loads the file's text (up to the edit limit), edits it in a
/// monospaced TextEditor and saves it back to the source it came from. Errors stay in the sheet;
/// Save closes the sheet only after the source confirmed the write.
struct FilesEditorSheet: View {
    let node: FileNode
    var model: FilesWorkspaceModel

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var original = ""
    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var isSaving = false
    @State private var errorText: String?

    private var canSave: Bool {
        !isLoading && !loadFailed && !isSaving && text != original
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else if loadFailed {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Tint.red)
                        Text(verbatim: errorText ?? FilesOpError.unreadable(node.name).message)
                            .font(.allo(.footnote))
                            .foregroundStyle(Tint.redInk)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .accessibilityIdentifier("files.editor.failed")
                } else {
                    if let errorText {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Tint.red)
                            Text(verbatim: errorText)
                                .font(.allo(.caption))
                                .foregroundStyle(Tint.redInk)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tint.redSoft))
                        .accessibilityIdentifier("files.editor.error")
                    }
                    TextEditor(text: $text)
                        .font(.system(.caption, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color(.secondarySystemBackground))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
                        }
                        .accessibilityIdentifier("files.editor.text")
                    Text("At most 48 KB of text can be edited here.")
                        .font(.allo(.caption2))
                        .foregroundStyle(Color(.secondaryLabel))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(.systemBackground).ignoresSafeArea())
            .navigationTitle(Text(verbatim: node.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("files.editor.cancel")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { Task { await save() } }
                        .disabled(!canSave)
                        .accessibilityIdentifier("files.editor.save")
                }
            }
        }
        .task { await load() }
        .accessibilityIdentifier("files.editor")
    }

    private func load() async {
        isLoading = true
        loadFailed = false
        errorText = nil
        do {
            let content = try await model.loadText(node, forEditing: true)
            text = content.text
            original = content.text
        } catch {
            loadFailed = true
            errorText = (error as? FilesOpError)?.message ?? error.localizedDescription
        }
        isLoading = false
    }

    private func save() async {
        isSaving = true
        errorText = nil
        do {
            try await model.saveText(node, text: text)
            original = text
            isSaving = false
            dismiss()
        } catch {
            errorText = (error as? FilesOpError)?.message ?? error.localizedDescription
            isSaving = false
        }
    }
}

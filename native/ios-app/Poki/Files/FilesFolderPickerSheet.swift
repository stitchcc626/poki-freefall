//
//  FilesFolderPickerSheet.swift
//  Poki
//
//  Choose the destination folder for a move or a copy. It browses the same source as the node
//  being moved/copied (iPhone Documents or the sandbox workspace) and never offers the folder
//  itself or anything inside it when the node is a folder.
//

import SwiftUI

struct FilesFolderPickerSheet: View {
    enum Mode: Hashable {
        case move
        case copy
    }

    let node: FileNode
    let mode: Mode
    var model: FilesWorkspaceModel

    @Environment(\.dismiss) private var dismiss
    @State private var components: [String] = []
    @State private var directories: [FileNode] = []
    @State private var isLoading = false
    @State private var isWorking = false
    @State private var errorText: String?

    private var relativePath: String { components.joined(separator: "/") }

    private var displayPath: String {
        FilesWorkspaceModel.displayPath(source: node.source, components: components)
    }

    /// Moving or copying a folder into itself (or below itself) would recurse; the confirm button
    /// stays off there.
    private var destinationInvalid: Bool {
        guard node.isDirectory else { return false }
        return relativePath == node.relativePath || FilesPath.isDescendant(relativePath, of: node.relativePath)
    }

    private var title: String {
        mode == .move
            ? AppLocalization.text(LocalizedStringResource("Move"))
            : AppLocalization.text(LocalizedStringResource("Copy"))
    }

    private var confirmTitle: String {
        mode == .move
            ? AppLocalization.text(LocalizedStringResource("Move Here"))
            : AppLocalization.text(LocalizedStringResource("Copy Here"))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Text(verbatim: node.name)
                            .font(.allo(.subheadline, .semibold))
                            .foregroundStyle(Color(.label))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        if !components.isEmpty {
                            Button {
                                components.removeLast()
                                errorText = nil
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("Back")
                                        .font(.allo(.caption, .semibold))
                                }
                                .foregroundStyle(Tint.blueText)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Tint.blueSoft))
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("files.folderPicker.back")
                        }
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color(.secondaryLabel))
                        Text(verbatim: displayPath)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(Color(.secondaryLabel))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.systemGray6)))
                    .accessibilityIdentifier("files.folderPicker.path")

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
                        .accessibilityIdentifier("files.folderPicker.error")
                    }

                    if isLoading && directories.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if directories.isEmpty {
                        Text("No folders inside")
                            .font(.allo(.footnote))
                            .foregroundStyle(Color(.secondaryLabel))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 30)
                            .accessibilityIdentifier("files.folderPicker.empty")
                    } else {
                        folderList
                    }

                    Button {
                        Task { await confirm() }
                    } label: {
                        HStack(spacing: 6) {
                            if isWorking {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(verbatim: confirmTitle)
                                .font(.allo(.subheadline, .semibold))
                        }
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Tint.blue.opacity(canConfirm ? 1 : 0.4)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canConfirm)
                    .accessibilityIdentifier("files.folderPicker.confirm")

                    HStack(spacing: 5) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 10, weight: .semibold))
                        Text(verbatim: "\(title) · \(displayPath)")
                            .font(.allo(.caption2))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(Color(.secondaryLabel))
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .navigationTitle(Text(verbatim: title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("files.folderPicker.cancel")
                }
            }
        }
        .task(id: relativePath) { await load() }
        .accessibilityIdentifier("files.folderPicker")
    }

    private var canConfirm: Bool {
        !isLoading && !isWorking && !destinationInvalid
    }

    private var folderList: some View {
        VStack(spacing: 0) {
            ForEach(directories) { directory in
                Button {
                    components.append(directory.name)
                    errorText = nil
                } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Tint.blueText.opacity(0.12))
                            Image(systemName: "folder.fill")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Tint.blueText)
                        }
                        .frame(width: 34, height: 34)
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: directory.name)
                                .font(.allo(.subheadline, .medium))
                                .foregroundStyle(Color(.label))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(verbatim: directory.detail)
                                .font(.allo(.caption2))
                                .foregroundStyle(Color(.secondaryLabel))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(.tertiaryLabel))
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("files.folderPicker.row.\(directory.name)")
                if directory.id != directories.last?.id {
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
    }

    private func load() async {
        isLoading = true
        do {
            let nodes = try await model.listDirectories(source: node.source, relativePath: relativePath)
            directories = nodes.filter { directory in
                if node.isDirectory && (directory.relativePath == node.relativePath || FilesPath.isDescendant(directory.relativePath, of: node.relativePath)) {
                    return false
                }
                return true
            }
            errorText = nil
        } catch {
            directories = []
            errorText = (error as? FilesOpError)?.message ?? error.localizedDescription
        }
        isLoading = false
    }

    private func confirm() async {
        guard canConfirm else { return }
        isWorking = true
        errorText = nil
        let ok: Bool
        switch mode {
        case .move:
            ok = await model.move(node, toDirectory: relativePath)
        case .copy:
            ok = await model.copy(node, toDirectory: relativePath)
        }
        isWorking = false
        if ok {
            dismiss()
        } else if let message = model.errorMessage {
            errorText = message
        }
    }
}

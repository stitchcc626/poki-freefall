//
//  FilesRoom.swift
//  Poki
//
//  The Files room, v2: a two-source file manager for this conversation. The source switch at
//  the top picks this iPhone's Documents folder or the conversation's Linux sandbox workspace
//  (/var/poki/workspace). Both sources can browse folders, create folders and text files, import
//  files, rename, delete, move, copy, edit text, preview images, share/export, and copy a file to
//  the other source. A type filter (All / Documents / Images / Videos / Audio / Code / Archives /
//  Other) narrows the list; folders always stay visible so they remain navigable.
//
//  The room keeps its state in {@link FilesWorkspaceModel}; the pure path, category and sandbox
//  command rules live in Poki/Files. It draws no background of its own, so the host's shows
//  through, and leaves room at the bottom for the floating tab bar.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct FilesRoom: View {
    var sessionID: String

    @State private var model: FilesWorkspaceModel
    @State private var preview: FileNode?
    @State private var moveNode: FileNode?
    @State private var copyNode: FileNode?
    @State private var deleteNode: FileNode?
    @State private var renameNode: FileNode?
    @State private var renameText = ""
    @State private var newFolderShown = false
    @State private var newFileShown = false
    @State private var newName = ""
    @State private var showImporter = false
    @State private var shareItem: FilesShareItem?

    @MainActor
    init(sessionID: String) {
        self.sessionID = sessionID
        _model = State(initialValue: FilesWorkspaceModel(sessionID: sessionID))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                sourcePicker
                actionBar
                categoryBar
                pathBar
                if let errorMessage = model.errorMessage {
                    errorBanner(errorMessage)
                }
                if model.isLoading && model.entries.isEmpty {
                    loadingState
                } else if model.visibleEntries.isEmpty {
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
        .task(id: model.reloadKey) { await model.reload() }
        .refreshable { await model.reload() }
        .sheet(item: $preview) { node in
            FilesPreviewSheet(node: node, model: model)
        }
        .sheet(item: $moveNode) { node in
            FilesFolderPickerSheet(node: node, mode: .move, model: model)
        }
        .sheet(item: $copyNode) { node in
            FilesFolderPickerSheet(node: node, mode: .copy, model: model)
        }
        .sheet(item: $shareItem) { item in
            FilesShareSheet(items: [item.url]).ignoresSafeArea()
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { await model.importFiles(from: urls) }
            case .failure(let error):
                let nsError = error as NSError
                if !(nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError) {
                    model.present(error)
                }
            }
        }
        .alert("Rename", isPresented: renamePresented) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renameNode = nil }
            Button("Save") {
                if let node = renameNode {
                    Task { await model.rename(node, to: renameText) }
                }
                renameNode = nil
            }
        }
        .alert("New Folder", isPresented: $newFolderShown) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) { newName = "" }
            Button("Create") {
                let name = newName
                newName = ""
                Task { await model.createFolder(named: name) }
            }
        }
        .alert("New File", isPresented: $newFileShown) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) { newName = "" }
            Button("Create") {
                let name = newName
                newName = ""
                Task { await model.createTextFile(named: name) }
            }
        } message: {
            Text("A new empty text file is created in this folder. Tap it to edit.")
        }
        .alert("Delete", isPresented: deletePresented, presenting: deleteNode) { node in
            Button("Delete", role: .destructive) {
                Task { await model.delete(node) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { node in
            Text("“\(node.name)” will be removed. This can’t be undone.")
        }
        .accessibilityIdentifier("files.room")
    }

    // MARK: - Bindings and computed strings

    private var renamePresented: Binding<Bool> {
        Binding(
            get: { renameNode != nil },
            set: { if !$0 { renameNode = nil } }
        )
    }

    private var deletePresented: Binding<Bool> {
        Binding(
            get: { deleteNode != nil },
            set: { if !$0 { deleteNode = nil } }
        )
    }

    private var emptyTitle: String {
        if model.category != .all {
            return AppLocalization.text(LocalizedStringResource("No matching files"))
        }
        return model.source == .iphone
            ? AppLocalization.text(LocalizedStringResource("This folder is empty"))
            : AppLocalization.text(LocalizedStringResource("The workspace is empty"))
    }

    private var emptySubtitle: String {
        if model.category != .all {
            return AppLocalization.text(LocalizedStringResource("Try another file type, or add a file with Import."))
        }
        return model.source == .iphone
            ? AppLocalization.text(LocalizedStringResource("Files you create or import here live in this app’s Documents folder."))
            : AppLocalization.text(LocalizedStringResource("Files the model creates in /var/poki/workspace will appear here."))
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Files")
                    .font(Prominent.font(size: 22, relativeTo: .title2, .semibold))
                    .foregroundStyle(Color(.label))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if model.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityIdentifier("files.loading")
                }
            }
            Text("Browse, edit and move files on this iPhone and in the sandbox workspace")
                .font(.allo(.footnote))
                .foregroundStyle(Color(.secondaryLabel))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Source switch

    private var sourcePicker: some View {
        HStack(spacing: 4) {
            ForEach(FileSource.allCases) { source in
                let selected = model.source == source
                Button {
                    model.select(source: source)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: source.symbol)
                            .font(.system(size: 11, weight: .semibold))
                        Text(verbatim: source.title)
                            .font(.allo(.caption, .semibold))
                    }
                    .foregroundStyle(selected ? Color.white : Color(.label))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if selected {
                            Capsule().fill(Tint.blue)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("files.source.\(source.rawValue)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Color(.tertiarySystemFill)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("files.source")
    }

    // MARK: - Actions

    private var actionBar: some View {
        HStack(spacing: 8) {
            actionButton(title: "New Folder", symbol: "folder.badge.plus", id: "files.newFolder") {
                newName = ""
                newFolderShown = true
            }
            actionButton(title: "New File", symbol: "doc.badge.plus", id: "files.newFile") {
                newName = ""
                newFileShown = true
            }
            actionButton(title: "Import", symbol: "square.and.arrow.down", id: "files.import") {
                showImporter = true
            }
            Spacer(minLength: 0)
        }
    }

    private func actionButton(title: LocalizedStringKey, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.allo(.caption, .semibold))
            }
            .foregroundStyle(Tint.blueText)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Tint.blueSoft))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    // MARK: - Category filter

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(FileCategory.allCases) { category in
                    let selected = model.category == category
                    Button {
                        model.select(category: category)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: category.symbol)
                                .font(.system(size: 10, weight: .semibold))
                            Text(verbatim: category.title)
                                .font(.allo(.caption2, .semibold))
                        }
                        .foregroundStyle(selected ? Color.white : Color(.secondaryLabel))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(selected ? Tint.blue : Color(.tertiarySystemFill)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("files.category.\(category.rawValue)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 1)
        }
        .accessibilityIdentifier("files.categories")
    }

    // MARK: - Path and back

    private var pathBar: some View {
        HStack(spacing: 8) {
            if !model.currentComponents.isEmpty {
                Button {
                    model.goUp()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Back")
                            .font(.allo(.caption, .semibold))
                    }
                    .foregroundStyle(Tint.blueText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Tint.blueSoft))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("files.back")
            }
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(.secondaryLabel))
                Text(verbatim: model.displayPath)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(Color(.secondaryLabel))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.systemGray6)))
            .accessibilityIdentifier("files.path")
        }
    }

    // MARK: - Error banner

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Tint.red)
            Text(verbatim: message)
                .font(.allo(.caption))
                .foregroundStyle(Tint.redInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                model.clearError()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Tint.redInk)
                    .padding(4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Dismiss"))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tint.redSoft))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Tint.red.opacity(0.35), lineWidth: 0.5)
        }
        .accessibilityIdentifier("files.error")
    }

    // MARK: - List

    private var loadingState: some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .padding(.top, 44)
            .padding(.bottom, 44)
            .accessibilityIdentifier("files.loading")
    }

    private var fileList: some View {
        VStack(spacing: 0) {
            ForEach(model.visibleEntries) { file in
                row(file)
                if file.id != model.visibleEntries.last?.id {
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

    private func row(_ file: FileNode) -> some View {
        HStack(spacing: 2) {
            Button {
                if file.isDirectory {
                    model.enter(file)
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
                .padding(.leading, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("files.row.\(file.name)")

            Menu {
                rowMenu(file)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(.secondaryLabel))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("More actions"))
            .accessibilityIdentifier("files.menu.\(file.name)")
            .padding(.trailing, 4)
        }
    }

    @ViewBuilder private func rowMenu(_ file: FileNode) -> some View {
        if file.canEditText {
            Button {
                preview = file
            } label: {
                Label("Edit", systemImage: "pencil")
            }
        }
        Button {
            share(file)
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        Button {
            renameNode = file
            renameText = file.name
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        Button {
            copyNode = file
        } label: {
            Label("Copy…", systemImage: "doc.on.doc")
        }
        Button {
            moveNode = file
        } label: {
            Label("Move…", systemImage: "folder")
        }
        Button {
            Task { await model.copyToOtherSource(file) }
        } label: {
            if file.source == .iphone {
                Label("Copy to Sandbox", systemImage: "terminal")
            } else {
                Label("Copy to iPhone", systemImage: "iphone")
            }
        }
        Divider()
        Button(role: .destructive) {
            deleteNode = file
        } label: {
            Label("Delete", systemImage: "trash")
        }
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
            Text(verbatim: emptyTitle)
                .font(.allo(.subheadline, .semibold))
                .foregroundStyle(Color(.label))
                .multilineTextAlignment(.center)
            Text(verbatim: emptySubtitle)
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

    // MARK: - Sharing

    private func share(_ file: FileNode) {
        do {
            let url = try model.exportURL(for: file)
            shareItem = FilesShareItem(url: url)
        } catch {
            model.present(error)
        }
    }
}

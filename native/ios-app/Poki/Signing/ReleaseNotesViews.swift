import SwiftUI

/// One release note bundled into the app at build time (docs/releases/app-*.md → ReleaseNotes.json).
struct BundledReleaseNote: Hashable {
    let tag: String
    let version: String
    let build: String
    let notes: String
}

/// The release notes carried inside the app, so the installed version's notes and the version
/// history stay readable without a network connection.
enum ReleaseNotesCatalog {
    static let all: [BundledReleaseNote] = load()

    private struct Document: Decodable {
        let releases: [Row]
        struct Row: Decodable { let tag: String; let version: String; let build: String; let notes: String }
    }

    private static func load() -> [BundledReleaseNote] {
        guard let url = Bundle.main.url(forResource: "ReleaseNotes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let doc = try? JSONDecoder().decode(Document.self, from: data) else { return [] }
        return doc.releases.map { BundledReleaseNote(tag: $0.tag, version: $0.version, build: $0.build, notes: $0.notes) }
    }

    static func note(version: String, build: String) -> String? {
        all.first { $0.version == version && $0.build == build && !$0.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }?.notes
    }

    static func note(tag: String) -> String? {
        all.first { $0.tag == tag && !$0.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }?.notes
    }
}

/// One version in the history list: from the network release list, the bundled notes, or both.
struct VersionNote: Identifiable, Hashable {
    let tag: String
    let version: String
    let build: String
    let notes: String
    let publishedAt: String?
    var id: String { tag }
    var title: String { build.isEmpty ? version : "\(version) (\(build))" }
}

/// Merges the network release list (GitHub primary, Gitee fallback) with the bundled notes:
/// remote entries win, bundled notes fill gaps, and bundled versions missing from the network
/// list (offline) remain selectable. Newest version and build first.
enum VersionHistory {
    static func merged(remote: [SelfSigner.Release]) -> [VersionNote] {
        var rows: [VersionNote] = remote.map {
            VersionNote(tag: $0.tag, version: $0.version, build: $0.build, notes: $0.notes ?? "", publishedAt: $0.published_at)
        }
        for bundled in ReleaseNotesCatalog.all {
            if let index = rows.firstIndex(where: { $0.tag == bundled.tag }) {
                if rows[index].notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !bundled.notes.isEmpty {
                    let old = rows[index]
                    rows[index] = VersionNote(tag: old.tag, version: old.version, build: old.build, notes: bundled.notes, publishedAt: old.publishedAt)
                }
            } else {
                rows.append(VersionNote(tag: bundled.tag, version: bundled.version, build: bundled.build, notes: bundled.notes, publishedAt: nil))
            }
        }
        return rows.sorted { a, b in
            let byVersion = a.version.compare(b.version, options: .numeric)
            if byVersion != .orderedSame { return byVersion == .orderedDescending }
            return (Int(a.build) ?? 0) > (Int(b.build) ?? 0)
        }
    }
}

/// The notes of the version installed on this phone (bundled first, then the network list).
struct CurrentVersionNotesPage: View {
    @Environment(AppModel.self) private var model
    private var signer: SelfSigner { model.signer }

    private var notes: String {
        if let bundled = ReleaseNotesCatalog.note(version: signer.installedVersion, build: signer.installedBuild) { return bundled }
        return signer.release(version: signer.installedVersion, build: signer.installedBuild)?.notes ?? ""
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Installed Version", value: "\(signer.installedVersion) (\(signer.installedBuild))")
                NavigationLink { ReleaseHistoryPage() } label: {
                    SettingsRow(title: "Version History & Rollback", symbol: "clock.arrow.circlepath")
                }
            }
            Section {
                if notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("No release notes for this version.")
                        .foregroundStyle(Color(.secondaryLabel))
                } else {
                    Text(verbatim: notes)
                        .font(.allo(.body))
                        .textSelection(.enabled)
                }
            } header: {
                Text("Release Notes")
            }
        }
        .navigationTitle(AppLocalization.text("Current Version Notes"))
        .navigationBarTitleDisplayMode(.inline)
        .settingsPage()
        .task { if signer.releases.isEmpty { await signer.loadReleases() } }
    }
}

/// Settings › Signing & Updates › Version History & Rollback: every released version with its
/// notes, and a page per version where a rollback (or update) can be started.
struct ReleaseHistoryPage: View {
    @Environment(AppModel.self) private var model
    private var signer: SelfSigner { model.signer }

    private var rows: [VersionNote] { VersionHistory.merged(remote: signer.releases) }

    var body: some View {
        List {
            if signer.loadingReleases, signer.releases.isEmpty {
                HStack { ProgressView(); Text("Loading…") }.frame(maxWidth: .infinity)
            }
            if let error = signer.releasesError, signer.releases.isEmpty {
                Section {
                    Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }
                        .foregroundStyle(Tint.red)
                    Button("Try Again") { Task { await signer.loadReleases() } }
                }
            }
            if !rows.isEmpty {
                Section {
                    ForEach(rows) { note in
                        NavigationLink {
                            ReleaseDetailPage(note: note)
                        } label: {
                            row(note)
                        }
                    }
                } header: {
                    Text("Released Versions")
                } footer: {
                    Text("Poki reads the version list from GitHub first and falls back to Gitee. Versions bundled with this app stay readable while offline.")
                }
            }
        }
        .navigationTitle(AppLocalization.text("Version History & Rollback"))
        .navigationBarTitleDisplayMode(.inline)
        .settingsPage()
        .task { await signer.loadReleases() }
        .refreshable { await signer.loadReleases() }
    }

    private func row(_ note: VersionNote) -> some View {
        let current = note.version == signer.installedVersion && note.build == signer.installedBuild
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(verbatim: note.title).font(.allo(.body))
                if current {
                    Text("Installed")
                        .font(.allo(.caption2))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color(.secondarySystemFill), in: Capsule())
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
            if let date = note.publishedAt, !date.isEmpty {
                Text(verbatim: String(date.prefix(10)))
                    .font(.allo(.footnote))
                    .foregroundStyle(Color(.secondaryLabel))
            }
        }
    }
}

/// One version's release notes, with a Roll Back / Update button that downloads that version's
/// unsigned IPA, checks it against SHA256SUMS, and hands it to 全能签 through the share sheet.
struct ReleaseDetailPage: View {
    @Environment(AppModel.self) private var model
    let note: VersionNote
    @State private var confirming = false
    @State private var sourcePick = "auto"

    private var signer: SelfSigner { model.signer }
    private var isCurrent: Bool { note.version == signer.installedVersion && note.build == signer.installedBuild }
    private var isNewer: Bool { signer.isNewer(version: note.version, build: note.build) }
    private var downloadingThis: Bool { signer.releaseDownloadTag == note.tag }

    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: note.title)
                if let date = note.publishedAt, !date.isEmpty {
                    LabeledContent("Published") { Text(verbatim: String(date.prefix(10))) }
                }
                if isCurrent {
                    Label("You are using this version.", systemImage: "checkmark.seal")
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
            Section {
                if note.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("No release notes for this version.")
                        .foregroundStyle(Color(.secondaryLabel))
                } else {
                    Text(verbatim: note.notes)
                        .font(.allo(.body))
                        .textSelection(.enabled)
                }
            } header: {
                Text("Release Notes")
            }
            if !isCurrent {
                Section {
                    Picker("Download Source", selection: $sourcePick) {
                        Text("Automatic (GitHub first, then Gitee)").tag("auto")
                        Text(verbatim: "GitHub").tag("github")
                        Text(verbatim: "Gitee").tag("gitee")
                    }
                    .pickerStyle(.segmented)
                    .disabled(signer.working != nil)
                    if let used = signer.releaseDownloadSource, !downloadingThis {
                        LabeledContent("Last Download Source") {
                            Text(verbatim: used.lowercased() == "gitee" ? "Gitee" : "GitHub")
                        }
                    }
                } header: {
                    Text("Download Source")
                } footer: {
                    Text("Automatic uses GitHub first and falls back to Gitee when GitHub cannot be read. A manual choice applies to this download only.")
                }
                if downloadingThis {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            if let fraction = signer.fraction {
                                ProgressView(value: min(max(fraction, 0), 1))
                                HStack(spacing: 6) {
                                    Text("Downloaded")
                                    Text(verbatim: signer.working ?? "")
                                        .accessibilityLabel(Text("Downloaded \(signer.working ?? "")"))
                                    Spacer()
                                    Text(verbatim: String(format: "%.0f%%", fraction * 100))
                                }
                                .font(.allo(.footnote))
                                .monospacedDigit()
                                .foregroundStyle(Color(.secondaryLabel))
                            } else {
                                ProgressView()
                            }
                        }
                        Button(role: .destructive) { signer.cancelReleaseDownload() } label: {
                            SettingsLabel(signer.cancellingReleaseDownload ? "Cancelling…" : "Cancel Download", systemImage: "xmark.circle")
                        }
                        .disabled(signer.cancellingReleaseDownload)
                    } header: {
                        Text("Download Progress")
                    }
                }
                Section {
                    Button { confirming = true } label: {
                        SettingsLabel(isNewer ? "Update to This Version" : "Roll Back to This Version",
                                      systemImage: isNewer ? "arrow.down.circle" : "arrow.uturn.backward.circle")
                    }
                    .disabled(signer.working != nil)
                } footer: {
                    Text("Poki downloads this version’s unsigned IPA from the chosen source (automatic: GitHub first, Gitee when GitHub is unavailable) and checks it against SHA256SUMS. The system share sheet then opens: choose 全能签 there to sign and install it. You can cancel at any time; the next try resumes where it stopped.")
                }
            }
            SignerActivityRows(signer: signer, offersSignIn: false)
        }
        .navigationTitle(note.title)
        .navigationBarTitleDisplayMode(.inline)
        .settingsPage()
        .confirmationDialog(isNewer ? "Update to This Version?" : "Roll Back to This Version?",
                            isPresented: $confirming, titleVisibility: .visible) {
            Button(LocalizedStringKey(isNewer ? "Update" : "Roll Back")) { start() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Poki will download and verify the unsigned IPA for this version, then open the share sheet. Nothing is installed automatically.")
        }
    }

    private func start() {
        let release = SelfSigner.Release(tag: note.tag, version: note.version, build: note.build,
                                         source: nil, source_notice: nil,
                                         published_at: note.publishedAt, notes: note.notes)
        let source = sourcePick
        Task {
            if let url = await signer.fetchReleaseForExternalSigning(release, source: source) {
                _ = UpdateShareSheet.present(url)
            }
        }
    }
}

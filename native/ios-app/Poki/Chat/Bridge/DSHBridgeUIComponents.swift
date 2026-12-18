import SwiftUI
import UIKit

/// Formatting helpers shared by the DSH bridge screens.
enum DSHTimeText {
    /// Today: HH:mm; yesterday: "Yesterday HH:mm"; earlier: month/day + time.
    static func short(_ date: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(.dateTime.hour().minute().locale(AppLocalization.locale))
        if calendar.isDateInToday(date) { return time }
        if calendar.isDateInYesterday(date) {
            return AppLocalization.text(LocalizedStringResource("Yesterday")) + " " + time
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(AppLocalization.locale))
    }

    static func clock(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(AppLocalization.locale))
    }
}

/// Connection state as a colour + text + icon pill (never colour alone).
struct DSHStatusPill: View {
    let status: DSHBridge.ConnectionStatus

    var body: some View {
        HStack(spacing: 6) {
            switch status {
            case .online:
                Circle().fill(Tint.green).frame(width: 8, height: 8)
                Text(verbatim: AppLocalization.text(LocalizedStringResource("DSH online")))
            case .connecting:
                ProgressView().controlSize(.mini)
                Text(verbatim: AppLocalization.text(LocalizedStringResource("Connecting to DSH…")))
            case .offline:
                Image(systemName: "wifi.slash").font(.system(size: 11, weight: .semibold))
                Text(verbatim: AppLocalization.text(LocalizedStringResource("DSH offline")))
            }
        }
        .font(.allo(.caption, .semibold))
        .foregroundStyle(ink)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(background, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: label))
    }

    private var label: String {
        switch status {
        case .online: return AppLocalization.text(LocalizedStringResource("DSH online"))
        case .connecting: return AppLocalization.text(LocalizedStringResource("Connecting to DSH…"))
        case .offline: return AppLocalization.text(LocalizedStringResource("DSH offline"))
        }
    }

    private var ink: Color {
        switch status {
        case .online: return Tint.greenInk
        case .connecting: return Tint.amberInk
        case .offline: return Tint.redInk
        }
    }

    private var background: Color {
        switch status {
        case .online: return Tint.greenSoft
        case .connecting: return Tint.amberSoft
        case .offline: return Tint.redSoft
        }
    }
}

/// Amber chip shown while the selected DSH session is running a task.
struct DSHRunningChip: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "play.fill").font(.system(size: 9, weight: .bold))
            Text(verbatim: AppLocalization.text(LocalizedStringResource("Running")))
        }
        .font(.allo(.caption, .semibold))
        .foregroundStyle(Tint.amberInk)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Tint.amberSoft, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("DSH is running"))))
    }
}

// MARK: - Lightweight Markdown

struct DSHMarkdownBlock: Identifiable {
    enum Kind {
        case text(String)
        case code(language: String, body: String)
    }
    let id: Int
    let kind: Kind
}

/// Parses DSH message Markdown and keeps what it has already parsed: the view body runs on
/// every keystroke and every 1.7 s poll, so re-parsing every visible message there is wasted
/// work. Both caches are bounded and evict their oldest batch, like the chat answer caches.
@MainActor
enum DSHMarkdownParser {
    private static let cacheLimit = 200
    private static var blockCache: [String: [DSHMarkdownBlock]] = [:]
    private static var blockOrder: [String] = []
    private static var inlineCache: [String: AttributedString] = [:]
    private static var inlineOrder: [String] = []

    /// Split fenced code blocks (``` or ~~~) out of the raw text; everything else stays text.
    static func parse(_ raw: String) -> [DSHMarkdownBlock] {
        if let cached = blockCache[raw] { return cached }
        let blocks = split(raw)
        if blockCache.count >= cacheLimit {
            let drop = min(50, blockOrder.count)
            for key in blockOrder.prefix(drop) { blockCache.removeValue(forKey: key) }
            blockOrder.removeFirst(drop)
        }
        blockCache[raw] = blocks
        blockOrder.append(raw)
        return blocks
    }

    private static func split(_ raw: String) -> [DSHMarkdownBlock] {
        let lines = raw.components(separatedBy: "\n")
        var blocks: [DSHMarkdownBlock] = []
        var text: [String] = []
        var code: [String] = []
        var language = ""
        var fence: (marker: Character, count: Int)?

        func flushText() {
            let joined = text.joined(separator: "\n")
            if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append(DSHMarkdownBlock(id: blocks.count, kind: .text(joined)))
            }
            text = []
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                // Only the same fence character, at least as long, alone on its line, closes it.
                if let marker = fenceMarker(trimmed), marker.marker == open.marker,
                   marker.count >= open.count, trimmed.count == marker.count {
                    blocks.append(DSHMarkdownBlock(id: blocks.count, kind: .code(language: language, body: code.joined(separator: "\n"))))
                    code = []
                    language = ""
                    fence = nil
                } else {
                    code.append(line)
                }
                continue
            }
            if let marker = fenceMarker(trimmed) {
                flushText()
                fence = marker
                language = String(trimmed.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            } else {
                text.append(line)
            }
        }
        if fence != nil {
            blocks.append(DSHMarkdownBlock(id: blocks.count, kind: .code(language: language, body: code.joined(separator: "\n"))))
        } else {
            flushText()
        }
        if blocks.isEmpty {
            blocks.append(DSHMarkdownBlock(id: 0, kind: .text(raw)))
        }
        return blocks
    }

    /// A run of at least three backticks or tildes.
    private static func fenceMarker(_ trimmed: String) -> (marker: Character, count: Int)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let count = trimmed.prefix { $0 == first }.count
        guard count >= 3 else { return nil }
        return (first, count)
    }

    /// Inline Markdown (bold, italic, inline code, links) while preserving plain line breaks.
    static func inline(_ raw: String, isUser: Bool) -> AttributedString {
        let key = (isUser ? "user|" : "dsh|") + raw
        if let cached = inlineCache[key] { return cached }
        var string = (try? AttributedString(markdown: raw, options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(raw)
        string.font = .allo(.callout)
        string.foregroundColor = Color(.label)
        for run in string.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                string[run.range].font = .system(.callout, design: .monospaced)
                string[run.range].foregroundColor = Color(.label)
            } else if run.link != nil {
                string[run.range].foregroundColor = isUser ? Color(.label) : Tint.blueText
            }
        }
        if inlineCache.count >= cacheLimit {
            let drop = min(50, inlineOrder.count)
            for key in inlineOrder.prefix(drop) { inlineCache.removeValue(forKey: key) }
            inlineOrder.removeFirst(drop)
        }
        inlineCache[key] = string
        inlineOrder.append(key)
        return string
    }
}

struct DSHCodeBlockView: View {
    let language: String
    let code: String
    let isUser: Bool
    let onCopy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if !language.isEmpty {
                    Text(verbatim: language)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Color(.secondaryLabel))
                }
                Spacer(minLength: 4)
                Button {
                    onCopy(code)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc").font(.system(size: 11, weight: .semibold))
                        Text(verbatim: AppLocalization.text(LocalizedStringResource("Copy code")))
                            .font(.allo(.caption, .semibold))
                    }
                    .foregroundStyle(isUser ? Color(.label) : Tint.blueText)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Copy code"))))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Color(.label))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isUser ? Color(.label).opacity(0.08) : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Renders a DSH message: fenced code blocks get a monospaced surface,
/// the rest is inline Markdown with working bold/italic/code/links.
/// Equatable on its content, so a refresh that brings the same text does not re-parse it.
struct DSHMarkdownView: View, Equatable {
    let text: String
    let isUser: Bool
    var onCopy: (String) -> Void = { _ in }

    static func == (lhs: DSHMarkdownView, rhs: DSHMarkdownView) -> Bool {
        lhs.text == rhs.text && lhs.isUser == rhs.isUser
    }

    var body: some View {
        let blocks = DSHMarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                switch block.kind {
                case .text(let value):
                    Text(DSHMarkdownParser.inline(value, isUser: isUser))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                case .code(let language, let body):
                    DSHCodeBlockView(language: language, code: body, isUser: isUser, onCopy: onCopy)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Session picker

/// Searchable DSH session picker: running sessions first, then recent ones.
struct DSHSessionPickerSheet: View {
    let onSelect: (String) -> Void
    let onNew: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var bridge = DSHBridge.shared
    @State private var query = ""
    @State private var refreshing = false

    private var sorted: [DSHBridge.DSHSessionInfo] {
        bridge.dshSessions.sorted { a, b in
            if a.running != b.running { return a.running && !b.running }
            return (a.updatedAt ?? .distantPast) > (b.updatedAt ?? .distantPast)
        }
    }

    private var filtered: [DSHBridge.DSHSessionInfo] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sorted }
        return sorted.filter {
            $0.title.lowercased().contains(q) || $0.id.lowercased().contains(q) || ($0.cwd ?? "").lowercased().contains(q)
        }
    }

    private var running: [DSHBridge.DSHSessionInfo] { filtered.filter { $0.running } }
    private var recent: [DSHBridge.DSHSessionInfo] { filtered.filter { !$0.running } }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if filtered.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: query.isEmpty ? "tray" : "magnifyingglass")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(Color(.secondaryLabel))
                            Text(verbatim: AppLocalization.text(LocalizedStringResource(query.isEmpty ? "No DSH sessions yet." : "No matching sessions")))
                                .font(.allo(.subheadline, .semibold))
                                .foregroundStyle(Color(.label))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    }
                    if !running.isEmpty {
                        sectionHeader(AppLocalization.text(LocalizedStringResource("Running")))
                        ForEach(running) { session in row(session) }
                    }
                    if !recent.isEmpty {
                        sectionHeader(AppLocalization.text(LocalizedStringResource("Recent")))
                        ForEach(recent) { session in row(session) }
                    }
                    footer
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(AppLocalization.text(LocalizedStringResource("DSH sessions")))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(verbatim: AppLocalization.text(LocalizedStringResource("Search sessions"))))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        Text(verbatim: AppLocalization.text(LocalizedStringResource("Close")))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onNew()
                        dismiss()
                    } label: {
                        Text(verbatim: AppLocalization.text(LocalizedStringResource("New DSH session")))
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(verbatim: title)
            .font(.allo(.caption, .semibold))
            .foregroundStyle(Color(.secondaryLabel))
            .padding(.horizontal, 4)
            .padding(.top, 6)
    }

    private func row(_ session: DSHBridge.DSHSessionInfo) -> some View {
        let selected = session.id == bridge.selectedSessionId
        return Button {
            onSelect(session.id)
            dismiss()
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: session.running ? "play.circle.fill" : (selected ? "checkmark.circle.fill" : "bubble.left"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(session.running ? Tint.amberInk : (selected ? Tint.blueText : Color(.secondaryLabel)))
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: session.title.isEmpty ? session.id : session.title)
                        .font(.allo(.subheadline, .semibold))
                        .foregroundStyle(Color(.label))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    let sub = subtitle(session)
                    if !sub.isEmpty {
                        Text(verbatim: sub)
                            .font(.allo(.caption))
                            .foregroundStyle(Color(.secondaryLabel))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 6)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Tint.blueText)
                        .padding(.top, 6)
                }
            }
            .padding(12)
            .background(selected ? Tint.blueSoft : Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(selected ? Tint.blueLine : Color(.separator).opacity(0.25), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
    }

    private func subtitle(_ session: DSHBridge.DSHSessionInfo) -> String {
        var parts: [String] = []
        if session.running { parts.append(AppLocalization.text(LocalizedStringResource("Running"))) }
        if let updated = session.updatedAt {
            parts.append(String(format: AppLocalization.text(LocalizedStringResource("Updated %@")), DSHTimeText.short(updated)))
        }
        if let cwd = session.cwd, !cwd.isEmpty {
            let last = URL(fileURLWithPath: cwd).lastPathComponent
            if !last.isEmpty { parts.append(last) }
        }
        return parts.joined(separator: " · ")
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                Task {
                    refreshing = true
                    await bridge.refreshSessions()
                    refreshing = false
                }
            } label: {
                HStack(spacing: 6) {
                    if refreshing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                    }
                    Text(verbatim: AppLocalization.text(LocalizedStringResource("Refresh DSH sessions")))
                        .font(.allo(.caption, .semibold))
                }
                .foregroundStyle(Tint.blueText)
                .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .disabled(!bridge.dshOnline || refreshing)
            .opacity(bridge.dshOnline ? 1 : 0.5)
            Spacer(minLength: 4)
            if bridge.dshSessions.count >= 200 {
                Text(verbatim: AppLocalization.text(LocalizedStringResource("Showing up to 200 sessions")))
                    .font(.allo(.caption))
                    .foregroundStyle(Color(.secondaryLabel))
            }
        }
        .padding(.top, 6)
    }
}

/// Inline warning bar shown above the composer/over the message list (one at a time).
struct DSHNoticeBar: View {
    let text: String
    let actionTitle: String?
    let actionDisabled: Bool
    let actionID: String?
    let action: (() -> Void)?
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Tint.amberInk)
            Text(verbatim: text)
                .font(.allo(.footnote))
                .foregroundStyle(Color(.label))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(verbatim: actionTitle)
                        .font(.allo(.footnote, .semibold))
                        .foregroundStyle(Tint.blueText)
                        .padding(.vertical, 8).padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(actionDisabled)
                .opacity(actionDisabled ? 0.45 : 1)
                .accessibilityIdentifier(optional: actionID)
            }
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(.secondaryLabel))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Dismiss"))))
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Tint.amberSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Tint.amberLine, lineWidth: 0.5)
        }
    }
}

/// One row of the DSH transcript: a message or a consecutive run of tool calls.
enum DSHDisplayItem: Identifiable {
    case message(DSHBridge.DSHMessage)
    case toolGroup(id: String, messages: [DSHBridge.DSHMessage])

    var id: String {
        switch self {
        case .message(let message): return "message-" + message.id
        case .toolGroup(let id, _): return "tools-" + id
        }
    }
}

/// Applies an accessibility identifier only when one is given (avoids empty identifiers).
struct OptionalAccessibilityID: ViewModifier {
    let identifier: String?
    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

extension View {
    func accessibilityIdentifier(optional identifier: String?) -> some View {
        modifier(OptionalAccessibilityID(identifier: identifier))
    }
}

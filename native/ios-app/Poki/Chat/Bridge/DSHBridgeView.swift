import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The DSH Bridge workspace. Embedded in the fourth shell tab it is the chat itself: a compact
/// session header, the selected DSH session's messages, and a composer that sends to DSH. Settings
/// (connection, pairing fields and the phone's own sessions) live in a sheet so the chat stays the
/// main surface. The same page can be shown as a sheet with embedded == false.
struct DSHBridgeView: View {
    var embedded: Bool = false
    @Environment(ChatModel.self) private var chat
    @Environment(\.dismiss) private var dismiss
    @State private var bridge = DSHBridge.shared
    /// Kept by the scene, not by the view: switching shell tabs removes this view from the tree.
    @SceneStorage("dsh.composer.draft") private var draft = ""
    @State private var sending = false
    @State private var pendingMessage: PendingDSHMessage?
    @State private var sendError: String?
    @State private var showSettings = false
    @State private var isCreating = false
    @State private var autoConnectTried = false
    @State private var pendingFiles: [DSHBridge.DSHAttachment] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false
    @State private var attachmentError: String?
    @State private var readingAttachments = false
    @State private var expandedToolGroups: Set<String> = []
    @State private var showSessionPicker = false
    @State private var isNearBottom = true
    @State private var newBelowCount = 0
    @State private var copiedToast = false
    @State private var copiedToastTask: Task<Void, Never>?
    @State private var lastSyncedAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var inputFocused: Bool

    private let maxFileBytes = 5 * 1024 * 1024
    private let maxTotalFileBytes = 7 * 1024 * 1024
    private let maxFileCount = 6

    var body: some View {
        Group {
            if embedded {
                workspace
            } else {
                NavigationStack {
                    workspace
                        .navigationTitle("DSH Bridge")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Close") { dismiss() }
                            }
                        }
                }
            }
        }
    }

    // MARK: Workspace

    private var workspace: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.45)
            ZStack(alignment: .bottom) {
                messages
                noticeOverlay
            }
            composer
        }
        .background(Color(.systemGroupedBackground))
        .overlay(alignment: .bottom) { copyToastView }
        .sheet(isPresented: $showSessionPicker) {
            DSHSessionPickerSheet(
                onSelect: { id in
                    pendingMessage = nil
                    sendError = nil
                    bridge.selectSession(id)
                },
                onNew: { createNewSession() }
            )
        }
        .sheet(isPresented: $showSettings) {
            DSHBridgeSettingsSheet()
                .environment(chat)
                .presentationDetents([.large])
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItems, maxSelectionCount: 4, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            photoItems = []
            Task { await loadPhotos(items) }
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): for url in urls { loadFile(url) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    attachmentError = error.localizedDescription
                }
            }
        }
        .task {
            bridge.bind(chat: chat)
            if !autoConnectTried, bridge.status == .offline,
               !bridge.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !bridge.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                autoConnectTried = true
                bridge.connect(chat: chat)
            }
            if bridge.dshOnline {
                await bridge.refreshSessions()
                await ensureSelectionIfNeeded()
            }
        }
        .task(id: bridge.selectedSessionId ?? "") {
            await runSessionLoop()
        }
        .onChange(of: bridge.selectedSessionId) { _, _ in
            // A send may itself select a session just before posting; keep its optimistic bubble.
            guard !sending else { return }
            pendingMessage = nil
            sendError = nil
        }
        .onChange(of: bridge.dshOnline) { _, online in
            guard online else { return }
            Task {
                await bridge.refreshSessions()
                await ensureSelectionIfNeeded()
            }
        }
        .onChange(of: bridge.selectedSessionDetail) { _, detail in
            if detail?.id == bridge.selectedSessionId {
                lastSyncedAt = Date()
            }
        }
        .onDisappear {
            copiedToastTask?.cancel()
        }
    }

    // MARK: Header

    private var sortedSessions: [DSHBridge.DSHSessionInfo] {
        bridge.dshSessions.sorted { a, b in
            if a.running != b.running { return a.running && !b.running }
            return (a.updatedAt ?? .distantPast) > (b.updatedAt ?? .distantPast)
        }
    }


    private var connectionLabel: String {
        switch bridge.status {
        case .online: return AppLocalization.text(LocalizedStringResource("DSH online"))
        case .connecting: return AppLocalization.text(LocalizedStringResource("Connecting to DSH…"))
        case .offline: return AppLocalization.text(LocalizedStringResource("DSH offline"))
        }
    }

    private var currentSessionTitle: String {
        if let id = bridge.selectedSessionId {
            if let info = bridge.dshSessions.first(where: { $0.id == id }) {
                return info.title.isEmpty ? info.id : info.title
            }
            if let detail = bridge.selectedSessionDetail, detail.id == id {
                return detail.title.isEmpty ? detail.id : detail.title
            }
            return id
        }
        return AppLocalization.text(LocalizedStringResource("Choose a DSH session"))
    }

    private var syncSummary: String {
        let count = conversationMessages.count
        if let lastSyncedAt {
            return String(format: AppLocalization.text(LocalizedStringResource("%lld messages · %@ synced")), count, DSHTimeText.clock(lastSyncedAt))
        }
        return String(format: AppLocalization.text(LocalizedStringResource("%lld messages")), count)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                DSHStatusPill(status: bridge.status)
                if selectedIsRunning { DSHRunningChip() }
                Spacer(minLength: 6)
                Button {
                    showSettings = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .semibold))
                        Text(verbatim: AppLocalization.text(LocalizedStringResource("Settings")))
                            .font(.allo(.caption, .semibold))
                    }
                    .foregroundStyle(Tint.blueText)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Connection Settings"))))
                .accessibilityIdentifier("dsh.bridge.settings")
            }
            .overlay(alignment: .center) {
                if !dynamicTypeSize.isAccessibilitySize, !selectedIsRunning, bridge.status == .online, bridge.selectedSessionId != nil {
                    Text(verbatim: syncSummary)
                        .font(.allo(.caption))
                        .foregroundStyle(Color(.secondaryLabel))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: AppLocalization.text(LocalizedStringResource("DSH session")))
                        .font(.allo(.caption, .semibold))
                        .foregroundStyle(Color(.secondaryLabel))
                    Text(verbatim: currentSessionTitle)
                        .font(.allo(.headline, .semibold))
                        .foregroundStyle(bridge.selectedSessionId == nil ? Color(.secondaryLabel) : Color(.label))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button {
                    showSessionPicker = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "rectangle.stack").font(.system(size: 12, weight: .semibold))
                        Text(verbatim: AppLocalization.text(LocalizedStringResource("Switch")))
                            .font(.allo(.caption, .semibold))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(Color(.label))
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Color(.secondarySystemFill), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(sending || bridge.isSending)
                .opacity(sending || bridge.isSending ? 0.4 : 1)
                .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Switch DSH session"))))
                .accessibilityIdentifier("dsh.sessions.menu")
                Button {
                    createNewSession()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(.label))
                        .frame(width: 36, height: 36)
                        .background(Color(.secondarySystemFill), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!bridge.dshOnline || isCreating || sending || bridge.isSending)
                .opacity(bridge.dshOnline && !isCreating && !sending && !bridge.isSending ? 1 : 0.4)
                .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("New DSH session"))))
                .accessibilityIdentifier("dsh.sessions.new")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
    }

    // MARK: Messages

    /// Only user, assistant and tool messages are ever shown as bubbles; system prompts/events and
    /// any developer-role record are filtered out here as well as when a session is fetched.
    private var visibleMessages: [DSHBridge.DSHMessage] {
        (bridge.selectedSessionDetail?.messages ?? []).filter { message in
            let role = message.role.lowercased()
            guard ["user", "assistant", "tool"].contains(role) else { return false }
            if (message.kind ?? "").lowercased().contains("system") { return false }
            return true
        }
    }

    /// Identity of the visible window: the session it belongs to plus its ordered message ids.
    /// A count is not identity (a full window keeps 160 while messages arrive), and ids alone
    /// are not enough because seq numbers restart in every session.
    private struct DSHMessageWindow: Equatable {
        let sessionID: String?
        let ids: [String]
    }

    private var messageWindow: DSHMessageWindow {
        DSHMessageWindow(sessionID: bridge.selectedSessionDetail?.id, ids: visibleMessages.map(\.id))
    }

    private var conversationMessages: [DSHBridge.DSHMessage] {
        visibleMessages.filter { $0.role.lowercased() != "tool" }
    }

    /// Conversation items in order: consecutive tool messages collapse into one group that stays
    /// at the position of the turn it belongs to.
    private var displayItems: [DSHDisplayItem] {
        var items: [DSHDisplayItem] = []
        var tools: [DSHBridge.DSHMessage] = []
        func flush() {
            if let first = tools.first {
                items.append(.toolGroup(id: first.id, messages: tools))
            }
            tools = []
        }
        for message in visibleMessages {
            if message.role.lowercased() == "tool" {
                tools.append(message)
            } else {
                flush()
                items.append(.message(message))
            }
        }
        flush()
        return items
    }

    /// How many visible messages are new compared with the previous window. Ids are stable
    /// (seq-based), so a window that slid by one reports exactly one new message. No overlap
    /// means the window was replaced wholesale: that is a switch, not a burst of news.
    private func addedMessageCount(from oldIDs: [String], to newIDs: [String]) -> Int {
        guard !oldIDs.isEmpty else { return 0 }
        let old = Set(oldIDs)
        guard newIDs.contains(where: { old.contains($0) }) else { return 0 }
        let added = newIDs.reduce(0) { $0 + (old.contains($1) ? 0 : 1) }
        // Fallback for an id scheme change: a same-size window whose last id changed but whose
        // ids all overlap still means something arrived at the bottom.
        if added == 0, newIDs.count >= oldIDs.count, newIDs.last != oldIDs.last { return 1 }
        return added
    }

    /// Drop expansion state for tool groups that left the window so the set cannot grow forever.
    private func pruneExpandedToolGroups() {
        let live = Set(displayItems.compactMap { item -> String? in
            guard case .toolGroup(let id, _) = item else { return nil }
            return id
        })
        if !expandedToolGroups.isSubset(of: live) {
            expandedToolGroups.formIntersection(live)
        }
    }

    /// A compact one-line tool label for the expanded summary (never the whole code body).
    private func compactToolLabel(_ message: DSHBridge.DSHMessage) -> String {
        let first = message.text.split(separator: "\n").first.map(String.init) ?? message.text
        let cut = first.split(separator: "{").first.map(String.init) ?? first
        return String(cut.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
    }

    private func toolGroupView(id: String, messages: [DSHBridge.DSHMessage]) -> some View {
        let expanded = expandedToolGroups.contains(id)
        let label = String(format: AppLocalization.text(LocalizedStringResource("Tools used: %lld")), messages.count)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if reduceMotion {
                    if expanded { expandedToolGroups.remove(id) } else { expandedToolGroups.insert(id) }
                } else {
                    withAnimation(.snappy(duration: 0.2)) {
                        if expanded { expandedToolGroups.remove(id) } else { expandedToolGroups.insert(id) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver").font(.system(size: 12, weight: .semibold))
                    Text(verbatim: label).font(.allo(.caption, .semibold))
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(Color(.secondaryLabel))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color(.tertiarySystemFill), in: Capsule())
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: label))
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(messages.suffix(24)) { tool in
                        Text(verbatim: compactToolLabel(tool))
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(Color(.secondaryLabel))
                            .lineLimit(1)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.tertiarySystemFill).opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var selectedIsRunning: Bool {
        bridge.selectedSessionId != nil && bridge.selectedSessionDetail?.running == true
    }

    private func serverContains(_ pending: PendingDSHMessage) -> Bool {
        let full = pending.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = pending.text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        return visibleMessages.contains { message in
            guard message.role == "user" else { return false }
            let body = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // The echo may drop the attachment lines or add its own, so compare the first line too.
            let same = body == full
                || (!firstLine.isEmpty && (body == firstLine || body.hasPrefix(firstLine + "\n")))
            guard same else { return false }
            // A message without a time can still be the echo; the text match is all we have.
            guard let time = message.time else { return true }
            return time >= pending.startedAt.addingTimeInterval(-8)
        }
    }

    private var shouldShowPending: Bool {
        guard let pending = pendingMessage else { return false }
        return !serverContains(pending)
    }

    private func clearPendingIfServerHasIt() {
        guard let pending = pendingMessage, serverContains(pending) else { return }
        pendingMessage = nil
    }

    @ViewBuilder private var messages: some View {
        if bridge.status == .connecting {
            stateView(icon: "wifi", iconColor: Tint.amberInk, iconBackground: Tint.amberSoft,
                      title: connectionLabel,
                      detail: AppLocalization.text(LocalizedStringResource("Reconnect to keep chatting with DSH.")),
                      showsProgress: true)
        } else if !bridge.dshOnline {
            stateView(icon: "wifi.slash", iconColor: Tint.redInk, iconBackground: Tint.redSoft,
                      title: AppLocalization.text(LocalizedStringResource("Connection failed")),
                      detail: bridge.lastError ?? AppLocalization.text(LocalizedStringResource("Reconnect to keep chatting with DSH.")),
                      footnote: AppLocalization.text(LocalizedStringResource("Check the address, port and Token, then connect.")),
                      primaryTitle: AppLocalization.text(LocalizedStringResource("Reconnect")),
                      primaryID: "dsh.bridge.reconnect",
                      primaryAction: { bridge.connect(chat: chat) },
                      secondaryTitle: AppLocalization.text(LocalizedStringResource("Open connection settings")),
                      secondaryAction: { showSettings = true })
        } else if bridge.selectedSessionId == nil {
            if sortedSessions.isEmpty {
                stateView(icon: "bubble.left.and.bubble.right",
                          title: AppLocalization.text(LocalizedStringResource("No DSH sessions yet.")),
                          detail: AppLocalization.text(LocalizedStringResource("Create a new DSH session to get started.")),
                          primaryTitle: AppLocalization.text(LocalizedStringResource("New DSH session")),
                          primaryAction: { createNewSession() },
                          secondaryTitle: AppLocalization.text(LocalizedStringResource("Refresh DSH sessions")),
                          secondaryAction: { Task { await bridge.refreshSessions(); await ensureSelectionIfNeeded() } })
            } else {
                stateView(icon: "bubble.left.and.bubble.right",
                          title: AppLocalization.text(LocalizedStringResource("Choose a DSH session")),
                          detail: AppLocalization.text(LocalizedStringResource("Choose a session or create a new one.")),
                          primaryTitle: AppLocalization.text(LocalizedStringResource("Choose session")),
                          primaryAction: { showSessionPicker = true },
                          secondaryTitle: AppLocalization.text(LocalizedStringResource("New DSH session")),
                          secondaryAction: { createNewSession() })
            }
        } else if let detail = bridge.selectedSessionDetail, detail.id == bridge.selectedSessionId {
            if conversationMessages.isEmpty, pendingMessage == nil {
                stateView(icon: "tray",
                          title: AppLocalization.text(LocalizedStringResource("This DSH session has no messages yet.")),
                          detail: AppLocalization.text(LocalizedStringResource("Send a message below to start the conversation.")),
                          primaryTitle: AppLocalization.text(LocalizedStringResource("Start typing")),
                          primaryAction: { inputFocused = true })
            } else {
                messageList
            }
        } else {
            loadingSkeleton
        }
    }

    private func clearStalePendingIfNeeded() {
        guard let pending = pendingMessage, pending.state == .sent else { return }
        if Date().timeIntervalSince(pending.startedAt) > 5 {
            pendingMessage = nil
        }
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(displayItems) { item in
                        switch item {
                        case .message(let message):
                            messageRow(message)
                        case .toolGroup(let id, let messages):
                            toolGroupView(id: id, messages: messages)
                        }
                    }
                    if shouldShowPending, let pending = pendingMessage {
                        sendingBubble(pending).id("pending-local")
                    }
                    Color.clear.frame(height: 1).id("bottom-anchor")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height < 80
            } action: { _, atBottom in
                isNearBottom = atBottom
                if atBottom { newBelowCount = 0 }
            }
            .onAppear { scrollToBottom(proxy, animated: false) }
            .onChange(of: bridge.selectedSessionId) { _, _ in
                expandedToolGroups = []
                newBelowCount = 0
                isNearBottom = true
            }
            .onChange(of: bridge.selectedSessionDetail?.id) { _, _ in
                newBelowCount = 0
                scrollToBottom(proxy, animated: false)
            }
            .onChange(of: messageWindow) { old, new in
                pruneExpandedToolGroups()
                guard old.sessionID == new.sessionID else {
                    newBelowCount = 0
                    return
                }
                let added = addedMessageCount(from: old.ids, to: new.ids)
                if added > 0 {
                    if isNearBottom || shouldShowPending {
                        scrollToBottom(proxy, animated: true)
                    } else {
                        newBelowCount += added
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if newBelowCount > 0 {
                    Button {
                        newBelowCount = 0
                        isNearBottom = true
                        scrollToBottom(proxy, animated: true)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.down").font(.system(size: 11, weight: .bold))
                            Text(verbatim: newMessageLabel(newBelowCount))
                                .font(.allo(.caption, .semibold))
                        }
                        .foregroundStyle(Tint.onSolid)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Tint.solid, in: Capsule())
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 14).padding(.bottom, 10)
                    .accessibilityLabel(Text(verbatim: newMessageLabel(newBelowCount)))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func newMessageLabel(_ count: Int) -> String {
        if count <= 1 { return AppLocalization.text(LocalizedStringResource("New messages")) }
        return String(format: AppLocalization.text(LocalizedStringResource("%lld new messages")), count)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        DispatchQueue.main.async {
            if animated && !reduceMotion {
                withAnimation(.snappy(duration: 0.2)) {
                    proxy.scrollTo("bottom-anchor", anchor: .bottom)
                }
            } else {
                proxy.scrollTo("bottom-anchor", anchor: .bottom)
            }
        }
    }

    @ViewBuilder private func messageRow(_ message: DSHBridge.DSHMessage) -> some View {
        let isCard = (message.kind ?? "").lowercased() == "card"
        let isUser = !isCard && message.role.lowercased() == "user"
        VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
            HStack(spacing: 6) {
                if isCard {
                    Image(systemName: "rectangle.on.rectangle.angled")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Tint.blueText)
                    Text(verbatim: AppLocalization.text(LocalizedStringResource("DSH card")))
                        .font(.allo(.caption, .semibold))
                        .foregroundStyle(Tint.blueText)
                } else {
                    Text(verbatim: roleLabel(message.role))
                        .font(.allo(.caption, .semibold))
                        .foregroundStyle(isUser ? Tint.blueText : Color(.secondaryLabel))
                }
                if let time = message.time {
                    Text(verbatim: DSHTimeText.short(time))
                        .font(.allo(.caption))
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
            if isCard {
                DSHMarkdownView(text: message.text, isUser: false, onCopy: copyCode)
                    .equatable()
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Tint.blueLine, lineWidth: 1)
                    }
            } else if isUser {
                HStack(spacing: 0) {
                    Spacer(minLength: 48)
                    DSHMarkdownView(text: message.text, isUser: true, onCopy: copyCode)
                        .equatable()
                        .textSelection(.enabled)
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .background(Tint.blueSoft, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Tint.blueLine, lineWidth: 0.5)
                        }
                }
            } else {
                DSHMarkdownView(text: message.text, isUser: false, onCopy: copyCode)
                    .equatable()
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }

    private func sendingBubble(_ pending: PendingDSHMessage) -> some View {
        let isSending = pending.state == .sending
        return VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 6) {
                if isSending {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Tint.green)
                }
                Text(verbatim: isSending
                     ? AppLocalization.text(LocalizedStringResource("Sending…"))
                     : AppLocalization.text(LocalizedStringResource("Sent")))
                    .font(.allo(.caption, .semibold))
                    .foregroundStyle(Color(.secondaryLabel))
                Text(verbatim: AppLocalization.text(LocalizedStringResource("You")))
                    .font(.allo(.caption, .semibold))
                    .foregroundStyle(Tint.blueText)
            }
            HStack(spacing: 0) {
                Spacer(minLength: 48)
                Text(verbatim: pending.text)
                    .font(.allo(.callout))
                    .foregroundStyle(Color(.label))
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(Tint.blueSoft.opacity(isSending ? 0.65 : 1), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Tint.blueLine, lineWidth: 0.5)
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func stateView(
        icon: String,
        iconColor: Color = Tint.blueText,
        iconBackground: Color = Tint.blueSoft,
        title: String,
        detail: String,
        footnote: String? = nil,
        showsProgress: Bool = false,
        primaryTitle: String? = nil,
        primaryID: String? = nil,
        primaryAction: (() -> Void)? = nil,
        secondaryTitle: String? = nil,
        secondaryID: String? = nil,
        secondaryAction: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(iconBackground).frame(width: 56, height: 56)
                if showsProgress {
                    ProgressView().controlSize(.regular).tint(iconColor)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(iconColor)
                }
            }
            Text(verbatim: title)
                .font(.allo(.title3, .semibold))
                .foregroundStyle(Color(.label))
                .multilineTextAlignment(.center)
            Text(verbatim: detail)
                .font(.allo(.subheadline))
                .foregroundStyle(Color(.secondaryLabel))
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
            if let footnote, !footnote.isEmpty {
                Text(verbatim: footnote)
                    .font(.allo(.footnote))
                    .foregroundStyle(Color(.secondaryLabel))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if primaryTitle != nil || secondaryTitle != nil {
                VStack(spacing: 8) {
                    if let primaryTitle, let primaryAction {
                        Button(action: primaryAction) {
                            Text(verbatim: primaryTitle)
                                .font(.allo(.subheadline, .semibold))
                                .foregroundStyle(Tint.onSolid)
                                .frame(minWidth: 160, minHeight: 44)
                                .padding(.horizontal, 22)
                                .background(Tint.solid, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(optional: primaryID)
                    }
                    if let secondaryTitle, let secondaryAction {
                        Button(action: secondaryAction) {
                            Text(verbatim: secondaryTitle)
                                .font(.allo(.subheadline, .semibold))
                                .foregroundStyle(Color(.label))
                                .frame(minWidth: 160, minHeight: 44)
                                .padding(.horizontal, 22)
                                .background(Color(.secondarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(optional: secondaryID)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 32).padding(.vertical, 20)
    }

    private var loadingSkeleton: some View {
        VStack(alignment: .leading, spacing: 14) {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(.tertiarySystemFill)).frame(width: 220, height: 16)
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(.tertiarySystemFill)).frame(width: 280, height: 16)
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(.tertiarySystemFill)).frame(width: 160, height: 16)
            if let err = bridge.lastError {
                Text(verbatim: err)
                    .font(.allo(.footnote))
                    .foregroundStyle(Tint.redInk)
                    .lineLimit(3)
                Button {
                    Task { _ = await bridge.loadSelectedSession(maxMessages: 160) }
                } label: {
                    Text(verbatim: AppLocalization.text(LocalizedStringResource("Retry")))
                        .font(.allo(.subheadline, .semibold))
                        .foregroundStyle(Tint.blueText)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text(verbatim: AppLocalization.text(LocalizedStringResource("Loading this DSH session…")))
                    .font(.allo(.caption))
                    .foregroundStyle(Color(.secondaryLabel))
            }
            .frame(maxWidth: .infinity)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var noticeOverlay: some View {
        if let sendError {
            DSHNoticeBar(text: sendError,
                         actionTitle: AppLocalization.text(LocalizedStringResource("Retry")),
                         actionDisabled: !canSend,
                         actionID: "dsh.chat.retry",
                         action: { sendDraft() },
                         dismiss: { self.sendError = nil })
                .padding(.horizontal, 12).padding(.bottom, 8)
        } else if let attachmentError {
            DSHNoticeBar(text: attachmentError,
                         actionTitle: nil,
                         actionDisabled: true,
                         actionID: nil,
                         action: nil,
                         dismiss: { self.attachmentError = nil })
                .padding(.horizontal, 12).padding(.bottom, 8)
        }
    }

    @ViewBuilder private var copyToastView: some View {
        if copiedToast {
            Text(verbatim: AppLocalization.text(LocalizedStringResource("Copied")))
                .font(.allo(.caption, .semibold))
                .foregroundStyle(Color(.label))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.bottom, 96)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }

    private func copyCode(_ code: String) {
        UIPasteboard.general.string = code
        copiedToastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) { copiedToast = true }
        copiedToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) { copiedToast = false }
        }
    }


    // MARK: Composer and send state

    private var canSend: Bool {
        let hasText = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // Keep sending available while DSH runs: dsh.message.send uses mode "queue", so the
        // message reaches the running task instead of being dropped. The stop button stays.
        return bridge.dshOnline && !sending && !bridge.isSending
            && !readingAttachments && (hasText || !pendingFiles.isEmpty)
    }

    private var sendDisabledHint: String {
        if !bridge.dshOnline { return AppLocalization.text(LocalizedStringResource("DSH is offline · can’t send")) }
        if sending || bridge.isSending { return AppLocalization.text(LocalizedStringResource("Sending…")) }
        if readingAttachments { return AppLocalization.text(LocalizedStringResource("Reading attachments…")) }
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, pendingFiles.isEmpty {
            return AppLocalization.text(LocalizedStringResource("Message DSH…"))
        }
        return AppLocalization.text(LocalizedStringResource("Send"))
    }

    private var pendingFilesStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pendingFiles) { file in
                    HStack(spacing: 6) {
                        Image(systemName: file.mediaType.hasPrefix("image/") ? "photo.fill" : "doc.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Tint.blueText)
                            .frame(width: 28, height: 28)
                            .background(Tint.blueSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: file.name)
                                .font(.allo(.footnote, .semibold))
                                .lineLimit(1)
                            Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file))
                                .font(.allo(.caption))
                                .foregroundStyle(Color(.secondaryLabel))
                        }
                        Button {
                            pendingFiles.removeAll { $0.id == file.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(Color(.secondaryLabel))
                                .frame(width: 26, height: 40)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Remove attachment"))))
                    }
                    .padding(.leading, 6).padding(.trailing, 4).padding(.vertical, 5)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(maxHeight: 54)
    }

    private var attachButton: some View {
        Menu {
            Button {
                showPhotoPicker = true
            } label: {
                Label(AppLocalization.text(LocalizedStringResource("Photo Library")), systemImage: "photo.on.rectangle")
            }
            Button {
                showFilePicker = true
            } label: {
                Label(AppLocalization.text(LocalizedStringResource("File")), systemImage: "doc")
            }
        } label: {
            Group {
                if readingAttachments {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "paperclip")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color(.label))
                }
            }
            .frame(width: 36, height: 36)
            .background(Color(.secondarySystemFill), in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .disabled(sending || bridge.isSending || readingAttachments)
        .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Add attachment"))))
        .accessibilityIdentifier("dsh.detail.attach")
    }

    @ViewBuilder private var composerStatusLine: some View {
        HStack(spacing: 6) {
            if bridge.status == .connecting {
                ProgressView().controlSize(.mini)
                Text(verbatim: AppLocalization.text(LocalizedStringResource("Connecting to DSH…")))
                    .foregroundStyle(Color(.secondaryLabel))
                Spacer(minLength: 0)
            } else if !bridge.dshOnline {
                Image(systemName: "wifi.slash").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tint.redInk)
                Text(verbatim: AppLocalization.text(LocalizedStringResource("DSH is offline · can’t send")))
                    .foregroundStyle(Tint.redInk)
                Spacer(minLength: 4)
                Button {
                    showSettings = true
                } label: {
                    Text(verbatim: AppLocalization.text(LocalizedStringResource("Open settings")))
                        .font(.allo(.caption, .semibold))
                        .foregroundStyle(Tint.blueText)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if selectedIsRunning {
                Image(systemName: "play.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(Tint.amberInk)
                Text(verbatim: AppLocalization.text(LocalizedStringResource("DSH is running · you can stop the task")))
                    .foregroundStyle(Tint.amberInk)
                Spacer(minLength: 0)
            } else if sending || bridge.isSending {
                ProgressView().controlSize(.mini)
                Text(verbatim: AppLocalization.text(LocalizedStringResource("Sending…")))
                    .foregroundStyle(Color(.secondaryLabel))
                Spacer(minLength: 0)
            } else if readingAttachments {
                ProgressView().controlSize(.mini)
                Text(verbatim: AppLocalization.text(LocalizedStringResource("Reading attachments…")))
                    .foregroundStyle(Color(.secondaryLabel))
                Spacer(minLength: 0)
            } else {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tint.green)
                Text(verbatim: AppLocalization.text(LocalizedStringResource("Connected · syncing automatically")))
                    .foregroundStyle(Color(.secondaryLabel))
                Spacer(minLength: 0)
            }
        }
        .font(.allo(.caption))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .frame(minHeight: 22, alignment: .leading)
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if !pendingFiles.isEmpty {
                pendingFilesStrip
            }
            composerStatusLine
            HStack(alignment: .bottom, spacing: 8) {
                attachButton
                TextField("Message DSH…", text: $draft, axis: .vertical)
                    .font(.allo(.callout))
                    .lineLimit(1...5)
                    .focused($inputFocused)
                    .disabled(sending)
                    .submitLabel(.send)
                    .onSubmit { sendDraft() }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .padding(.trailing, 32)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(inputFocused ? Tint.blue : Color(.separator).opacity(0.35), lineWidth: inputFocused ? 1.5 : 0.5)
                    }
                    .overlay(alignment: .trailing) {
                        if !draft.isEmpty {
                            Button {
                                draft = ""
                                inputFocused = true
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Color(.tertiaryLabel))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Clear text"))))
                            .accessibilityIdentifier("dsh.detail.clear")
                        }
                    }
                    .accessibilityIdentifier("dsh.detail.input")
                if selectedIsRunning {
                    Button {
                        stopSelectedTask()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 40, height: 40)
                            .background(Tint.red, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Stop task"))))
                    .accessibilityIdentifier("dsh.detail.stop")
                }
                Button {
                    sendDraft()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(canSend ? Tint.onSolid : Color(.secondaryLabel))
                        .frame(width: 40, height: 40)
                        .background(canSend ? Tint.solid : Color(.systemGray5), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Send"))))
                .accessibilityHint(Text(verbatim: sendDisabledHint))
                .accessibilityIdentifier("dsh.detail.send")
            }
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 8)
        .background(.ultraThinMaterial)
    }

    private func roleLabel(_ role: String) -> String {
        switch role {
        case "user": return AppLocalization.text(LocalizedStringResource("You"))
        case "assistant": return "DSH"
        case "tool": return AppLocalization.text(LocalizedStringResource("Tool"))
        default: return role
        }
    }

    // MARK: Session lifecycle

    /// Choose the most active DSH session only when nothing is selected. A non-nil selection is
    /// never replaced here: the 200-row list is a window, not proof that a selected older session
    /// is gone. sendFromHome performs its own validity check before sending.
    private func ensureSelectionIfNeeded() async {
        guard bridge.selectedSessionId == nil else { return }
        guard let recent = sortedSessions.first else { return }
        bridge.selectSession(recent.id)
    }

    private func createNewSession() {
        guard bridge.dshOnline, !isCreating else { return }
        isCreating = true
        Task {
            if let id = await bridge.newDshSession() {
                pendingMessage = nil
                sendError = nil
                bridge.selectSession(id)
                _ = await bridge.loadSelectedSession(maxMessages: 160)
            }
            isCreating = false
        }
    }

    private func ensureSelectedSessionForSend() async -> String? {
        if let id = bridge.selectedSessionId { return id }
        if bridge.dshSessions.isEmpty { await bridge.refreshSessions() }
        if let recent = sortedSessions.first {
            bridge.selectSession(recent.id)
            return recent.id
        }
        if let created = await bridge.newDshSession() {
            bridge.selectSession(created)
            return created
        }
        return nil
    }

    /// Decodes a photo straight at thumbnail size and re-encodes it as JPEG. Static, so it can
    /// run on a background executor without touching view state.
    private static func thumbnailJPEG(_ data: Data, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: quality)
    }

    private func addAttachment(name: String, mediaType: String, data: Data) {
        guard !data.isEmpty else {
            attachmentError = AppLocalization.text(LocalizedStringResource("The selected file is empty."))
            return
        }
        guard data.count <= maxFileBytes else {
            attachmentError = AppLocalization.text(LocalizedStringResource("Files must be 5 MB or smaller."))
            return
        }
        guard pendingFiles.count < maxFileCount else {
            attachmentError = AppLocalization.text(LocalizedStringResource("You can attach up to 6 files."))
            return
        }
        let total = pendingFiles.reduce(0) { $0 + $1.data.count } + data.count
        guard total <= maxTotalFileBytes else {
            attachmentError = AppLocalization.text(LocalizedStringResource("Attachments are too large together (max 7 MB)."))
            return
        }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = String((clean.isEmpty ? "attachment" : clean).prefix(120))
        pendingFiles.append(DSHBridge.DSHAttachment(name: safeName, mediaType: mediaType, data: data))
        attachmentError = nil
    }

    @MainActor
    private func loadFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Check the size before reading: a huge file would be loaded into memory only to be
        // rejected at 5 MB afterwards, and the app can be killed for that spike.
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > maxFileBytes {
            attachmentError = AppLocalization.text(LocalizedStringResource("Files must be 5 MB or smaller."))
            return
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            attachmentError = AppLocalization.text(LocalizedStringResource("Could not read the selected file."))
            return
        }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        addAttachment(name: url.lastPathComponent, mediaType: type, data: data)
    }

    @MainActor
    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        readingAttachments = true
        defer { readingAttachments = false }
        for (index, item) in items.enumerated() {
            do {
                guard let original = try await item.loadTransferable(type: Data.self) else { continue }
                // Decode and re-encode off the main actor: a full-size photo is megabytes of work
                // that would otherwise stall typing and scrolling.
                let jpeg = await Task.detached(priority: .userInitiated) {
                    Self.thumbnailJPEG(original, maxDimension: 1600, quality: 0.72)
                }.value
                var data = original
                var mediaType = item.supportedContentTypes.first?.preferredMIMEType ?? "image/jpeg"
                if let jpeg {
                    data = jpeg
                    mediaType = "image/jpeg"
                }
                let stamp = Int(Date().timeIntervalSince1970)
                let name = "photo-" + String(stamp) + "-" + String(index + 1) + (mediaType == "image/png" ? ".png" : ".jpg")
                addAttachment(name: name, mediaType: mediaType, data: data)
            } catch {
                attachmentError = AppLocalization.text(LocalizedStringResource("Could not read the selected photo."))
            }
        }
    }

    @MainActor
    private func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = pendingFiles
        guard (!text.isEmpty || !files.isEmpty), bridge.dshOnline, !sending, !bridge.isSending,
              !readingAttachments else { return }
        sending = true
        sendError = nil
        attachmentError = nil
        draft = ""
        pendingFiles = []
        Task {
            // Resolve the target first: selecting a session restarts the session loop and must not
            // race the optimistic bubble, which is inserted only once the target is known.
            guard let target = await ensureSelectedSessionForSend() else {
                pendingMessage = nil
                sending = false
                draft = text
                pendingFiles = files
                sendError = bridge.lastError ?? AppLocalization.text(LocalizedStringResource("No DSH session is available to send to."))
                return
            }
            let attachmentsLine = files.isEmpty ? "" : files.map { "📎 " + $0.name }.joined(separator: "\n")
            let bubbleText = [text, attachmentsLine].filter { !$0.isEmpty }.joined(separator: "\n")
            pendingMessage = PendingDSHMessage(text: bubbleText, startedAt: Date(), state: .sending)
            let ok = await bridge.sendToDsh(text, sessionId: target, files: files)
            if ok {
                if var pending = pendingMessage {
                    pending.state = .sent
                    pendingMessage = pending
                }
                sending = false
                _ = await bridge.loadSelectedSession(maxMessages: 160)
                clearPendingIfServerHasIt()
                clearStalePendingIfNeeded()
            } else {
                pendingMessage = nil
                sending = false
                draft = text
                pendingFiles = files
                sendError = bridge.lastError ?? AppLocalization.text(LocalizedStringResource("The last message could not be sent."))
            }
        }
    }

    private func stopSelectedTask() {
        guard let id = bridge.selectedSessionId else { return }
        Task {
            await bridge.stopDshTask(sessionId: id)
            _ = await bridge.loadSelectedSession(maxMessages: 160)
        }
    }

    /// While a session is selected, refresh it every 1.7 s; keep the session list fresh every few
    /// ticks and fall back to the most active session if the selection disappears. Switching the
    /// selection or leaving the page cancels this task.
    private func runSessionLoop() async {
        guard let id = bridge.selectedSessionId else { return }
        if bridge.dshOnline {
            _ = await bridge.loadSelectedSession(maxMessages: 160)
            clearPendingIfServerHasIt()
            clearStalePendingIfNeeded()
        }
        var tick = 0
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_700_000_000)
            guard !Task.isCancelled, bridge.selectedSessionId == id else { return }
            tick += 1
            if bridge.dshOnline {
                _ = await bridge.loadSelectedSession(maxMessages: 160)
                clearPendingIfServerHasIt()
                clearStalePendingIfNeeded()
            }
            if tick % 3 == 0, bridge.dshOnline {
                await bridge.refreshSessions()
                await ensureSelectionIfNeeded()
            }
        }
    }
}

/// A message the user just sent that is not yet visible in the session delivered by DSH.
private struct PendingDSHMessage: Identifiable {
    enum State {
        case sending, sent
    }

    let id = UUID()
    let text: String
    let startedAt: Date
    var state: State
}

/// Connection, pairing fields and the phone's own sessions. Presented as a sheet from the DSH chat
/// header so the main workspace remains the conversation.
struct DSHBridgeSettingsSheet: View {
    @Environment(ChatModel.self) private var chat
    @Environment(\.dismiss) private var dismiss
    @State private var bridge = DSHBridge.shared
    @State private var revealToken = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    connectionSection
                    localSessionsSection
                }
                .padding(16)
                .padding(.bottom, 24)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(AppLocalization.text(LocalizedStringResource("DSH Bridge settings")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        Text(verbatim: AppLocalization.text(LocalizedStringResource("Close")))
                    }
                }
            }
            .task {
                bridge.refreshLocalSessions()
            }
            .onChange(of: chat.sessionID) { _, _ in bridge.refreshLocalSessions() }
            .onChange(of: chat.running) { _, _ in bridge.refreshLocalSessions() }
        }
    }

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                DSHStatusPill(status: bridge.status)
                Spacer(minLength: 8)
            }
            if let error = bridge.lastError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Tint.redInk)
                        .padding(.top, 2)
                    Text(verbatim: error)
                        .font(.allo(.footnote))
                        .foregroundStyle(Tint.redInk)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Tint.redSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Button {
                if bridge.status == .offline {
                    bridge.connect(chat: chat)
                } else {
                    bridge.disconnect()
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: bridge.status == .offline ? "link" : "link.badge.plus")
                    Text(verbatim: bridge.status == .offline
                         ? AppLocalization.text(LocalizedStringResource("Connect"))
                         : AppLocalization.text(LocalizedStringResource("Disconnect")))
                        .font(.allo(.subheadline, .semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(bridge.status == .offline ? Tint.solid : Color(.secondarySystemFill), in: Capsule())
                .foregroundStyle(bridge.status == .offline ? Tint.onSolid : Color(.label))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("dsh.bridge.connect")

            field(icon: "link", label: "DSH address") {
                TextField("https://… or 192.168.0.200", text: $bridge.host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .accessibilityIdentifier("dsh.bridge.host")
            }
            HStack(alignment: .top, spacing: 8) {
                field(icon: "number", label: "Port") {
                    TextField("48765", text: $bridge.port)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("dsh.bridge.port")
                }
                field(icon: "key", label: "Token") {
                    HStack(spacing: 6) {
                        Group {
                            if revealToken {
                                TextField("Token", text: $bridge.token)
                                    .accessibilityIdentifier("dsh.bridge.token")
                            } else {
                                SecureField("Token", text: $bridge.token)
                                    .accessibilityIdentifier("dsh.bridge.token")
                            }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        Button {
                            revealToken.toggle()
                        } label: {
                            Image(systemName: revealToken ? "eye.slash" : "eye")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color(.secondaryLabel))
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: revealToken
                                                   ? AppLocalization.text(LocalizedStringResource("Hide token"))
                                                   : AppLocalization.text(LocalizedStringResource("Show token"))))
                    }
                }
            }
            Text(verbatim: AppLocalization.text(LocalizedStringResource("Run the poki-dsh-bridge plugin on the computer, then enter its address, port and token. The app connects out to DSH over the local network or a tunnel.")))
                .font(.allo(.footnote))
                .foregroundStyle(Color(.secondaryLabel))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                infoPill(icon: "bubble.left.and.bubble.right", value: "\(bridge.dshSessions.count)", label: "DSH sessions")
                infoPill(icon: "iphone", value: "\(bridge.localSessions.count)", label: "Phone sessions")
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
        }
    }

    private func field<Content: View>(icon: String, label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: AppLocalization.text(LocalizedStringResource(stringLiteral: label)))
                .font(.allo(.caption, .semibold))
                .foregroundStyle(Color(.secondaryLabel))
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(.secondaryLabel))
                    .frame(width: 16)
                content()
                    .font(.allo(.callout))
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func infoPill(icon: String, value: String, label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Tint.blueText)
            Text(verbatim: value)
                .font(.allo(.subheadline, .semibold))
                .monospacedDigit()
                .foregroundStyle(Color(.label))
            Text(verbatim: AppLocalization.text(LocalizedStringResource(stringLiteral: label)))
                .font(.allo(.caption))
                .foregroundStyle(Color(.secondaryLabel))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var localSessionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "iphone")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Tint.blueText)
                Text(verbatim: AppLocalization.text(LocalizedStringResource("Phone sessions")))
                    .font(.allo(.headline, .semibold))
                    .foregroundStyle(Color(.label))
                Spacer(minLength: 8)
                Button {
                    bridge.refreshLocalSessions()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(.label))
                        .frame(width: 36, height: 36)
                        .background(Color(.secondarySystemFill), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Refresh"))))
                .accessibilityIdentifier("dsh.local.refresh")
            }
            if bridge.localSessions.isEmpty {
                VStack(spacing: 6) {
                    Text(verbatim: AppLocalization.text(LocalizedStringResource("No phone sessions yet.")))
                        .font(.allo(.subheadline, .semibold))
                        .foregroundStyle(Color(.label))
                    Text(verbatim: AppLocalization.text(LocalizedStringResource("Start a chat on Poki and it will appear here.")))
                        .font(.allo(.caption))
                        .foregroundStyle(Color(.secondaryLabel))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22).padding(.horizontal, 16)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                ForEach(bridge.localSessions) { session in
                    Button {
                        bridge.openLocalSession(session.id)
                        bridge.refreshLocalSessions()
                    } label: {
                        localSessionRow(session)
                    }
                    .buttonStyle(.plain)
                    .disabled(session.current || chat.running)
                    .opacity(session.current || chat.running ? 0.55 : 1)
                    .accessibilityIdentifier("dsh.local.session.\(session.id)")
                }
                Text(verbatim: AppLocalization.text(LocalizedStringResource("While this app is online, DSH can list, read, send messages to, stop and switch these sessions with its poki_app tool.")))
                    .font(.allo(.footnote))
                    .foregroundStyle(Color(.secondaryLabel))
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func localSessionRow(_ session: DSHBridge.LocalSessionInfo) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(session.current ? Tint.blueSoft : Color(.tertiarySystemFill))
                    .frame(width: 36, height: 36)
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(session.current ? Tint.blueText : Color(.secondaryLabel))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: session.title)
                        .font(.allo(.subheadline, .semibold))
                        .foregroundStyle(Color(.label))
                        .lineLimit(1)
                    if session.current {
                        Text(verbatim: AppLocalization.text(LocalizedStringResource("Current")))
                            .font(.allo(.caption, .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Tint.blueSoft, in: Capsule())
                            .foregroundStyle(Tint.blueText)
                    }
                }
                Text(verbatim: phoneSubtitle(session))
                    .font(.allo(.caption))
                    .foregroundStyle(Color(.secondaryLabel))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color(.tertiaryLabel))
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.25), lineWidth: 0.5)
        }
    }

    private func phoneSubtitle(_ session: DSHBridge.LocalSessionInfo) -> String {
        var parts: [String] = [session.kind]
        if session.live { parts.append(AppLocalization.text(LocalizedStringResource("Live"))) }
        if let updated = session.updatedAt { parts.append(DSHTimeText.short(updated)) }
        return parts.joined(separator: " · ")
    }
}

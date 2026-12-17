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
    @State private var draft = ""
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
    @State private var showToolDetails = false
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
            messages
            if let sendError {
                sendErrorBar(sendError)
            }
            composer
        }
        .background(Color(.systemGroupedBackground))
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
    }

    // MARK: Header

    private var sortedSessions: [DSHBridge.DSHSessionInfo] {
        bridge.dshSessions.sorted { a, b in
            if a.running != b.running { return a.running && !b.running }
            return (a.updatedAt ?? .distantPast) > (b.updatedAt ?? .distantPast)
        }
    }

    private var statusColor: Color {
        switch bridge.status {
        case .online: return Color.green
        case .connecting: return Color.orange
        case .offline: return Color.secondary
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

    private var header: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .accessibilityLabel(Text(verbatim: connectionLabel))
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: AppLocalization.text(LocalizedStringResource("DSH session")))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(.secondaryLabel))
                Text(verbatim: currentSessionTitle)
                    .font(.allo(.headline, .semibold))
                    .foregroundStyle(Color(.label))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Menu {
                sessionMenu
            } label: {
                headerIcon("rectangle.stack")
            }
            .disabled(sending || bridge.isSending)
            .opacity(sending || bridge.isSending ? 0.4 : 1)
            .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Switch DSH session"))))
            .accessibilityIdentifier("dsh.sessions.menu")
            Button {
                createNewSession()
            } label: {
                headerIcon("plus")
            }
            .buttonStyle(.plain)
            .disabled(!bridge.dshOnline || isCreating || sending || bridge.isSending)
            .opacity(bridge.dshOnline && !isCreating && !sending && !bridge.isSending ? 1 : 0.4)
            .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("New DSH session"))))
            .accessibilityIdentifier("dsh.sessions.new")
            Button {
                showSettings = true
            } label: {
                headerIcon("slider.horizontal.3")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Connection Settings"))))
            .accessibilityIdentifier("dsh.bridge.settings")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private func headerIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color(.label))
            .frame(width: 34, height: 34)
            .background(Color(.secondarySystemFill), in: Circle())
            .contentShape(Circle())
    }

    private func menuLabel(_ title: String, _ icon: String) -> some View {
        Label {
            Text(verbatim: title)
        } icon: {
            Image(systemName: icon)
        }
    }

    @ViewBuilder private var sessionMenu: some View {
        if sortedSessions.isEmpty {
            Text(verbatim: AppLocalization.text(LocalizedStringResource("No DSH sessions yet.")))
        } else {
            ForEach(sortedSessions) { session in
                Button {
                    pendingMessage = nil
                    sendError = nil
                    bridge.selectSession(session.id)
                } label: {
                    menuLabel(session.title.isEmpty ? session.id : session.title,
                              session.id == bridge.selectedSessionId ? "checkmark.circle.fill" : (session.running ? "play.circle.fill" : "bubble.left"))
                }
            }
        }
        Divider()
        Button {
            Task {
                await bridge.refreshSessions()
                await ensureSelectionIfNeeded()
            }
        } label: {
            menuLabel(AppLocalization.text(LocalizedStringResource("Refresh DSH sessions")), "arrow.clockwise")
        }
        .disabled(!bridge.dshOnline)
        Button {
            createNewSession()
        } label: {
            menuLabel(AppLocalization.text(LocalizedStringResource("New DSH session")), "plus")
        }
        .disabled(!bridge.dshOnline || isCreating)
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

    /// The conversation proper: only human prompts and DSH replies. Tool calls/results are folded
    /// into one summary pill so raw run_code bodies never dominate the phone chat.
    private var conversationMessages: [DSHBridge.DSHMessage] {
        visibleMessages.filter { $0.role.lowercased() != "tool" }
    }

    private var toolMessages: [DSHBridge.DSHMessage] {
        visibleMessages.filter { $0.role.lowercased() == "tool" }
    }

    /// A compact one-line tool label for the expanded summary (never the whole code body).
    private func compactToolLabel(_ message: DSHBridge.DSHMessage) -> String {
        let first = message.text.split(separator: "\n").first.map(String.init) ?? message.text
        let cut = first.split(separator: "{").first.map(String.init) ?? first
        return String(cut.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
    }

    private var toolSummaryPill: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { showToolDetails.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.system(size: 11, weight: .semibold))
                    Text(verbatim: String(format: AppLocalization.text(LocalizedStringResource("Tools used: %lld")), toolMessages.count))
                        .font(.system(size: 11, weight: .semibold))
                    Spacer(minLength: 4)
                    Image(systemName: showToolDetails ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(Color(.secondaryLabel))
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(Color(.tertiarySystemFill), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: String(format: AppLocalization.text(LocalizedStringResource("Tools used: %lld")), toolMessages.count)))

            if showToolDetails {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(toolMessages.suffix(24)) { tool in
                        Text(verbatim: compactToolLabel(tool))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color(.secondaryLabel))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 11).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.tertiarySystemFill).opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var selectedIsRunning: Bool {
        bridge.selectedSessionId != nil && bridge.selectedSessionDetail?.running == true
    }

    private func serverContains(_ pending: PendingDSHMessage) -> Bool {
        let text = pending.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return visibleMessages.contains { message in
            guard message.role == "user" else { return false }
            guard message.text.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return false }
            let time = message.time ?? .distantPast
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
        if !bridge.dshOnline {
            stateView(icon: "wifi.slash",
                      title: connectionLabel,
                      detail: AppLocalization.text(LocalizedStringResource("Tap Settings to check the address, port and token, then connect.")))
        } else if bridge.selectedSessionId == nil {
            stateView(icon: "bubble.left.and.bubble.right",
                      title: AppLocalization.text(LocalizedStringResource("Choose a DSH session")),
                      detail: AppLocalization.text(LocalizedStringResource("Tap the session button above or + to start a new DSH conversation.")))
        } else if let detail = bridge.selectedSessionDetail, detail.id == bridge.selectedSessionId {
            if conversationMessages.isEmpty, pendingMessage == nil {
                stateView(icon: "tray",
                          title: AppLocalization.text(LocalizedStringResource("This DSH session has no messages yet.")),
                          detail: AppLocalization.text(LocalizedStringResource("Send a message below to start the conversation.")))
            } else {
                messageList
            }
        } else {
            stateView(icon: "clock",
                      title: AppLocalization.text(LocalizedStringResource("Loading this DSH session…")),
                      detail: "",
                      showsProgress: true)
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
                LazyVStack(spacing: 12) {
                    if !toolMessages.isEmpty {
                        toolSummaryPill
                    }
                    ForEach(conversationMessages) { message in
                        messageBubble(message).id(message.id)
                    }
                    if shouldShowPending, let pending = pendingMessage {
                        sendingBubble(pending).id("pending-local")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: conversationMessages.count) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: shouldShowPending) { _, _ in
                scrollToBottom(proxy)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        let target: String? = shouldShowPending ? "pending-local" : visibleMessages.last?.id
        guard let target else { return }
        withAnimation(.snappy(duration: 0.2)) {
            proxy.scrollTo(target, anchor: .bottom)
        }
    }

    private func messageBubble(_ message: DSHBridge.DSHMessage) -> some View {
        let role = message.role.lowercased()
        let isUser = role == "user"
        let isTool = role == "tool"
        return HStack(alignment: .bottom, spacing: 8) {
            if isUser { Spacer(minLength: 42) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(verbatim: roleLabel(role))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isUser ? Color.accentColor : Color(.secondaryLabel))
                    if let time = message.time {
                        Text(time, style: .relative)
                            .font(.system(size: 9))
                            .foregroundStyle(Color(.tertiaryLabel))
                    }
                }
                if isTool {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(.caption2)
                            .foregroundStyle(Color(.secondaryLabel))
                        Text(verbatim: message.text)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Color(.secondaryLabel))
                            .textSelection(.enabled)
                    }
                    .padding(10)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    Text(verbatim: message.text)
                        .font(.allo(.callout))
                        .foregroundStyle(isUser ? Color.white : Color(.label))
                        .textSelection(.enabled)
                        .padding(.horizontal, 13).padding(.vertical, 10)
                        .background(isUser ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay {
                            if !isUser {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(Color(.separator).opacity(0.12), lineWidth: 0.5)
                            }
                        }
                }
            }
            if !isUser { Spacer(minLength: 42) }
        }
    }

    private func sendingBubble(_ pending: PendingDSHMessage) -> some View {
        let isSending = pending.state == .sending
        return HStack(alignment: .bottom, spacing: 8) {
            Spacer(minLength: 42)
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 5) {
                    if isSending {
                        ProgressView().controlSize(.small)
                    }
                    Text(verbatim: isSending
                         ? AppLocalization.text(LocalizedStringResource("Sending…"))
                         : AppLocalization.text(LocalizedStringResource("Sent")))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color(.secondaryLabel))
                }
                Text(verbatim: pending.text)
                    .font(.allo(.callout))
                    .foregroundStyle(Color.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 13).padding(.vertical, 10)
                    .background(Color.accentColor.opacity(isSending ? 0.65 : 0.9),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private func stateView(icon: String, title: String, detail: String, showsProgress: Bool = false) -> some View {
        VStack(spacing: 8) {
            if showsProgress {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
            }
            Text(verbatim: title)
                .font(.allo(.subheadline, .semibold))
                .foregroundStyle(Color(.label))
                .multilineTextAlignment(.center)
            if !detail.isEmpty {
                Text(verbatim: detail)
                    .font(.allo(.caption))
                    .foregroundStyle(Color(.secondaryLabel))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    // MARK: Composer and send state

    private var canSend: Bool {
        let hasText = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return bridge.dshOnline && !sending && !bridge.isSending && !selectedIsRunning
            && !readingAttachments && (hasText || !pendingFiles.isEmpty)
    }

    private var pendingFilesStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pendingFiles) { file in
                    HStack(spacing: 6) {
                        Image(systemName: file.mediaType.hasPrefix("image/") ? "photo" : "doc.text")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: file.name)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                            Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file))
                                .font(.system(size: 9))
                                .foregroundStyle(Color(.secondaryLabel))
                        }
                        Button {
                            pendingFiles.removeAll { $0.id == file.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(Color(.secondaryLabel))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Remove attachment"))))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color(.separator).opacity(0.16), lineWidth: 0.5)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(maxHeight: 54)
    }

    private var attachmentErrorBar: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(Color.orange)
            Text(verbatim: attachmentError ?? "")
                .font(.allo(.caption))
                .foregroundStyle(Color(.label))
            Spacer(minLength: 4)
            Button {
                attachmentError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(.secondaryLabel))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Dismiss"))))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(.label))
                }
            }
            .frame(width: 36, height: 36)
            .background(Color(.secondarySystemFill), in: Circle())
        }
        .disabled(sending || bridge.isSending || readingAttachments)
        .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Add attachment"))))
        .accessibilityIdentifier("dsh.detail.attach")
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if !pendingFiles.isEmpty {
                pendingFilesStrip
            }
            if let attachmentError {
                attachmentErrorBar
            }
            if !bridge.dshOnline {
                Text(verbatim: AppLocalization.text(LocalizedStringResource("Tap Settings to check the address, port and token, then connect.")))
                    .font(.allo(.caption2))
                    .foregroundStyle(Color(.secondaryLabel))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            HStack(alignment: .bottom, spacing: 7) {
                attachButton
                TextField("Message DSH…", text: $draft, axis: .vertical)
                    .font(.allo(.callout))
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .disabled(sending)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 21, style: .continuous)
                            .strokeBorder(Color(.separator).opacity(0.18), lineWidth: 0.6)
                    }
                    .accessibilityIdentifier("dsh.detail.input")
                if selectedIsRunning {
                    Button {
                        stopSelectedTask()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 40, height: 40)
                            .background(Color.red, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Stop task"))))
                    .accessibilityIdentifier("dsh.detail.stop")
                } else {
                    Button {
                        sendDraft()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 40, height: 40)
                            .background(canSend ? Color.accentColor : Color(.tertiarySystemFill), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Send"))))
                    .accessibilityIdentifier("dsh.detail.send")
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 8)
        .background(.ultraThinMaterial)
    }

    private func sendErrorBar(_ message: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.orange)
            Text(verbatim: message)
                .font(.allo(.footnote))
                .foregroundStyle(Color(.label))
                .textSelection(.enabled)
            Spacer(minLength: 4)
            Button {
                sendDraft()
            } label: {
                Text(verbatim: AppLocalization.text(LocalizedStringResource("Retry")))
                    .font(.allo(.footnote, .semibold))
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityIdentifier("dsh.chat.retry")
            Button {
                sendError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(.secondaryLabel))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: AppLocalization.text(LocalizedStringResource("Dismiss"))))
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 12)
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

    private func compressedJPEG(_ image: UIImage, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let resized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        return resized.jpegData(compressionQuality: quality)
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

    private func loadFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            attachmentError = AppLocalization.text(LocalizedStringResource("Could not read the selected file."))
            return
        }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        addAttachment(name: url.lastPathComponent, mediaType: type, data: data)
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        readingAttachments = true
        defer { readingAttachments = false }
        for (index, item) in items.enumerated() {
            do {
                guard let original = try await item.loadTransferable(type: Data.self) else { continue }
                var data = original
                var mediaType = item.supportedContentTypes.first?.preferredMIMEType ?? "image/jpeg"
                if let image = UIImage(data: original), let jpeg = compressedJPEG(image, maxDimension: 1600, quality: 0.72) {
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

    private func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = pendingFiles
        guard (!text.isEmpty || !files.isEmpty), bridge.dshOnline, !sending, !bridge.isSending,
              !selectedIsRunning, !readingAttachments else { return }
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    connectionSection
                    localSessionsSection
                }
                .padding(16)
                .padding(.bottom, 24)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("DSH Bridge settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                bridge.refreshLocalSessions()
            }
            .onChange(of: chat.sessionID) { _, _ in bridge.refreshLocalSessions() }
            .onChange(of: chat.running) { _, _ in bridge.refreshLocalSessions() }
        }
    }

    private var statusColor: Color {
        switch bridge.status {
        case .online: return Color.green
        case .connecting: return Color.orange
        case .offline: return Color.secondary
        }
    }

    private var statusTitle: String {
        switch bridge.status {
        case .online: return AppLocalization.text(LocalizedStringResource("DSH online"))
        case .connecting: return AppLocalization.text(LocalizedStringResource("Connecting to DSH…"))
        case .offline: return AppLocalization.text(LocalizedStringResource("DSH offline"))
        }
    }

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(verbatim: statusTitle)
                    .font(.allo(.headline, .semibold))
                    .foregroundStyle(Color(.label))
                Spacer(minLength: 8)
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
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(bridge.status == .offline ? Color.accentColor : Color(.secondarySystemFill),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundStyle(bridge.status == .offline ? Color.white : Color(.label))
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
                    SecureField("Token", text: $bridge.token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("dsh.bridge.token")
                }
            }
            Text("Run the poki-dsh-bridge plugin on the computer, then enter its address, port and token. The app connects out to DSH over the local network or a tunnel.")
                .font(.allo(.caption2))
                .foregroundStyle(Color(.secondaryLabel))
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                infoPill(icon: "bubble.left.and.bubble.right", value: "\(bridge.dshSessions.count)", label: "DSH sessions")
                infoPill(icon: "iphone", value: "\(bridge.localSessions.count)", label: "Phone sessions")
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.14), lineWidth: 0.6)
        }
    }

    private func field<Content: View>(icon: String, label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: AppLocalization.text(LocalizedStringResource(stringLiteral: label)))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(.secondaryLabel))
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(.secondaryLabel))
                    .frame(width: 16)
                content()
                    .font(.allo(.subheadline))
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func infoPill(icon: String, value: String, label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Text(verbatim: value)
                .font(.allo(.subheadline, .semibold))
                .monospacedDigit()
                .foregroundStyle(Color(.label))
            Text(verbatim: AppLocalization.text(LocalizedStringResource(stringLiteral: label)))
                .font(.system(size: 10, weight: .medium))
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
                    .foregroundStyle(Color.accentColor)
                Text(verbatim: AppLocalization.text(LocalizedStringResource("Phone sessions")))
                    .font(.allo(.headline, .semibold))
                    .foregroundStyle(Color(.label))
                Spacer(minLength: 8)
                Button {
                    bridge.refreshLocalSessions()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .background(Color(.secondarySystemFill), in: Circle())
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
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                    .opacity(session.current || chat.running ? 0.65 : 1)
                    .accessibilityIdentifier("dsh.local.session.\(session.id)")
                }
                Text("While this app is online, DSH can list, read, send messages to, stop and switch these sessions with its poki_app tool.")
                    .font(.allo(.caption2))
                    .foregroundStyle(Color(.secondaryLabel))
                    .padding(.horizontal, 4)
            }
        }
    }

    private func localSessionRow(_ session: DSHBridge.LocalSessionInfo) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(session.current ? Color.accentColor.opacity(0.16) : Color(.tertiarySystemFill))
                    .frame(width: 38, height: 38)
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(session.current ? Color.accentColor : Color(.secondaryLabel))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: session.title)
                        .font(.allo(.subheadline, .semibold))
                        .foregroundStyle(Color(.label))
                        .lineLimit(1)
                    if session.current {
                        Text(verbatim: AppLocalization.text(LocalizedStringResource("Current")))
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(Color.accentColor)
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
        .padding(11)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.12), lineWidth: 0.5)
        }
    }

    private func phoneSubtitle(_ session: DSHBridge.LocalSessionInfo) -> String {
        var parts: [String] = [session.kind]
        if session.live { parts.append(AppLocalization.text(LocalizedStringResource("Live"))) }
        if let updated = session.updatedAt { parts.append(updated.formatted(date: .abbreviated, time: .shortened)) }
        return parts.joined(separator: " · ")
    }
}

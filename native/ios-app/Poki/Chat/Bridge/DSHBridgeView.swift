import SwiftUI

/// The DSH Bridge page. Used as the fourth tab of the main shell (embedded) and as a sheet from the
/// More menu. It shows the bridge state as a status card, switches between DSH's sessions and this
/// phone's sessions, and opens a session to read messages, send, and stop its task.
struct DSHBridgeView: View {
    var embedded: Bool = false
    @Environment(ChatModel.self) private var chat
    @Environment(\.dismiss) private var dismiss
    @State private var bridge = DSHBridge.shared
    @State private var detail: DSHBridge.DSHSessionDetail?
    @State private var segment: Segment = .dsh
    @State private var showSettings = false
    @State private var autoConnectTried = false

    enum Segment: String, CaseIterable, Identifiable {
        case dsh, phone
        var id: String { rawValue }
    }

    var body: some View {
        if embedded {
            page
        } else {
            NavigationStack {
                page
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

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                connectionCard
                segmentBar
                if let error = bridge.lastError {
                    errorBanner(error)
                }
                if segment == .dsh {
                    dshSessionsSection
                } else {
                    localSessionsSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 112)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .sheet(item: $detail) { session in
            DSHSessionDetailView(detail: session)
                .presentationDetents([.large])
        }
        .task {
            bridge.bind(chat: chat)
            bridge.refreshLocalSessions()
            if !autoConnectTried, bridge.status == .offline,
               !bridge.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !bridge.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                autoConnectTried = true
                bridge.connect(chat: chat)
            }
        }
        .onChange(of: chat.sessionID) { _, _ in bridge.refreshLocalSessions() }
        .onChange(of: chat.running) { _, _ in bridge.refreshLocalSessions() }
    }

    // MARK: Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("DSH Bridge")
                    .font(Prominent.font(size: 28, relativeTo: .largeTitle, .bold))
                    .foregroundStyle(Color(.label))
                Text("Your iPhone and DeepSeek Harness on this computer, connected both ways.")
                    .font(.allo(.footnote))
                    .foregroundStyle(Color(.secondaryLabel))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button {
                withAnimation(.snappy(duration: 0.2)) { showSettings.toggle() }
            } label: {
                Image(systemName: showSettings ? "xmark" : "slider.horizontal.3")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(.label))
                    .frame(width: 38, height: 38)
                    .background(Color(.secondarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Connection Settings"))
            .accessibilityIdentifier("dsh.bridge.settings")
        }
    }

    // MARK: Connection card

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

    private var statusDetail: String {
        switch bridge.status {
        case .online:
            if let seen = bridge.lastSeen { return "iPhone · " + seen.formatted(date: .omitted, time: .shortened) + " · " + bridge.dshVersion }
            return "iPhone"
        case .connecting:
            return AppLocalization.text(LocalizedStringResource("Trying the address, port and token below."))
        case .offline:
            return AppLocalization.text(LocalizedStringResource("Fill in the address, port and token, then connect."))
        }
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(0.16))
                        .frame(width: 48, height: 48)
                    Image(systemName: "personalhotspot")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(bridge.dshOnline ? statusColor : Color(.secondaryLabel))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: statusTitle)
                        .font(.allo(.headline, .semibold))
                        .foregroundStyle(Color(.label))
                    Text(verbatim: statusDetail)
                        .font(.allo(.caption))
                        .foregroundStyle(Color(.secondaryLabel))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                    Text(verbatim: bridge.status == .online ? "LIVE" : (bridge.status == .connecting ? "…" : "OFF"))
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(statusColor)
                }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(statusColor.opacity(0.12), in: Capsule())
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("dsh.bridge.status")

            HStack(spacing: 8) {
                statChip(icon: "bubble.left.and.bubble.right", value: "\(bridge.dshSessions.count)", label: AppLocalization.text(LocalizedStringResource("DSH sessions")))
                statChip(icon: "iphone", value: "\(bridge.localSessions.count)", label: AppLocalization.text(LocalizedStringResource("Phone sessions")))
                statChip(icon: "circle.dashed", value: bridge.status == .online ? "1" : "0", label: AppLocalization.text(LocalizedStringResource("Clients")))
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

            if showSettings {
                VStack(spacing: 10) {
                    field(icon: "link", hint: "DSH address") {
                        TextField("https://… or 192.168.0.200", text: $bridge.host)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .accessibilityIdentifier("dsh.bridge.host")
                    }
                    HStack(spacing: 10) {
                        field(icon: "number", hint: "Port") {
                            TextField("48765", text: $bridge.port)
                                .keyboardType(.numberPad)
                                .accessibilityIdentifier("dsh.bridge.port")
                        }
                        field(icon: "key", hint: "Token") {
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
                }
                .padding(.top, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(statusColor.opacity(bridge.dshOnline ? 0.28 : 0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.05), radius: 14, y: 6)
    }

    private func statChip(icon: String, value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text(verbatim: value)
                    .font(.allo(.headline, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color(.label))
            }
            Text(verbatim: label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color(.secondaryLabel))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func field<Content: View>(icon: String, hint: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color(.secondaryLabel))
                .frame(width: 16)
            content()
                .font(.allo(.subheadline))
                .textFieldStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topLeading) {
            Text(verbatim: hint)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color(.tertiaryLabel))
                .padding(.leading, 38).padding(.top, 4)
        }
    }

    // MARK: Segment bar

    private var segmentBar: some View {
        HStack(spacing: 4) {
            segmentButton(.dsh, title: "DSH sessions", icon: "desktopcomputer", count: bridge.dshSessions.count)
            segmentButton(.phone, title: "Phone sessions", icon: "iphone", count: bridge.localSessions.count)
        }
        .padding(4)
        .background(Color(.secondarySystemFill), in: Capsule())
    }

    private func segmentButton(_ item: Segment, title: String, icon: String, count: Int) -> some View {
        let selected = segment == item
        return Button {
            withAnimation(.snappy(duration: 0.2)) { segment = item }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.caption.weight(.semibold))
                Text(verbatim: AppLocalization.text(LocalizedStringResource(stringLiteral: title)))
                    .font(.allo(.subheadline, selected ? .semibold : .regular))
                Text(verbatim: "\(count)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(selected ? Color.accentColor.opacity(0.16) : Color(.tertiarySystemFill), in: Capsule())
                    .foregroundStyle(selected ? Color.accentColor : Color(.secondaryLabel))
            }
            .foregroundStyle(Color(.label))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(selected ? Color(.systemBackground) : Color.clear, in: Capsule())
            .shadow(color: selected ? .black.opacity(0.08) : .clear, radius: 5, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("dsh.bridge.segment.\(item.rawValue)")
    }

    // MARK: Error

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.orange)
            Text(verbatim: message)
                .font(.allo(.footnote))
                .foregroundStyle(Color(.label))
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: DSH sessions

    private var sortedDshSessions: [DSHBridgeSessionAdapter] {
        bridge.dshSessions
            .sorted { a, b in
                if a.running != b.running { return a.running && !b.running }
                return (a.updatedAt ?? .distantPast) > (b.updatedAt ?? .distantPast)
            }
            .map { DSHBridgeSessionAdapter(info: $0) }
    }

    private var dshSessionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "DSH sessions", icon: "desktopcomputer") {
                if bridge.isRefreshing { ProgressView().controlSize(.small) }
                Button {
                    Task { await bridge.refreshSessions() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Color(.secondarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!bridge.dshOnline)
                .accessibilityLabel(Text("Refresh DSH sessions"))
                .accessibilityIdentifier("dsh.sessions.refresh")
                Button {
                    Task {
                        if let id = await bridge.newDshSession() {
                            detail = await bridge.fetchSession(id)
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .frame(width: 34, height: 34)
                        .background(Color.accentColor, in: Circle())
                        .foregroundStyle(Color.white)
                }
                .buttonStyle(.plain)
                .disabled(!bridge.dshOnline)
                .accessibilityLabel(Text("New DSH session"))
                .accessibilityIdentifier("dsh.sessions.new")
            }

            if !bridge.dshOnline {
                emptyCard(icon: "personalhotspot.slash", title: "Connect to DSH to see its sessions.", detail: "Enter the bridge address, port and token above, then tap Connect.")
            } else if bridge.dshSessions.isEmpty {
                emptyCard(icon: "tray", title: "No DSH sessions yet.", detail: "Tap + to start a new DSH conversation.")
            } else {
                ForEach(sortedDshSessions) { item in
                    let session = item.info
                    Button {
                        Task { detail = await bridge.fetchSession(session.id) }
                    } label: {
                        sessionCard(icon: "desktopcomputer",
                                    title: session.title.isEmpty ? session.id : session.title,
                                    subtitle: dshSubtitle(session),
                                    running: session.running,
                                    badge: session.running ? "Running" : nil)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("dsh.session.\(session.id)")
                }
            }
        }
    }

    struct DSHBridgeSessionAdapter: Identifiable {
        let info: DSHBridge.DSHSessionInfo
        var id: String { info.id }
    }

    private func dshSubtitle(_ session: DSHBridge.DSHSessionInfo) -> String {
        var parts: [String] = []
        if let updated = session.updatedAt { parts.append(updated.formatted(date: .abbreviated, time: .shortened)) }
        if let cwd = session.cwd, !cwd.isEmpty { parts.append((cwd as NSString).lastPathComponent) }
        return parts.isEmpty ? session.id : parts.joined(separator: " · ")
    }

    // MARK: Phone sessions

    private var localSessionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "Phone sessions", icon: "iphone") {
                Button {
                    bridge.refreshLocalSessions()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Color(.secondarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Refresh"))
                .accessibilityIdentifier("dsh.local.refresh")
            }
            if bridge.localSessions.isEmpty {
                emptyCard(icon: "iphone", title: "No phone sessions yet.", detail: "Start a chat on Poki and it will appear here.")
            } else {
                ForEach(bridge.localSessions) { session in
                    Button {
                        bridge.openLocalSession(session.id)
                        bridge.refreshLocalSessions()
                    } label: {
                        sessionCard(icon: "bubble.left.and.bubble.right",
                                    title: session.title,
                                    subtitle: phoneSubtitle(session),
                                    running: session.current ? chat.running : false,
                                    badge: session.current ? "Current" : nil,
                                    selected: session.current)
                    }
                    .buttonStyle(.plain)
                    .disabled(session.current || chat.running)
                    .accessibilityIdentifier("dsh.local.session.\(session.id)")
                }
                Text("While this app is online, DSH can list, read, send messages to, stop and switch these sessions with its poki_app tool.")
                    .font(.allo(.caption2))
                    .foregroundStyle(Color(.secondaryLabel))
                    .padding(.horizontal, 4)
            }
        }
    }

    private func phoneSubtitle(_ session: DSHBridge.LocalSessionInfo) -> String {
        var parts: [String] = [session.kind]
        if session.live { parts.append("Live") }
        if let updated = session.updatedAt { parts.append(updated.formatted(date: .abbreviated, time: .shortened)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Shared components

    private func sectionHeader<Actions: View>(title: String, icon: String, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text(verbatim: AppLocalization.text(LocalizedStringResource(stringLiteral: title)))
                .font(.allo(.headline, .semibold))
                .foregroundStyle(Color(.label))
            Spacer(minLength: 8)
            actions()
        }
        .padding(.horizontal, 4)
    }

    private func sessionCard(icon: String, title: String, subtitle: String, running: Bool, badge: String?, selected: Bool = false) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.16) : Color(.tertiarySystemFill))
                    .frame(width: 42, height: 42)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(selected ? Color.accentColor : Color(.secondaryLabel))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: title)
                        .font(.allo(.subheadline, .semibold))
                        .foregroundStyle(Color(.label))
                        .lineLimit(1)
                    if running {
                        Circle().fill(Color.green).frame(width: 7, height: 7)
                    }
                }
                Text(verbatim: subtitle)
                    .font(.allo(.caption))
                    .foregroundStyle(Color(.secondaryLabel))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if let badge {
                Text(verbatim: AppLocalization.text(LocalizedStringResource(stringLiteral: badge)))
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background((running ? Color.green : Color.accentColor).opacity(0.14), in: Capsule())
                    .foregroundStyle(running ? Color.green : Color.accentColor)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color(.tertiaryLabel))
        }
        .padding(13)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.12), lineWidth: 0.5)
        }
    }

    private func emptyCard(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color(.tertiaryLabel))
            Text(verbatim: AppLocalization.text(LocalizedStringResource(stringLiteral: title)))
                .font(.allo(.subheadline, .semibold))
                .foregroundStyle(Color(.label))
            Text(verbatim: AppLocalization.text(LocalizedStringResource(stringLiteral: detail)))
                .font(.allo(.caption))
                .foregroundStyle(Color(.secondaryLabel))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28).padding(.horizontal, 18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
        }
    }
}

/// One DSH session: messages as chat bubbles, a composer that sends into the DSH session, and a
/// stop button for its running task. Refreshes while open.
struct DSHSessionDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @State var detail: DSHBridge.DSHSessionDetail
    @State private var bridge = DSHBridge.shared
    @State private var draft = ""
    @State private var sending = false
    @FocusState private var inputFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusStrip
                Divider().opacity(0.5)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            if detail.messages.isEmpty {
                                VStack(spacing: 8) {
                                    Image(systemName: "bubble.left.and.bubble.right")
                                        .font(.system(size: 26, weight: .semibold))
                                        .foregroundStyle(Color(.tertiaryLabel))
                                    Text("This session has no text messages yet.")
                                        .font(.allo(.footnote))
                                        .foregroundStyle(Color(.secondaryLabel))
                                }
                                .padding(.top, 60)
                            }
                            ForEach(detail.messages) { message in
                                messageBubble(message).id(message.id)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: detail.messages.count) { _, _ in
                        if let last = detail.messages.last {
                            withAnimation(.snappy) { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                }
                composer
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(detail.title.isEmpty ? "DSH" : detail.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await reload() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(Text("Refresh"))
                    .accessibilityIdentifier("dsh.detail.refresh")
                }
            }
            .task(id: detail.id) {
                await reload()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    if let fresh = await bridge.fetchSession(detail.id, maxMessages: 120) {
                        detail = fresh
                    }
                }
            }
        }
    }

    private var statusStrip: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(detail.running ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 8, height: 8)
            Text(verbatim: detail.running
                 ? AppLocalization.text(LocalizedStringResource("DSH is running a task…"))
                 : AppLocalization.text(LocalizedStringResource("Idle")))
                .font(.allo(.footnote, .medium))
                .foregroundStyle(Color(.secondaryLabel))
            Spacer()
            if let updated = detail.updatedAt {
                Text(updated, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(Color(.tertiaryLabel))
            }
            if detail.running {
                Button(role: .destructive) {
                    Task {
                        await bridge.stopDshTask(sessionId: detail.id)
                        await reload()
                    }
                } label: {
                    Label("Stop task", systemImage: "stop.circle.fill")
                        .font(.allo(.caption, .semibold))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dsh.detail.stop")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
    }

    private func messageBubble(_ message: DSHBridge.DSHMessage) -> some View {
        let isUser = message.role == "user"
        let isTool = message.role == "tool"
        return HStack(alignment: .bottom, spacing: 8) {
            if isUser { Spacer(minLength: 42) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(verbatim: roleLabel(message.role))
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

    private var composer: some View {
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 9) {
                TextField("Message DSH…", text: $draft, axis: .vertical)
                    .font(.allo(.callout))
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 21, style: .continuous)
                            .strokeBorder(Color(.separator).opacity(0.18), lineWidth: 0.6)
                    }
                    .accessibilityIdentifier("dsh.detail.input")
                Button {
                    send()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 40, height: 40)
                        .background(canSend ? Color.accentColor : Color(.tertiarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel(Text("Send"))
                .accessibilityIdentifier("dsh.detail.send")
            }
            if !bridge.dshOnline {
                Text("DSH is not connected.")
                    .font(.caption2)
                    .foregroundStyle(Color(.secondaryLabel))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 10)
        .background(.ultraThinMaterial)
    }

    private var canSend: Bool {
        bridge.dshOnline && !sending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func roleLabel(_ role: String) -> String {
        switch role {
        case "user": return AppLocalization.text(LocalizedStringResource("You"))
        case "assistant": return "DSH"
        case "tool": return AppLocalization.text(LocalizedStringResource("Tool"))
        default: return role
        }
    }

    private func reload() async {
        if let fresh = await bridge.fetchSession(detail.id, maxMessages: 120) {
            detail = fresh
        }
    }

    private func send() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !sending else { return }
        sending = true
        Task {
            let ok = await bridge.sendToDsh(text, sessionId: detail.id)
            if ok { draft = "" }
            sending = false
            await reload()
        }
    }
}

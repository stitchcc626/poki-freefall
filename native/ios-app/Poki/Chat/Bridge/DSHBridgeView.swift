import SwiftUI

/// Settings-like panel for the LAN DSH bridge: pairing fields, DSH online state, the DSH host's
/// sessions (read/send/stop from the phone), and this phone's own sessions, which DSH can list,
/// read and control through its poki_app tool.
struct DSHBridgeView: View {
    @Environment(ChatModel.self) private var chat
    @Environment(\.dismiss) private var dismiss
    @State private var bridge = DSHBridge.shared
    @State private var detail: DSHBridge.DSHSessionDetail?

    var body: some View {
        NavigationStack {
            List {
                connectionSection
                dshSessionsSection
                localSessionsSection
                if let error = bridge.lastError {
                    Section {
                        Text(verbatim: error)
                            .font(.allo(.footnote))
                            .foregroundStyle(Color.red)
                            .textSelection(.enabled)
                    } header: {
                        Text("Error")
                    }
                }
            }
            .navigationTitle("DSH Bridge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(item: $detail) { session in
                DSHSessionDetailView(detail: session)
            }
            .task {
                bridge.bind(chat: chat)
                bridge.refreshLocalSessions()
            }
            .onChange(of: chat.sessionID) { _, _ in bridge.refreshLocalSessions() }
        }
    }

    private var connectionSection: some View {
        Section {
            HStack {
                Circle()
                    .fill(bridge.dshOnline ? Color.green : (bridge.status == .connecting ? Color.orange : Color.secondary))
                    .frame(width: 10, height: 10)
                Text(verbatim: statusText)
                Spacer()
                if let seen = bridge.lastSeen, bridge.dshOnline {
                    Text(seen, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("dsh.bridge.status")
            TextField("DSH address", text: $bridge.host)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("dsh.bridge.host")
            TextField("Port", text: $bridge.port)
                .keyboardType(.numberPad)
                .accessibilityIdentifier("dsh.bridge.port")
            SecureField("Token", text: $bridge.token)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("dsh.bridge.token")
            Button {
                if bridge.status == .offline { bridge.connect(chat: chat) } else { bridge.disconnect() }
            } label: {
                Label(bridge.status == .offline ? "Connect" : "Disconnect",
                      systemImage: bridge.status == .offline ? "link" : "link.badge.plus")
            }
            .accessibilityIdentifier("dsh.bridge.connect")
            if bridge.status == .online {
                Text(verbatim: "DSH \(bridge.dshVersion.isEmpty ? "" : "v" + bridge.dshVersion)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Connection")
        } footer: {
            Text("Run the poki-dsh-bridge plugin on the computer, open DSH Bridge in the More menu on both sides, and fill in the address, port and token. The app connects out to DSH over the local network.")
        }
    }

    private var statusText: String {
        switch bridge.status {
        case .offline: return AppLocalization.text(LocalizedStringResource("DSH offline"))
        case .connecting: return AppLocalization.text(LocalizedStringResource("Connecting to DSH…"))
        case .online: return AppLocalization.text(LocalizedStringResource("DSH online"))
        }
    }

    private var dshSessionsSection: some View {
        Section {
            HStack {
                Button {
                    Task { await bridge.refreshSessions() }
                } label: {
                    Label("Refresh DSH sessions", systemImage: "arrow.clockwise")
                }
                .disabled(!bridge.dshOnline)
                Spacer()
                Button {
                    Task {
                        if let id = await bridge.newDshSession() {
                            detail = await bridge.fetchSession(id)
                        }
                    }
                } label: {
                    Label("New DSH session", systemImage: "plus")
                }
                .disabled(!bridge.dshOnline)
                if bridge.isRefreshing { ProgressView().controlSize(.small) }
            }
            if !bridge.dshOnline {
                Text("Connect to DSH to see its sessions.")
                    .font(.allo(.footnote))
                    .foregroundStyle(.secondary)
            } else if bridge.dshSessions.isEmpty {
                Text("No DSH sessions yet.")
                    .font(.allo(.footnote))
                    .foregroundStyle(.secondary)
            }
            ForEach(bridge.dshSessions) { session in
                Button {
                    Task { detail = await bridge.fetchSession(session.id) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "desktopcomputer")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(verbatim: session.title)
                                    .lineLimit(1)
                                    .foregroundStyle(Color(.label))
                                if session.running {
                                    Circle().fill(Color.green).frame(width: 7, height: 7)
                                }
                            }
                            Text(verbatim: sessionSubtitle(session))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dsh.session.\(session.id)")
            }
        } header: {
            Text("DSH sessions")
        } footer: {
            Text("Open a session to read its messages, send a new message, or stop its running task.")
        }
    }

    private func sessionSubtitle(_ session: DSHBridge.DSHSessionInfo) -> String {
        var parts: [String] = []
        if session.running { parts.append("Running") }
        if let updated = session.updatedAt { parts.append(updated.formatted(date: .abbreviated, time: .shortened)) }
        if let cwd = session.cwd, !cwd.isEmpty { parts.append(cwd) }
        return parts.joined(separator: " · ")
    }

    private var localSessionsSection: some View {
        Section {
            ForEach(bridge.localSessions) { session in
                Button {
                    bridge.openLocalSession(session.id)
                    bridge.refreshLocalSessions()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "iphone")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(verbatim: session.title)
                                    .lineLimit(1)
                                    .foregroundStyle(Color(.label))
                                if session.current {
                                    Text("Current")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            Text(verbatim: localSubtitle(session))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
                .disabled(session.current)
            }
        } header: {
            HStack {
                Text("Poki sessions on this iPhone")
                Spacer()
                Button("Refresh") { bridge.refreshLocalSessions() }
                    .font(.caption)
            }
        } footer: {
            Text("DSH can list, read, send messages to, stop and switch these sessions with its poki_app tool while this app is online.")
        }
    }

    private func localSubtitle(_ session: DSHBridge.LocalSessionInfo) -> String {
        var parts: [String] = [session.kind]
        if session.live { parts.append("Live") }
        if let updated = session.updatedAt { parts.append(updated.formatted(date: .abbreviated, time: .shortened)) }
        return parts.joined(separator: " · ")
    }
}

/// One DSH session: its messages, a composer that sends into the DSH session, and a Stop button.
struct DSHSessionDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @State var detail: DSHBridge.DSHSessionDetail
    @State private var bridge = DSHBridge.shared
    @State private var draft = ""
    @State private var sending = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    if detail.messages.isEmpty {
                        Text("This session has no text messages yet.")
                            .font(.allo(.footnote))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(detail.messages) { message in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(verbatim: roleLabel(message.role))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(message.role == "user" ? Color.accentColor : Color.secondary)
                                if let time = message.time {
                                    Text(time, style: .relative)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Text(verbatim: message.text)
                                .font(.allo(.footnote))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.plain)
                Divider()
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Message DSH…", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("dsh.detail.input")
                    Button {
                        send()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending || !bridge.dshOnline)
                    .accessibilityLabel(Text("Send"))
                    .accessibilityIdentifier("dsh.detail.send")
                }
                .padding(.horizontal, 12).padding(.top, 8)
                HStack {
                    Button {
                        Task { await reload() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .accessibilityIdentifier("dsh.detail.refresh")
                    Spacer()
                    Button(role: .destructive) {
                        Task {
                            await bridge.stopDshTask(sessionId: detail.id)
                            await reload()
                        }
                    } label: {
                        Label("Stop task", systemImage: "stop.circle")
                    }
                    .disabled(!detail.running)
                    .accessibilityIdentifier("dsh.detail.stop")
                }
                .font(.allo(.footnote))
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .navigationTitle(detail.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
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

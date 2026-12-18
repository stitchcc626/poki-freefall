import Foundation
import Observation
import UIKit

/// LAN WebSocket bridge from Poki on the iPhone to a running DSH host with the poki-dsh-bridge
/// plugin. The DSH plugin listens; this client connects with a host, port and token, keeps the
/// connection alive with heartbeats, and serves both directions: the phone can list/read/control
/// DSH sessions, and DSH can list/read/send/stop/switch modes on this app through the same socket.
@MainActor
@Observable
final class DSHBridge {
    static let shared = DSHBridge()

    enum ConnectionStatus: String, Sendable {
        case offline, connecting, online
    }

    struct DSHSessionInfo: Identifiable, Equatable, Sendable {
        let id: String
        var title: String
        var updatedAt: Date?
        var running: Bool
        var cwd: String?
    }

    struct DSHMessage: Identifiable, Equatable, Sendable {
        let id: String
        var role: String
        var text: String
        var time: Date?
        var kind: String?
    }

    struct DSHSessionDetail: Identifiable, Equatable, Sendable {
        let id: String
        var title: String
        var updatedAt: Date?
        var running: Bool
        var messages: [DSHMessage]
    }

    struct LocalSessionInfo: Identifiable, Equatable, Sendable {
        let id: String
        var title: String
        var updatedAt: Date?
        var kind: String
        var live: Bool
        var current: Bool
    }

    /// One file or photo chosen in the DSH chat composer. Sent as base64 inside dsh.message.send;
    /// the plugin turns images into image blocks and other files into DSH file-upload receipts.
    struct DSHAttachment: Identifiable, Equatable, Sendable {
        let id = UUID()
        let name: String
        let mediaType: String
        let data: Data
    }

    enum BridgeError: LocalizedError {
        case notConfigured
        case offline
        case timedOut(String)
        case server(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured: return AppLocalization.text(LocalizedStringResource("Fill in the DSH address, port and token first."))
            case .offline: return AppLocalization.text(LocalizedStringResource("DSH is not connected."))
            case .timedOut(let method): return AppLocalization.text(LocalizedStringResource("DSH did not answer \(method) in time."))
            case .server(let message): return message
            }
        }
    }

    // MARK: Settings (persisted like the other chat choices)

    static let hostKey = "dsh.bridge.host"
    static let portKey = "dsh.bridge.port"
    /// Where the token used to live: UserDefaults is backed up and readable at rest.
    static let legacyTokenKey = "dsh.bridge.token"
    /// The token's account in the app's Keychain service.
    static let tokenAccount = "dsh.bridge.token"
    private static let lastPhoneModeKey = "dsh.bridge.lastPhoneMode"
    private static let phoneModes: Set<String> = ["automation", "sandbox", "auto"]

    var host: String {
        didSet { UserDefaults.standard.set(host, forKey: Self.hostKey) }
    }
    var port: String {
        didSet { UserDefaults.standard.set(port, forKey: Self.portKey) }
    }
    /// The bridge token: kept in the Keychain, never in UserDefaults (backed up and readable at
    /// rest) and never in the URL (addresses end up in logs and in the plugin's activity list).
    var token: String {
        didSet {
            guard token != oldValue else { return }
            do {
                if token.isEmpty { Keychain.delete(Self.tokenAccount) }
                else { try Keychain.write(Data(token.utf8), account: Self.tokenAccount) }
            } catch {
                lastError = AppLocalization.text(LocalizedStringResource("The DSH token could not be saved in the keychain."))
                AppLog.shared.add("dsh-bridge", "token save failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Observable state

    private(set) var status: ConnectionStatus = .offline
    private(set) var lastError: String?
    /// Set when the address is plain ws://: the token and every message travel in clear text.
    private(set) var transportWarning: String?
    private(set) var dshVersion = ""
    private(set) var dshSessions: [DSHSessionInfo] = []
    private(set) var localSessions: [LocalSessionInfo] = []
    private(set) var lastSeen: Date?
    private(set) var isRefreshing = false
    private(set) var isSending = false

    /// The DSH session the chat workspace is showing. Kept in memory only (not persisted) so a
    /// fresh launch does not jump into the DSH tab; a stale id is resolved by the UI (most recent
    /// session) and by sendFromHome before a message is sent.
    private(set) var selectedSessionId: String?
    /// Bumped whenever a non-empty session is selected; the home sidebar observes it to open the
    /// DSH chat after a session is picked outside the DSH tab.
    private(set) var navigationNonce = 0
    /// The most recently loaded copy of the selected session, for the chat workspace and home views.
    private(set) var selectedSessionDetail: DSHSessionDetail?

    var dshOnline: Bool { status == .online }
    var deviceName: String { UIDevice.current.name }
    var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    @ObservationIgnored private weak var chat: ChatModel?
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var receiveTask: Task<Void, Never>?
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var selectionLoadTask: Task<Void, Never>?
    @ObservationIgnored private var pending: [String: CheckedContinuation<[String: Any], Error>] = [:]
    @ObservationIgnored private var pendingTimeouts: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var wantsConnection = false
    @ObservationIgnored private var lastPongAt: Date?

    private init() {
        let defaults = UserDefaults.standard
        host = defaults.string(forKey: Self.hostKey) ?? ""
        port = defaults.string(forKey: Self.portKey) ?? "48765"
        let saved = ((try? Keychain.read(Self.tokenAccount)) ?? nil).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        if !saved.isEmpty {
            token = saved
            defaults.removeObject(forKey: Self.legacyTokenKey)
        } else if let legacy = defaults.string(forKey: Self.legacyTokenKey), !legacy.isEmpty {
            // One-time move out of UserDefaults. The old copy is kept until the keychain takes it,
            // so a keychain failure cannot lose the token.
            token = legacy
            do {
                try Keychain.write(Data(legacy.utf8), account: Self.tokenAccount)
                defaults.removeObject(forKey: Self.legacyTokenKey)
            } catch {
                AppLog.shared.add("dsh-bridge", "token migration to the keychain failed: \(error.localizedDescription)")
            }
        } else {
            token = ""
        }
    }

    /// Called by the bridge UI so incoming DSH requests can act on the live chat.
    func bind(chat: ChatModel) {
        self.chat = chat
    }

    // MARK: Endpoint

    /// What is wrong with a plain-text bridge address, in the owner's words.
    static var plaintextWarning: String {
        AppLocalization.text(LocalizedStringResource("This connection is plain ws://: the token and every message can be read on the network. Use wss:// (a tunnel or an address with TLS) when you can."))
    }

    /// The socket to dial and the token to prove it with. The token never goes in the URL: the
    /// address is the part that ends up in logs and in the plugin's activity list. A bare host
    /// dials wss; ws is kept only when it is written out, and is warned about.
    func connection() -> (url: URL, token: String, plaintext: Bool)? {
        let rawHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawHost.isEmpty else { return nil }
        let portText = port.trimmingCharacters(in: .whitespacesAndNewlines)
        let portNumber = portText.isEmpty ? "48765" : portText
        let source: String
        if rawHost.contains("://") {
            source = rawHost
        } else if rawHost.contains(":") {
            source = "wss://" + rawHost
        } else {
            source = "wss://" + rawHost + ":" + portNumber
        }
        guard var components = URLComponents(string: source) else { return nil }
        if components.scheme == "http" { components.scheme = "ws" }
        if components.scheme == "https" { components.scheme = "wss" }
        guard let scheme = components.scheme?.lowercased(), scheme == "ws" || scheme == "wss" else { return nil }
        if components.path.isEmpty || components.path == "/" { components.path = "/ws" }
        // A token pasted in the address is moved to the header, not sent in the URL.
        var fromURL = ""
        if let items = components.queryItems {
            fromURL = items.first(where: { $0.name == "token" })?.value ?? ""
            let kept = items.filter { $0.name != "token" }
            components.queryItems = kept.isEmpty ? nil : kept
        }
        let typed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let used = typed.isEmpty ? fromURL : typed
        guard !used.isEmpty, let url = components.url else { return nil }
        return (url, used, scheme == "ws")
    }

    func endpointURL() -> URL? { connection()?.url }

    // MARK: Connect lifecycle

    func connect(chat: ChatModel) {
        self.chat = chat
        guard let target = connection() else {
            lastError = BridgeError.notConfigured.localizedDescription
            return
        }
        disconnect(reconnect: false)
        wantsConnection = true
        status = .connecting
        lastError = nil
        transportWarning = target.plaintext ? Self.plaintextWarning : nil
        if let warning = transportWarning { AppLog.shared.add("dsh-bridge", warning) }
        var handshake = URLRequest(url: target.url)
        handshake.setValue("Bearer \(target.token)", forHTTPHeaderField: "Authorization")
        let task = URLSession.shared.webSocketTask(with: handshake)
        socket = task
        task.resume()
        receiveLoop(task)
        Task { [weak self] in
            guard let self else { return }
            do {
                let payload = try await self.request("hello", ["deviceName": self.deviceName, "appVersion": self.appVersion])
                guard self.socket === task else { return }
                self.status = .online
                self.lastError = nil
                self.lastPongAt = Date()
                self.lastSeen = Date()
                self.dshVersion = (payload["dshVersion"] as? String) ?? ""
                self.startHeartbeat()
                await self.refreshSessions()
                // The settings page shows lastError: keep the plaintext warning there until the
                // next successful request replaces it (a warning row of its own is UI work). A
                // real error from the refresh stays as it is.
                if let warning = self.transportWarning, self.lastError == nil { self.lastError = warning }
            } catch {
                guard self.socket === task else { return }
                self.failConnection(error)
            }
        }
    }

    /// Stop the connection; automatic reconnect stops too.
    func disconnect() {
        disconnect(reconnect: false)
    }

    private func disconnect(reconnect: Bool) {
        if !reconnect { wantsConnection = false }
        receiveTask?.cancel(); receiveTask = nil
        heartbeatTask?.cancel(); heartbeatTask = nil
        reconnectTask?.cancel(); reconnectTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        failPending(BridgeError.offline)
        status = .offline
    }

    private func failConnection(_ error: Error) {
        lastError = error.localizedDescription
        status = .offline
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        failPending(error)
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard wantsConnection else { return }
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !Task.isCancelled, self.wantsConnection, let chat = self.chat else { return }
            self.connect(chat: chat)
        }
    }

    private func startHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let self, !Task.isCancelled else { return }
                do {
                    _ = try await self.request("ping", [:])
                    self.lastPongAt = Date()
                    self.lastSeen = Date()
                    if self.status != .online { self.status = .online }
                } catch {
                    if self.status == .online { self.failConnection(error) }
                }
            }
        }
    }

    private func receiveLoop(_ task: URLSessionWebSocketTask) {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self, self.socket === task else { return }
                    self.handle(message)
                } catch {
                    guard let self, self.socket === task else { return }
                    self.failConnection(error)
                    return
                }
            }
        }
    }

    // MARK: Frames

    private func sendRaw(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        socket?.send(.string(text)) { _ in }
    }

    private func failPending(_ error: Error) {
        let waiters = pending
        pending.removeAll()
        let timeouts = pendingTimeouts
        pendingTimeouts.removeAll()
        for task in timeouts.values { task.cancel() }
        for (_, continuation) in waiters {
            continuation.resume(throwing: error)
        }
    }

    /// One request to the DSH plugin. Every request has its own id; the response resumes the waiter.
    func request(_ method: String, _ payload: [String: Any] = [:], timeout: TimeInterval = 15) async throws -> [String: Any] {
        guard socket != nil else { throw BridgeError.offline }
        let id = "app-" + UUID().uuidString
        let envelope: [String: Any] = ["v": 1, "type": "request", "id": id, "method": method, "payload": payload]
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: Any], Error>) in
            pending[id] = continuation
            sendRaw(envelope)
            // Kept so a response cancels it: otherwise every answered request left one sleeping
            // task behind (about nine at steady state with the 1.7 s session polling).
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(1, timeout) * 1_000_000_000))
                guard !Task.isCancelled, let self, let waiter = self.pending.removeValue(forKey: id) else { return }
                self.pendingTimeouts.removeValue(forKey: id)
                waiter.resume(throwing: BridgeError.timedOut(method))
            }
            pendingTimeouts[id] = timeoutTask
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data?
        switch message {
        case .string(let text): data = text.data(using: .utf8)
        case .data(let bytes): data = bytes
        @unknown default: data = nil
        }
        guard let data,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = object["type"] as? String else { return }
        switch type {
        case "response": handleResponse(object)
        case "request": handleServerRequest(object)
        case "event": handleEvent(object)
        default: break
        }
    }

    private func handleResponse(_ object: [String: Any]) {
        guard let replyTo = object["replyTo"] as? String, let continuation = pending.removeValue(forKey: replyTo) else { return }
        pendingTimeouts.removeValue(forKey: replyTo)?.cancel()
        let ok = (object["ok"] as? Bool) ?? false
        if ok {
            continuation.resume(returning: (object["payload"] as? [String: Any]) ?? [:])
        } else {
            let message = ((object["error"] as? [String: Any])?["message"] as? String) ?? "DSH error"
            continuation.resume(throwing: BridgeError.server(message))
        }
    }

    private func handleEvent(_ object: [String: Any]) {
        lastSeen = Date()
        if let event = object["event"] as? String, event == "bridge.presence" {
            let payload = object["payload"] as? [String: Any] ?? [:]
            if (payload["appOnline"] as? Bool) == true { lastSeen = Date() }
        }
    }

    private func sendResponse(_ id: String, ok: Bool, payload: [String: Any] = [:], error: String? = nil) {
        var object: [String: Any] = ["v": 1, "type": "response", "replyTo": id, "ok": ok]
        if ok { object["payload"] = payload }
        else { object["error"] = ["code": "internal", "message": error ?? "error"] }
        sendRaw(object)
    }

    // MARK: Server to App requests

    private func handleServerRequest(_ object: [String: Any]) {
        guard let id = object["id"] as? String, let method = object["method"] as? String else { return }
        let payload = (object["payload"] as? [String: Any]) ?? [:]
        let response = handleAppRequest(method: method, payload: payload)
        sendResponse(id, ok: response.ok, payload: response.payload, error: response.error)
    }

    private func handleAppRequest(method: String, payload: [String: Any]) -> (ok: Bool, payload: [String: Any], error: String?) {
        guard let chat else { return (false, [:], AppLocalization.text(LocalizedStringResource("The Poki chat is not available yet."))) }
        switch method {
        case "app.ping":
            return (true, ["time": Self.millis(Date())], nil)
        case "app.status":
            return (true, [
                "online": true,
                "mode": phoneModeRawValue(),
                "running": chat.running,
                "sessionId": chat.sessionID,
                "appVersion": appVersion,
                "deviceName": deviceName,
            ], nil)
        case "app.sessions.list":
            let sessions = SessionStore.shared.ordered.prefix(200).map { session -> [String: Any] in
                [
                    "id": session.id,
                    "title": session.name,
                    "updatedAt": Self.millis(session.updated),
                    "kind": session.kind.rawValue,
                    "live": session.live,
                    "current": session.id == chat.sessionID,
                    "running": session.id == chat.sessionID && chat.running,
                ]
            }
            return (true, ["sessions": Array(sessions)], nil)
        case "app.session.get":
            guard let sessionID = payload["sessionId"] as? String, !sessionID.isEmpty else {
                return (false, [:], "sessionId is required")
            }
            let live = sessionID == chat.sessionID
            let saved = SessionStore.shared.session(sessionID)
            guard live || saved != nil else { return (false, [:], "session not found: \(sessionID)") }
            let entries = live ? chat.entries : (saved?.entries ?? [])
            let messages = Self.messages(from: entries)
            let title = live ? chat.sessionID : (saved?.name ?? "Session")
            let updated = (live ? Date() : saved?.updated) ?? Date()
            return (true, ["session": [
                "id": sessionID,
                "title": title,
                "updatedAt": Self.millis(updated),
                "kind": saved?.kind.rawValue ?? "poki",
                "messages": messages,
            ]], nil)
        case "app.message.send":
            guard let text = (payload["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return (false, [:], "text is required")
            }
            if let sessionID = payload["sessionId"] as? String, !sessionID.isEmpty, sessionID != chat.sessionID {
                guard !chat.running else { return (false, [:], "Poki is already running a task.") }
                guard let saved = SessionStore.shared.session(sessionID) else { return (false, [:], "session not found: \(sessionID)") }
                chat.restore(saved)
            }
            guard !chat.running else { return (false, [:], "Poki is already running a task.") }
            chat.send(text, attachments: [])
            return (true, ["accepted": true, "sessionId": chat.sessionID], nil)
        case "app.task.stop":
            chat.stop()
            return (true, ["accepted": true], nil)
        case "app.mode.set":
            // Only the three phone execution modes are valid here. ChatMode may also carry a
            // remote-DSH mode for this app's own UI; that is not something DSH can select remotely.
            guard let raw = payload["mode"] as? String,
                  Self.phoneModes.contains(raw),
                  let mode = ChatMode(rawValue: raw) else {
                return (false, [:], "mode must be automation, sandbox or auto")
            }
            ChatMode.current = mode
            rememberPhoneMode(raw)
            return (true, ["mode": raw], nil)
        case "app.mode.get":
            return (true, ["mode": phoneModeRawValue()], nil)
        default:
            return (false, [:], "unknown method: \(method)")
        }
    }

    // MARK: Phone execution mode

    private func rememberPhoneMode(_ raw: String) {
        guard Self.phoneModes.contains(raw) else { return }
        UserDefaults.standard.set(raw, forKey: Self.lastPhoneModeKey)
    }

    /// The phone execution mode DSH may see. When this app is showing its own remote-DSH mode,
    /// report the last real phone execution mode (default auto) instead of that UI mode.
    private func phoneModeRawValue() -> String {
        let current = ChatMode.current.rawValue
        if Self.phoneModes.contains(current) {
            rememberPhoneMode(current)
            return current
        }
        let remembered = UserDefaults.standard.string(forKey: Self.lastPhoneModeKey) ?? ""
        return Self.phoneModes.contains(remembered) ? remembered : "auto"
    }

    // MARK: Phone-side methods (DSH sessions)

    /// Pick the DSH session shown in the chat workspace. Empty/nil clears the selection; a non-empty
    /// id bumps navigationNonce and starts loading that session in the background.
    func selectSession(_ id: String?) {
        let trimmed = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let next = trimmed.isEmpty ? nil : trimmed
        let changed = next != selectedSessionId
        selectedSessionId = next
        if changed { selectedSessionDetail = nil }
        selectionLoadTask?.cancel()
        selectionLoadTask = nil
        guard let next else { return }
        navigationNonce += 1
        guard dshOnline else { return }
        selectionLoadTask = Task { [weak self] in
            guard let self else { return }
            let detail = await self.fetchSession(next, maxMessages: 120)
            guard !Task.isCancelled, self.selectedSessionId == next, let detail else { return }
            if self.selectedSessionDetail != detail { self.selectedSessionDetail = detail }
        }
    }

    /// Load the selected session now and cache it; returns nil when nothing is selected or the
    /// request fails (leaving the previous detail visible).
    @discardableResult
    func loadSelectedSession(maxMessages: Int = 120) async -> DSHSessionDetail? {
        guard let id = selectedSessionId else { return nil }
        let detail = await fetchSession(id, maxMessages: maxMessages)
        guard let detail else { return nil }
        // The session loop refetches every 1.7 s. Observation has no equality check, so
        // assigning an unchanged detail would still invalidate every view that reads it and
        // rebuild the whole transcript; publish only real changes.
        if selectedSessionId == id, selectedSessionDetail != detail {
            selectedSessionDetail = detail
        }
        return detail
    }

    private var sessionsByActivity: [DSHSessionInfo] {
        dshSessions.sorted { a, b in
            if a.running != b.running { return a.running && !b.running }
            return (a.updatedAt ?? .distantPast) > (b.updatedAt ?? .distantPast)
        }
    }

    /// Send text into DSH from the home screen. With no valid selection it picks the most active
    /// session, or creates a new one; then it sends and refreshes the session and its messages.
    @discardableResult
    func sendFromHome(_ text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard dshOnline else {
            lastError = BridgeError.offline.localizedDescription
            return false
        }
        var target = selectedSessionId
        let valid = target.map { id in dshSessions.contains(where: { $0.id == id }) } ?? false
        if !valid {
            await refreshSessions()
            if let recent = sessionsByActivity.first {
                selectSession(recent.id)
                target = recent.id
            } else if let created = await newDshSession() {
                selectSession(created)
                target = created
            } else {
                if lastError == nil {
                    lastError = AppLocalization.text(LocalizedStringResource("No DSH session is available to send to."))
                }
                return false
            }
        }
        let ok = await sendToDsh(trimmed, sessionId: target)
        if ok {
            _ = await loadSelectedSession(maxMessages: 120)
            await refreshSessions()
        }
        return ok
    }

    func refreshSessions() async {
        guard dshOnline else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let payload = try await request("dsh.sessions.list")
            let raw = (payload["sessions"] as? [[String: Any]]) ?? []
            dshSessions = raw.compactMap { item in
                guard let id = item["id"] as? String else { return nil }
                return DSHSessionInfo(
                    id: id,
                    title: (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id,
                    updatedAt: Self.date(fromMillis: item["updatedAt"]),
                    running: (item["running"] as? Bool) ?? false,
                    cwd: item["cwd"] as? String
                )
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func fetchSession(_ id: String, maxMessages: Int = 120) async -> DSHSessionDetail? {
        do {
            let payload = try await request("dsh.session.get", ["sessionId": id, "maxMessages": maxMessages])
            guard let session = payload["session"] as? [String: Any] else { return nil }
            let messages = (session["messages"] as? [[String: Any]] ?? []).compactMap { item -> DSHMessage? in
                guard let text = item["text"] as? String else { return nil }
                let role = ((item["role"] as? String) ?? "assistant").lowercased()
                guard ["user", "assistant", "tool"].contains(role) else { return nil }
                let kind = (item["kind"] as? String)?.lowercased() ?? ""
                if kind.contains("system") { return nil }
                return DSHMessage(
                    id: Self.messageID(item),
                    role: role,
                    text: text,
                    time: Self.date(fromMillis: item["time"]),
                    kind: item["kind"] as? String
                )
            }
            lastError = nil
            return DSHSessionDetail(
                id: (session["id"] as? String) ?? id,
                title: (session["title"] as? String) ?? id,
                updatedAt: Self.date(fromMillis: session["updatedAt"]),
                running: (session["running"] as? Bool) ?? false,
                messages: messages
            )
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// Send text and/or attachments to a DSH session. Attachments travel as base64 in the same
    /// protocol v1 request; DSH itself receives proper image/file prompt content blocks.
    func sendToDsh(_ text: String, sessionId: String?, files: [DSHAttachment] = []) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !files.isEmpty, dshOnline else { return false }
        isSending = true
        defer { isSending = false }
        var payload: [String: Any] = ["text": trimmed, "mode": "queue"]
        if let sessionId, !sessionId.isEmpty { payload["sessionId"] = sessionId }
        if !files.isEmpty {
            payload["files"] = files.map { file in
                ["name": file.name, "mediaType": file.mediaType, "data": file.data.base64EncodedString()]
            }
        }
        do {
            _ = try await request("dsh.message.send", payload, timeout: files.isEmpty ? 15 : 45)
            lastError = nil
            await refreshSessions()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func newDshSession() async -> String? {
        do {
            let payload = try await request("dsh.session.new")
            await refreshSessions()
            return payload["sessionId"] as? String
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func stopDshTask(sessionId: String) async {
        do {
            _ = try await request("dsh.task.stop", ["sessionId": sessionId])
            await refreshSessions()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func refreshLocalSessions() {
        guard let chat else { return }
        localSessions = SessionStore.shared.ordered.prefix(200).map { session in
            LocalSessionInfo(id: session.id, title: session.name, updatedAt: session.updated,
                             kind: session.kind.rawValue, live: session.live, current: session.id == chat.sessionID)
        }
    }

    func openLocalSession(_ id: String) {
        guard let chat, let saved = SessionStore.shared.session(id), !chat.running else { return }
        chat.restore(saved)
        refreshLocalSessions()
    }

    // MARK: Message extraction

    private static func messages(from entries: [ChatEntry]) -> [[String: Any]] {
        var result: [[String: Any]] = []
        for entry in entries {
            guard let (role, text) = roleAndText(entry.kind) else { continue }
            let body = String(text.prefix(8000))
            result.append([
                "seq": result.count,
                "role": role,
                "text": body,
                "time": millis(entry.at),
                "kind": "chat",
            ])
        }
        if result.count > 300 { result = Array(result.suffix(300)) }
        return result
    }

    private static func roleAndText(_ kind: ChatEntry.Kind) -> (String, String)? {
        switch kind {
        case .you(let text, _): return ("user", text)
        case .poki(let text): return ("assistant", text)
        case .answer(let text): return ("user", text)
        case .question(let question): return ("assistant", question.text)
        case .request(let text, _): return ("user", text)
        case .step(let text, _): return ("tool", text)
        case .sandbox(let command): return ("tool", command.command)
        default: return nil
        }
    }

    private static func millis(_ date: Date) -> Double { date.timeIntervalSince1970 * 1000 }
    private static func date(fromMillis value: Any?) -> Date? {
        if let number = value as? NSNumber { return Date(timeIntervalSince1970: number.doubleValue / 1000) }
        return nil
    }

    /// Stable identity for one DSH message. `dsh.session.get` returns the newest window of a
    /// session, so an array index is not an identity: whenever the window slides, every index
    /// changes and SwiftUI rebuilds every row. The bridge numbers each message event with
    /// `seq`, which stays the same for the life of the message; prefer it, then an explicit id,
    /// then content fields (never the index).
    private static func messageID(_ item: [String: Any]) -> String {
        if let seq = item["seq"] as? NSNumber { return "seq-" + seq.stringValue }
        if let seq = item["seq"] as? String, !seq.isEmpty { return "seq-" + seq }
        if let raw = item["id"] as? String, !raw.isEmpty { return "id-" + raw }
        let role = (item["role"] as? String) ?? "assistant"
        let time = (item["time"] as? NSNumber)?.stringValue ?? "0"
        let text = (item["text"] as? String) ?? ""
        return "text-" + role + "-" + time + "-" + String(text.prefix(120))
    }
}

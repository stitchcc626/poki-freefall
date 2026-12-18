import Foundation
import PokiCore

/// Linux Foundation's WebSocket needs a libcurl built with WebSockets, which the Swift images lack,
/// so on Linux the socket is a `node ws-bridge.mjs <url>` child: one JSON string per line each way.
/// On the phone PokiCore uses URLSession's WebSocket instead.
final class NodeSocketFactory: WebSocketFactory, @unchecked Sendable {
    let node: String, bridge: String
    init(node: String, bridge: String) { self.node = node; self.bridge = bridge }
    func connect(to url: URL) async throws -> WebSocketConnection {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: node)
        process.arguments = [bridge, url.absoluteString]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        let socket = NodeSocket(process: process, input: input.fileHandleForWriting, output: output.fileHandleForReading)
        let opened: String
        do {
            opened = try await socket.receive()
        } catch {
            socket.close(code: 1002, reason: "handshake failed")
            throw error
        }
        guard opened == "\u{0}open" else {
            socket.close(code: 1002, reason: opened)
            throw NSError(domain: "ws-bridge", code: 1, userInfo: [NSLocalizedDescriptionKey: opened])
        }
        return socket
    }
}

final class NodeSocket: WebSocketConnection, @unchecked Sendable {
    let process: Process, input: FileHandle
    private let lines = LinesBox()
    init(process: Process, input: FileHandle, output: FileHandle) {
        self.process = process
        self.input = input
        output.readabilityHandler = { [lines] handle in
            let data = handle.availableData
            if data.isEmpty { lines.finish(); handle.readabilityHandler = nil } else { lines.add(data) }
        }
    }
    func send(_ text: String) async throws {
        let line = String(decoding: try JSONEncoder().encode(text), as: UTF8.self) + "\n"
        try input.write(contentsOf: Data(line.utf8))
    }
    func receive() async throws -> String {
        guard let line = await lines.next() else { throw NSError(domain: "ws-bridge", code: 2, userInfo: [NSLocalizedDescriptionKey: "closed"]) }
        return try JSONDecoder().decode(String.self, from: Data(line.utf8))
    }
    func close(code: Int, reason: String) {
        // Do not leave the child behind, and do not block forever on one that ignores SIGTERM.
        if process.isRunning { process.terminate() }
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        if process.isRunning { process.interrupt() }
        lines.finish()
        try? input.close()
    }
}

/// Lines from the child, handed to waiting readers in the order they asked.
final class LinesBox: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data(), ready: [String] = [], waiters: [CheckedContinuation<String?, Never>] = [], done = false
    func add(_ data: Data) {
        var resume: [(CheckedContinuation<String?, Never>, String?)] = []
        lock.lock()
        if !done {
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 10) {
                ready.append(String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self))
                buffer.removeSubrange(buffer.startIndex...newline)
            }
            // Every complete line goes to the oldest waiting reader, never to one slot that a
            // second concurrent receive() could overwrite.
            while !ready.isEmpty, !waiters.isEmpty { resume.append((waiters.removeFirst(), ready.removeFirst())) }
        }
        lock.unlock()
        for (c, line) in resume { c.resume(returning: line) }
    }
    func finish() {
        var resume: [(CheckedContinuation<String?, Never>, String?)] = []
        lock.lock()
        done = true
        while !waiters.isEmpty { resume.append((waiters.removeFirst(), ready.isEmpty ? nil : ready.removeFirst())) }
        lock.unlock()
        for (c, line) in resume { c.resume(returning: line) }
    }
    func next() async -> String? {
        await withCheckedContinuation { c in
            var decided = false
            var line: String?
            lock.lock()
            if !ready.isEmpty { line = ready.removeFirst(); decided = true }
            else if done { decided = true }
            else { waiters.append(c) }
            lock.unlock()
            if decided { c.resume(returning: line) }
        }
    }
}

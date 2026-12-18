import Foundation
import XCTest
@testable import PokiCore

/// Iteration 3 (IOS-C-03): a request is registered before its task starts, so a fast answer is
/// still sent, and a cancel that arrives first is not lost.
final class RelayInflightTests: XCTestCase {
    func testACancelBeforeTheTaskIsAttachedStillCancelsIt() {
        let slot = InflightRequest()
        slot.cancel()
        let task = Task<Void, Never> { do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch {} }
        slot.attach(task)
        XCTAssertTrue(task.isCancelled)
    }

    func testACancelAfterTheTaskIsAttachedCancelsIt() {
        let slot = InflightRequest()
        let task = Task<Void, Never> { do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch {} }
        slot.attach(task)
        slot.cancel()
        XCTAssertTrue(task.isCancelled)
    }

    /// The answer of an instant handler must reach the relay for every request, and no finished
    /// task may be left behind in the table.
    func testEveryFastAnswerIsSentOverTheRelay() async throws {
        let host = FakeHost()
        let sockets = FakeSockets()
        let answered = LockedBox(0)
        let client = RelayClient(baseURL: testRelay.phoneURL, host: host, factory: sockets,
                                 handler: { request in
                                     answered.update { $0 += 1 }
                                     return RelayResponse(id: request.id, status: 200, headers: ["content-type": "application/json"], body: "{}")
                                 },
                                 emit: { _ in })
        client.start()
        defer { client.stop() }
        let connected = await eventually(3) { !sockets.sockets.value.isEmpty }
        XCTAssertTrue(connected)
        let socket = sockets.sockets.value[0]
        socket.push((["t": "challenge", "nonce": .string(Data(repeating: 1, count: 32).base64EncodedString())] as JSON).serialized())
        let shook = await eventually(3) { socket.sent.contains { $0.contains("\"t\":\"hello\"") } }
        XCTAssertTrue(shook)
        socket.push((["t": "ready", "max_body": 4_194_304] as JSON).serialized())
        let count = 300
        for i in 0..<count {
            socket.push((["t": "req", "id": .string("r\(i)"), "method": "POST", "headers": ["content-type": "application/json"], "body": "{}"] as JSON).serialized())
        }
        let all = await eventually(10) { socket.sent.filter { $0.contains("\"t\":\"res\"") }.count == count }
        XCTAssertTrue(all, "sent \(socket.sent.filter { $0.contains("\"t\":\"res\"") }.count) of \(count)")
        XCTAssertEqual(answered.value, count)
    }
}

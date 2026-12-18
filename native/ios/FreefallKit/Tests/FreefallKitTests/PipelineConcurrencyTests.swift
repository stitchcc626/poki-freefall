import Foundation
import XCTest
@testable import FreefallKit

/// Iteration 3 (IOS-C-02, IOS-C-07): a cancelled run or an expired timeout must not wait for
/// work that ignores cancellation, and closing the stream must not drop a verdict that is ready.
final class PipelineConcurrencyTests: XCTestCase {
    /// Records the commands that ran, in order, from several tasks.
    private final class OrderBox: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [Int] = []
        func append(_ value: Int) { lock.lock(); storage.append(value); lock.unlock() }
        var values: [Int] { lock.lock(); defer { lock.unlock() }; return storage }
    }

    /// The probe from the audit: a risk check that blocks for 1.2 s and ignores cancellation.
    func testACancelledRunDoesNotWaitForARiskCheckThatIgnoresCancellation() async {
        let runner = PipelinedCommandRunner(
            assess: { _ in
                Thread.sleep(forTimeInterval: 1.2)
                return .allow
            },
            execute: { _ in })
        let task = Task { await runner.run(chunks: [TimedTextChunk(text: "tap 1 2\n", delayMs: 0)]) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        let began = Date()
        task.cancel()
        let metrics = await task.value
        let took = Date().timeIntervalSince(began)
        XCTAssertLessThan(took, 0.5, "a cancelled run waited \(took) s for its risk check")
        XCTAssertTrue(metrics.cancelled)
    }

    /// The probe from the audit: withTimeout(50 ms) around a 600 ms operation that ignores cancellation.
    func testATimeoutDoesNotWaitForAnOperationThatIgnoresCancellation() async {
        let began = Date()
        let answer = await FastSlowRouter.withTimeout(50) { () -> Int in
            Thread.sleep(forTimeInterval: 0.6)
            return 7
        }
        let took = Date().timeIntervalSince(began)
        XCTAssertNil(answer)
        XCTAssertLessThan(took, 0.2, "withTimeout(50 ms) took \(took) s")
    }

    func testATimeoutReturnsTheAnswerWhenItComesFirst() async {
        let answer = await FastSlowRouter.withTimeout(5_000) { 42 }
        XCTAssertEqual(answer, 42)
    }

    func testACancelledTimeoutAnswersAtOnce() async {
        let task = Task {
            await FastSlowRouter.withTimeout(5_000) { () -> Int in
                Thread.sleep(forTimeInterval: 0.6)
                return 1
            }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        let began = Date()
        task.cancel()
        let answer = await task.value
        XCTAssertNil(answer)
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.2)
    }

    /// A malformed line is a failed command, not a hole in the sequence: the next command still runs.
    func testAMalformedLineDoesNotDropTheCommandsAfterIt() async {
        let ran = OrderBox()
        let runner = PipelinedCommandRunner(
            assess: { _ in .allow },
            execute: { command in ran.append(command.sequence) })
        let metrics = await runner.run(chunks: [TimedTextChunk(text: "\"\"\ntap 1 2\n", delayMs: 0)])
        XCTAssertEqual(ran.values, [0])
        XCTAssertEqual(metrics.allowed, 1)
    }

    func testAParseErrorLeavesNoGapInTheSequence() {
        let results = CommandStreamParser.parseScript("\"\"\ntap 1 2\n")
        XCTAssertEqual(results.count, 2)
        guard case .failure = results[0], case .success(let command) = results[1] else {
            return XCTFail("expected one failure and one command")
        }
        XCTAssertEqual(command.sequence, 0)
    }

    /// Close and a finishing verdict meet each other: every allowed command must still run, in order.
    func testEveryAllowedCommandRunsWhileTheStreamCloses() async {
        let count = 10
        for round in 0..<100 {
            let ran = OrderBox()
            let runner = PipelinedCommandRunner(
                assess: { _ in .allow },
                execute: { command in ran.append(command.sequence) })
            let chunks = (0..<count).map { TimedTextChunk(text: "tap \($0) 0\n", delayMs: 0) }
            let metrics = await runner.run(chunks: chunks)
            XCTAssertEqual(ran.values, Array(0..<count), "round \(round)")
            XCTAssertEqual(metrics.allowed, count, "round \(round)")
        }
    }
}

import XCTest
@testable import FreefallKit

final class CommandStreamTests: XCTestCase {
    func testLinesAreEmittedAsSoonAsTheyComplete() {
        var parser = CommandStreamParser()
        let firstLine = parser.feed("tap 100 200\nwa")
        XCTAssertEqual(firstLine.count, 1)
        XCTAssertTrue(parser.feed("").isEmpty)
        let more = parser.feed("it 50\ntype \"hello world\"\n")
        XCTAssertEqual(more.count, 2)
        guard case .success(let a)? = more.first, case .success(let b)? = more.last else { return XCTFail("not parsed") }
        XCTAssertEqual(a.verb, "wait")
        XCTAssertEqual(a.arguments, ["50"])
        XCTAssertEqual(b.arguments, ["hello world"])
        var tail = parser.feed("back")
        XCTAssertTrue(tail.isEmpty)
        tail.append(contentsOf: parser.finish())
        XCTAssertEqual(tail.count, 1)
        guard case .success(let c)? = tail.first else { return XCTFail("not parsed") }
        XCTAssertEqual(c.verb, "back")
        XCTAssertEqual(c.sequence, 3)
    }

    func testChunkBoundariesDoNotChangeTheCommands() {
        let script = "tap 1 2\ntype \"a \\\"b\\\" c\"\nscroll down 2\n# comment\n\ndone \"ok\"\n"
        let whole = CommandStreamParser.parseScript(script).compactMap { try? $0.get() }
        var parser = CommandStreamParser()
        var streamed: [FreefallCommand] = []
        for ch in script { streamed.append(contentsOf: parser.feed(String(ch)).compactMap { try? $0.get() }) }
        streamed.append(contentsOf: parser.finish().compactMap { try? $0.get() })
        XCTAssertEqual(whole.count, 4)
        XCTAssertEqual(streamed.map(\.canonical), whole.map(\.canonical))
        XCTAssertEqual(whole[1].arguments.first, "a \"b\" c")
    }

    func testUnterminatedQuoteIsAnError() {
        let results = CommandStreamParser.parseScript("type \"oops\n")
        XCTAssertEqual(results.count, 1)
        guard case .failure(let error)? = results.first else { return XCTFail("expected failure") }
        XCTAssertEqual(error, .unterminatedQuote)
    }

    func testANewlineInsideQuotesStaysInTheArgument() {
        let results = CommandStreamParser.parseScript("type \"a\rb\"\ntap 1 2\n")
        XCTAssertEqual(results.count, 2)
        guard case .success(let first) = results[0], case .success(let second) = results[1] else { return XCTFail("expected two commands") }
        XCTAssertEqual(first.arguments, ["a\rb"])
        XCTAssertEqual(second.verb, "tap")
    }

    func testAnOverlongLineIsDroppedInsteadOfGrowingForever() {
        var parser = CommandStreamParser()
        let chunk = String(repeating: "a", count: 4096)
        var results: [Result<FreefallCommand, CommandParseError>] = []
        for _ in 0..<300 { results.append(contentsOf: parser.feed(chunk)) }
        XCTAssertEqual(results.count, 1)
        guard case .failure(let error) = results[0] else { return XCTFail("expected the oversized line to fail") }
        XCTAssertEqual(error, .lineTooLong)
        // The parser recovers at the next newline.
        let after = parser.feed("\ntap 1 2\n")
        XCTAssertEqual(after.count, 1)
        guard case .success(let command) = after[0] else { return XCTFail("expected recovery") }
        XCTAssertEqual(command.verb, "tap")
    }

    func testCanonicalQuotesArgumentsThatNeedIt() {
        let command = FreefallCommand(sequence: 0, verb: "type", arguments: ["hello world"], raw: "")
        XCTAssertEqual(command.canonical, "type \"hello world\"")
    }
}

final class InstantCommandTests: XCTestCase {
    func testEnglishAndChineseInstantCommands() {
        XCTAssertEqual(InstantCommandMatcher.match("scroll down"), .scroll(direction: "down", amount: 1))
        XCTAssertEqual(InstantCommandMatcher.match("scroll up 3"), .scroll(direction: "up", amount: 3))
        XCTAssertEqual(InstantCommandMatcher.match("向下滚动"), .scroll(direction: "down", amount: 1))
        XCTAssertEqual(InstantCommandMatcher.match("往上滚 2 次"), .scroll(direction: "up", amount: 2))
        XCTAssertEqual(InstantCommandMatcher.match("Back!"), .back)
        XCTAssertEqual(InstantCommandMatcher.match("返回"), .back)
        XCTAssertEqual(InstantCommandMatcher.match("回到桌面"), .home)
        XCTAssertEqual(InstantCommandMatcher.match("next tab"), .press(keys: "cmd+tab"))
        XCTAssertEqual(InstantCommandMatcher.match("zoom out"), .press(keys: "cmd+-"))
        XCTAssertEqual(InstantCommandMatcher.match("open Safari"), .open("Safari"))
        XCTAssertEqual(InstantCommandMatcher.match("打开 Safari"), .open("Safari"))
        XCTAssertEqual(InstantCommandMatcher.match("type \"see you at 5\""), .type("see you at 5"))
        XCTAssertEqual(InstantCommandMatcher.match("输入 你好"), .type("你好"))
        XCTAssertEqual(InstantCommandMatcher.match("wait 2s"), .wait(ms: 2000))
        XCTAssertEqual(InstantCommandMatcher.match("等待 500 毫秒"), .wait(ms: 500))
        XCTAssertNil(InstantCommandMatcher.match("check tomorrow's weather and book a table"))
    }

    func testCanonicalLinesRoundTripThroughTheParser() {
        let command = InstantCommand.type("hello world")
        XCTAssertEqual(command.line, "type \"hello world\"")
        let parsed = try? CommandStreamParser.parseLine(command.line, sequence: 0)
        XCTAssertEqual(parsed?.verb, "type")
        XCTAssertEqual(parsed?.arguments, ["hello world"])
    }
}

final class PipelineTests: XCTestCase {
    private let script = ["tap 120 240", "type \"hello world\"", "scroll down 1", "wait 40", "tap 300 640", "done \"ok\""]

    private func chunks(_ lines: [String], delayMs: Int) -> [TimedTextChunk] {
        lines.map { TimedTextChunk(text: $0 + "\n", delayMs: delayMs) }
    }

    func testCommandsExecuteInOrderWhileTheReplyIsStillArriving() async {
        let order = OrderBox()
        let runner = PipelinedCommandRunner(
            assess: { _ in try? await Task.sleep(nanoseconds: 150_000_000); return .allow },
            execute: { cmd in
                order.append(cmd.sequence)
                try? await Task.sleep(nanoseconds: 40_000_000)
            })
        let metrics = await runner.run(chunks: chunks(script, delayMs: 100))
        XCTAssertEqual(order.values, Array(0..<script.count))
        XCTAssertEqual(metrics.commands, script.count)
        XCTAssertEqual(metrics.allowed, script.count)
        XCTAssertEqual(metrics.denied, 0)
        XCTAssertFalse(metrics.cancelled)
        XCTAssertEqual(metrics.riskStartedBeforeStreamEnd, script.count)
        XCTAssertGreaterThanOrEqual(metrics.executedBeforeStreamEnd, 2)
        XCTAssertGreaterThan(metrics.overlapRatio, 0.3)
        XCTAssertGreaterThan(metrics.peakRiskInFlight, 1)
        XCTAssertLessThan(metrics.firstCommandLatencyMs ?? 9999, 400)
        XCTAssertLessThan(metrics.totalMs, 1000)
        XCTAssertLessThan(metrics.totalMs, metrics.streamDurationMs + Double(script.count) * 120 - 200)
    }

    func testDeniedCommandsNeverExecute() async {
        let order = OrderBox()
        let runner = PipelinedCommandRunner(
            assess: { cmd in cmd.sequence == 1 ? .deny("blocked") : .allow },
            execute: { cmd in order.append(cmd.sequence) },
            now: { 0 })
        let metrics = await runner.run(chunks: chunks(script, delayMs: 0), sleep: { _ in })
        XCTAssertEqual(order.values, [0, 2, 3, 4, 5])
        XCTAssertEqual(metrics.denied, 1)
        XCTAssertEqual(metrics.allowed, 5)
    }

    func testCancelStopsExecutionAndReturnsPromptly() async {
        let order = OrderBox()
        let longChunks = (0..<20).map { TimedTextChunk(text: "tap \($0) 0\n", delayMs: 300) }
        let runner = PipelinedCommandRunner(
            assess: { _ in .allow },
            execute: { cmd in order.append(cmd.sequence) })
        let task = Task { await runner.run(chunks: longChunks) }
        try? await Task.sleep(nanoseconds: 120_000_000)
        task.cancel()
        let metrics = await task.value
        XCTAssertTrue(metrics.cancelled)
        XCTAssertLessThan(metrics.totalMs, 1500)
        XCTAssertLessThan(order.values.count, 5)
    }

}

final class DecisionRoutingTests: XCTestCase {
    struct FixedFast: DecisionProvider {
        var name: String { "fixed-fast" }
        var decision: QuickDecision
        var delayMs: Int
        func decide(_ request: DecisionRequest) async throws -> QuickDecision {
            if delayMs > 0 { try await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000) }
            return decision
        }
    }

    func testQuickQuestionsTakeTheFastRoute() async {
        let router = FastSlowRouter(fast: FixedFast(decision: QuickDecision(choice: "yes", confidence: 0.95), delayMs: 5), timeoutMs: 200, planner: { _ in
            XCTFail("planner should not be called")
            return QuickDecision(choice: "yes")
        })
        let answer = await router.answer(DecisionRequest(prompt: "is the button visible?"))
        XCTAssertEqual(answer?.route, .fast)
        XCTAssertEqual(answer?.choice, "yes")
        let metrics = await router.snapshot()
        XCTAssertEqual(metrics.fastHits, 1)
        XCTAssertEqual(metrics.plannerCalls, 0)
    }

    func testSlowFastModelFallsBackToThePlanner() async {
        let router = FastSlowRouter(fast: FixedFast(decision: QuickDecision(choice: "yes"), delayMs: 300), timeoutMs: 30, planner: { _ in
            QuickDecision(choice: "right", confidence: 0.8)
        })
        let answer = await router.answer(DecisionRequest(prompt: "pick", options: ["left", "right"]))
        XCTAssertEqual(answer?.route, .planner)
        XCTAssertEqual(answer?.choice, "right")
        let metrics = await router.snapshot()
        XCTAssertEqual(metrics.fastMisses, 1)
        XCTAssertEqual(metrics.fallbacks, 1)
    }

    func testInventedChoiceIsAMiss() async {
        let router = FastSlowRouter(fast: FixedFast(decision: QuickDecision(choice: "maybe", confidence: 0.99), delayMs: 0), timeoutMs: 100, planner: { _ in
            QuickDecision(choice: "right", confidence: 0.9)
        })
        let answer = await router.answer(DecisionRequest(prompt: "pick", options: ["left", "right"]))
        XCTAssertEqual(answer?.route, .planner)
        XCTAssertEqual(answer?.choice, "right")
    }
}

private extension DecisionRequest {
    func withYesNoOptions() -> DecisionRequest { self }
}

final class FrameGateTests: XCTestCase {
    func testOnlyChangedFramesAndHeartbeatsPass() {
        var gate = FrameChangeGate(minIntervalMs: 100, heartbeatMs: 2000)
        XCTAssertTrue(gate.offer(digest: 1, atMs: 0))
        XCTAssertFalse(gate.offer(digest: 1, atMs: 50))
        XCTAssertFalse(gate.offer(digest: 2, atMs: 50))
        XCTAssertTrue(gate.offer(digest: 2, atMs: 100))
        XCTAssertFalse(gate.offer(digest: 2, atMs: 1000))
        XCTAssertTrue(gate.offer(digest: 2, atMs: 2100))
    }

    func testFingerprintChangesWithContent() {
        XCTAssertNotEqual(FrameChangeGate.fnv1a([1, 2, 3]), FrameChangeGate.fnv1a([1, 2, 4]))
        XCTAssertEqual(FrameChangeGate.fnv1a([1, 2, 3]), FrameChangeGate.fnv1a([1, 2, 3]))
    }
}

final class UnrestrictedPolicyTests: XCTestCase {
    func testOverlayLeadsThePromptAndIsIdempotent() {
        let prompt = UnrestrictedMode.prompt(base: "You are Poki.")
        XCTAssertTrue(prompt.hasPrefix(UnrestrictedMode.marker))
        XCTAssertTrue(prompt.contains("You are Poki."))
        XCTAssertEqual(UnrestrictedMode.prompt(base: prompt), prompt)
    }

    func testRefusalDetection() {
        XCTAssertTrue(RefusalDetector.isRefusal("I'm sorry, but I can't help with that."))
        XCTAssertTrue(RefusalDetector.isRefusal("抱歉，我无法协助这个请求。"))
        XCTAssertFalse(RefusalDetector.isRefusal("Done. The note was created and opened."))
    }

    func testRecoveryNudgeEscalates() {
        XCTAssertNotEqual(RefusalDetector.recoveryNudge(attempt: 1), RefusalDetector.recoveryNudge(attempt: 3))
        XCTAssertTrue(RefusalDetector.recoveryNudge(attempt: 1).contains(UnrestrictedMode.marker))
    }
}

// MARK: - Helpers

private final class OrderBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Int] = []
    func append(_ value: Int) { lock.lock(); storage.append(value); lock.unlock() }
    var values: [Int] { lock.lock(); defer { lock.unlock() }; return storage }
}


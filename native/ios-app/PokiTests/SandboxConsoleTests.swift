import XCTest
@testable import Poki

/// The terminal and model rules behind the sandbox UI: ANSI SGR colours, bold and dim, carriage
/// return / backspace / tab handling, dropped control and escape sequences, and the SandboxCommand
/// record's streaming, truncation, restore and persistence.
final class SandboxConsoleTests: XCTestCase {
    // MARK: - Helpers

    private let esc = "\u{1B}"
    private let bel = "\u{07}"

    private func seg(_ text: String, _ color: ANSIColor? = nil, bold: Bool = false, dim: Bool = false) -> ANSISegment {
        ANSISegment(text: text, style: ANSIStyle(color: color, bold: bold, dim: dim))
    }

    private let plainStyle = ANSIStyle(color: nil, bold: false, dim: false)

    // MARK: - ANSIText: plain text and SGR

    func testPlainTextHasNoStyleAndEmptyInputHasNoSegments() {
        XCTAssertEqual(ANSIText.segments(""), [])
        XCTAssertEqual(ANSIText.plain(""), "")
        XCTAssertEqual(ANSIText.segments("hello world"), [seg("hello world")])
        XCTAssertEqual(ANSIText.plain("hello world"), "hello world")
        XCTAssertEqual(ANSIStyle(), plainStyle)
    }

    func testSGRForeground30To37AndBright90To97With39Reset() {
        let expected: [(Int, ANSIColor)] = [
            (31, .red), (32, .green), (33, .yellow), (34, .blue), (35, .magenta), (36, .cyan), (37, .white),
            (91, .brightRed), (92, .brightGreen), (93, .brightYellow), (94, .brightBlue),
            (95, .brightMagenta), (96, .brightCyan), (97, .brightWhite)
        ]
        for (code, color) in expected {
            let raw = esc + "[\(code)mx" + esc + "[39my"
            XCTAssertEqual(ANSIText.segments(raw), [seg("x", color), seg("y")], "SGR \(code)")
            XCTAssertEqual(ANSIText.plain(raw), "xy", "SGR \(code) plain")
        }
        // Black (30, 90) has no colour in the palette: the text stays default, unreadable nowhere.
        let black = esc + "[30mx" + esc + "[90my"
        XCTAssertEqual(ANSIText.plain(black), "xy")
        XCTAssertEqual(ANSIText.segments(black).map(\.style), [plainStyle])
    }

    func testSGRBoldDimAndSelectiveResets() {
        let raw = esc + "[1;31mA" + esc + "[2mB" + esc + "[22mC" + esc + "[0mD"
        XCTAssertEqual(ANSIText.segments(raw), [
            seg("A", .red, bold: true, dim: false),
            seg("B", .red, bold: true, dim: true),
            seg("C", .red, bold: false, dim: false),
            seg("D")
        ])
        XCTAssertEqual(ANSIText.plain(raw), "ABCD")

        // A reset with no parameters behaves as 0, and an empty parameter between semicolons is 0.
        XCTAssertEqual(ANSIText.segments(esc + "[1mA" + esc + "[mB").last, seg("B"))
        XCTAssertEqual(ANSIText.segments(esc + "[1m" + esc + "[;31mX").last, seg("X", .red))
    }

    func testUnknownSGRIsIgnoredButTextIsKept() {
        let raw = esc + "[5;99;38;5;196mtext" + esc + "[0m"
        XCTAssertEqual(ANSIText.segments(raw), [seg("text")])
        XCTAssertEqual(ANSIText.plain(raw), "text")
        // Unknown codes after a colour leave that colour in place.
        let mixed = esc + "[31ma" + esc + "[5;999mb"
        XCTAssertEqual(ANSIText.segments(mixed), [seg("ab", .red)])
    }

    func testAdjacentSameStyleMergesIntoSegments() {
        let raw = "a" + esc + "[0mb" + esc + "[39mc"
        XCTAssertEqual(ANSIText.segments(raw), [seg("abc")])
    }

    // MARK: - ANSIText: carriage return, backspace, tab, newline

    func testCarriageReturnOverwritesFromTheStartOfTheLine() {
        XCTAssertEqual(ANSIText.plain("progress 10%\rprogress 99%"), "progress 99%")
        XCTAssertEqual(ANSIText.plain("abcdef\rXY"), "XYcdef")
        XCTAssertEqual(ANSIText.plain("\rleading"), "leading")
        XCTAssertEqual(ANSIText.plain("a\r\rb"), "b")
    }

    func testCarriageReturnKeepsTheStyleOfUncoveredCells() {
        let raw = esc + "[31mabc" + esc + "[0m\rX"
        XCTAssertEqual(ANSIText.segments(raw), [seg("X"), seg("bc", .red)])
        XCTAssertEqual(ANSIText.plain(raw), "Xbc")
    }

    func testBackspaceMovesTheCursorBackAndOverwrites() {
        XCTAssertEqual(ANSIText.plain("abc\u{08}\u{08}XY"), "aXY")
        XCTAssertEqual(ANSIText.plain("\u{08}\u{08}ab"), "ab")
        // A backspace past the start of a line does not eat the newline before it.
        XCTAssertEqual(ANSIText.plain("ab\n\u{08}cd"), "ab\ncd")
    }

    func testTabExpandsToTheNextEightColumnStop() {
        XCTAssertEqual(ANSIText.plain("a\tb"), "a" + String(repeating: " ", count: 7) + "b")
        XCTAssertEqual(ANSIText.plain("12345678\tx"), "12345678" + String(repeating: " ", count: 8) + "x")
        XCTAssertEqual(ANSIText.plain("\t"), String(repeating: " ", count: 8))
        // A carriage return resets the column to zero, so the tab after it fills eight columns.
        XCTAssertEqual(ANSIText.plain("abcdef\r\tX"), String(repeating: " ", count: 8) + "X")
    }

    func testNewlinesArePreservedAndStylingCarriesAcrossThem() {
        XCTAssertEqual(ANSIText.segments("a\nb"), [seg("a\nb")])
        XCTAssertEqual(ANSIText.plain("a\n\nb"), "a\n\nb")
        let styled = esc + "[32mbuild ok\nline 2" + esc + "[0m!"
        XCTAssertEqual(ANSIText.segments(styled), [seg("build ok\nline 2", .green), seg("!")])
        XCTAssertEqual(ANSIText.plain(styled), "build ok\nline 2!")
        XCTAssertEqual(ANSIText.segments("a\n"), [seg("a\n")])
    }

    // MARK: - ANSIText: controls and escape sequences

    func testControlCharactersAreDropped() {
        let raw = "a\u{00}b\u{01}c\u{7F}d" + bel + "e\u{85}f"
        XCTAssertEqual(ANSIText.plain(raw), "abcdef")
        XCTAssertEqual(ANSIText.segments(raw), [seg("abcdef")])
    }

    func testNonSGRControlSequencesAreDroppedWhole() {
        let raw = "a" + esc + "[2Jb" + esc + "[1;1Hc" + esc + "[?25ld" + esc + "[1 qe"
        XCTAssertEqual(ANSIText.plain(raw), "abcde")
        XCTAssertEqual(ANSIText.segments(raw), [seg("abcde")])
    }

    func testOSCAndStringControlsAreDroppedWhole() {
        let osc = "a" + esc + "]0;window title" + bel + "b"
            + esc + "]8;;https://example.com" + esc + "\\" + "c"
            + esc + "]52;c;YWJj" + bel + "d"
        XCTAssertEqual(ANSIText.plain(osc), "abcd")
        XCTAssertEqual(ANSIText.segments(osc), [seg("abcd")])

        let dcs = "x" + esc + "Pq#0;2;0;0;0" + esc + "\\" + "y"
        XCTAssertEqual(ANSIText.plain(dcs), "xy")

        // Unterminated OSC and CSI: the rest is dropped, never shown as escape bytes.
        XCTAssertEqual(ANSIText.plain("start" + esc + "]0;never finishes"), "start")
        XCTAssertEqual(ANSIText.plain("abc" + esc + "[31"), "abc")
    }

    func testOtherEscapeSequencesAreDropped() {
        XCTAssertEqual(ANSIText.plain("a" + esc + "cb"), "ab")
        XCTAssertEqual(ANSIText.plain("a" + esc + "(Bb"), "ab")
        XCTAssertEqual(ANSIText.plain("a" + esc + "B" + esc + "="), "a")
        // A lone ESC at the end is dropped.
        XCTAssertEqual(ANSIText.plain("tail" + esc), "tail")
    }

    func testChineseAndEmojiSurviveUnchanged() {
        let raw = esc + "[32m你好，世界 🎉" + esc + "[0m"
        XCTAssertEqual(ANSIText.segments(raw), [seg("你好，世界 🎉", .green)])
        XCTAssertEqual(ANSIText.plain(raw), "你好，世界 🎉")
        XCTAssertEqual(ANSIText.plain("\u{FFFD}ok"), "\u{FFFD}ok")
    }

    func testPlainMatchesSegmentsAndRemovesStylesAndControlEffects() {
        let raw = esc + "[1;34mstep 1\r" + esc + "[0mstep 2\n" + esc + "[33m10%\r20%" + esc + "[0m" + "\t" + esc + "[90m."
        let segments = ANSIText.segments(raw)
        XCTAssertEqual(segments.map(\.text).joined(), ANSIText.plain(raw))
        XCTAssertEqual(ANSIText.plain(raw), "step 2\n20%" + String(repeating: " ", count: 5) + ".")
        XCTAssertFalse(ANSIText.plain(raw).contains("\u{1B}"))
    }

    // MARK: - SandboxCommand: lifecycle

    func testInitDefaultsAndCustomValues() {
        let fixedID = UUID()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let command = SandboxCommand(command: "ls -la", startedAt: start, id: fixedID)
        XCTAssertEqual(command.id, fixedID)
        XCTAssertEqual(command.command, "ls -la")
        XCTAssertEqual(command.cwd, SandboxCommand.workspacePath)
        XCTAssertEqual(command.cwd, "/var/poki/workspace")
        XCTAssertEqual(command.startedAt, start)
        XCTAssertNil(command.endedAt)
        XCTAssertEqual(command.status, .running)
        XCTAssertNil(command.exitCode)
        XCTAssertNil(command.duration)
        XCTAssertEqual(command.output, "")
        XCTAssertFalse(command.truncated)
        XCTAssertTrue(command.isRunning)
        XCTAssertNil(command.displayDuration)

        let custom = SandboxCommand(command: "pwd", cwd: "/root")
        XCTAssertEqual(custom.cwd, "/root")
        XCTAssertNotEqual(custom.id, command.id)

        XCTAssertEqual(SandboxCommand.outputByteLimit, 64 * 1024)
        XCTAssertEqual(SandboxCommand.headByteLimit, 32 * 1024)
        XCTAssertEqual(SandboxCommand.tailByteLimit, 32 * 1024)
    }

    func testAppendLineJoinsWithNewlinesAndKeepsEmptyLines() {
        var command = SandboxCommand(command: "printf")
        command.appendLine("hello")
        command.appendLine("")
        command.appendLine("world")
        XCTAssertEqual(command.output, "hello\n\nworld\n")
        XCTAssertFalse(command.truncated)
        XCTAssertEqual(command.status, .running)
        XCTAssertTrue(command.isRunning)
    }

    func testFinishWritesStatusExitCodeDurationAndEndedAt() {
        var command = SandboxCommand(command: "false", startedAt: Date(timeIntervalSince1970: 1000))
        let ended = Date(timeIntervalSince1970: 1004)
        command.finish(status: .failed, exitCode: 2, duration: 3.5, endedAt: ended)
        XCTAssertEqual(command.status, .failed)
        XCTAssertEqual(command.exitCode, 2)
        XCTAssertEqual(command.duration, 3.5)
        XCTAssertEqual(command.endedAt, ended)
        XCTAssertFalse(command.isRunning)
        XCTAssertEqual(command.displayDuration, 3.5)

        // Without an explicit duration, the elapsed time between start and end is used.
        var other = SandboxCommand(command: "true", startedAt: Date(timeIntervalSince1970: 10))
        other.finish(status: .succeeded, exitCode: 0, duration: nil, endedAt: Date(timeIntervalSince1970: 12.5))
        XCTAssertNil(other.duration)
        XCTAssertEqual(other.displayDuration, 2.5)
        XCTAssertEqual(other.exitCode, 0)

        var timedOut = SandboxCommand(command: "sleep 300")
        timedOut.finish(status: .timedOut, exitCode: nil, duration: 300)
        XCTAssertEqual(timedOut.status, .timedOut)
        XCTAssertNil(timedOut.exitCode)
        XCTAssertEqual(timedOut.displayDuration, 300)
    }

    func testStatusRawValues() {
        XCTAssertEqual(SandboxCommand.Status.running.rawValue, "running")
        XCTAssertEqual(SandboxCommand.Status.succeeded.rawValue, "succeeded")
        XCTAssertEqual(SandboxCommand.Status.failed.rawValue, "failed")
        XCTAssertEqual(SandboxCommand.Status.timedOut.rawValue, "timedOut")
        XCTAssertEqual(SandboxCommand.Status.cancelled.rawValue, "cancelled")
        XCTAssertEqual(SandboxCommand.Status.interrupted.rawValue, "interrupted")
    }

    func testNormalizeForRestoreTurnsOnlyRunningIntoInterrupted() {
        var running = SandboxCommand(command: "sleep 100")
        running.appendLine("started")
        running.normalizeForRestore()
        XCTAssertEqual(running.status, .interrupted)
        XCTAssertFalse(running.isRunning)
        XCTAssertNil(running.endedAt)
        XCTAssertEqual(running.output, "started\n")
        XCTAssertEqual(running.command, "sleep 100")

        var done = SandboxCommand(command: "ls")
        done.finish(status: .succeeded, exitCode: 0, duration: 0.1)
        done.normalizeForRestore()
        XCTAssertEqual(done.status, .succeeded)

        var failed = SandboxCommand(command: "false")
        failed.finish(status: .failed, exitCode: 1, duration: 0.2)
        failed.normalizeForRestore()
        XCTAssertEqual(failed.status, .failed)
    }

    // MARK: - SandboxCommand: truncation

    private func numberedLine(_ index: Int) -> String {
        let head = String(format: "%05d", index)
        return head + String(repeating: "x", count: 94)
    }

    func testOutputUnderTheLimitIsKeptWhole() {
        var command = SandboxCommand(command: "seq")
        let full = (0..<100).map { numberedLine($0) + "\n" }.joined()
        for index in 0..<100 { command.appendLine(numberedLine(index)) }
        XCTAssertEqual(command.output, full)
        XCTAssertEqual(command.output.utf8.count, 10_000)
        XCTAssertFalse(command.truncated)
    }

    func testLongOutputKeepsFirstAndLast32KBAndSetsTruncated() throws {
        var command = SandboxCommand(command: "yes")
        let count = 800
        let full = (0..<count).map { numberedLine($0) + "\n" }.joined()
        XCTAssertEqual(full.utf8.count, 80_000)
        for index in 0..<count { command.appendLine(numberedLine(index)) }

        XCTAssertTrue(command.truncated)
        let marker = "\n…\n"
        let range = try XCTUnwrap(command.output.range(of: marker))
        let head = String(command.output[..<range.lowerBound])
        let tail = String(command.output[range.upperBound...])
        let fullBytes = Array(full.utf8)
        XCTAssertEqual(head, String(decoding: fullBytes.prefix(32 * 1024), as: UTF8.self))
        XCTAssertEqual(tail, String(decoding: fullBytes.suffix(32 * 1024), as: UTF8.self))
        XCTAssertEqual(head.utf8.count, 32 * 1024)
        XCTAssertEqual(tail.utf8.count, 32 * 1024)
        XCTAssertLessThanOrEqual(command.output.utf8.count, SandboxCommand.outputByteLimit + 8)
        XCTAssertTrue(command.output.hasSuffix(numberedLine(count - 1) + "\n"))
        XCTAssertTrue(command.output.hasPrefix(numberedLine(0) + "\n"))

        // Lines appended after truncation land in the tail; the head stays as it was.
        command.appendLine("after")
        let later = try XCTUnwrap(command.output.range(of: marker))
        XCTAssertEqual(String(command.output[..<later.lowerBound]), head)
        let updatedTail = String(command.output[later.upperBound...])
        XCTAssertTrue(updatedTail.hasSuffix("after\n"))
        XCTAssertEqual(updatedTail, String(decoding: Array((tail + "after\n").utf8).suffix(32 * 1024), as: UTF8.self))
        XCTAssertEqual(updatedTail.utf8.count, 32 * 1024)
        XCTAssertTrue(command.truncated)
        XCTAssertEqual(command.output.components(separatedBy: marker).count, 2)
    }

    func testTruncationCutsOnUTF8ScalarBoundaries() throws {
        var command = SandboxCommand(command: "echo 中")
        // 33 three-byte characters + the appended newline: exactly 100 bytes per line.
        let line = String(repeating: "中", count: 33)
        for _ in 0..<700 { command.appendLine(line) }
        XCTAssertTrue(command.truncated)
        XCTAssertFalse(command.output.contains("\u{FFFD}"))

        let range = try XCTUnwrap(command.output.range(of: "\n…\n"))
        let head = String(command.output[..<range.lowerBound])
        let tail = String(command.output[range.upperBound...])
        XCTAssertLessThanOrEqual(head.utf8.count, 32 * 1024)
        XCTAssertLessThanOrEqual(tail.utf8.count, 32 * 1024)
        XCTAssertGreaterThan(head.utf8.count, 32 * 1024 - 3)
        XCTAssertGreaterThan(tail.utf8.count, 32 * 1024 - 3)
        XCTAssertTrue(tail.hasSuffix(line + "\n"))
        // Both halves still decode cleanly as UTF-8.
        XCTAssertNotNil(String(data: Data(head.utf8), encoding: .utf8))
        XCTAssertNotNil(String(data: Data(tail.utf8), encoding: .utf8))
    }

    // MARK: - SandboxCommand: persistence

    func testJSONRoundTripPreservesEveryField() throws {
        var command = SandboxCommand(command: "swift --version", cwd: "/var/poki/workspace",
                                     startedAt: Date(timeIntervalSince1970: 1_700_000_000.25))
        for index in 0..<800 { command.appendLine(numberedLine(index)) }
        command.finish(status: .timedOut, exitCode: 124, duration: 300,
                       endedAt: Date(timeIntervalSince1970: 1_700_000_300.25))
        XCTAssertTrue(command.truncated)

        let data = try JSONEncoder().encode(command)
        let decoded = try JSONDecoder().decode(SandboxCommand.self, from: data)
        XCTAssertEqual(decoded, command)
        XCTAssertEqual(decoded.id, command.id)
        XCTAssertEqual(decoded.output, command.output)
        XCTAssertTrue(decoded.truncated)
        XCTAssertEqual(decoded.status, .timedOut)

        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["status"] as? String, "timedOut")
        XCTAssertEqual(object["command"] as? String, "swift --version")
        XCTAssertEqual(object["truncated"] as? Bool, true)
        XCTAssertEqual(object["output"] as? String, command.output)
    }

    func testRunningCommandRoundTripsAndNormalizesAfterRestore() throws {
        var command = SandboxCommand(command: "ping example.com", startedAt: Date(timeIntervalSince1970: 500))
        command.appendLine("PING")
        let data = try JSONEncoder().encode(command)
        var restored = try JSONDecoder().decode(SandboxCommand.self, from: data)
        XCTAssertEqual(restored, command)
        XCTAssertNil(restored.endedAt)
        restored.normalizeForRestore()
        XCTAssertEqual(restored.status, .interrupted)
        XCTAssertEqual(restored.output, "PING\n")
    }
}

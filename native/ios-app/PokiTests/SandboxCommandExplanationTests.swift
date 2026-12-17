import XCTest
@testable import Poki

final class SandboxCommandExplanationTests: XCTestCase {
    private let english: (String) -> String = { key in
        key == "List Separator" ? ", " : key
    }

    private func explain(_ command: String, status: SandboxCommand.Status = .succeeded, output: String = "", exitCode: Int32? = 0) -> SandboxCommandExplanation {
        var record = SandboxCommand(command: command)
        record.output = output
        record.finish(status: status, exitCode: exitCode, duration: 1)
        return SandboxCommandExplainer.explain(record, localize: english)
    }

    func testAnalyzeScript() {
        let e = explain("python3 analyze.py")
        XCTAssertEqual(e.icon, .chart)
        XCTAssertEqual(e.title, "Run data analysis script analyze.py")
        XCTAssertEqual(e.detail, "Read sales_2026.csv, group by month and draw a trend chart")
        XCTAssertEqual(e.result, "Generated chart.png (84 KB)")
        XCTAssertEqual(e.icon.symbolName, "chart.bar")
    }

    func testWorkScriptUsesTaskLineAndResultOnlyWhenSucceeded() {
        var record = SandboxCommand(command: "python3 work.py")
        record.appendLine("task: tidy  the   logs")
        record.appendLine("cwd: /var/poki/workspace")
        record.finish(status: .running, exitCode: nil, duration: nil)
        let running = SandboxCommandExplainer.explain(record, localize: english)
        XCTAssertEqual(running.icon, .spark)
        XCTAssertEqual(running.title, "Run work script work.py")
        XCTAssertEqual(running.detail, "Handling in the sandbox: tidy the logs")
        XCTAssertNil(running.resultLine(for: record))
        record.finish(status: .succeeded, exitCode: 0, duration: 2.4)
        let done = SandboxCommandExplainer.explain(record, localize: english)
        XCTAssertEqual(done.result, "Generated result.md")
        XCTAssertEqual(done.resultLine(for: record), "Generated result.md")
        record.finish(status: .cancelled, exitCode: -1, duration: 0.6)
        XCTAssertNil(done.resultLine(for: record))
    }

    func testWorkScriptWithoutTaskFallsBackToTheGenericDetail() {
        let e = explain("python3 work.py")
        XCTAssertEqual(e.detail, "Handling your request in the sandbox")
    }

    func testPipInstallAndManage() {
        let install = explain("pip3 install pandas numpy -q")
        XCTAssertEqual(install.icon, .package)
        XCTAssertEqual(install.title, "Install Python dependencies")
        XCTAssertEqual(install.detail, "Download and install pandas, numpy")
        XCTAssertEqual(install.result, "Installed")
        let empty = explain("pip install -q")
        XCTAssertEqual(empty.detail, "Download and install the required Python packages")
        let manage = explain("pip list")
        XCTAssertEqual(manage.title, "Manage Python dependencies")
        XCTAssertEqual(manage.detail, "Manage list with pip")
        XCTAssertEqual(manage.result, "Finished")
    }

    func testCommonVerbsGetReadableTitles() {
        XCTAssertEqual(explain("ls -la").title, "List workspace files")
        XCTAssertEqual(explain("ls -la").detail, "List -la")
        XCTAssertEqual(explain("ls").detail, "List the files in /var/poki/workspace")
        XCTAssertEqual(explain("cat notes.txt").detail, "Read notes.txt")
        XCTAssertEqual(explain("mkdir out").title, "Create a workspace folder")
        XCTAssertEqual(explain("grep TODO src").title, "Search file contents")
        XCTAssertEqual(explain("curl https://example.com").icon, .net)
        XCTAssertEqual(explain("git clone repo").title, "Sync a code repository")
        XCTAssertEqual(explain("echo hi").title, "Print some text")
        XCTAssertEqual(explain("rm -rf out").title, "Delete files or folders")
        XCTAssertEqual(explain("cp a b").title, "Copy files or folders")
        XCTAssertEqual(explain("mv a b").title, "Move files or folders")
        XCTAssertEqual(explain("chmod +x run.sh").title, "Change file permissions")
        XCTAssertEqual(explain("unzip data.zip").title, "Extract files")
        XCTAssertEqual(explain("pwd").title, "Show the working directory")
        XCTAssertEqual(explain("cd out").title, "Change the working directory")
        XCTAssertEqual(explain("python3 tool.py").title, "Run Python script tool.py")
        XCTAssertEqual(explain("node app.js").title, "Run Node script app.js")
        XCTAssertEqual(explain("bash run.sh").title, "Run a Shell script")
    }

    func testUnknownCommandFallsBack() {
        let e = explain("frobnicate --now")
        XCTAssertEqual(e.icon, .terminal)
        XCTAssertEqual(e.title, "Run a sandbox command")
        XCTAssertEqual(e.detail, "Runs in the Linux sandbox · tap to see the command box")
        XCTAssertNil(e.result)
    }

    func testClipCollapsesWhitespaceAndAddsEllipsis() {
        XCTAssertEqual(SandboxCommandExplainer.clip("a\n  b\tc", 20), "a b c")
        XCTAssertEqual(SandboxCommandExplainer.clip("abcdef", 5), "abcd…")
        XCTAssertEqual(SandboxCommandExplainer.clip("abc", 3), "abc")
    }
}

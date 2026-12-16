import Foundation
import FreefallKit

// Freefall × Poki kernel benchmark.
// The same scripted planner reply is executed twice: the baseline waits for the whole reply and
// then checks and runs each command one after another; the Freefall pipeline parses, risk-checks
// and dispatches line by line while the reply is still arriving. Model and tool work are simulated
// with fixed sleeps so the numbers are reproducible without a model key or a phone.

let args = CommandLine.arguments
let jsonPath = args.count > 1 ? args[1] : nil

struct Scenario {
    var name: String
    var lines: [String]
    var chunkDelayMs: Int
    var riskMs: Int
    var executeMs: Int
}

func ns(_ ms: Int) -> UInt64 { UInt64(max(0, ms)) * 1_000_000 }
func nowMs() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000.0 }

let scenario = Scenario(
    name: "6-line phone task",
    lines: ["tap 120 240", "type \"hello world\"", "scroll down 1", "wait 40", "tap 300 640", "done \"ok\""],
    chunkDelayMs: 100,
    riskMs: 80,
    executeMs: 40
)

struct BaselineResult: Codable { var totalMs: Double; var firstCommandLatencyMs: Double }

func runBaseline(_ s: Scenario) async -> BaselineResult {
    let start = nowMs()
    for _ in s.lines { try? await Task.sleep(nanoseconds: ns(s.chunkDelayMs)) }  // full reply arrives first
    var first: Double?
    for _ in s.lines {
        try? await Task.sleep(nanoseconds: ns(s.riskMs))
        if first == nil { first = nowMs() - start }
        try? await Task.sleep(nanoseconds: ns(s.executeMs))
    }
    return BaselineResult(totalMs: nowMs() - start, firstCommandLatencyMs: first ?? 0)
}

let chunks = scenario.lines.map { TimedTextChunk(text: $0 + "\n", delayMs: scenario.chunkDelayMs) }
let runner = PipelinedCommandRunner(
    assess: { _ in
        try? await Task.sleep(nanoseconds: ns(scenario.riskMs))
        return .allow
    },
    execute: { _ in
        try? await Task.sleep(nanoseconds: ns(scenario.executeMs))
    })

// Decision routing: 5 quick typed judgments, fast model 20 ms versus planner 300 ms.
struct SlowDecider: DecisionProvider {
    var name: String { "slow" }
    var delayMs: Int
    var choice: String
    func decide(_ request: DecisionRequest) async throws -> QuickDecision {
        try await Task.sleep(nanoseconds: ns(delayMs))
        return QuickDecision(choice: choice, confidence: 0.9)
    }
}

func runDecisionBenchmark() async -> (fastRouteMs: Double, plannerOnlyMs: Double, hits: Int, misses: Int) {
    let questions = (0..<5).map { DecisionRequest(prompt: "is item \($0) visible?", options: ["yes", "no"]) }
    let startFast = nowMs()
    let router = FastSlowRouter(fast: SlowDecider(delayMs: 20, choice: "yes"), timeoutMs: 150, planner: { _ in QuickDecision(choice: "yes") })
    for q in questions { _ = await router.answer(q) }
    let fastMs = nowMs() - startFast
    let metrics = await router.snapshot()
    let startPlanner = nowMs()
    let planner = SlowDecider(delayMs: 300, choice: "yes")
    for q in questions { _ = try? await planner.decide(q) }
    let plannerMs = nowMs() - startPlanner
    return (fastMs, plannerMs, metrics.fastHits, metrics.fastMisses)
}

var baselineRuns: [BaselineResult] = []
var pipelineRuns: [PipelineMetrics] = []
for _ in 0..<3 {
    baselineRuns.append(await runBaseline(scenario))
    pipelineRuns.append(await runner.run(chunks: chunks))
}
let decision = await runDecisionBenchmark()

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted[sorted.count / 2]
}

let baselineTotal = median(baselineRuns.map(\.totalMs))
let baselineFirst = median(baselineRuns.map(\.firstCommandLatencyMs))
let pipelineTotal = median(pipelineRuns.map(\.totalMs))
let pipelineFirst = median(pipelineRuns.map { $0.firstCommandLatencyMs ?? 0 })
let overlap = median(pipelineRuns.map(\.overlapRatio))
let streamEnd = median(pipelineRuns.map(\.streamDurationMs))
let speedup = baselineTotal / max(pipelineTotal, 0.001)

let report: [String: Any] = [
    "scenario": scenario.name,
    "simulated": ["chunkDelayMs": scenario.chunkDelayMs, "riskMs": scenario.riskMs, "executeMs": scenario.executeMs, "commands": scenario.lines.count, "runs": 3],
    "baseline": ["totalMs": baselineTotal, "firstCommandLatencyMs": baselineFirst],
    "freefallPipeline": [
        "totalMs": pipelineTotal,
        "firstCommandLatencyMs": pipelineFirst,
        "streamDurationMs": streamEnd,
        "overlapRatio": overlap,
        "executedBeforeStreamEnd": pipelineRuns.first?.executedBeforeStreamEnd ?? 0,
        "riskStartedBeforeStreamEnd": pipelineRuns.first?.riskStartedBeforeStreamEnd ?? 0,
        "peakRiskInFlight": pipelineRuns.first?.peakRiskInFlight ?? 0,
    ],
    "speedup": speedup,
    "decisionRouting": [
        "questions": 5,
        "fastRouteMs": decision.fastRouteMs,
        "plannerOnlyMs": decision.plannerOnlyMs,
        "fastHits": decision.hits,
        "fastMisses": decision.misses,
    ],
]

let data = try! JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: data, as: UTF8.self))
if let jsonPath {
    try! data.write(to: URL(fileURLWithPath: jsonPath))
    print("wrote \(jsonPath)")
}

import Foundation

/// What the risk gate says about one command.
public enum RiskVerdict: Sendable, Equatable, Codable {
    case allow
    case confirm(String)
    case deny(String)

    public var isAllowed: Bool {
        if case .allow = self { return true }
        return false
    }
}

/// A fragment of the model's reply, with how long after the request it arrived.
public struct TimedTextChunk: Sendable, Equatable, Codable {
    public var text: String
    public var delayMs: Int
    public init(text: String, delayMs: Int) { self.text = text; self.delayMs = delayMs }
}

public struct PipelineMetrics: Sendable, Equatable, Codable {
    public var commands = 0
    public var allowed = 0
    public var denied = 0
    public var cancelled = false
    /// Request start to the first command starting to execute.
    public var firstCommandLatencyMs: Double?
    /// Request start to the last delta of the reply arriving.
    public var streamDurationMs = 0.0
    public var totalMs = 0.0
    /// Commands that started executing before the reply finished arriving.
    public var executedBeforeStreamEnd = 0
    /// Risk checks that started before the reply finished arriving.
    public var riskStartedBeforeStreamEnd = 0
    public var peakRiskInFlight = 0
    /// Share of commands that ran while the planner was still writing.
    public var overlapRatio = 0.0
    public init() {}
}

public struct GatedCommand: Sendable, Equatable {
    public var command: FreefallCommand
    public var verdict: RiskVerdict
    public init(command: FreefallCommand, verdict: RiskVerdict) {
        self.command = command
        self.verdict = verdict
    }
}

/// Shared state between the feeder, the risk checks and the in-order executor.
private final class RiskBoard: @unchecked Sendable {
    private let lock = NSLock()
    private var ready: [Int: GatedCommand] = [:]
    private var waiters: [Int: CheckedContinuation<GatedCommand?, Never>] = [:]
    private var closed = false
    private var activeRisk = 0
    private var peakRisk = 0

    func riskStarted() {
        lock.lock(); defer { lock.unlock() }
        activeRisk += 1
        if activeRisk > peakRisk { peakRisk = activeRisk }
    }

    func peak() -> Int { lock.lock(); defer { lock.unlock() }; return peakRisk }

    /// The risk check for one command ended. The count and the verdict are handed over under one
    /// lock: when `close` runs in between (as it could when they were two calls), it would see no
    /// check in flight and release the command's waiter with nil, and the verdict would be dropped.
    func finishRisk(_ item: GatedCommand) {
        lock.lock()
        activeRisk = max(0, activeRisk - 1)
        let waiter = waiters.removeValue(forKey: item.command.sequence)
        if waiter == nil { ready[item.command.sequence] = item }
        var pending: [CheckedContinuation<GatedCommand?, Never>] = []
        if closed && activeRisk == 0 {
            pending = Array(waiters.values)
            waiters.removeAll()
        }
        lock.unlock()
        waiter?.resume(returning: item)
        for continuation in pending { continuation.resume(returning: nil) }
    }

    /// In-order consumption: wait for the given sequence, nil once the stream is closed past it.
    func wait(_ sequence: Int) async -> GatedCommand? {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let item = ready.removeValue(forKey: sequence) {
                lock.unlock()
                continuation.resume(returning: item)
            } else if closed && activeRisk == 0 && ready[sequence] == nil {
                // The feeder is done and nothing is outstanding for this sequence.
                lock.unlock()
                continuation.resume(returning: nil)
            } else {
                waiters[sequence] = continuation
                lock.unlock()
            }
        }
    }

    /// No more commands will arrive. A waiter is only released when no risk check is still in
    /// flight for it; in-flight verdicts still reach their waiter through `submit`.
    func close() {
        lock.lock()
        closed = true
        var pending: [CheckedContinuation<GatedCommand?, Never>] = []
        if activeRisk == 0 {
            pending = Array(waiters.values)
            waiters.removeAll()
        }
        lock.unlock()
        for continuation in pending { continuation.resume(returning: nil) }
    }

    /// A cancelled run releases the executor immediately without claiming the stream ended.
    func cancelWaiters() {
        lock.lock()
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        for (_, continuation) in pending { continuation.resume(returning: nil) }
    }
}

private final class MetricBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = PipelineMetrics()
    private var riskStarts: [Double] = []
    private var execStarts: [Double] = []
    private var firstExecution: Double?
    private var streamEnd: Double?

    func mutate(_ body: (inout PipelineMetrics) -> Void) { lock.lock(); body(&value); lock.unlock() }
    func noteRiskStart(at t: Double) { lock.lock(); riskStarts.append(t); lock.unlock() }
    func noteExecution(at t: Double) {
        lock.lock()
        execStarts.append(t)
        if firstExecution == nil { firstExecution = t }
        lock.unlock()
    }
    func noteStreamEnd(at t: Double) { lock.lock(); streamEnd = t; lock.unlock() }

    func finish(start: Double, now: Double, peakRisk: Int, allowed: Int, denied: Int) -> PipelineMetrics {
        lock.lock(); defer { lock.unlock() }
        value.allowed = allowed
        value.denied = denied
        value.peakRiskInFlight = peakRisk
        if let first = firstExecution { value.firstCommandLatencyMs = first - start }
        let end = streamEnd ?? now
        value.streamDurationMs = end - start
        value.totalMs = now - start
        value.executedBeforeStreamEnd = execStarts.filter { $0 < end }.count
        value.riskStartedBeforeStreamEnd = riskStarts.filter { $0 < end }.count
        if value.commands > 0 {
            value.overlapRatio = Double(value.executedBeforeStreamEnd) / Double(value.commands)
        }
        return value
    }
}

/// The risk tasks of one run, reachable from its cancellation handler, which runs beside the body.
private final class RiskTaskList: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [Task<Void, Never>] = []
    private var cancelled = false
    func append(_ task: Task<Void, Never>) {
        lock.lock()
        tasks.append(task)
        let cancelled = self.cancelled
        lock.unlock()
        // A check launched as the run is cancelled would otherwise keep going unwatched.
        if cancelled { task.cancel() }
    }
    func cancelAll() {
        lock.lock()
        cancelled = true
        let tasks = self.tasks
        lock.unlock()
        for task in tasks { task.cancel() }
    }
    var values: [Task<Void, Never>] { lock.lock(); defer { lock.unlock() }; return tasks }
}

/// Freefall's pipeline: every line is parsed, risk-checked and dispatched as soon as it arrives,
/// while the planner model is still writing. Execution order is preserved; risk checks overlap.
public struct PipelinedCommandRunner: Sendable {
    public typealias Assess = @Sendable (FreefallCommand) async -> RiskVerdict
    public typealias Execute = @Sendable (FreefallCommand) async -> Void
    public typealias Sleep = @Sendable (Int) async throws -> Void

    private let assess: Assess
    private let execute: Execute
    private let now: @Sendable () -> Double

    public init(
        assess: @escaping Assess,
        execute: @escaping Execute,
        now: @escaping @Sendable () -> Double = { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000.0 }
    ) {
        self.assess = assess
        self.execute = execute
        self.now = now
    }

    public static let realSleep: Sleep = { ms in
        if ms > 0 { try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000) }
    }

    /// Runs the pipeline. `chunks` are the planner's deltas in arrival order with their delays.
    public func run(chunks: [TimedTextChunk], sleep: @escaping Sleep = PipelinedCommandRunner.realSleep) async -> PipelineMetrics {
        let start = now()
        let board = RiskBoard()
        let box = MetricBox()
        let riskTasks = RiskTaskList()
        var parser = CommandStreamParser()
        var cancelled = false

        let executor = Task { () -> (Int, Int) in
            var sequence = 0
            var allowed = 0
            var denied = 0
            while true {
                if Task.isCancelled { break }
                guard let item = await board.wait(sequence) else { break }
                if Task.isCancelled { break }
                if item.verdict.isAllowed {
                    box.noteExecution(at: now())
                    allowed += 1
                    await execute(item.command)
                } else {
                    denied += 1
                }
                sequence += 1
            }
            return (allowed, denied)
        }

        func launch(_ results: [Result<FreefallCommand, CommandParseError>]) {
            for result in results {
                guard case .success(let command) = result else { continue }
                box.mutate { $0.commands += 1 }
                box.noteRiskStart(at: now())
                board.riskStarted()
                let assess = self.assess
                let task = Task {
                    let verdict = await assess(command)
                    board.finishRisk(GatedCommand(command: command, verdict: verdict))
                }
                riskTasks.append(task)
            }
        }

        return await withTaskCancellationHandler {
            for chunk in chunks {
                if Task.isCancelled { cancelled = true; break }
                if chunk.delayMs > 0 {
                    do { try await sleep(chunk.delayMs) } catch { cancelled = true; break }
                }
                if Task.isCancelled { cancelled = true; break }
                launch(parser.feed(chunk.text))
            }
            if !cancelled { launch(parser.finish()) }
            box.noteStreamEnd(at: now())
            if cancelled || Task.isCancelled {
                cancelled = true
                executor.cancel()
                board.cancelWaiters()
                box.mutate { $0.cancelled = true }
            }
            board.close()
            let (allowed, denied) = await executor.value
            // Every risk check has finished by the time the executor ends without cancellation
            // (the board only lets it past a sequence once its verdict is in), so this is a
            // collection, not a wait. After a cancellation it is skipped: a check that ignores
            // cancellation must not hold the run's caller.
            if !cancelled && !Task.isCancelled {
                for task in riskTasks.values { _ = await task.value }
            }
            if Task.isCancelled {
                cancelled = true
                box.mutate { $0.cancelled = true }
            }
            return box.finish(start: start, now: now(), peakRisk: board.peak(), allowed: allowed, denied: denied)
        } onCancel: {
            // The executor and the risk checks are not children of the caller, so cancellation does
            // not reach them by itself: stop them here, and release the executor instead of letting
            // it wait for a verdict that may never come.
            executor.cancel()
            board.cancelWaiters()
            riskTasks.cancelAll()
        }
    }
}

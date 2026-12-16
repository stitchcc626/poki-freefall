import Foundation

/// A question that has fixed answers: empty options means yes / no.
public struct DecisionRequest: Sendable, Equatable, Codable {
    public var prompt: String
    public var options: [String]
    public init(prompt: String, options: [String] = []) { self.prompt = prompt; self.options = options }
    /// The answers a provider may return: the listed options, or yes / no.
    public var choices: [String] { options.isEmpty ? ["yes", "no"] : options }
}

public struct QuickDecision: Sendable, Equatable, Codable {
    public var choice: String
    public var confidence: Double
    public init(choice: String, confidence: Double = 1.0) { self.choice = choice; self.confidence = confidence }
}

/// A fast model built for short, typed judgments (Freefall's decision model, Poki's System One decider).
public protocol DecisionProvider: Sendable {
    var name: String { get }
    func decide(_ request: DecisionRequest) async throws -> QuickDecision
}

public struct RoutedAnswer: Sendable, Equatable, Codable {
    public enum Route: String, Sendable, Codable { case fast, planner }
    public var choice: String
    public var confidence: Double
    public var route: Route
    public var latencyMs: Double
    public var fellBack: Bool
    public init(choice: String, confidence: Double, route: Route, latencyMs: Double, fellBack: Bool) {
        self.choice = choice; self.confidence = confidence; self.route = route; self.latencyMs = latencyMs; self.fellBack = fellBack
    }
}

/// Sends quick yes/no and pick-one questions to the fast decision model first; when it is slow,
/// unsure or wrong-shaped, the planner answers instead. Counts hits and fallbacks.
public actor FastSlowRouter {
    public struct Metrics: Sendable, Equatable, Codable {
        public var fastHits = 0
        public var fastMisses = 0
        public var fallbacks = 0
        public var plannerCalls = 0
        public init() {}
    }

    private let fast: DecisionProvider?
    private let planner: @Sendable (DecisionRequest) async throws -> QuickDecision
    private let timeoutMs: Int
    private let minConfidence: Double
    private var metrics = Metrics()

    public init(fast: DecisionProvider?, timeoutMs: Int = 250, minConfidence: Double = 0.6,
                planner: @escaping @Sendable (DecisionRequest) async throws -> QuickDecision) {
        self.fast = fast
        self.timeoutMs = timeoutMs
        self.minConfidence = minConfidence
        self.planner = planner
    }

    public func snapshot() -> Metrics { metrics }

    public func answer(_ request: DecisionRequest) async -> RoutedAnswer? {
        let started = Self.now()
        if let fast {
            let provider = fast
            let result = await Self.withTimeout(timeoutMs) { try await provider.decide(request) }
            if let decision = result, Self.isValid(decision, for: request), decision.confidence >= minConfidence {
                metrics.fastHits += 1
                return RoutedAnswer(choice: decision.choice, confidence: decision.confidence, route: .fast,
                                    latencyMs: Self.now() - started, fellBack: false)
            }
            metrics.fastMisses += 1
        }
        let fallbackStarted = Self.now()
        guard let planned = try? await planner(request), Self.isValid(planned, for: request) else { return nil }
        metrics.fallbacks += 1
        metrics.plannerCalls += 1
        return RoutedAnswer(choice: planned.choice, confidence: planned.confidence, route: .planner,
                            latencyMs: Self.now() - fallbackStarted, fellBack: true)
    }

    /// The choice must be one of the answers asked for; an invented option is a miss.
    public static func isValid(_ decision: QuickDecision, for request: DecisionRequest) -> Bool {
        let choice = decision.choice.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return request.choices.contains { $0.lowercased() == choice }
    }

    private static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000.0 }

    /// Races the operation against a timer; the operation's own failure counts as no answer.
    static func withTimeout<T: Sendable>(_ ms: Int, _ operation: @escaping @Sendable () async throws -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { try? await operation() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(1, ms)) * 1_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

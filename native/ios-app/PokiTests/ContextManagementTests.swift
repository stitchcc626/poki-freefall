import Foundation
import PiSwiftAgent
import PiSwiftAI
import PokiCore
import XCTest
@testable import Poki

@MainActor
final class ContextManagementTests: XCTestCase {
    // MARK: - Token usage

    func testTokenUsageAccumulatesPerSessionAndPersists() throws {
        let suite = "ContextManagementTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ChatMetricsStore(defaults: defaults, storageKey: "usage")
        let first = Usage(input: 100, output: 20, cacheRead: 30, cacheWrite: 10, totalTokens: 160)
        let second = Usage(input: 50, output: 5, cacheRead: 0, cacheWrite: 0, totalTokens: 0)

        store.record(first, sessionID: "s1")
        store.record(second, sessionID: "s1")
        store.record(first, sessionID: "s2")
        store.record(Usage(input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0), sessionID: "s1")

        let one = store.usage(for: "s1")
        XCTAssertEqual(one.requests, 2, "a response without any token count is ignored")
        XCTAssertEqual(one.cumulative.input, 150)
        XCTAssertEqual(one.cumulative.output, 25)
        XCTAssertEqual(one.cumulative.cacheRead, 30)
        XCTAssertEqual(one.cumulative.cacheWrite, 10)
        XCTAssertEqual(one.cumulative.total, 215, "totalTokens 0 falls back to input + output + cacheRead + cacheWrite")
        XCTAssertEqual(one.latest, ChatTokenCounts(input: 50, output: 5, cacheRead: 0, cacheWrite: 0, total: 55))
        XCTAssertEqual(store.usage(for: "s2").cumulative.total, 160)
        XCTAssertEqual(store.allSessions.cumulative.total, 375)
        XCTAssertEqual(store.allSessions.requests, 3)

        let reloaded = ChatMetricsStore(defaults: defaults, storageKey: "usage")
        XCTAssertEqual(reloaded.usage(for: "s1").cumulative, one.cumulative)
        XCTAssertEqual(reloaded.usage(for: "s1").latest, one.latest)
    }

    // MARK: - Estimation and policy

    func testEstimatorUsesLastProviderUsagePlusTrailingMessages() {
        let assistant = AssistantMessage(
            content: [.text(TextContent(text: "Answer"))],
            api: .openAICompletions, provider: "poki-custom", model: "context-fixture",
            usage: Usage(input: 300, output: 50, cacheRead: 0, cacheWrite: 0, totalTokens: 350),
            stopReason: .stop)
        let messages: [AgentMessage] = [
            .user(UserMessage(content: .text("Question"))),
            .assistant(assistant),
            .user(UserMessage(content: .text(String(repeating: "a", count: 700)))),
        ]
        // 350 provider-reported prompt tokens + estimateTextTokens(700 chars) = (2 * 700 + 6) / 7 = 200.
        XCTAssertEqual(ChatContextEstimator.estimatedTokens(for: messages), 550)

        let snapshot = ChatContextEstimator.snapshot(sessionID: "s1", modelID: "m", messages: messages, contextWindow: 1000)
        XCTAssertEqual(snapshot.estimatedTokens, 550)
        XCTAssertEqual(snapshot.occupancy, 0.55, accuracy: 0.0001)
        XCTAssertEqual(snapshot.occupancyPercent, 55)
        XCTAssertTrue(snapshot.hasMeasurement)
        XCTAssertEqual(ChatContextSnapshot().occupancy, 0)
    }

    func testAutoCompactPolicyAndThresholdClamp() {
        XCTAssertTrue(ChatContextPolicy.shouldAutoCompact(estimatedTokens: 850, contextWindow: 1000, threshold: 0.85))
        XCTAssertFalse(ChatContextPolicy.shouldAutoCompact(estimatedTokens: 849, contextWindow: 1000, threshold: 0.85))
        XCTAssertFalse(ChatContextPolicy.shouldAutoCompact(estimatedTokens: 0, contextWindow: 1000, threshold: 0.5))
        XCTAssertFalse(ChatContextPolicy.shouldAutoCompact(estimatedTokens: 900, contextWindow: 0, threshold: 0.5))
        XCTAssertEqual(ChatContextPolicy.clampedThreshold(0.1), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ChatContextPolicy.clampedThreshold(2), 0.95, accuracy: 0.0001)
        XCTAssertTrue(ChatContextPolicy.shouldAutoCompact(estimatedTokens: 950, contextWindow: 1000, threshold: 2))
        XCTAssertEqual(ChatContextSettings.defaultThreshold, 0.85, accuracy: 0.0001)
    }

    // MARK: - Compaction planning

    func testPlannerKeepsSystemPromptAndRecentTurns() {
        let messages = conversation(turns: 4)
        let plan = ChatContextPlanner.plan(messages: messages, keepRecentTurns: 2)
        XCTAssertEqual(plan?.systemMessages.count, 1)
        XCTAssertEqual(plan?.toSummarize.count, 4, "the first two owner turns are summarized")
        XCTAssertEqual(plan?.keptMessages.count, 4, "the last two owner turns stay verbatim")
        guard let plan else { return }
        let rebuilt = ChatContextPlanner.applying(plan, summary: "SUMMARY-TEXT")
        XCTAssertEqual(rebuilt.count, 5, "system + merged summary/current owner message + 3 kept messages")
        guard case .system = rebuilt[0] else { return XCTFail("the system prompt must stay first") }
        guard case .user(let first) = rebuilt[1], case .text(let text) = first.content else {
            return XCTFail("the summary must be merged into the first kept owner message")
        }
        XCTAssertTrue(text.contains("SUMMARY-TEXT"))
        XCTAssertTrue(text.contains("Question 3"))
        XCTAssertFalse(String(describing: rebuilt).contains("Question 1"))
        XCTAssertNil(ChatContextPlanner.plan(messages: [messages[0], messages[1], messages[2]], keepRecentTurns: 2),
                     "one owner turn has nothing to compact by turn")
    }

    func testPlannerFallbackInsideOneLongOwnerTurnKeepsToolPairsTogether() {
        var messages: [AgentMessage] = [
            .system(SystemMessage(content: .text("sys"))),
            .user(UserMessage(content: .text("Do it"))),
        ]
        for step in 0..<10 {
            messages.append(.assistant(toolAssistant(step)))
            messages.append(.toolResult(ToolResultMessage(toolCallId: "call-\(step)", toolName: "look",
                                                        content: [.text(TextContent(text: "page \(step)"))],
                                                        details: nil, isError: false)))
        }
        let plan = ChatContextPlanner.plan(messages: messages, keepRecentTurns: 2, keepRecentMessages: 6)
        guard let plan else { return XCTFail("a long single-turn task must still be compactable") }
        XCTAssertFalse(plan.toSummarize.isEmpty)
        guard case .assistant = plan.keptMessages.first else {
            return XCTFail("kept suffix must start with an assistant or owner message, not an orphan tool result")
        }
        var openCalls = Set<String>()
        for message in plan.keptMessages {
            switch message {
            case .assistant(let assistant):
                for block in assistant.content { if case .toolCall(let call) = block { openCalls.insert(call.id) } }
            case .toolResult(let result):
                XCTAssertTrue(openCalls.contains(result.toolCallId), "every kept tool result has its call in the kept suffix")
            default: break
            }
        }

        // If the six-message window starts on a tool result, the cut moves forward to the next assistant call.
        var shifted: [AgentMessage] = [
            .system(SystemMessage(content: .text("sys"))),
            .user(UserMessage(content: .text("Do it"))),
        ]
        for step in 0..<10 {
            shifted.append(.assistant(toolAssistant(step)))
            shifted.append(.toolResult(ToolResultMessage(toolCallId: "call-\(step)", toolName: "look",
                                                        content: [.text(TextContent(text: "page \(step)"))],
                                                        details: nil, isError: false)))
        }
        shifted.append(.user(UserMessage(content: .text("Continue"))))
        let shiftedPlan = ChatContextPlanner.plan(messages: shifted, keepRecentTurns: 2, keepRecentMessages: 6)
        guard let shiftedPlan else { return XCTFail("expected a fallback plan") }
        guard case .assistant = shiftedPlan.keptMessages.first else {
            return XCTFail("the cut must not leave a tool result without its assistant call")
        }
        XCTAssertTrue(ChatContextPlanner.transcript(from: plan.toSummarize).contains("page 0"))
    }

    func testCompactionErrorMessagesAreExplicit() {
        XCTAssertNotNil(ChatContextCompactionError.busy.errorDescription)
        XCTAssertNotNil(ChatContextCompactionError.nothingToCompact.errorDescription)
        XCTAssertNotNil(ChatContextCompactionError.noCredentials.errorDescription)
        XCTAssertNotNil(ChatContextCompactionError.emptySummary.errorDescription)
        XCTAssertTrue(ChatContextCompactionError.requestFailed("boom").errorDescription?.contains("boom") == true)
        XCTAssertEqual(ChatContextCompactor.redact("bad key sk-secret here", key: "sk-secret"), "bad key … here")
    }

    // MARK: - Model-backed compaction

    func testManualCompactionSummarizesAndReplacesEarlierMessages() async throws {
        let server = try FakeCompletions(replies: [FakeCompletions.text("SUMMARY: the owner asked three questions.")])
        let model = fixtureModel(on: server)
        let loop = PiLoop(provider: .custom, model: model, sessionID: "compact-\(UUID().uuidString)",
                          tools: [], carrying: conversation(turns: 3, model: model)) { _ in
            PokiCore.ToolAnswer(text: "Unexpected tool", jpeg: nil, isError: true)
        }

        let summary = try await loop.compactContext()

        XCTAssertEqual(summary.summarizedMessageCount, 2)
        XCTAssertEqual(summary.keptMessageCount, 4)
        XCTAssertEqual(summary.summaryCharacters, "SUMMARY: the owner asked three questions.".count)
        XCTAssertEqual(server.requests.count, 1, "compaction makes exactly one completeSimple request")
        let sent = String(describing: server.requests.first ?? [:])
        XCTAssertTrue(sent.contains("Question 1"), "the summarizer receives the old transcript")

        let after = loop.messages
        XCTAssertEqual(after.count, 5, "system + merged summary + three kept messages")
        guard case .system = after[0] else { return XCTFail("system prompt must stay first") }
        guard case .user(let owner) = after[1], case .text(let text) = owner.content else {
            return XCTFail("expected the merged summary owner message")
        }
        XCTAssertTrue(text.contains("SUMMARY: the owner asked three questions."))
        XCTAssertTrue(text.contains("Question 3"))
        XCTAssertFalse(String(describing: after).contains("Question 1"), "old turns are gone from the transcript")
        XCTAssertEqual(ChatContextStore.shared.lastCompaction, summary)
        XCTAssertNil(ChatContextStore.shared.lastError)
    }

    func testCompactionFailsWithClearErrorAndLeavesTranscriptUnchanged() async throws {
        let server = try FakeCompletions(replies: [FakeCompletions.text("   ")])
        let model = fixtureModel(on: server)
        let loop = PiLoop(provider: .custom, model: model, sessionID: "compact-empty-\(UUID().uuidString)",
                          tools: [], carrying: conversation(turns: 3, model: model)) { _ in
            PokiCore.ToolAnswer(text: "Unexpected tool", jpeg: nil, isError: true)
        }
        let before = loop.messages

        do {
            _ = try await loop.compactContext()
            XCTFail("an empty summary must throw")
        } catch let error as ChatContextCompactionError {
            XCTAssertEqual(error, .emptySummary)
            XCTAssertNotNil(error.errorDescription)
        }
        XCTAssertEqual(loop.messages.count, before.count, "a failed compaction leaves the transcript unchanged")
        XCTAssertEqual(ChatContextStore.shared.lastError, ChatContextCompactionError.emptySummary.errorDescription)
        XCTAssertEqual(ChatContextStore.shared.isCompacting, false)
    }

    // MARK: - Thinking strength

    func testChatThinkingStrengthIsAppliedToRequests() async throws {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: ChatThinkingStrength.key)
        defer {
            if let previous { defaults.set(previous, forKey: ChatThinkingStrength.key) }
            else { defaults.removeObject(forKey: ChatThinkingStrength.key) }
        }

        defaults.set(ChatThinkingStrength.high.rawValue, forKey: ChatThinkingStrength.key)
        let chatServer = try FakeCompletions(replies: [FakeCompletions.text("Done.")])
        let chatLoop = PiLoop(provider: .custom, model: fixtureModel(on: chatServer, reasoning: true), tools: []) { _ in
            PokiCore.ToolAnswer(text: "Unexpected tool", jpeg: nil, isError: true)
        }
        let chatOutcome = await chatLoop.run("Hello", instructions: "Answer briefly.", maxTurns: 1) { _ in }
        XCTAssertEqual(chatOutcome, .done)
        XCTAssertEqual(chatServer.requests.first?["reasoning_effort"] as? String, "high",
                       "standard chat options follow ChatThinkingStrength.current")

        defaults.set(ChatThinkingStrength.off.rawValue, forKey: ChatThinkingStrength.key)
        let offServer = try FakeCompletions(replies: [FakeCompletions.text("Done.")])
        let offLoop = PiLoop(provider: .custom, model: fixtureModel(on: offServer, reasoning: true), tools: []) { _ in
            PokiCore.ToolAnswer(text: "Unexpected tool", jpeg: nil, isError: true)
        }
        _ = await offLoop.run("Hello", instructions: "Answer briefly.", maxTurns: 1) { _ in }
        XCTAssertNil(offServer.requests.first?["reasoning_effort"], "Off sends no reasoning effort")

        // A voice-style RequestOptions keeps its own latency-safe level even while the menu says High.
        defaults.set(ChatThinkingStrength.high.rawValue, forKey: ChatThinkingStrength.key)
        let voiceServer = try FakeCompletions(replies: [FakeCompletions.text("Done.")])
        let voiceOptions = PiLoop.RequestOptions(thinkingLevel: .minimal, maxToolResultImages: 1,
                                                 googleMediaResolution: nil, includeThoughts: false)
        let voiceLoop = PiLoop(provider: .custom, model: fixtureModel(on: voiceServer, reasoning: true),
                               tools: [], requestOptions: voiceOptions) { _ in
            PokiCore.ToolAnswer(text: "Unexpected tool", jpeg: nil, isError: true)
        }
        _ = await voiceLoop.run("Hello", instructions: "Answer briefly.", maxTurns: 1) { _ in }
        XCTAssertEqual(voiceServer.requests.first?["reasoning_effort"] as? String, "minimal")
        XCTAssertEqual(ChatThinkingStrength.high.piThinkingLevel, .high)
        XCTAssertNil(ChatThinkingStrength.off.piReasoning)
        XCTAssertEqual(ChatThinkingStrength.medium.piReasoning, .medium)
    }

    func testAutoCompactionRunsBeforeTheNextPrompt() async throws {
        let defaults = UserDefaults.standard
        let previousEnabled = defaults.object(forKey: ChatContextSettings.autoCompactKey)
        let previousThreshold = defaults.object(forKey: ChatContextSettings.thresholdKey)
        defer {
            if let previousEnabled { defaults.set(previousEnabled, forKey: ChatContextSettings.autoCompactKey) }
            else { defaults.removeObject(forKey: ChatContextSettings.autoCompactKey) }
            if let previousThreshold { defaults.set(previousThreshold, forKey: ChatContextSettings.thresholdKey) }
            else { defaults.removeObject(forKey: ChatContextSettings.thresholdKey) }
        }
        defaults.set(true, forKey: ChatContextSettings.autoCompactKey)
        defaults.set(0.85, forKey: ChatContextSettings.thresholdKey)

        let server = try FakeCompletions(replies: [FakeCompletions.text("SUMMARY OF EARLIER TURNS"),
                                                  FakeCompletions.text("Final answer.")])
        let model = fixtureModel(on: server, contextWindow: 1000)
        let loop = PiLoop(provider: .custom, model: model, sessionID: "auto-\(UUID().uuidString)",
                          tools: [], carrying: conversation(turns: 3, model: model, usageTotal: 900)) { _ in
            PokiCore.ToolAnswer(text: "Unexpected tool", jpeg: nil, isError: true)
        }
        var outcomes: [ChatContextCompactionOutcome] = []
        let outcome = await loop.run("Question 4", instructions: "Answer briefly.", maxTurns: 1,
                                     onCompaction: { outcomes.append($0) }) { _ in }

        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(server.requests.count, 2, "one summarization request and one answer")
        guard case .compacted(let summary)? = outcomes.first else {
            return XCTFail("expected a compacted outcome, got \(outcomes)")
        }
        XCTAssertEqual(summary.summarizedMessageCount, 2)
        let second = String(describing: server.requests[1])
        XCTAssertTrue(second.contains("SUMMARY OF EARLIER TURNS"))
        XCTAssertFalse(second.contains("Question 1"), "the summarized turn is not sent again")
        XCTAssertTrue(second.contains("Question 4"))
    }

    // MARK: - Fixtures

    private func fixtureModel(on server: FakeCompletions, reasoning: Bool = false,
                              contextWindow: Int = 200_000) -> Model {
        Model(id: "context-fixture", name: "Context fixture", api: .openAICompletions,
              provider: "poki-custom", baseUrl: "http://127.0.0.1:\(server.port)/v1",
              reasoning: reasoning, input: [.text, .image],
              cost: ModelCost(input: 0, output: 0, cacheRead: 0, cacheWrite: 0),
              contextWindow: contextWindow, maxTokens: 100)
    }

    private func toolAssistant(_ step: Int) -> AssistantMessage {
        let call = ToolCall(id: "call-\(step)", name: "look", arguments: [:])
        return AssistantMessage(content: [.toolCall(call)], api: .openAICompletions,
                                provider: "poki-custom", model: "context-fixture",
                                usage: Usage(input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0),
                                stopReason: .toolUse)
    }

    private func conversation(turns: Int, model: Model? = nil, usageTotal: Int = 15) -> [AgentMessage] {
        let api = model?.api ?? .openAICompletions
        let provider = model?.provider ?? "poki-custom"
        let modelID = model?.id ?? "context-fixture"
        var messages: [AgentMessage] = []
        for turn in 1...turns {
            messages.append(.user(UserMessage(content: .text("Question \(turn)"))))
            let assistant = AssistantMessage(
                content: [.text(TextContent(text: "Answer \(turn)"))],
                api: api, provider: provider, model: modelID,
                usage: Usage(input: usageTotal, output: 5, cacheRead: 0, cacheWrite: 0, totalTokens: usageTotal),
                stopReason: .stop)
            messages.append(.assistant(assistant))
        }
        return messages
    }
}

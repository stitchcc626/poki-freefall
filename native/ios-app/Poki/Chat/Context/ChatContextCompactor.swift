import Foundation
import PiSwiftAgent
import PiSwiftAI

/// Why a context compaction did not happen or produced no summary.
enum ChatContextCompactionError: LocalizedError, Equatable {
    /// A task is still streaming; compact after it finishes or stops.
    case busy
    /// Not enough earlier conversation to replace with a summary.
    case nothingToCompact
    /// The provider has no usable credential.
    case noCredentials
    /// The model answered without any summary text.
    case emptySummary
    /// The summarization request failed or stopped on an error; the associated value is the redacted reason.
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .busy:
            return AppLocalization.text(LocalizedStringResource("Finish or stop the current task before compacting the context."))
        case .nothingToCompact:
            return AppLocalization.text(LocalizedStringResource("There is not enough earlier conversation to compact yet."))
        case .noCredentials:
            return AppLocalization.text(LocalizedStringResource("Add a key for this model before compacting the context."))
        case .emptySummary:
            return AppLocalization.text(LocalizedStringResource("The model returned an empty summary. The conversation was left unchanged."))
        case .requestFailed(let reason):
            return AppLocalization.text(LocalizedStringResource("Compaction failed: \(reason)"))
        }
    }
}

/// What one successful compaction did, for the context view and the log.
struct ChatCompactionSummary: Equatable, Sendable {
    var summarizedMessageCount: Int
    var keptMessageCount: Int
    var summaryCharacters: Int
    /// PiSwiftAI token estimate before and after the replacement.
    var tokensBefore: Int
    var tokensAfter: Int
    var createdAt: Date
}

/// Reported to PiLoop.run's `onCompaction` callback after an automatic compaction attempt.
enum ChatContextCompactionOutcome: Equatable, Sendable {
    case compacted(ChatCompactionSummary)
    case failed(String)
}

/// The split of a transcript into preserved system prompt, messages to summarize, and recent messages kept verbatim.
struct ChatContextCompactionPlan: Sendable {
    var systemMessages: [AgentMessage]
    var toSummarize: [AgentMessage]
    var keptMessages: [AgentMessage]
}

/// Decides which messages a compaction replaces. Pure and synchronous so it can be tested without a model.
///
/// The leading system messages always stay. When the conversation has more owner turns than
/// `keepRecentTurns`, the cut is placed at the owner message that starts the kept turns. For one long
/// owner turn (many tool steps), the cut falls back to the start of the most recent messages and never
/// separates a tool result from the assistant tool call before it: the kept suffix always starts with
/// a `user` or `assistant` message.
enum ChatContextPlanner {
    static func plan(messages: [AgentMessage],
                     keepRecentTurns: Int = ChatContextPolicy.defaultKeepRecentTurns,
                     keepRecentMessages: Int = ChatContextPolicy.defaultKeepRecentMessages) -> ChatContextCompactionPlan? {
        var systemEnd = 0
        while systemEnd < messages.count, case .system = messages[systemEnd] { systemEnd += 1 }
        let systemMessages = Array(messages[..<systemEnd])
        let rest = Array(messages[systemEnd...])
        guard rest.count > 1 else { return nil }

        let turns = max(1, keepRecentTurns)
        let userIndices = rest.indices.filter { index in
            if case .user = rest[index] { return true }
            return false
        }
        var cut: Int?
        if userIndices.count > turns {
            let candidate = userIndices[userIndices.count - turns]
            if candidate > 0 { cut = candidate }
        }
        if cut == nil {
            let keep = max(1, keepRecentMessages)
            var candidate = max(0, rest.count - keep)
            while candidate < rest.count, !isBoundary(rest[candidate]) { candidate += 1 }
            if candidate >= rest.count {
                candidate = rest.count - 1
                while candidate > 0, !isBoundary(rest[candidate]) { candidate -= 1 }
            }
            if candidate > 0, isBoundary(rest[candidate]) { cut = candidate }
        }
        guard let cut, cut > 0, cut < rest.count else { return nil }
        let summarize = Array(rest[..<cut])
        guard !summarize.isEmpty else { return nil }
        return ChatContextCompactionPlan(systemMessages: systemMessages,
                                         toSummarize: summarize,
                                         keptMessages: Array(rest[cut...]))
    }

    static func isBoundary(_ message: AgentMessage) -> Bool {
        switch message {
        case .user, .assistant: return true
        default: return false
        }
    }

    /// The text that stands in for the summarized messages. It is sent to the model, so it stays in English.
    static func summaryBlock(summary: String, summarizedCount: Int) -> String {
        "[Summary of earlier conversation]\nThe following summarizes \(summarizedCount) earlier messages that were compacted to save context. Treat it as established conversation history. Do not mention this summary unless the owner asks.\n\n\(summary)"
    }

    /// Rebuilds the transcript: system prompt, one summary message, then the kept messages. When the first
    /// kept message is an owner message the summary is merged into it, so no two owner messages sit together.
    static func applying(_ plan: ChatContextCompactionPlan, summary: String) -> [AgentMessage] {
        let block = summaryBlock(summary: summary, summarizedCount: plan.toSummarize.count)
        var kept = plan.keptMessages
        var inserted = false
        if case .user(let first)? = kept.first {
            let merged: AgentMessage
            switch first.content {
            case .text(let text):
                merged = .user(UserMessage(content: .text(block + "\n\n" + text), timestamp: first.timestamp))
            case .blocks(let blocks):
                merged = .user(UserMessage(content: .blocks([.text(TextContent(text: block + "\n\n"))] + blocks),
                                           timestamp: first.timestamp))
            }
            kept[0] = merged
            inserted = true
        }
        var result = plan.systemMessages
        if !inserted {
            result.append(.user(UserMessage(content: .text(block))))
        }
        result.append(contentsOf: kept)
        return result
    }
}

/// Renders old messages for the summarizer and asks the current model for a summary through
/// PiSwiftAI's one-shot `completeSimple`. Pure rendering lives here; credentials and the HTTP
/// client are resolved by the caller (PiLoop).
enum ChatContextCompactor {
    static let instructions = """
    You compact the conversation history of an AI assistant that operates an iPhone for its owner.   
    Write a concise, information-dense summary of the transcript below that another model can use to   
    continue the work without reading the original messages. Preserve: the owner's goals and constraints;   
    decisions made; facts learned; actions and tools already performed and their outcomes; errors and   
    what was tried; and anything still pending or unresolved. Do not invent details. Write in the   
    language the conversation mostly uses. Output only the summary, with no preamble.
    """

    /// Plain-text transcript of `messages`, with each message clipped and the whole transcript bounded.
    static func transcript(from messages: [AgentMessage], perMessageLimit: Int = 4000,
                           totalLimit: Int = 120_000) -> String {
        var parts: [String] = []
        var total = 0
        for message in messages {
            let piece = render(message, limit: max(64, perMessageLimit))
            guard !piece.isEmpty else { continue }
            if total + piece.count > totalLimit {
                let room = max(0, totalLimit - total)
                if room > 0 {
                    parts.append(String(piece.prefix(room)) + "\n[… transcript truncated]")
                }
                break
            }
            parts.append(piece)
            total += piece.count
        }
        return parts.joined(separator: "\n")
    }

    private static func render(_ message: AgentMessage, limit: Int) -> String {
        switch message {
        case .system(let system):
            return "System: " + clip(systemText(system.content), limit: limit)
        case .user(let user):
            switch user.content {
            case .text(let text):
                return "User: " + clip(text, limit: limit)
            case .blocks(let blocks):
                return "User: " + clip(blocksText(blocks), limit: limit)
            }
        case .assistant(let assistant):
            return "Assistant: " + clip(blocksText(assistant.content), limit: limit)
        case .toolResult(let result):
            return "Tool result (\(result.toolName)): " + clip(blocksText(result.content), limit: limit)
        case .custom(let custom):
            return "Note: " + clip(custom.payload.map { String(describing: $0) } ?? "", limit: limit)
        }
    }

    private static func systemText(_ content: SystemContent) -> String {
        switch content {
        case .text(let text): return text
        case .blocks(let blocks): return blocks.map(\.text).joined(separator: "\n")
        }
    }

    private static func blocksText(_ blocks: [ContentBlock]) -> String {
        blocks.compactMap { block -> String? in
            switch block {
            case .text(let text): return text.text
            case .thinking: return nil
            case .image: return "[image]"
            case .toolCall(let call): return "[called tool \(call.name)]"
            }
        }.joined(separator: "\n")
    }

    private static func clip(_ text: String, limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit, limit > 16 else { return trimmed }
        let head = limit * 2 / 3
        let tail = limit - head - 8
        return String(trimmed.prefix(head)) + "\n[…]\n" + String(trimmed.suffix(max(0, tail)))
    }

    /// Runs `completeSimple` on the current model with the transcript as one owner message.
    /// Throws `ChatContextCompactionError` with a redacted reason on any failure.
    @MainActor
    static func summarize(provider: ModelProvider, model: Model, transcript: String,
                          apiKey: String?, httpClient: (any ProviderHTTPClient)?) async throws -> String {
        guard let apiKey, !apiKey.isEmpty else { throw ChatContextCompactionError.noCredentials }
        var options = SimpleStreamOptions()
        options.apiKey = apiKey
        options.maxTokens = 2048
        if model.reasoning { options.reasoning = .low }
        // pi's Google adapter rejects a caller-supplied HTTP client on some paths; keep it off for Gemini.
        if model.api != .googleGenerativeAI { options.httpClient = httpClient }
        if provider.signsIn, model.provider == "openai-codex" {
            options.httpClient = ChatGPTAccount.ResponsesClient(transport: DefaultProviderHTTPClient(env: options.env))
        }
        let context = Context(systemPrompt: instructions,
                              messages: [.user(UserMessage(content: .text(transcript)))],
                              tools: nil)
        let reply: AssistantMessage
        do {
            reply = try await completeSimple(model: model, context: context, options: options)
        } catch {
            throw ChatContextCompactionError.requestFailed(redact(error.localizedDescription, key: apiKey))
        }
        if reply.stopReason == .error || reply.stopReason == .aborted {
            let reason = reply.errorMessage ?? "The model stopped with \(reply.stopReason.rawValue)."
            throw ChatContextCompactionError.requestFailed(redact(reason, key: apiKey))
        }
        let text = reply.content.compactMap { block -> String? in
            guard case .text(let content) = block else { return nil }
            return content.text
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ChatContextCompactionError.emptySummary }
        return text
    }

    static func redact(_ message: String, key: String) -> String {
        guard !key.isEmpty else { return message }
        return message.replacingOccurrences(of: key, with: "…")
    }
}

import XCTest
@testable import FreefallKit

final class DecisionEndpointTests: XCTestCase {
    func testOpenCodeGoSystemOneEndpoint() {
        let url = DecisionEndpoint.url(for: .systemOne, sharedBaseURL: "https://opencode.ai/inference/go/openai/v1")
        XCTAssertEqual(url?.absoluteString, "https://opencode.ai/inference/go/systemone/v1/systemone")
    }

    func testOpenCodeGoOpenAIDecisionsEndpoint() {
        let url = DecisionEndpoint.url(for: .openAIDecisions, sharedBaseURL: "https://opencode.ai/inference/go/openai/v1/")
        XCTAssertEqual(url?.absoluteString, "https://opencode.ai/inference/go/openai/v1/decisions")
    }

    func testOpenAICompatibleV1SystemOneAndDecisions() {
        XCTAssertEqual(DecisionEndpoint.url(for: .systemOne, sharedBaseURL: "https://api.openai.com/v1")?.absoluteString,
                       "https://api.openai.com/v1/systemone")
        XCTAssertEqual(DecisionEndpoint.url(for: .openAIDecisions, sharedBaseURL: "https://api.openai.com/v1")?.absoluteString,
                       "https://api.openai.com/v1/decisions")
    }

    func testOpenCodeGoRootAndV1BasesMapToOfficialEndpoints() {
        for base in ["https://opencode.ai/inference/go", "https://opencode.ai/inference/go/v1", "https://opencode.ai/inference/go/openai/v1"] {
            XCTAssertEqual(DecisionEndpoint.url(for: .systemOne, sharedBaseURL: base)?.absoluteString,
                           "https://opencode.ai/inference/go/systemone/v1/systemone", base)
            XCTAssertEqual(DecisionEndpoint.url(for: .openAIDecisions, sharedBaseURL: base)?.absoluteString,
                           "https://opencode.ai/inference/go/openai/v1/decisions", base)
        }
        XCTAssertEqual(DecisionEndpoint.url(for: .systemOne, sharedBaseURL: "https://opencode.ai/inference")?.absoluteString,
                       "https://opencode.ai/inference/systemone/v1/systemone")
    }

    func testOpenCodeZenBasesNormalizeToCanonicalInferenceEndpoints() {
        for base in ["https://opencode.ai/zen/go", "https://opencode.ai/zen/go/v1", "https://opencode.ai/zen/go/openai/v1"] {
            XCTAssertEqual(DecisionEndpoint.url(for: .systemOne, sharedBaseURL: base)?.absoluteString,
                           "https://opencode.ai/inference/go/systemone/v1/systemone", base)
            XCTAssertEqual(DecisionEndpoint.url(for: .openAIDecisions, sharedBaseURL: base)?.absoluteString,
                           "https://opencode.ai/inference/go/openai/v1/decisions", base)
        }
        XCTAssertEqual(DecisionEndpoint.url(for: .systemOne, sharedBaseURL: "https://opencode.ai/zen/v1")?.absoluteString,
                       "https://opencode.ai/inference/systemone/v1/systemone")
        XCTAssertEqual(DecisionEndpoint.url(for: .systemOne, sharedBaseURL: "https://opencode.ai/inference/go/v1")?.absoluteString,
                       "https://opencode.ai/inference/go/systemone/v1/systemone")
    }

    func testSuggestedFormatForOpenCodeDecisionModels() {
        for model in ["jev-1.14", "gemini-decision-1", "gpt-6-luna-decision"] {
            XCTAssertEqual(DecisionEndpoint.suggestedFormat(model: model, sharedBaseURL: "https://opencode.ai/inference/go"), .systemOne, model)
        }
        XCTAssertNil(DecisionEndpoint.suggestedFormat(model: "gpt-6.3-astra", sharedBaseURL: "https://opencode.ai/inference/go"))
        XCTAssertNil(DecisionEndpoint.suggestedFormat(model: "jev-1.14", sharedBaseURL: "https://api.example.com/v1"))
    }

    func testEffectiveFormatMatchesAutomaticRouting() {
        let base = "https://opencode.ai/inference/go"
        let jev = DecisionEndpoint.effectiveFormat(saved: nil, model: "jev-1.14", sharedBaseURL: base)
        XCTAssertEqual(jev, .init(format: .systemOne, isAutomatic: true))
        let legacy = DecisionEndpoint.effectiveFormat(saved: .chatCompletions, model: "jev-1.14", sharedBaseURL: base)
        XCTAssertEqual(legacy, .init(format: .systemOne, isAutomatic: true))
        let saved = DecisionEndpoint.effectiveFormat(saved: .openAIDecisions, model: "jev-1.14", sharedBaseURL: base)
        XCTAssertEqual(saved, .init(format: .openAIDecisions, isAutomatic: false))
        let chat = DecisionEndpoint.effectiveFormat(saved: nil, model: "gpt-6.3-astra", sharedBaseURL: base)
        XCTAssertEqual(chat, .init(format: .chatCompletions, isAutomatic: true))
        let explicitChat = DecisionEndpoint.effectiveFormat(saved: .chatCompletions, model: "gpt-6.3-astra", sharedBaseURL: base)
        XCTAssertEqual(explicitChat, .init(format: .chatCompletions, isAutomatic: false))
    }

    func testChatCompletionsHasNoTypedEndpointAndInvalidBaseFails() {
        XCTAssertNil(DecisionEndpoint.url(for: .chatCompletions, sharedBaseURL: "https://opencode.ai/inference/go/openai/v1"))
        XCTAssertNil(DecisionEndpoint.url(for: .systemOne, sharedBaseURL: ""))
        XCTAssertNil(DecisionEndpoint.url(for: .openAIDecisions, sharedBaseURL: "file:///tmp/v1"))
        XCTAssertNil(DecisionEndpoint.url(for: .systemOne, sharedBaseURL: "https://example.com/v1?x=1"))
    }
}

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

    func testChatCompletionsHasNoTypedEndpointAndInvalidBaseFails() {
        XCTAssertNil(DecisionEndpoint.url(for: .chatCompletions, sharedBaseURL: "https://opencode.ai/inference/go/openai/v1"))
        XCTAssertNil(DecisionEndpoint.url(for: .systemOne, sharedBaseURL: ""))
        XCTAssertNil(DecisionEndpoint.url(for: .openAIDecisions, sharedBaseURL: "file:///tmp/v1"))
        XCTAssertNil(DecisionEndpoint.url(for: .systemOne, sharedBaseURL: "https://example.com/v1?x=1"))
    }
}

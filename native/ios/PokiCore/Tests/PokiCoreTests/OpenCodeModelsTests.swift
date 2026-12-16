import XCTest
@testable import PokiCore

final class OpenCodeModelsTests: XCTestCase {
    func testCatalogAddressesIncludeGoInferenceAndConsoleForAGoChatBase() {
        let addresses = OpenCodeModels.catalogAddresses(forBase: "https://opencode.ai/inference/go/openai/v1/")
        XCTAssertEqual(addresses, [
            "https://opencode.ai/inference/go/openai/v1",
            "https://opencode.ai/inference/go/v1",
            "https://opencode.ai/inference/v1",
            "https://opencode.ai/console/api/v1",
        ])
    }

    func testCatalogAddressesAddEveryOpenCodeCatalogForAnyOpenCodeBase() {
        let addresses = OpenCodeModels.catalogAddresses(forBase: "https://opencode.ai/v1")
        XCTAssertEqual(Array(addresses.prefix(1)), ["https://opencode.ai/v1"])
        XCTAssertTrue(addresses.contains(OpenCodeModels.goAddress))
        XCTAssertTrue(addresses.contains(OpenCodeModels.inferenceAddress))
        XCTAssertTrue(addresses.contains(OpenCodeModels.consoleAddress))
        XCTAssertEqual(addresses.count, Set(addresses.map { $0.lowercased() }).count)
    }

    func testModelsListKeepsChatAndDecisionAndDropsEmbeddings() {
        let json = """
        {"object":"list","data":[
          {"id":"deepseek-v4.1-flash","type":"chat"},
          {"id":"jev-1.14","type":"decision"},
          {"id":"text-embedding-3-small","type":"embedding"},
          {"id":"whisper-1","type":"audio"},
          {"id":"models/gemini-decision-2","type":"decision"}
        ]}
        """.data(using: .utf8)!
        let ids = OpenCodeModels.ids(fromModelsJSON: json)
        XCTAssertEqual(ids, ["deepseek-v4.1-flash", "jev-1.14", "gemini-decision-2"])
    }

    func testConsoleListReadsEveryProviderAndKeepsChatAndDecision() {
        let json = """
        {
          "opencode-go": {"id":"opencode-go","models":{
            "gpt-6-luna-decision":{"type":"decision"},
            "gpt-6-luna":{"type":"chat"},
            "qwen3-embedding-8b":{"type":"embedding"}
          }},
          "console-openai":{"id":"console-openai","models":{
            "gpt-5.6-luna":{"type":"chat"},
            "image-model":{"type":"image"}
          }}
        }
        """.data(using: .utf8)!
        let ids = OpenCodeModels.ids(fromConsoleJSON: json).sorted()
        XCTAssertEqual(ids, ["gpt-5.6-luna", "gpt-6-luna", "gpt-6-luna-decision"])
    }

    func testMergedListsAreUniqueAndSorted() {
        let merged = OpenCodeModels.merged([["b", "a"], ["a", "c"]])
        XCTAssertEqual(merged, ["a", "b", "c"])
    }
}

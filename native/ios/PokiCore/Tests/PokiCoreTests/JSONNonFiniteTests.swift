import Foundation
import XCTest
@testable import PokiCore

/// Iteration 3 (IOS-C-06): a non-finite number is an explicit error, never a silent null.
final class JSONNonFiniteTests: XCTestCase {
    func testANonFiniteNumberIsAnExplicitErrorNotNull() throws {
        for (value, name) in [(Double.nan, "nan"), (Double.infinity, "infinity"), (-Double.infinity, "-infinity")] {
            let json = JSON.number(value)
            XCTAssertNotEqual(json.serialized(), "null", name)
            let fallback = try JSON.parse(json.data())
            XCTAssertEqual(fallback["error"]?["code"]?.string, "invalid_json_value")
            XCTAssertTrue(fallback["error"]?["message"]?.string?.contains(name) == true, fallback.serialized())
            XCTAssertThrowsError(try json.encoded()) { error in
                XCTAssertEqual((error as? JSONValueError)?.value, name)
            }
        }
    }

    func testTheErrorNamesWhereTheValueWas() throws {
        let json: JSON = ["messages": [["score": .number(.nan)]], "ok": true]
        do {
            _ = try json.encoded()
            XCTFail("encoded() must throw for a non-finite number")
        } catch let error as JSONValueError {
            XCTAssertEqual(error.path, "messages[0].score")
            XCTAssertEqual(error.value, "nan")
        }
        let fallback = try JSON.parse(json.data())
        XCTAssertEqual(fallback["error"]?["code"]?.string, "invalid_json_value")
        XCTAssertTrue(fallback["error"]?["message"]?.string?.contains("messages[0].score") == true)
    }

    func testFiniteValuesAreUnchanged() throws {
        let json: JSON = ["a": 1, "b": [2.5, -3], "c": .null, "d": "x"]
        XCTAssertEqual(try JSON.parse(try json.encoded()), json)
        XCTAssertEqual(json.data(), try json.encoded())
    }
}

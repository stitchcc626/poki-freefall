import XCTest
@testable import PokiCore

/// Iteration 3 (IOS-C-05): plain http is allowed only to this phone or a private network,
/// judged on the parsed address and never on how a host name starts.
final class DeciderAddressTests: XCTestCase {
    private func url(_ address: String) -> URL? {
        DeciderSettings(provider: .custom, model: "clef-flash", address: address).url
    }

    func testANameThatStartsLikeAPrivateAddressIsNotLocal() {
        for address in ["http://10.evil.com/v1/systemone", "http://192.168.evil.com/v1/systemone",
                        "http://172.20.attacker.example/v1/systemone", "http://100.64.attacker.example/v1/systemone",
                        "http://127.0.0.1.evil.com/v1/systemone", "http://localhost.evil.com/v1/systemone"] {
            XCTAssertNil(url(address), address)
        }
    }

    func testLiteralPrivateAddressesAreLocal() {
        for address in ["http://10.0.0.5:8000/v1", "http://192.168.1.20:8000/v1", "http://172.16.0.1/v1",
                        "http://172.31.255.254/v1", "http://127.0.0.1:8080/v1", "http://100.64.0.1/v1",
                        "http://169.254.1.1/v1", "http://localhost:8080/v1", "http://mac.local:8080/v1",
                        "http://[::1]:8080/v1", "http://[fd00::1]:8080/v1", "http://[fe80::1%25en0]:8080/v1"] {
            XCTAssertNotNil(url(address), address)
        }
    }

    func testPublicAddressesNeedHTTPS() {
        for address in ["http://172.32.0.1/v1", "http://100.1.2.3/v1", "http://8.8.8.8/v1", "http://[2001:db8::1]/v1"] {
            XCTAssertNil(url(address), address)
        }
        XCTAssertNotNil(url("https://clef.example.com/v1/systemone"))
        XCTAssertNotNil(url("https://8.8.8.8/v1"))
    }

    func testTheHelperReadsAddressesNotPrefixes() {
        XCTAssertTrue(DeciderSettings.isLocalAddress("10.1.2.3"))
        XCTAssertFalse(DeciderSettings.isLocalAddress("10.evil.com"))
        XCTAssertFalse(DeciderSettings.isLocalAddress("192.168.evil.com"))
        XCTAssertTrue(DeciderSettings.isLocalAddress("192.168.0.200"))
        XCTAssertTrue(DeciderSettings.isLocalAddress("::1"))
        XCTAssertFalse(DeciderSettings.isLocalAddress("::2"))
        XCTAssertFalse(DeciderSettings.isLocalAddress(""))
    }
}

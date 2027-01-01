import XCTest

@testable import bili

final class BiliAPIClientAppHeadersTests: XCTestCase {
    func testStableHexTokenRepeatsUTF8ScalarHexUntilRequestedLength() {
        XCTAssertEqual(BiliAPIClient.stableHexToken(seed: "ab", length: 10), "fb8e20fc2e")
    }
    func testStableHexTokenUsesFallbackForEmptySeed() {
        XCTAssertEqual(BiliAPIClient.stableHexToken(seed: "", length: 8), "e3b0c442")
    }
}

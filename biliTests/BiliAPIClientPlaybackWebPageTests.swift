import XCTest

@testable import bili

final class BiliAPIClientPlaybackWebPageTests: XCTestCase {
    func testFullPageAndChunkedJSONAgreeForCombiningMarksEscapesAndTruncation() throws {
        let payload = "{\"title\":\"\u{0301}}中文🚲\",\"nested\":{\"q\":\"\\\\\\\"\"}}"
        let page = "前缀 window.__playinfo__=" + payload + ";next={}"
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(payload.utf8)))
        XCTAssertEqual(BiliAPIClient.extractBalancedJSONObject(from: page[...]), payload)
        var parser = BiliWebPagePlayInfoStreamParser()
        for byte in page.utf8 { _ = parser.append(Data([byte])) }
        XCTAssertEqual(parser.extractedJSON, payload)
        XCTAssertNil(BiliAPIClient.extractBalancedJSONObject(from: payload.dropLast()))
        XCTAssertNil(BiliAPIClient.extractBalancedJSONObject(from: ""[...]))
    }

    func testExtractBalancedJSONObjectIgnoresBracesAndEscapedQuotesInsideStrings() throws {
        let source = #"""
            prefix {"message":"literal { brace } and escaped quote \\\" stay in string","nested":{"value":true}} suffix
            """#
        let json = try XCTUnwrap(BiliAPIClient.extractBalancedJSONObject(from: source[...]))
        XCTAssertEqual(
            json, #"{"message":"literal { brace } and escaped quote \\\" stay in string","nested":{"value":true}}"#)
    }
}

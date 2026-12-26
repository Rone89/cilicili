import Foundation
import XCTest

@testable import bili

final class SponsorBlockRecoveryTests: XCTestCase {
    func testSingleServerRetriesOnlyTransientFailuresUpToThreeAttempts() {
        for error: Error in [URLError(.timedOut), BiliAPIError.api(code: 502, message: nil)] {
            let actions = (1...3).map {
                SponsorBlockRecovery.action(for: error, serverIndex: 0, serverCount: 1, attempt: $0)
            }
            XCTAssertEqual(actions, [.retry, .retry, .stop])
        }
    }

    func testMultipleServersSkipRetryForBadGatewayAndMalformedPayload() {
        let decoding = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "invalid"))
        for error: Error in [BiliAPIError.api(code: 502, message: nil), decoding] {
            XCTAssertEqual(SponsorBlockRecovery.action(for: error, serverIndex: 0, serverCount: 2, attempt: 1), .nextServer)
            XCTAssertEqual(SponsorBlockRecovery.action(for: error, serverIndex: 1, serverCount: 2, attempt: 1), .stop)
        }
    }

    func testOtherServerErrorsRetryOnceBeforeFailoverAndCancellationStopsImmediately() {
        let error = BiliAPIError.api(code: 503, message: nil)
        XCTAssertEqual(SponsorBlockRecovery.action(for: error, serverIndex: 0, serverCount: 2, attempt: 1), .retry)
        XCTAssertEqual(SponsorBlockRecovery.action(for: error, serverIndex: 0, serverCount: 2, attempt: 2), .nextServer)
        XCTAssertEqual(SponsorBlockRecovery.action(for: error, serverIndex: 1, serverCount: 2, attempt: 2), .stop)
        for failure: Error in [URLError(.cancelled), CancellationError(), BiliAPIError.api(code: 400, message: nil)] {
            XCTAssertEqual(SponsorBlockRecovery.action(for: failure, serverIndex: 0, serverCount: 2, attempt: 1), .stop)
        }
    }
}

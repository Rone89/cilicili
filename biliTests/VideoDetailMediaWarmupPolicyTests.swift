import XCTest

@testable import bili

final class VideoDetailMediaWarmupPolicyTests: XCTestCase {
    private func allowsWarmup(
        time: Double? = 10, rate: Double = 1, playing: Bool = true, observing: Bool = true,
        buffering: Bool = false, seeking: Bool = false,
        ranges: [PlayerBufferedRange] = [.init(start: 8, end: 14)]
    ) -> Bool {
        let snapshot = PlayerPlaybackSnapshot(
            currentTime: time, duration: 60, isPlaying: playing, isSeekable: true,
            bufferedRanges: ranges, bufferObservationAvailable: observing)
        return VideoDetailMediaWarmupPolicy.allowsWarmup(
            snapshot: snapshot, playbackRate: rate, isBuffering: buffering, isSeeking: seeking)
    }

    func testRequiresMoreThanTwoAndAHalfSecondsAtCurrentSpeed() {
        XCTAssertTrue(allowsWarmup())
        XCTAssertFalse(allowsWarmup(rate: 2))
        XCTAssertFalse(allowsWarmup(rate: 2, ranges: [.init(start: 9, end: 15)]))
        XCTAssertTrue(allowsWarmup(rate: 2, ranges: [.init(start: 9, end: 15.1)]))
    }

    func testOnlyContiguousCoverageFromPlayheadCounts() {
        XCTAssertFalse(allowsWarmup(ranges: [.init(start: 9, end: 11), .init(start: 11.2, end: 40)]))
        XCTAssertFalse(allowsWarmup(ranges: [.init(start: 10.1, end: 40)]))
        XCTAssertTrue(allowsWarmup(ranges: [.init(start: 11, end: 14), .init(start: 9, end: 11)]))
    }

    func testUnavailableOrInvalidMeasurementsDoNotStartSpeculativeMedia() {
        XCTAssertFalse(allowsWarmup(observing: false))
        XCTAssertFalse(allowsWarmup(time: nil))
        XCTAssertFalse(allowsWarmup(ranges: []))
        XCTAssertFalse(allowsWarmup(rate: 0))
        XCTAssertFalse(allowsWarmup(rate: .nan))
    }

    func testWaitsForPlaybackToRecoverEvenWhenRangesAppearHealthy() {
        XCTAssertFalse(allowsWarmup(buffering: true))
        XCTAssertFalse(allowsWarmup(seeking: true))
        XCTAssertFalse(allowsWarmup(playing: false))
        XCTAssertTrue(allowsWarmup())
    }
}

import XCTest
@testable import bili

final class AppMemoryPressureAndHighEnergyTests: XCTestCase {
    func testMemoryPressureCooldownPolicyThrottlesWarningsButAllowsCritical() {
        var policy = AppMemoryPressureCooldownPolicy(minimumWarningInterval: 2.0)
        let t0 = Date(timeIntervalSince1970: 1_000)

        XCTAssertTrue(policy.shouldHandle(level: .warning, now: t0))
        XCTAssertFalse(policy.shouldHandle(level: .warning, now: t0.addingTimeInterval(1.0)))
        XCTAssertTrue(policy.shouldHandle(level: .warning, now: t0.addingTimeInterval(2.0)))
        XCTAssertTrue(policy.shouldHandle(level: .critical, now: t0.addingTimeInterval(2.1)))
    }

    func testHighEnergyDataDecodesValidPayloadAndRejectsEmpty() {
        let validJSON = Data(#"{"step_sec":5,"events":{"default":[10,40,20,80]}}"#.utf8)
        let decoded = PlayerHighEnergyData.decode(from: validJSON)
        XCTAssertEqual(decoded?.stepSeconds, 5)
        XCTAssertEqual(decoded?.values, [10, 40, 20, 80])

        let tooShortJSON = Data(#"{"step_sec":5,"events":{"default":[10]}}"#.utf8)
        XCTAssertNil(PlayerHighEnergyData.decode(from: tooShortJSON))
    }

    func testHighEnergySamplerProducesNormalizedBoundedPeaks() {
        XCTAssertTrue(PlayerHighEnergyCurveSampler.normalizedPeaks(values: [], columns: 10).isEmpty)
        XCTAssertTrue(PlayerHighEnergyCurveSampler.normalizedPeaks(values: [5], columns: 10).isEmpty)
        XCTAssertTrue(PlayerHighEnergyCurveSampler.normalizedPeaks(values: [0, 0, 0], columns: 10).isEmpty)

        let peaks = PlayerHighEnergyCurveSampler.normalizedPeaks(
            values: [0, 50, .nan, 100, -5, 25, 75, 10],
            columns: 8
        )
        XCTAssertEqual(peaks.count, 8)
        XCTAssertTrue(peaks.allSatisfy { $0 >= 0 && $0 <= 1 })
    }
}

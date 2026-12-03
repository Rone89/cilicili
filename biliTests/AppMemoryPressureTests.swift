import XCTest

@testable import bili

final class AppMemoryPressureTests: XCTestCase {
    func testMemoryPressureCooldownPolicyThrottlesWarningsButAllowsCritical() {
        var policy = AppMemoryPressureCooldownPolicy(minimumWarningInterval: 2.0)
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(policy.shouldHandle(level: .warning, now: t0))
        XCTAssertFalse(policy.shouldHandle(level: .warning, now: t0.addingTimeInterval(1.0)))
        XCTAssertTrue(policy.shouldHandle(level: .warning, now: t0.addingTimeInterval(2.0)))
        XCTAssertTrue(policy.shouldHandle(level: .critical, now: t0.addingTimeInterval(2.1)))
    }
}

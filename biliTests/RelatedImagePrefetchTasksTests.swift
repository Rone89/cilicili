import XCTest

@testable import bili

@MainActor final class RelatedImagePrefetchTasksTests: XCTestCase {
    func testCancelledCompletionCannotRemoveReplacement() async throws {
        for cancelAll in [false, true] {
            let tasks = RelatedImagePrefetchTasks()
            let id = "video"
            let (first, releaseFirst) = AsyncStream<Void>.makeStream()
            let (second, releaseSecond) = AsyncStream<Void>.makeStream()
            defer { releaseFirst.finish(); releaseSecond.finish() }
            let started = expectation(description: "First load in flight")
            let old = try XCTUnwrap(tasks.start(id) {
                started.fulfill()
                for await _ in first {}
            })
            await fulfillment(of: [started], timeout: 2)
            if cancelAll { tasks.cancelAll() } else { tasks.cancel(id) }
            let replacement = try XCTUnwrap(tasks.start(id) {
                for await _ in second {}
            })
            releaseFirst.finish()
            await old.value
            XCTAssertTrue(old.isCancelled)
            XCTAssertTrue(tasks.contains(id))
            XCTAssertNil(tasks.start(id) {})
            tasks.cancel(id)
            XCTAssertTrue(replacement.isCancelled)
            releaseSecond.finish()
            await replacement.value
            XCTAssertFalse(tasks.contains(id))
            let fresh = try XCTUnwrap(tasks.start(id) {})
            await fresh.value
            XCTAssertFalse(tasks.contains(id))
        }
    }
}

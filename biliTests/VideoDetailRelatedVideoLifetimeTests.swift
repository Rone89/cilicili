import XCTest

@testable import bili

@MainActor final class VideoDetailRelatedVideoLifetimeTests: XCTestCase {
    func testSameVideoPreservesGenerationAndPreloadState() {
        let lifetime = VideoDetailRelatedVideoLifetime(videoID: "A")
        let generation = lifetime.generation
        let state = lifetime.preloadState
        state.preloadedVideoIDs.insert("related")

        XCTAssertFalse(lifetime.transition(to: "A"))
        XCTAssertTrue(lifetime.isCurrent(generation))
        XCTAssertTrue(lifetime.preloadState === state)
        XCTAssertEqual(lifetime.preloadState.preloadedVideoIDs, ["related"])
    }

    func testSwitchingAndReturningToVideoDoesNotReviveOldGeneration() {
        let lifetime = VideoDetailRelatedVideoLifetime(videoID: "A")
        let original = lifetime.generation
        let oldState = lifetime.preloadState
        oldState.preloadedVideoIDs.insert("related")

        XCTAssertTrue(lifetime.transition(to: "B"))
        let second = lifetime.generation
        XCTAssertFalse(lifetime.isCurrent(original))
        XCTAssertTrue(lifetime.preloadState.preloadedVideoIDs.isEmpty)
        XCTAssertTrue(lifetime.transition(to: "A"))
        XCTAssertFalse(lifetime.isCurrent(original))
        XCTAssertFalse(lifetime.isCurrent(second))
        XCTAssertFalse(lifetime.preloadState === oldState)
    }

    func testLatePreloadCannotChangeNewVideoStateOrClearItsTask() async {
        let lifetime = VideoDetailRelatedVideoLifetime(videoID: "A")
        let generation = lifetime.generation
        let oldState = lifetime.preloadState
        let (events, release) = AsyncStream<Void>.makeStream()
        var currentTaskID = "A"
        let oldTask = Task { @MainActor in
            for await _ in events {}
            oldState.preloadedVideoIDs.remove("shared")
            if !Task.isCancelled, lifetime.isCurrent(generation) { currentTaskID = "" }
        }
        oldState.preloadedVideoIDs.insert("shared")

        lifetime.transition(to: "B")
        lifetime.preloadState.preloadedVideoIDs.insert("shared")
        currentTaskID = "B"
        release.finish()
        await oldTask.value

        XCTAssertEqual(currentTaskID, "B")
        XCTAssertEqual(lifetime.preloadState.preloadedVideoIDs, ["shared"])
        XCTAssertTrue(oldState.preloadedVideoIDs.isEmpty)
    }

    func testDetachInvalidatesOutstandingWorkForSameVideo() {
        let lifetime = VideoDetailRelatedVideoLifetime(videoID: "A")
        let generation = lifetime.generation
        let state = lifetime.preloadState
        lifetime.invalidate()
        XCTAssertFalse(lifetime.isCurrent(generation))
        XCTAssertFalse(lifetime.preloadState === state)
        XCTAssertFalse(lifetime.transition(to: "A"))
    }
}

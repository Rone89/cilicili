import Combine
import Foundation
import Observation
import XCTest
import os

@testable import bili

final class LibraryStoreObservationIsolationTests: XCTestCase {
    private final class ChangeCounter: Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: 0)
        func increment() { lock.withLock { $0 += 1 } }
        var value: Int { lock.withLock { $0 } }
    }

    @MainActor private func makeIsolatedStore() -> (LibraryStore, UserDefaults, String) {
        let suiteName = "cc.bili.tests.libraryStoreObservation.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (LibraryStore(userDefaults: defaults), defaults, suiteName)
    }

    @MainActor func testCDNProbeAndAvoidanceInvalidateTheirOwnReaders() {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let probes = ChangeCounter()
        let avoidance = ChangeCounter()
        withObservationTracking {
            _ = store.playbackCDNProbeSnapshotForCurrentContext
        } onChange: { probes.increment() }
        withObservationTracking {
            _ = store.activePlaybackCDNAvoidanceDescription
        } onChange: { avoidance.increment() }

        store.setDefaultPlaybackRate(1.5)
        XCTAssertEqual(probes.value, 0)
        let snapshot = PlaybackCDNProbeSnapshot(probedAt: Date(), recommendedPreference: nil, results: [])
        store.setPlaybackCDNProbeSnapshot(snapshot)
        XCTAssertEqual(probes.value, 1)
        XCTAssertEqual(avoidance.value, 0)
        XCTAssertTrue(store.temporarilyAvoidAutomaticPlaybackCDN(.ali))
        XCTAssertEqual(avoidance.value, 1)
        XCTAssertNotNil(store.activePlaybackCDNAvoidanceDescription)

        withObservationTracking {
            _ = store.activePlaybackCDNAvoidanceDescription
        } onChange: { avoidance.increment() }
        store.setPlaybackCDNPreference(.ali)
        XCTAssertEqual(avoidance.value, 2)
        XCTAssertNil(store.activePlaybackCDNAvoidanceDescription)
    }

    @MainActor func testFontSizeObservationIsolation() {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        let fontChanges = ChangeCounter()
        withObservationTracking {
            _ = store.followsSystemFontSize
            _ = store.manualFontSize
        } onChange: {
            fontChanges.increment()
        }

        store.recordAccountLibraryChange()
        store.recordAccountLibraryChange(purpose: .historyRead)
        store.setShowsHotSearches(false)
        store.setAppearanceMode(.dark)
        store.setDanmakuEnabled(false)
        store.setPreferredVideoQuality(80)
        XCTAssertEqual(fontChanges.value, 0, "Unrelated mutations must not invalidate font-size observers")

        store.setFollowsSystemFontSize(false)
        XCTAssertEqual(fontChanges.value, 1, "Toggling followsSystemFontSize must invalidate font-size observers")

        withObservationTracking {
            _ = store.followsSystemFontSize
            _ = store.manualFontSize
        } onChange: {
            fontChanges.increment()
        }
        store.setManualFontSize(.large)
        XCTAssertEqual(fontChanges.value, 2, "Updating manualFontSize must invalidate font-size observers")
    }

    @MainActor func testAccountRevisionObservationIsolation() {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        let favoriteChanges = ChangeCounter()
        withObservationTracking {
            _ = store.accountFavoriteChangeRevision
        } onChange: {
            favoriteChanges.increment()
        }

        store.recordAccountLibraryChange(purpose: .historyRead)
        store.setAppearanceMode(.light)
        store.setDanmakuEnabled(false)
        store.setPreferredVideoQuality(64)
        XCTAssertEqual(
            favoriteChanges.value, 0, "Watch-later and preference changes must not invalidate favorite observers")

        store.recordAccountLibraryChange(purpose: .interaction)
        XCTAssertEqual(favoriteChanges.value, 1, "Favorite revision bump must invalidate favorite observers")

        let watchLaterChanges = ChangeCounter()
        withObservationTracking {
            _ = store.accountWatchLaterChangeRevision
        } onChange: {
            watchLaterChanges.increment()
        }
        store.recordAccountLibraryChange(purpose: .interaction)
        XCTAssertEqual(watchLaterChanges.value, 0, "Favorite revision bump must not invalidate watch-later observers")

        store.recordAccountLibraryChange(purpose: .historyRead)
        XCTAssertEqual(watchLaterChanges.value, 1, "Watch-later revision bump must invalidate watch-later observers")
    }

    @MainActor func testCombineBackedPropertyObservationIsolationAndDelivery() {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        var guestValues: [Bool] = []
        var guestValueSeenInsideSink = false
        var axisValues: [DuoBarAxisPreference] = []
        var combinedFilterEmissions = 0
        var cancellables = Set<AnyCancellable>()

        store.$guestModeEnabled.sink { value in
            guestValues.append(value)
            guestValueSeenInsideSink = store.guestModeEnabled
        }.store(in: &cancellables)
        store.$duoBarAxis.sink { axisValues.append($0) }.store(in: &cancellables)
        store.$blocksAdDynamics.combineLatest(store.$blocksGoodsDynamics, store.$blocksChargingVideos)
            .combineLatest(store.$blockedDynamicKeywords)
            .dropFirst()
            .sink { _ in combinedFilterEmissions += 1 }
            .store(in: &cancellables)

        let guestObservationChanges = ChangeCounter()
        withObservationTracking {
            _ = store.guestModeEnabled
        } onChange: {
            guestObservationChanges.increment()
        }

        let axisObservationChanges = ChangeCounter()
        withObservationTracking {
            _ = store.duoBarAxis
        } onChange: {
            axisObservationChanges.increment()
        }

        store.setDanmakuEnabled(false)
        XCTAssertEqual(guestObservationChanges.value, 0, "Mutating danmakuEnabled must not invalidate guestModeEnabled")
        XCTAssertEqual(axisObservationChanges.value, 0, "Mutating danmakuEnabled must not invalidate duoBarAxis")

        store.setDuoBarAxis(.vertical)
        XCTAssertEqual(axisObservationChanges.value, 1)
        XCTAssertEqual(guestObservationChanges.value, 0, "Mutating duoBarAxis must not invalidate guestModeEnabled")
        XCTAssertEqual(axisValues, [.horizontal, .vertical])

        store.setGuestModeEnabled(true)
        XCTAssertEqual(guestObservationChanges.value, 1)
        XCTAssertEqual(guestValues, [false, true])
        XCTAssertTrue(guestValueSeenInsideSink, "Store property must already reflect the new value during Combine sink")

        store.setBlocksAdDynamics(false)
        XCTAssertEqual(combinedFilterEmissions, 1)
    }

    @MainActor func testLegacyObjectWillChangeCompatibility() {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        var emissions = 0
        let cancellable = store.objectWillChange.sink { emissions += 1 }
        defer { cancellable.cancel() }

        store.setAppearanceMode(.system)
        XCTAssertEqual(emissions, 0, "Assigning the same value must not emit spurious objectWillChange")

        let observedChanges = ChangeCounter()
        withObservationTracking {
            _ = store.appearanceMode
        } onChange: {
            observedChanges.increment()
        }
        store.setAppearanceMode(.system)
        XCTAssertEqual(observedChanges.value, 0, "Assigning the same value must not invalidate Observation trackers")

        store.setAppearanceMode(.dark)
        XCTAssertEqual(emissions, 1)
        store.setDanmakuEnabled(false)
        XCTAssertEqual(emissions, 2)
        store.recordAccountLibraryChange(purpose: .historyRead)
        XCTAssertGreaterThanOrEqual(emissions, 3)
    }

    @MainActor func testPersistenceRoundTripAndThreadSafeRequestSettingsParity() {
        let (store, defaults, suite) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        store.setAppearanceMode(.dark)
        store.setFollowsSystemFontSize(false)
        store.setManualFontSize(.extraLarge)
        store.setPreferredVideoQuality(80)
        store.setCellularPreferredVideoQuality(32)
        store.setPreferredLiveQuality(250)
        store.setCellularPreferredLiveQuality(150)
        store.setPlaybackStreamSourcePreference(.web)
        store.setHomeRecommendFeedSourcePreference(.web)
        store.setGuestModeEnabled(true)
        store.setPlaybackPlayableFallbackDeadlineExperimentEnabled(!PlayableFallbackDeadlineExperiment.defaultIsEnabled)
        store.setDanmakuEnabled(false)
        store.setSponsorBlockEnabled(false)
        store.setShowsHotSearches(false)
        store.setIncognitoModeEnabled(true)
        store.addBlockedCommentKeyword("剧透")
        store.blockHomeRecommendationUP(mid: 12345, name: "TestUP")

        let expectedFallback = !PlayableFallbackDeadlineExperiment.defaultIsEnabled
        let liveSettings = store.threadSafeRequestSettings()
        XCTAssertEqual(liveSettings.preferredVideoQuality, 80)
        XCTAssertEqual(liveSettings.cellularPreferredVideoQuality, 32)
        XCTAssertEqual(liveSettings.preferredLiveQuality, 250)
        XCTAssertEqual(liveSettings.cellularPreferredLiveQuality, 150)
        XCTAssertEqual(liveSettings.playbackStreamSourcePreference, .web)
        XCTAssertEqual(liveSettings.homeRecommendFeedSourcePreference, .web)
        XCTAssertTrue(liveSettings.guestModeEnabled)
        XCTAssertTrue(liveSettings.multiAccountEnabled)
        XCTAssertEqual(liveSettings.playbackPlayableFallbackDeadlineExperimentEnabled, expectedFallback)

        let reloaded = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(reloaded.appearanceMode, .dark)
        XCTAssertFalse(reloaded.followsSystemFontSize)
        XCTAssertEqual(reloaded.manualFontSize, .extraLarge)
        XCTAssertFalse(reloaded.danmakuEnabled)
        XCTAssertFalse(reloaded.sponsorBlockEnabled)
        XCTAssertFalse(reloaded.showsHotSearches)
        XCTAssertTrue(reloaded.incognitoModeEnabled)
        XCTAssertEqual(reloaded.blockedCommentKeywords, ["剧透"])
        XCTAssertTrue(reloaded.containsBlockedHomeRecommendationUP(mid: 12345))

        let reloadedSettings = reloaded.threadSafeRequestSettings()
        XCTAssertEqual(reloadedSettings.preferredVideoQuality, 80)
        XCTAssertEqual(reloadedSettings.cellularPreferredVideoQuality, 32)
        XCTAssertEqual(reloadedSettings.preferredLiveQuality, 250)
        XCTAssertEqual(reloadedSettings.cellularPreferredLiveQuality, 150)
        XCTAssertEqual(reloadedSettings.playbackStreamSourcePreference, .web)
        XCTAssertEqual(reloadedSettings.homeRecommendFeedSourcePreference, .web)
        XCTAssertTrue(reloadedSettings.guestModeEnabled)
        XCTAssertTrue(reloadedSettings.multiAccountEnabled)
        XCTAssertEqual(reloadedSettings.playbackPlayableFallbackDeadlineExperimentEnabled, expectedFallback)

        let receiver = LibraryStore(userDefaults: defaults)
        let appearanceChanges = ChangeCounter()
        let fontChanges = ChangeCounter()
        defaults.set("light", forKey: LibraryStore.appearanceModeKey)
        withObservationTracking {
            _ = receiver.appearanceMode
        } onChange: {
            appearanceChanges.increment()
        }
        withObservationTracking {
            _ = receiver.followsSystemFontSize
        } onChange: {
            fontChanges.increment()
        }
        receiver.reloadPreferencesFromUserDefaults()
        XCTAssertEqual(receiver.appearanceMode, .light)
        XCTAssertEqual(appearanceChanges.value, 1)
        XCTAssertEqual(fontChanges.value, 0, "Reload must not invalidate unchanged Observation properties")
    }
}

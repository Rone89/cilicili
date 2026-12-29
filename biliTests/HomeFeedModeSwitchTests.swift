import XCTest

@testable import bili

final class HomeFeedModeSwitchTests: XCTestCase {
    @MainActor func testDelayedPortraitOpenOnlyConsumesTheLatestHomeTap() throws {
        let gate = HomePortraitFeedOpenGate()
        let first = try XCTUnwrap(gate.begin("A"))
        XCTAssertNil(gate.begin("A"))
        let second = try XCTUnwrap(gate.begin("B"))
        XCTAssertFalse(gate.consume(first))
        XCTAssertTrue(gate.consume(second))
        XCTAssertFalse(gate.consume(second))
        let cancelled = try XCTUnwrap(gate.begin("A"))
        gate.cancel()
        let replacement = try XCTUnwrap(gate.begin("A"))
        XCTAssertFalse(gate.consume(cancelled))
        XCTAssertTrue(gate.consume(replacement))
    }

    @MainActor func testPopularToRecommendSkipsRefreshWhenContentWasRestored() {
        XCTAssertFalse(HomeFeedMode.recommend.requiresRefreshAfterSwitch(from: .popular, restoredContent: true))
    }
    @MainActor func testPopularToRecommendRefreshesWithoutRestoredContent() {
        XCTAssertTrue(HomeFeedMode.recommend.requiresRefreshAfterSwitch(from: .popular, restoredContent: false))
    }
    @MainActor func testRecommendToPopularStillRefreshes() {
        XCTAssertTrue(HomeFeedMode.popular.requiresRefreshAfterSwitch(from: .recommend, restoredContent: true))
    }

    func testHomePageOptionDefaultsRenameAndNormalization() {
        XCTAssertEqual(HomePageOption.defaultOrder, [.recommend, .dailyPicks, .popular, .live, .portraitStream])
        XCTAssertEqual(HomePageOption.defaultOrder.map(\.title), ["推荐", "每日必看", "热门", "直播", "视频流"])
        XCTAssertEqual(HomePageOption.defaultDefaultPage, .recommend)

        // Unknown and duplicated raw values are stripped; missing base page restores .recommend at index 0.
        XCTAssertEqual(
            HomePageOption.normalizedVisibleOptions(["portraitStream", "unknown", "portraitStream"]),
            [.recommend, .portraitStream])
        XCTAssertEqual(HomePageOption.normalizedVisibleOptions([]), [.recommend])
        XCTAssertEqual(
            HomePageOption.normalizedVisibleOptions(["live", "popular", "live"]),
            [.live, .popular])

        // Default page falls back to the first visible base feed page if hidden or invalid.
        XCTAssertEqual(
            HomePageOption.normalizedDefaultPage("portraitStream", visibleOptions: [.popular, .live]),
            .popular)
        XCTAssertEqual(
            HomePageOption.normalizedDefaultPage("portraitStream", visibleOptions: [.popular, .portraitStream]),
            .portraitStream)

        // Base feed fallback resolves to the default page if inline, or first enabled base page for portraitStream.
        XCTAssertEqual(
            HomePageOption.fallbackBaseFeedPage(for: [.popular, .live, .portraitStream], defaultPage: .portraitStream),
            .feed(.popular))
        XCTAssertEqual(
            HomePageOption.fallbackBaseFeedPage(for: [.recommend, .live], defaultPage: .live),
            .live)
        XCTAssertEqual(
            HomePageOption.fallbackBaseFeedPage(for: [.recommend, .popular], defaultPage: .popular),
            .feed(.popular))

        // Unified Home switcher menu preserves exact custom order including 视频流, and filters it out when unavailable.
        XCTAssertEqual(
            HomePageOption.homeMenuOptions(
                from: [.portraitStream, .live, .recommend], allowsPortraitStream: true),
            [.portraitStream, .live, .recommend])
        XCTAssertEqual(
            HomePageOption.homeMenuOptions(
                from: [.portraitStream, .live, .recommend], allowsPortraitStream: false),
            [.live, .recommend])
        XCTAssertEqual(HomePageOption(pageSelection: .feed(.recommend)), .recommend)
        XCTAssertEqual(HomePageOption(pageSelection: .dailyPicks), .dailyPicks)
        XCTAssertEqual(HomePageOption(pageSelection: .feed(.popular)), .popular)
        XCTAssertEqual(HomePageOption(pageSelection: .live), .live)
    }

    @MainActor func testLibraryStoreHomePageCustomizationPersistsReordersGuardsAndBacksUp() throws {
        let suiteName = "cc.bili.tests.homeCustomization.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let restoreSuite = "cc.bili.tests.homeCustomization.restore.\(UUID().uuidString)"
        let restoreDefaults = UserDefaults(suiteName: restoreSuite)!
        restoreDefaults.removePersistentDomain(forName: restoreSuite)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            restoreDefaults.removePersistentDomain(forName: restoreSuite)
        }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.visibleHomePageOptions, HomePageOption.defaultOrder)
        XCTAssertEqual(store.defaultHomePageOption, .recommend)
        XCTAssertFalse(
            SettingsResetStatePolicy.canResetHomePageCustomization(
                visibleOptions: store.visibleHomePageOptions, defaultPage: store.defaultHomePageOption))

        // Select 刷视频 as default page and verify persistence.
        store.setDefaultHomePageOption(.portraitStream)
        XCTAssertEqual(store.defaultHomePageOption, .portraitStream)
        XCTAssertTrue(
            SettingsResetStatePolicy.canResetHomePageCustomization(
                visibleOptions: store.visibleHomePageOptions, defaultPage: store.defaultHomePageOption))
        XCTAssertEqual(LibraryStore.storedDefaultHomePageOption(userDefaults: defaults), .portraitStream)

        // Hiding the currently active default page automatically falls back to the first visible base page.
        store.setHomePageOption(.portraitStream, isVisible: false)
        XCTAssertEqual(store.visibleHomePageOptions, [.recommend, .dailyPicks, .popular, .live])
        XCTAssertEqual(store.defaultHomePageOption, .recommend)

        // Attempting to set a hidden option as default is ignored.
        store.setDefaultHomePageOption(.portraitStream)
        XCTAssertEqual(store.defaultHomePageOption, .recommend)

        // Re-enabling inserts back in default order; reordering persists.
        store.setHomePageOption(.portraitStream, isVisible: true)
        XCTAssertEqual(store.visibleHomePageOptions, [.recommend, .dailyPicks, .popular, .live, .portraitStream])
        store.moveVisibleHomePageOptions(fromOffsets: IndexSet(integer: 3), toOffset: 0)
        XCTAssertEqual(store.visibleHomePageOptions, [.live, .recommend, .dailyPicks, .popular, .portraitStream])
        store.setDefaultHomePageOption(.live)

        // Reloading from defaults preserves order and default page.
        let reloaded = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(reloaded.visibleHomePageOptions, [.live, .recommend, .dailyPicks, .popular, .portraitStream])
        XCTAssertEqual(reloaded.defaultHomePageOption, .live)

        // SettingsBackupService exports and imports Home customization cleanly.
        let archive = SettingsBackupService.exportArchive(from: defaults, appVersion: "2.1.1", buildNumber: "851")
        _ = try SettingsBackupService.importArchive(archive, into: restoreDefaults)
        let restoredStore = LibraryStore(userDefaults: restoreDefaults)
        XCTAssertEqual(restoredStore.visibleHomePageOptions, [.live, .recommend, .dailyPicks, .popular, .portraitStream])
        XCTAssertEqual(restoredStore.defaultHomePageOption, .live)

        // Cannot hide the last remaining base feed page even when portraitStream is enabled.
        store.setHomePageOption(.recommend, isVisible: false)
        store.setHomePageOption(.dailyPicks, isVisible: false)
        store.setHomePageOption(.popular, isVisible: false)
        XCTAssertEqual(store.visibleHomePageOptions, [.live, .portraitStream])
        store.setHomePageOption(.live, isVisible: false)
        XCTAssertEqual(store.visibleHomePageOptions, [.live, .portraitStream])

        // Reset restores defaults.
        store.resetHomePageCustomization()
        XCTAssertEqual(store.visibleHomePageOptions, HomePageOption.defaultOrder)
        XCTAssertEqual(store.defaultHomePageOption, .recommend)
    }

    func testDefaultPortraitStreamLaunchPolicyWaitsForActiveWindowAndNeverHijacksAfterConsuming() {
        let all = HomePageOption.defaultOrder
        XCTAssertTrue(
            DefaultPortraitStreamLaunchPolicy.shouldShowColdLaunchCurtain(
                hasLaunchOverride: false, isPhoneIdiom: true, defaultPage: .portraitStream, visibleOptions: all))
        XCTAssertFalse(
            DefaultPortraitStreamLaunchPolicy.shouldShowColdLaunchCurtain(
                hasLaunchOverride: false, isPhoneIdiom: false, defaultPage: .portraitStream, visibleOptions: all))
        XCTAssertFalse(
            DefaultPortraitStreamLaunchPolicy.shouldShowColdLaunchCurtain(
                hasLaunchOverride: true, isPhoneIdiom: true, defaultPage: .portraitStream, visibleOptions: all))
        XCTAssertFalse(
            DefaultPortraitStreamLaunchPolicy.shouldShowColdLaunchCurtain(
                hasLaunchOverride: false, isPhoneIdiom: true, defaultPage: .recommend, visibleOptions: all))
        XCTAssertFalse(
            DefaultPortraitStreamLaunchPolicy.shouldShowColdLaunchCurtain(
                hasLaunchOverride: false, isPhoneIdiom: true, defaultPage: .portraitStream,
                visibleOptions: [.recommend, .popular]))

        // Cold launch before scene activates or key window attaches: must wait rather than consume.
        XCTAssertEqual(
            DefaultPortraitStreamLaunchPolicy.decision(
                didConsume: false, hasLaunchOverride: false, isOnHomeRoot: true,
                defaultPage: .portraitStream, visibleOptions: all,
                isSceneActive: false, hasForegroundKeyWindow: false),
            .waitForActiveWindow)
        XCTAssertEqual(
            DefaultPortraitStreamLaunchPolicy.decision(
                didConsume: false, hasLaunchOverride: false, isOnHomeRoot: true,
                defaultPage: .portraitStream, visibleOptions: all,
                isSceneActive: true, hasForegroundKeyWindow: false),
            .waitForActiveWindow)

        // Scene active + foreground key window ready: launch immediately.
        XCTAssertEqual(
            DefaultPortraitStreamLaunchPolicy.decision(
                didConsume: false, hasLaunchOverride: false, isOnHomeRoot: true,
                defaultPage: .portraitStream, visibleOptions: all,
                isSceneActive: true, hasForegroundKeyWindow: true),
            .launchNow)

        // Already consumed, non-portrait default, launch arg override, or user navigated away: skip & consume.
        XCTAssertEqual(
            DefaultPortraitStreamLaunchPolicy.decision(
                didConsume: true, hasLaunchOverride: false, isOnHomeRoot: true,
                defaultPage: .portraitStream, visibleOptions: all,
                isSceneActive: true, hasForegroundKeyWindow: true),
            .skipAndConsume)
        XCTAssertEqual(
            DefaultPortraitStreamLaunchPolicy.decision(
                didConsume: false, hasLaunchOverride: false, isOnHomeRoot: true,
                defaultPage: .recommend, visibleOptions: all,
                isSceneActive: true, hasForegroundKeyWindow: true),
            .skipAndConsume)
        XCTAssertEqual(
            DefaultPortraitStreamLaunchPolicy.decision(
                didConsume: false, hasLaunchOverride: true, isOnHomeRoot: true,
                defaultPage: .portraitStream, visibleOptions: all,
                isSceneActive: true, hasForegroundKeyWindow: true),
            .skipAndConsume)
        XCTAssertEqual(
            DefaultPortraitStreamLaunchPolicy.decision(
                didConsume: false, hasLaunchOverride: false, isOnHomeRoot: false,
                defaultPage: .portraitStream, visibleOptions: all,
                isSceneActive: true, hasForegroundKeyWindow: true),
            .skipAndConsume)
    }

    func testRootDefaultPortraitStreamTabPolicyHidesTabBarAndBuildsUnifiedMenuPages() {
        let all = HomePageOption.defaultOrder
        let storedTabs: [AppTab] = [.home, .dynamic, .favorites, .mine, .search]

        // Default page == 视频流 on iPhone: suppresses bottom TabBar across all root pages and preserves stored tabs in menu.
        XCTAssertTrue(
            RootDefaultPortraitStreamTabPolicy.hidesRootTabBar(
                defaultHomePage: .portraitStream, visibleHomeOptions: all, isPhoneIdiom: true))
        let effective = RootDefaultPortraitStreamTabPolicy.effectiveVisibleRootTabs(
            storedVisibleTabs: storedTabs, defaultHomePage: .portraitStream, visibleHomeOptions: all,
            isPhoneIdiom: true)
        XCTAssertEqual(effective, [.home])
        XCTAssertEqual(
            RootDefaultPortraitStreamTabPolicy.menuRootPages(
                storedVisibleTabs: storedTabs, effectiveVisibleTabs: effective),
            [.dynamic, .favorites, .mine, .search])

        // Non-phone or non-portraitStream default page keeps user's stored TabBar intact.
        XCTAssertFalse(
            RootDefaultPortraitStreamTabPolicy.hidesRootTabBar(
                defaultHomePage: .portraitStream, visibleHomeOptions: all, isPhoneIdiom: false))
        XCTAssertFalse(
            RootDefaultPortraitStreamTabPolicy.hidesRootTabBar(
                defaultHomePage: .recommend, visibleHomeOptions: all, isPhoneIdiom: true))
        XCTAssertEqual(
            RootDefaultPortraitStreamTabPolicy.effectiveVisibleRootTabs(
                storedVisibleTabs: storedTabs, defaultHomePage: .recommend, visibleHomeOptions: all,
                isPhoneIdiom: true),
            storedTabs)

        // When Home is hidden or no longer the first tab, portrait stream does not suppress the bottom TabBar.
        let reorderedTabs: [AppTab] = [.dynamic, .home, .mine, .search]
        XCTAssertFalse(
            RootDefaultPortraitStreamTabPolicy.hidesRootTabBar(
                storedVisibleTabs: reorderedTabs, defaultHomePage: .portraitStream, visibleHomeOptions: all,
                isPhoneIdiom: true))
        XCTAssertEqual(
            RootDefaultPortraitStreamTabPolicy.effectiveVisibleRootTabs(
                storedVisibleTabs: reorderedTabs, defaultHomePage: .portraitStream, visibleHomeOptions: all,
                isPhoneIdiom: true),
            reorderedTabs)

        let homeHiddenTabs: [AppTab] = [.dynamic, .mine, .search]
        XCTAssertFalse(
            RootDefaultPortraitStreamTabPolicy.hidesRootTabBar(
                storedVisibleTabs: homeHiddenTabs, defaultHomePage: .portraitStream, visibleHomeOptions: all,
                isPhoneIdiom: true))
        XCTAssertEqual(
            RootDefaultPortraitStreamTabPolicy.effectiveVisibleRootTabs(
                storedVisibleTabs: homeHiddenTabs, defaultHomePage: .portraitStream, visibleHomeOptions: all,
                isPhoneIdiom: true),
            homeHiddenTabs)

        // Hidden-page host and menu pages stay navigable when Home is hidden (including when Mine is also hidden).
        XCTAssertEqual(RootDefaultPortraitStreamTabPolicy.hiddenPageHostTab(in: [.dynamic, .home, .mine]), .home)
        XCTAssertEqual(RootDefaultPortraitStreamTabPolicy.hiddenPageHostTab(in: [.dynamic, .mine, .search]), .dynamic)
        XCTAssertEqual(
            RootDefaultPortraitStreamTabPolicy.switcherPages(hostTab: .dynamic, hiddenPages: [.home]),
            [.home, .dynamic])
        XCTAssertEqual(
            RootDefaultPortraitStreamTabPolicy.switcherPages(hostTab: .dynamic, hiddenPages: [.home, .mine]),
            [.home, .dynamic, .mine])
        XCTAssertEqual(
            RootDefaultPortraitStreamTabPolicy.homeMenuRootPages(hostTab: .dynamic, hiddenPages: [.home, .mine]),
            [.dynamic, .mine])
        XCTAssertEqual(
            RootDefaultPortraitStreamTabPolicy.homeMenuRootPages(hostTab: .home, hiddenPages: [.mine]),
            [.mine])
    }
}

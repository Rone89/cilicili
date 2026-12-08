import Combine
import XCTest

@testable import bili

final class DanmakuSettingsTests: XCTestCase {
    @MainActor func testDefaultAndLegacySettingsShowDanmakuInPortraitByDefault() throws {
        XCTAssertFalse(DanmakuSettings.default.hidesInPortrait)
        XCTAssertFalse(DanmakuSettings().hidesInPortrait)
        let data = Data(
            """
            {
              "fontScale": 1.25,
              "opacity": 0.75,
              "displayArea": "topThreeQuarters",
              "fontWeight": "semibold",
              "loadFactor": 1,
              "allowsDanmakuOverlap": true
            }
            """.utf8)
        let settings = try JSONDecoder().decode(DanmakuSettings.self, from: data)
        XCTAssertFalse(settings.hidesInPortrait)
        XCTAssertTrue(settings.danmakuKit.allowsDanmakuOverlap)
        XCTAssertFalse(settings.danmakuKit.blocksColorful)
        XCTAssertEqual(settings.danmakuKit.displayArea.fraction, 0.75)
        XCTAssertEqual(settings.danmakuKit.fontScale, 1.25)
        XCTAssertEqual(settings.danmakuKit.opacity, 0.75)
        let explicitHidden = try JSONDecoder().decode(
            DanmakuSettings.self, from: Data(#"{"hidesInPortrait":true}"#.utf8))
        XCTAssertTrue(explicitHidden.hidesInPortrait)
    }
    func testDanmakuKitSettingsPersistNestedConfiguration() throws {
        var settings = DanmakuSettings.default
        settings.danmakuKit.allowsDanmakuOverlap = true
        settings.danmakuKit.trackHeight = 36
        settings.danmakuKit.enablesTop = false
        settings.danmakuKit.blocksColorful = true
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(DanmakuSettings.self, from: encoded)
        XCTAssertEqual(decoded.danmakuKit, settings.danmakuKit)
        XCTAssertTrue(decoded.danmakuKit.allowsDanmakuOverlap)
        XCTAssertTrue(decoded.danmakuKit.blocksColorful)
    }
    func testDisplayAreaReadsLegacyPresetAndWritesFraction() throws {
        let legacy = try JSONDecoder().decode(DanmakuDisplayArea.self, from: Data("\"topThreeQuarters\"".utf8))
        XCTAssertEqual(legacy.fraction, 0.75)
        let encoded = try JSONEncoder().encode(legacy)
        XCTAssertEqual(String(decoding: encoded, as: UTF8.self), "0.75")
    }
    @MainActor func testMaxVisibleCountPersistsClampsAndFormatsUnlimitedTitle() throws {
        var settings = DanmakuSettings.default
        XCTAssertEqual(settings.danmakuKit.maxVisibleCount, 80)
        XCTAssertEqual(settings.danmakuKit.maxVisibleCountTitle, "80 条")
        XCTAssertFalse(settings.danmakuKit.isUnlimitedVisibleCount)
        settings.danmakuKit.maxVisibleCount = 150
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(DanmakuSettings.self, from: encoded)
        XCTAssertEqual(decoded.danmakuKit.normalizedMaxVisibleCount, 150)
        XCTAssertEqual(decoded.danmakuKit.maxVisibleCountTitle, "150 条")
        var tooLow = DanmakuSettings.default
        tooLow.danmakuKit.maxVisibleCount = 5
        XCTAssertEqual(tooLow.normalized.danmakuKit.maxVisibleCount, 20)
        var unlimited = DanmakuSettings.default
        unlimited.danmakuKit.maxVisibleCount = 999
        XCTAssertEqual(unlimited.normalized.danmakuKit.maxVisibleCount, 210)
        XCTAssertTrue(unlimited.danmakuKit.isUnlimitedVisibleCount)
        XCTAssertEqual(unlimited.danmakuKit.maxVisibleCountTitle, "不限")
        let legacy = try JSONDecoder().decode(DanmakuSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(legacy.danmakuKit.maxVisibleCount, 80)
    }
    @MainActor func testMaximumActiveCountRespectsUserCapAndUnlimitedSetting() {
        let low = DanmakuSettings(danmakuKit: .init(maxVisibleCount: 30))
        let high = DanmakuSettings(danmakuKit: .init(maxVisibleCount: 180))
        let unlimited = DanmakuSettings(danmakuKit: .init(maxVisibleCount: 210))
        let lowLandscape = DanmakuRenderPolicy.maximumActiveCount(
            width: 852, settings: low, rate: 1.0, loadShedding: false)
        let highLandscape = DanmakuRenderPolicy.maximumActiveCount(
            width: 852, settings: high, rate: 1.0, loadShedding: false)
        let unlimitedLandscape = DanmakuRenderPolicy.maximumActiveCount(
            width: 852, settings: unlimited, rate: 1.0, loadShedding: false)
        XCTAssertGreaterThan(highLandscape, lowLandscape)
        XCTAssertGreaterThan(unlimitedLandscape, highLandscape)
        XCTAssertLessThanOrEqual(lowLandscape, 30)
        XCTAssertGreaterThanOrEqual(highLandscape, 140)
        XCTAssertGreaterThanOrEqual(unlimitedLandscape, 300)
    }
    @MainActor func testBlockColorfulFiltersColoredAndVIPGradientDanmaku() {
        let whiteItem = DanmakuItem(
            id: "white", time: 1, mode: 1, fontSize: 25, color: 0xFF_FF_FF, colorful: 0, text: "白色默认弹幕")
        let redItem = DanmakuItem(
            id: "red", time: 1, mode: 1, fontSize: 25, color: 0xFE_03_02, colorful: 0, text: "红色弹幕")
        let darkItem = DanmakuItem(
            id: "dark", time: 1, mode: 5, fontSize: 25, color: 0x22_22_22, colorful: 0, text: "深色顶部弹幕")
        let vipGradientItem = DanmakuItem(
            id: "vip-gradual", time: 1, mode: 1, fontSize: 25, color: 0xFF_FF_FF,
            colorful: DanmakuItem.vipGradualColorType, text: "大会员渐变弹幕")
        XCTAssertFalse(whiteItem.isColorful)
        XCTAssertTrue(redItem.isColorful)
        XCTAssertTrue(darkItem.isColorful)
        XCTAssertTrue(vipGradientItem.isColorful)
        var settings = DanmakuSettings.default
        XCTAssertFalse(settings.danmakuKit.summaryDescription.contains("已屏蔽彩色"))
        XCTAssertTrue(DanmakuRenderPolicy.supports(whiteItem, settings: settings))
        XCTAssertTrue(DanmakuRenderPolicy.supports(redItem, settings: settings))
        XCTAssertTrue(DanmakuRenderPolicy.supports(darkItem, settings: settings))
        XCTAssertTrue(DanmakuRenderPolicy.supports(vipGradientItem, settings: settings))
        settings.danmakuKit.blocksColorful = true
        XCTAssertTrue(settings.danmakuKit.summaryDescription.contains("已屏蔽彩色"))
        XCTAssertTrue(DanmakuRenderPolicy.supports(whiteItem, settings: settings))
        XCTAssertFalse(DanmakuRenderPolicy.supports(redItem, settings: settings))
        XCTAssertFalse(DanmakuRenderPolicy.supports(darkItem, settings: settings))
        XCTAssertFalse(DanmakuRenderPolicy.supports(vipGradientItem, settings: settings))
    }
    @MainActor func testVideoDetailToggleDanmakuAndSettingsSyncRenderStoresImmediately() throws {
        let defaultsName = "DanmakuSettingsSyncTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: defaultsName))
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        let sponsorBlockService = SponsorBlockService(session: URLSession(configuration: .ephemeral))
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"bvid":"BVDanmakuSyncProbe","title":"Danmaku sync probe","cid":1}"#.utf8))
        let viewModel = VideoDetailViewModel(
            seedVideo: video, api: api, libraryStore: libraryStore, sessionStore: sessionStore,
            sponsorBlockService: sponsorBlockService)
        var settingsStoreChanges = 0
        let cancellable = viewModel.danmakuSettingsRenderStore.objectWillChange.sink { _ in settingsStoreChanges += 1 }
        defer { cancellable.cancel() }

        XCTAssertTrue(viewModel.isDanmakuEnabled)
        XCTAssertTrue(viewModel.danmakuSettingsRenderStore.isDanmakuEnabled)
        XCTAssertTrue(viewModel.playbackRenderStore.isDanmakuEnabled)
        XCTAssertTrue(viewModel.danmakuRenderStore.isDanmakuEnabled)

        viewModel.toggleDanmaku()
        XCTAssertFalse(viewModel.isDanmakuEnabled)
        XCTAssertFalse(viewModel.libraryStore.danmakuEnabled)
        XCTAssertFalse(viewModel.danmakuSettingsRenderStore.isDanmakuEnabled)
        XCTAssertFalse(viewModel.playbackRenderStore.isDanmakuEnabled)
        XCTAssertFalse(viewModel.danmakuRenderStore.isDanmakuEnabled)
        XCTAssertEqual(
            PlaybackSettingsSummaryFormatter.danmakuSummary(store: viewModel.danmakuSettingsRenderStore), "已关闭")
        XCTAssertEqual(settingsStoreChanges, 1)

        viewModel.toggleDanmaku()
        XCTAssertTrue(viewModel.isDanmakuEnabled)
        XCTAssertTrue(viewModel.libraryStore.danmakuEnabled)
        XCTAssertTrue(viewModel.danmakuSettingsRenderStore.isDanmakuEnabled)
        XCTAssertTrue(viewModel.playbackRenderStore.isDanmakuEnabled)
        XCTAssertTrue(viewModel.danmakuRenderStore.isDanmakuEnabled)
        XCTAssertEqual(settingsStoreChanges, 2)

        var nextSettings = viewModel.danmakuSettings
        nextSettings.danmakuKit.displayArea = .topQuarter
        viewModel.updateDanmakuSettings(nextSettings)
        XCTAssertEqual(viewModel.danmakuSettingsRenderStore.danmakuSettings.danmakuKit.displayArea, .topQuarter)
        XCTAssertEqual(viewModel.danmakuRenderStore.effectiveSettings.danmakuKit.displayArea, .topQuarter)
        XCTAssertEqual(
            PlaybackSettingsSummaryFormatter.danmakuSummary(store: viewModel.danmakuSettingsRenderStore), "25% 区域")
        XCTAssertEqual(settingsStoreChanges, 3)
    }
}

import UIKit
import XCTest

@testable import bili

final class VideoTagsFeatureTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "cc.bili.tests.videoTags.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    // MARK: - VideoTag Decoding, Classification & URL Safety

    func testVideoTagDecodesIntAndStringIDsAndClassifiesKinds() throws {
        let json = """
        [
          {"tag_id": 123456, "tag_name": "SwiftUI", "tag_type": "old_channel"},
          {"tag_id": "789012", "tag_name": "我的年度总结", "tag_type": "topic", "jump_url": "https://www.bilibili.com/blackboard/topic/1.html"},
          {"tag_id": 555, "tag_name": "发现《起风了》", "tag_type": "bgm", "music_id": "MA12345"},
          {"tag_id": 666, "tag_name": "发现", "tag_type": "BGM"}
        ]
        """
        let tags = try JSONDecoder.bili.decode([VideoTag].self, from: Data(json.utf8))
        XCTAssertEqual(tags.count, 4)

        XCTAssertEqual(tags[0].tagID, 123_456)
        XCTAssertEqual(tags[0].kind, .common)
        XCTAssertEqual(tags[0].displayTitle, "SwiftUI")
        XCTAssertEqual(tags[0].copyableTitle, "SwiftUI")
        XCTAssertNil(tags[0].safeJumpHTTPURL)

        XCTAssertEqual(tags[1].tagID, 789_012)
        XCTAssertEqual(tags[1].kind, .topic)
        XCTAssertEqual(tags[1].displayTitle, "我的年度总结")
        XCTAssertEqual(tags[1].copyableTitle, "我的年度总结")
        XCTAssertEqual(tags[1].safeJumpHTTPURL?.absoluteString, "https://www.bilibili.com/blackboard/topic/1.html")

        XCTAssertEqual(tags[2].tagID, 555)
        XCTAssertEqual(tags[2].kind, .bgm)
        XCTAssertEqual(tags[2].musicID, "MA12345")
        XCTAssertEqual(tags[2].displayTitle, "《起风了》")
        XCTAssertEqual(tags[2].copyableTitle, "《起风了》")

        // When stripping "发现" leaves an empty string, fall back to original trimmed name.
        XCTAssertEqual(tags[3].kind, .bgm)
        XCTAssertEqual(tags[3].displayTitle, "发现")
        XCTAssertEqual(tags[3].copyableTitle, "发现")
    }

    func testVideoTagSafeJumpHTTPURLAllowsOnlyValidHTTPAndHTTPS() {
        let allowed = [
            "https://www.bilibili.com/blackboard/activity.html",
            "http://example.com/path?a=1",
        ]
        for raw in allowed {
            let tag = VideoTag(tagName: "活动", jumpURL: raw)
            XCTAssertNotNil(tag.safeJumpHTTPURL, "Expected valid HTTP(S) URL for \(raw)")
        }

        let rejected = [
            "",
            "   ",
            "bilibili://music/12345",
            "bilibili://topic/67890",
            "javascript:alert(1)",
            "file:///etc/passwd",
            "https://",
            "not a url",
        ]
        for raw in rejected {
            let tag = VideoTag(tagName: "特殊标签", jumpURL: raw)
            XCTAssertNil(tag.safeJumpHTTPURL, "Expected safeJumpHTTPURL to reject \(raw)")
        }
    }

    func testVideoTagIDUsesPositiveTagIDOrNormalizedName() {
        let withID = VideoTag(tagID: 42, tagName: " Apple ")
        XCTAssertEqual(withID.id, "42-apple")

        let withoutID = VideoTag(tagID: 0, tagName: " Swift ")
        XCTAssertEqual(withoutID.id, "name-swift")
    }

    // MARK: - VideoDetailTagsFlowLayoutCalculator & Presentation

    @MainActor func testTagsFlowLayoutReturnsZeroHeightWhenEmptyOrZeroWidth() {
        let emptyLayout = VideoDetailTagsFlowLayoutCalculator.measure(
            tags: [], contentWidth: 350, contentSizeCategory: .large)
        XCTAssertTrue(emptyLayout.isEmpty)
        XCTAssertTrue(emptyLayout.chips.isEmpty)
        XCTAssertEqual(emptyLayout.totalHeight, 0)

        let narrowLayout = VideoDetailTagsFlowLayoutCalculator.measure(
            tags: [VideoTag(tagID: 1, tagName: "标签")], contentWidth: 0, contentSizeCategory: .large)
        XCTAssertTrue(narrowLayout.isEmpty)
        XCTAssertEqual(narrowLayout.totalHeight, 0)
    }

    @MainActor func testTagsFlowLayoutWrapsMultipleLinesAndClampsOverlongChipWidth() {
        let width: CGFloat = 220
        let tags = [
            VideoTag(tagID: 1, tagName: "摄影技巧入门"),
            VideoTag(tagID: 2, tagName: "iOS原生开发", tagType: "topic"),
            VideoTag(tagID: 3, tagName: "发现《超长的无空格背景音乐标题测试ABCDEFGHIJKLMNOPQRSTUVWXYZ123456》", tagType: "bgm"),
            VideoTag(tagID: 4, tagName: "日常"),
        ]
        let layout = VideoDetailTagsFlowLayoutCalculator.measure(
            tags: tags, contentWidth: width, contentSizeCategory: .large)

        XCTAssertEqual(layout.chips.count, 4)
        XCTAssertGreaterThan(layout.totalHeight, layout.chips[0].frame.height)
        for chip in layout.chips {
            XCTAssertLessThanOrEqual(chip.frame.width, width + 0.01)
            XCTAssertLessThanOrEqual(chip.frame.maxX, width + 0.01)
        }
        // Check SF Symbol mapping & accessibility labels.
        XCTAssertNil(VideoDetailTagsFlowLayoutCalculator.iconSystemName(for: tags[0]))
        XCTAssertEqual(VideoDetailTagsFlowLayoutCalculator.iconSystemName(for: tags[1]), "number")
        XCTAssertEqual(VideoDetailTagsFlowLayoutCalculator.iconSystemName(for: tags[2]), "music.note")
        XCTAssertEqual(
            VideoDetailTagsFlowLayoutCalculator.iconSystemName(
                for: VideoTag(tagID: 5, tagName: "活动", jumpURL: "https://www.bilibili.com")),
            "arrow.up.right")
        XCTAssertTrue(layout.chips[1].accessibilityLabel.contains("话题标签"))
        XCTAssertTrue(layout.chips[2].accessibilityLabel.contains("音乐标签"))

        // Dynamic Type growth: accessibilityExtraExtraLarge must be strictly taller than large.
        let a11yLayout = VideoDetailTagsFlowLayoutCalculator.measure(
            tags: tags, contentWidth: width, contentSizeCategory: .accessibilityExtraExtraLarge)
        XCTAssertGreaterThan(a11yLayout.totalHeight, layout.totalHeight)
        for chip in a11yLayout.chips {
            XCTAssertLessThanOrEqual(chip.frame.width, width + 0.01)
        }
    }

    @MainActor func testExpandedContentAndPresentationHandleTagsOnlyAndDisabledToggle() {
        let tags = [VideoTag(tagID: 1, tagName: "数码")]
        let store = VideoDetailDescriptionRenderStore()
        var snapshot = VideoDetailDescriptionRenderSnapshot()
        snapshot.videoIdentity = "BV1test"
        snapshot.titleText = "测试标题"
        snapshot.descriptionText = ""
        snapshot.hasResolvedDetailMetadata = true
        snapshot.isChargingExclusive = false
        snapshot.tags = tags
        snapshot.showsTags = true
        store.update(snapshot)

        let shown = VideoDetailInfoPresentation(store: store, isExpanded: true)
        XCTAssertFalse(shown.hasDescriptionContent)
        XCTAssertFalse(shown.isChargingExclusive)
        XCTAssertEqual(shown.visibleTags, tags)
        XCTAssertTrue(shown.hasExpandedContent)

        let hiddenByOverride = VideoDetailInfoPresentation(store: store, isExpanded: true, showsTags: false)
        XCTAssertTrue(hiddenByOverride.visibleTags.isEmpty)
        XCTAssertFalse(hiddenByOverride.hasExpandedContent)

        let noTagsExpanded = VideoDetailExpandedContentLayoutCalculator.measure(
            isChargingExclusive: false,
            hasDescriptionContent: false,
            descriptionText: "",
            tags: [],
            startY: 10,
            contentWidth: 320,
            captionFont: UIFont.preferredFont(forTextStyle: .caption1),
            contentSizeCategory: .large,
            appThemeTintColor: .systemPink,
            timestampDurationLimitSeconds: nil)
        XCTAssertFalse(noTagsExpanded.showsTags)
        XCTAssertNil(noTagsExpanded.tagsLayout)
        XCTAssertEqual(noTagsExpanded.endY, 10)

        let withTagsExpanded = VideoDetailExpandedContentLayoutCalculator.measure(
            isChargingExclusive: false,
            hasDescriptionContent: false,
            descriptionText: "",
            tags: tags,
            startY: 10,
            contentWidth: 320,
            captionFont: UIFont.preferredFont(forTextStyle: .caption1),
            contentSizeCategory: .large,
            appThemeTintColor: .systemPink,
            timestampDurationLimitSeconds: nil)
        XCTAssertTrue(withTagsExpanded.showsTags)
        XCTAssertGreaterThan(withTagsExpanded.endY, 10)
    }

    // MARK: - Settings, Backup, Runtime Snapshot & Search Index

    @MainActor func testShowsVideoDetailTagsSettingPersistenceBackupAndSearchCatalog() throws {
        XCTAssertEqual(LibraryStore.showsVideoDetailTagsKey, "cc.bili.videoDetail.showsTags.v1")
        XCTAssertTrue(SettingsBackupKeyFilter.isEligibleKey(LibraryStore.showsVideoDetailTagsKey))
        XCTAssertTrue(VideoDetailRuntimeSettingsSnapshot().showsVideoDetailTags)

        let (sourceDefaults, sourceSuite) = makeIsolatedDefaults()
        let (destDefaults, destSuite) = makeIsolatedDefaults()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            destDefaults.removePersistentDomain(forName: destSuite)
        }

        let sourceStore = LibraryStore(userDefaults: sourceDefaults)
        XCTAssertTrue(sourceStore.showsVideoDetailTags)
        sourceStore.setShowsVideoDetailTags(false)
        XCTAssertFalse(sourceStore.showsVideoDetailTags)
        XCTAssertEqual(sourceDefaults.object(forKey: LibraryStore.showsVideoDetailTagsKey) as? Bool, false)

        let archive = SettingsBackupService.exportArchive(from: sourceDefaults)
        XCTAssertEqual(archive.entries[LibraryStore.showsVideoDetailTagsKey], .bool(false))

        let destStore = LibraryStore(userDefaults: destDefaults)
        XCTAssertTrue(destStore.showsVideoDetailTags)
        try SettingsBackupService.importArchive(archive, into: destDefaults)
        destStore.reloadPreferencesFromUserDefaults()
        XCTAssertFalse(destStore.showsVideoDetailTags)

        let runtimeStore = VideoDetailRuntimeSettingsStore()
        runtimeStore.bind(destStore)
        XCTAssertFalse(runtimeStore.showsVideoDetailTags)

        XCTAssertTrue(MineSearchCatalog.search("显示视频标签").contains { $0.id == "detail-comment-settings" })
        XCTAssertTrue(MineSearchCatalog.search("BGM").contains { $0.id == "detail-comment-settings" })
    }

    // MARK: - SearchKeywordRoute

    @MainActor func testSearchKeywordRouteDefaultsToVideoScopeAndIsHashable() {
        let routeA = SearchKeywordRoute(keyword: "SwiftUI")
        let routeB = SearchKeywordRoute(keyword: "SwiftUI", scope: .video)
        let routeC = SearchKeywordRoute(keyword: "SwiftUI", scope: .user)

        XCTAssertEqual(routeA.scope, .video)
        XCTAssertEqual(routeA, routeB)
        XCTAssertNotEqual(routeA, routeC)
        let set: Set<SearchKeywordRoute> = [routeA, routeB, routeC]
        XCTAssertEqual(set.count, 2)
    }
}

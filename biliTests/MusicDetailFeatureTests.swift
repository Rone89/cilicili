import UIKit
import XCTest

@testable import bili

final class MusicDetailFeatureTests: XCTestCase {
    // MARK: - MusicDetailResponseData Decoding

    func testMusicDetailResponseDataDecodesMetadataRankingsHeatAndCommentDefaults() throws {
        let json = """
        {
          "music_title": "  起风了  ",
          "origin_artist": "",
          "origin_artist_list": "高桥优",
          "music_source": "bilibili音乐",
          "album": "起风了",
          "music_publish": "2018-12-03",
          "mv_aid": "123456",
          "mv_cid": 654321,
          "mv_bvid": "BV1xx411c7mD",
          "mv_cover": "//i0.hdslb.com/bfs/archive/mv_cover.jpg",
          "wish_listen": 1,
          "wish_count": "8899",
          "listen_pv": 1234567,
          "music_relation": "4321",
          "achievement": ["热门榜第1", "  ", "飙升榜第3"],
          "music_rank": "热门榜第1",
          "recreation_rank": "二创榜第2",
          "artists_list": [
            {"mid": 1001, "name": "买辣椒也用券", "face": "//i1.hdslb.com/bfs/face/a.jpg", "identity": "演唱"},
            {"mid": 0, "name": "  ", "face": null, "identity": null},
            {"mid": "0", "name": "未知作曲", "face": "", "identity": "作曲"}
          ],
          "hot_song_heat": {
            "last_heat": "99887",
            "song_heat": [
              {"date": 1700000200, "heat": 200},
              {"date": 1700000100, "heat": -5},
              {"date": 1700000300, "heat": "300"}
            ]
          },
          "music_comment": {
            "nums": "567",
            "oid": "987654",
            "page_type": null
          }
        }
        """
        let dto = try JSONDecoder().decode(MusicDetailResponseData.self, from: Data(json.utf8))
        let info = dto.toMusicDetailInfo(musicID: " MA123456 ")

        XCTAssertEqual(info.musicID, "MA123456")
        XCTAssertEqual(info.title, "起风了")
        XCTAssertEqual(info.originArtist, "高桥优")
        XCTAssertEqual(info.musicSource, "bilibili音乐")
        XCTAssertEqual(info.album, "起风了")
        XCTAssertEqual(info.publishDate, "2018-12-03")
        XCTAssertEqual(info.mvAID, 123456)
        XCTAssertEqual(info.mvCID, 654321)
        XCTAssertEqual(info.mvBVID, "BV1xx411c7mD")
        XCTAssertEqual(info.mvCover, "https://i0.hdslb.com/bfs/archive/mv_cover.jpg")
        XCTAssertTrue(info.isWished)
        XCTAssertEqual(info.wishCount, 8899)
        XCTAssertEqual(info.listenPV, 1_234_567)
        XCTAssertEqual(info.useCount, 4321)
        XCTAssertEqual(info.lastHeat, 99887)
        XCTAssertEqual(info.achievements, ["热门榜第1", "飙升榜第3", "二创榜第2"])
        XCTAssertEqual(info.artists.count, 2)
        XCTAssertEqual(info.artists[0].mid, 1001)
        XCTAssertEqual(info.artists[0].face, "https://i1.hdslb.com/bfs/face/a.jpg")
        XCTAssertEqual(info.artists[0].identity, "演唱")
        XCTAssertEqual(info.artists[1].mid, 0)
        XCTAssertEqual(info.artists[1].name, "未知作曲")
        XCTAssertEqual(info.heatSeries.map(\.date), [1_700_000_100, 1_700_000_200, 1_700_000_300])
        XCTAssertEqual(info.heatSeries.map(\.heat), [0, 200, 300])
        XCTAssertEqual(info.comment, MusicCommentMeta(oid: 987654, pageType: 47, count: 567))
    }

    func testMusicDetailResponseDataOmitsInvalidCommentOIDAndPreservesExplicitPageType() throws {
        let invalidOIDJSON = """
        {
          "music_title": "测试",
          "music_comment": {"nums": 12, "oid": 0, "page_type": 47}
        }
        """
        let invalidDTO = try JSONDecoder().decode(MusicDetailResponseData.self, from: Data(invalidOIDJSON.utf8))
        XCTAssertNil(invalidDTO.toMusicDetailInfo(musicID: "MA1").comment)

        let customTypeJSON = """
        {
          "music_title": "测试",
          "music_comment": {"nums": 12, "oid": 42, "page_type": 14}
        }
        """
        let customDTO = try JSONDecoder().decode(MusicDetailResponseData.self, from: Data(customTypeJSON.utf8))
        XCTAssertEqual(customDTO.toMusicDetailInfo(musicID: "MA1").comment, MusicCommentMeta(oid: 42, pageType: 14, count: 12))
    }

    // MARK: - MusicRecommendListResponseData Decoding

    func testMusicRecommendListResponseDataFiltersInvalidItemsAndMapsToVideoItem() throws {
        let json = """
        {
          "list": [
            null,
            {
              "bvid": "BV1aa411c7mA",
              "cid": "111",
              "cover": "//i0.hdslb.com/bfs/archive/v1.jpg",
              "title": " 使用该BGM的视频1 ",
              "up_nick_name": "UP一号",
              "play": "2345",
              "danmu": 67,
              "duration": "125",
              "label_list": [{"name": "热门"}, {"name": "热门"}, {"name": "  "}, {"name": "翻唱"}]
            },
            {
              "bvid": "   ",
              "title": "空BV"
            },
            {
              "bvid": "BV1aa411c7mA",
              "title": "重复BV"
            },
            "bad-element",
            {
              "bvid": "BV1bb411c7mB",
              "cid": 0,
              "cover": "https://i0.hdslb.com/bfs/archive/v2.jpg",
              "title": "视频2",
              "up_nick_name": "",
              "play": -10,
              "danmu": 0,
              "duration": 0,
              "label_list": []
            }
          ]
        }
        """
        let dto = try JSONDecoder().decode(MusicRecommendListResponseData.self, from: Data(json.utf8))
        let videos = dto.toRecommendVideos()
        XCTAssertEqual(videos.count, 2)

        let first = videos[0]
        XCTAssertEqual(first.bvid, "BV1aa411c7mA")
        XCTAssertEqual(first.cid, 111)
        XCTAssertEqual(first.title, "使用该BGM的视频1")
        XCTAssertEqual(first.cover, "https://i0.hdslb.com/bfs/archive/v1.jpg")
        XCTAssertEqual(first.upName, "UP一号")
        XCTAssertEqual(first.playCount, 2345)
        XCTAssertEqual(first.danmakuCount, 67)
        XCTAssertEqual(first.durationSeconds, 125)
        XCTAssertEqual(first.labels, ["热门", "翻唱"])

        let mapped = first.toVideoItem()
        XCTAssertEqual(mapped.bvid, "BV1aa411c7mA")
        XCTAssertEqual(mapped.cid, 111)
        XCTAssertEqual(mapped.title, "使用该BGM的视频1")
        XCTAssertEqual(mapped.pic, "https://i0.hdslb.com/bfs/archive/v1.jpg")
        XCTAssertEqual(mapped.owner?.name, "UP一号")
        XCTAssertEqual(mapped.stat?.view, 2345)
        XCTAssertEqual(mapped.stat?.danmaku, 67)
        XCTAssertEqual(mapped.duration, 125)

        let second = videos[1]
        XCTAssertEqual(second.bvid, "BV1bb411c7mB")
        XCTAssertNil(second.cid)
        XCTAssertEqual(second.playCount, 0)
        XCTAssertNil(second.toVideoItem().owner)
        XCTAssertNil(second.toVideoItem().duration)
    }

    // MARK: - AppLinkRouter Music Routing

    func testMusicRouteParsingCanonicalURLAndUnwrapping() throws {
        let h5 = try XCTUnwrap(URL(string: "https://music.bilibili.com/h5/music-detail?music_id=MA456789&music_title=%E8%B5%B7%E9%A3%8E%E4%BA%86"))
        XCTAssertEqual(
            AppLinkRouter.musicRoute(from: h5),
            MusicDetailRoute(musicID: "MA456789", initialTitle: "起风了"))
        XCTAssertEqual(AppLinkRouter.displayTitle(for: h5), "打开音乐")

        let legacyH5 = try XCTUnwrap(URL(string: "https://music.bilibili.com/h5-music-detail?music_id=MA111"))
        XCTAssertEqual(AppLinkRouter.musicRoute(from: legacyH5), MusicDetailRoute(musicID: "MA111", initialTitle: nil))

        let pc = try XCTUnwrap(URL(string: "https://music.bilibili.com/pc/music-detail?music_id=MA222&title=Test"))
        XCTAssertEqual(AppLinkRouter.musicRoute(from: pc), MusicDetailRoute(musicID: "MA222", initialTitle: "Test"))

        let wwwH5 = try XCTUnwrap(URL(string: "https://www.bilibili.com/h5/music-detail?music_id=MA333"))
        XCTAssertEqual(AppLinkRouter.musicRoute(from: wwwH5), MusicDetailRoute(musicID: "MA333", initialTitle: nil))

        let mobileH5 = try XCTUnwrap(URL(string: "https://m.bilibili.com/h5/music-detail?music_id=MA444"))
        XCTAssertEqual(AppLinkRouter.musicRoute(from: mobileH5), MusicDetailRoute(musicID: "MA444", initialTitle: nil))

        let schemeDetail = try XCTUnwrap(URL(string: "bilibili://music/detail?music_id=MA555&music_title=Demo"))
        XCTAssertEqual(AppLinkRouter.musicRoute(from: schemeDetail), MusicDetailRoute(musicID: "MA555", initialTitle: "Demo"))
        XCTAssertEqual(
            AppLinkRouter.unwrappedExternalURL(schemeDetail).absoluteString,
            "https://music.bilibili.com/h5/music-detail?music_id=MA555&music_title=Demo")

        let schemeDirectID = try XCTUnwrap(URL(string: "bilibili://music/MA666"))
        XCTAssertEqual(AppLinkRouter.musicRoute(from: schemeDirectID), MusicDetailRoute(musicID: "MA666", initialTitle: nil))
        XCTAssertEqual(
            AppLinkRouter.unwrappedExternalURL(schemeDirectID).absoluteString,
            "https://music.bilibili.com/h5/music-detail?music_id=MA666")

        let schemeQueryOnly = try XCTUnwrap(URL(string: "bilibili://music?music_id=MA777"))
        XCTAssertEqual(AppLinkRouter.musicRoute(from: schemeQueryOnly), MusicDetailRoute(musicID: "MA777", initialTitle: nil))
        XCTAssertEqual(
            AppLinkRouter.unwrappedExternalURL(schemeQueryOnly).absoluteString,
            "https://music.bilibili.com/h5/music-detail?music_id=MA777")

        let canonical = try XCTUnwrap(AppLinkRouter.canonicalMusicURL(musicID: " MA888 ", musicTitle: "Song"))
        XCTAssertEqual(canonical.absoluteString, "https://music.bilibili.com/h5/music-detail?music_id=MA888&music_title=Song")
        XCTAssertNil(AppLinkRouter.canonicalMusicURL(musicID: "0"))
        XCTAssertNil(AppLinkRouter.canonicalMusicURL(musicID: "  "))

        // Must NOT hijack playlist links
        let playlist = try XCTUnwrap(URL(string: "bilibili://music/playlist/123"))
        XCTAssertNil(AppLinkRouter.musicRoute(from: playlist))
    }

    @MainActor func testMusicURLWithBVIDInTitleDoesNotRouteAsVideo() async throws {
        let url = try XCTUnwrap(
            URL(string: "https://music.bilibili.com/h5/music-detail?music_id=MA999&music_title=RemixBV1xx411c7mD"))
        let api = AppDependencies().api
        let destination = await AppLinkRouter.destination(for: url, api: api)
        guard case .music(let route) = destination else {
            XCTFail("Expected .music destination, got \(destination)")
            return
        }
        XCTAssertEqual(route.musicID, "MA999")
        XCTAssertEqual(route.initialTitle, "RemixBV1xx411c7mD")
    }

    // MARK: - BGM Tag Primary Action

    @MainActor func testBGMTagPrimaryActionPrefersMusicLinkThenMusicIDThenFallsBackToSearch() throws {
        let musicJumpURL = "https://music.bilibili.com/h5/music-detail?music_id=MA100"
        let withLink = VideoTag(
            tagID: 1, tagName: "发现《起风了》", tagType: "bgm", musicID: "MA999", jumpURL: musicJumpURL)
        let linkAction = try XCTUnwrap(VideoDetailTagsFlowLayoutCalculator.resolvedPrimaryAction(for: withLink))
        XCTAssertTrue(linkAction.isNativeMusic)
        XCTAssertEqual(linkAction.menuTitle, "打开音乐详情")
        XCTAssertEqual(linkAction.menuSystemImage, "music.note")
        XCTAssertEqual(linkAction.url.absoluteString, musicJumpURL)

        let withMusicIDOnly = VideoTag(tagID: 2, tagName: "发现《夜曲》", tagType: "bgm", musicID: "MA200")
        let idAction = try XCTUnwrap(VideoDetailTagsFlowLayoutCalculator.resolvedPrimaryAction(for: withMusicIDOnly))
        XCTAssertTrue(idAction.isNativeMusic)
        XCTAssertEqual(idAction.menuTitle, "打开音乐详情")
        XCTAssertEqual(idAction.menuSystemImage, "music.note")
        XCTAssertEqual(AppLinkRouter.musicRoute(from: idAction.url)?.musicID, "MA200")
        XCTAssertEqual(VideoDetailTagsFlowLayoutCalculator.accessibilityHint(for: withMusicIDOnly), "轻点打开音乐详情，长按查看更多选项")

        let noIDNoLink = VideoTag(tagID: 3, tagName: "发现《无ID》", tagType: "bgm")
        XCTAssertNil(VideoDetailTagsFlowLayoutCalculator.resolvedPrimaryAction(for: noIDNoLink))
    }

    // MARK: - Expanded Content Layout with BVID Chip

    @MainActor func testExpandedContentLayoutPlacesBVIDChipFirstInTagsFlow() throws {
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let bvid = "BV1fK411W7hP"
        let sampleTag = VideoTag(tagID: 42, tagName: "科技", tagType: "old_channel")

        // Full expanded content: charging chip on top, description in the middle,
        // BVID chip as the first chip in the tags flow below the description.
        let full = VideoDetailExpandedContentLayoutCalculator.measure(
            isChargingExclusive: true,
            hasDescriptionContent: true,
            descriptionText: "这是一段视频简介内容",
            tags: [sampleTag],
            startY: 10,
            contentWidth: 320,
            captionFont: captionFont,
            contentSizeCategory: .large,
            appThemeTintColor: .systemPink,
            timestampDurationLimitSeconds: nil,
            bvidText: bvid)
        XCTAssertTrue(full.showsChargingChip)
        XCTAssertTrue(full.showsDescription)
        XCTAssertTrue(full.showsTags)
        XCTAssertTrue(full.showsBVIDChip)
        XCTAssertEqual(full.bvidText, bvid)
        XCTAssertEqual(
            full.descriptionY,
            10 + full.chargingChipHeight + VideoDetailExpandedContentLayoutCalculator.chipDescriptionSpacing,
            accuracy: 0.01)
        XCTAssertEqual(
            full.tagsY,
            full.descriptionY + full.descriptionHeight + VideoDetailExpandedContentLayoutCalculator.contentTagsSpacing,
            accuracy: 0.01)

        let fullTagsLayout = try XCTUnwrap(full.tagsLayout)
        XCTAssertEqual(fullTagsLayout.chips.count, 2)
        XCTAssertEqual(fullTagsLayout.chips.first?.kind, .bvid(bvid))
        XCTAssertEqual(fullTagsLayout.chips.first?.accessibilityIdentifier, "video.detail.intro.copyBVID")
        XCTAssertEqual(fullTagsLayout.chips.last?.kind, .tag(sampleTag))

        let localBVIDFrame = try XCTUnwrap(fullTagsLayout.bvidChipFrame)
        let localFirstTagFrame = fullTagsLayout.chips[1].frame
        XCTAssertEqual(localBVIDFrame.minX, 0, accuracy: 0.01)
        XCTAssertEqual(localBVIDFrame.minY, 0, accuracy: 0.01)
        XCTAssertEqual(localBVIDFrame.minY, localFirstTagFrame.minY, accuracy: 0.01)
        XCTAssertEqual(localBVIDFrame.height, localFirstTagFrame.height, accuracy: 0.01)
        XCTAssertEqual(
            localFirstTagFrame.minX,
            localBVIDFrame.maxX + VideoDetailTagsFlowLayoutCalculator.horizontalSpacing,
            accuracy: 0.01)
        XCTAssertGreaterThan(full.bvidChipFrame.minY, full.descriptionY + full.descriptionHeight)
        XCTAssertEqual(full.bvidChipFrame.minX, localBVIDFrame.minX, accuracy: 0.01)
        XCTAssertEqual(full.bvidChipFrame.minY, full.tagsY + localBVIDFrame.minY, accuracy: 0.01)
        XCTAssertEqual(full.bvidChipFrame.height, localBVIDFrame.height, accuracy: 0.01)

        // When tags are hidden/empty but bvidText is valid, tags flow still renders [BVID].
        let bvidOnly = VideoDetailExpandedContentLayoutCalculator.measure(
            isChargingExclusive: false,
            hasDescriptionContent: false,
            descriptionText: "",
            tags: [],
            startY: 10,
            contentWidth: 320,
            captionFont: captionFont,
            contentSizeCategory: .large,
            appThemeTintColor: .systemPink,
            timestampDurationLimitSeconds: nil,
            bvidText: bvid)
        XCTAssertFalse(bvidOnly.showsChargingChip)
        XCTAssertFalse(bvidOnly.showsDescription)
        XCTAssertTrue(bvidOnly.showsTags)
        XCTAssertTrue(bvidOnly.showsBVIDChip)
        XCTAssertEqual(bvidOnly.bvidText, bvid)
        let bvidOnlyTags = try XCTUnwrap(bvidOnly.tagsLayout)
        XCTAssertEqual(bvidOnlyTags.chips.count, 1)
        XCTAssertEqual(bvidOnlyTags.chips.first?.kind, .bvid(bvid))
        XCTAssertGreaterThan(bvidOnlyTags.totalHeight, 0)
        XCTAssertEqual(bvidOnly.bvidChipFrame.minX, 0, accuracy: 0.01)
        XCTAssertEqual(bvidOnly.bvidChipFrame.minY, 10, accuracy: 0.01)
        XCTAssertEqual(bvidOnly.endY, 10 + bvidOnlyTags.totalHeight, accuracy: 0.01)

        // Empty tags + nil bvidText produces strictly zero height (backward compatible).
        let legacyEmpty = VideoDetailExpandedContentLayoutCalculator.measure(
            isChargingExclusive: false,
            hasDescriptionContent: false,
            descriptionText: "",
            startY: 12,
            contentWidth: 320,
            captionFont: captionFont,
            contentSizeCategory: .large,
            appThemeTintColor: .systemPink,
            timestampDurationLimitSeconds: nil)
        XCTAssertFalse(legacyEmpty.showsBVIDChip)
        XCTAssertFalse(legacyEmpty.showsTags)
        XCTAssertNil(legacyEmpty.tagsLayout)
        XCTAssertNil(legacyEmpty.bvidText)
        XCTAssertEqual(legacyEmpty.endY, 12, accuracy: 0.01)

        let emptyFlow = VideoDetailTagsFlowLayoutCalculator.measure(
            tags: [],
            contentWidth: 320,
            contentSizeCategory: .large,
            bvidText: nil)
        XCTAssertTrue(emptyFlow.isEmpty)
        XCTAssertNil(emptyFlow.bvidChipFrame)
        XCTAssertEqual(emptyFlow.totalHeight, 0, accuracy: 0.01)
    }
}

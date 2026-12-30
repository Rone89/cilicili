import XCTest

@testable import bili

final class TopicDetailFeatureTests: XCTestCase {
    // MARK: - TopicTopDetailsResponseData

    func testTopDetailsDecodesNestedStructureMixedTypesAndNormalizesFaceURL() throws {
        let json = """
        {
          "top_details": {
            "topic_item": {
              "id": "1234567890123",
              "name": "  Swift 6 并发实战  ",
              "description": "  一起讨论 Sendable 与 actor  ",
              "view": "987654",
              "discuss": 12345,
              "fav": "321",
              "like": 456.0,
              "is_fav": 1,
              "is_like": "true"
            },
            "topic_creator": {
              "uid": "42",
              "name": " 发起人 UP ",
              "face": "//i0.hdslb.com/bfs/face/example.jpg"
            }
          }
        }
        """
        let dto = try JSONDecoder.bili.decode(TopicTopDetailsResponseData.self, from: Data(json.utf8))
        let info = try XCTUnwrap(dto.toTopicDetailInfo(fallbackID: 999))
        XCTAssertEqual(info.id, 1_234_567_890_123)
        XCTAssertEqual(info.name, "Swift 6 并发实战")
        XCTAssertEqual(info.description, "一起讨论 Sendable 与 actor")
        XCTAssertEqual(info.viewCount, 987_654)
        XCTAssertEqual(info.discussCount, 12_345)
        XCTAssertEqual(info.favCount, 321)
        XCTAssertEqual(info.likeCount, 456)
        XCTAssertTrue(info.isFaved)
        XCTAssertTrue(info.isLiked)
        let creator = try XCTUnwrap(info.creator)
        XCTAssertEqual(creator.uid, 42)
        XCTAssertEqual(creator.name, "发起人 UP")
        XCTAssertEqual(creator.face, "https://i0.hdslb.com/bfs/face/example.jpg")
    }

    func testTopDetailsFallsBackToProvidedIDAndDefaultsMissingFields() throws {
        let json = """
        {
          "topic_item": {
            "name": "精简话题"
          }
        }
        """
        let dto = try JSONDecoder.bili.decode(TopicTopDetailsResponseData.self, from: Data(json.utf8))
        let info = try XCTUnwrap(dto.toTopicDetailInfo(fallbackID: 888))
        XCTAssertEqual(info.id, 888)
        XCTAssertEqual(info.name, "精简话题")
        XCTAssertEqual(info.description, "")
        XCTAssertEqual(info.viewCount, 0)
        XCTAssertEqual(info.discussCount, 0)
        XCTAssertEqual(info.favCount, 0)
        XCTAssertEqual(info.likeCount, 0)
        XCTAssertFalse(info.isFaved)
        XCTAssertFalse(info.isLiked)
        XCTAssertNil(info.creator)
    }

    // MARK: - TopicFeedResponseData

    func testFeedResponseDecodesValidCardsSkipsInvalidItemsAndDeduplicatesSortOptions() throws {
        let json = """
        {
          "topic_card_list": {
            "has_more": 1,
            "offset": "cursor_page_2",
            "topic_sort_by_conf": {
              "show_sort_by": "2",
              "all_sort_by": [
                { "sort_by": 1, "sort_name": "推荐" },
                { "sort_by": "1", "sort_name": "重复推荐" },
                { "sort_by": 2, "sort_name": "最热" },
                { "sort_by": 3, "sort_name": "   " },
                "bad-sort-entry",
                { "sort_by": 4, "sort_name": "最新" }
              ]
            },
            "items": [
              {
                "topic_type": "DYNAMIC",
                "dynamic_card_item": {
                  "id_str": "1001",
                  "type": "DYNAMIC_TYPE_WORD",
                  "modules": {
                    "module_author": { "mid": 10, "name": "作者A" },
                    "module_dynamic": { "desc": { "text": "第一条话题动态" } }
                  }
                }
              },
              {
                "topic_type": "FOLD",
                "dynamic_card_item": null
              },
              "malformed-item",
              {
                "topic_type": "DYNAMIC",
                "dynamic_card_item": {
                  "id_str": "1002",
                  "type": "DYNAMIC_TYPE_WORD",
                  "modules": {
                    "module_author": { "mid": 11, "name": "作者B" },
                    "module_dynamic": { "desc": { "text": "第二条话题动态" } }
                  }
                }
              }
            ]
          }
        }
        """
        let dto = try JSONDecoder.bili.decode(TopicFeedResponseData.self, from: Data(json.utf8))
        let page = dto.toTopicFeedPage()
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.offset, "cursor_page_2")
        XCTAssertEqual(page.activeSortBy, 2)
        XCTAssertEqual(
            page.sortOptions,
            [
                TopicSortOption(sortBy: 1, sortName: "推荐"),
                TopicSortOption(sortBy: 2, sortName: "最热"),
                TopicSortOption(sortBy: 4, sortName: "最新"),
            ])
        XCTAssertEqual(page.items.map(\.idStr), ["1001", "1002"])
    }

    // MARK: - AppLinkRouter topic interception

    func testTopicRouteAndUnwrapCoverAllSupportedURLShapes() {
        let mobileURL = URL(string: "https://m.bilibili.com/topic-detail?topic_id=123&topic_name=%E6%B5%8B%E8%AF%95%E8%AF%9D%E9%A2%98")!
        let mobileRoute = AppLinkRouter.topicRoute(from: mobileURL)
        XCTAssertEqual(mobileRoute, TopicDetailRoute(topicID: 123, initialTitle: "测试话题"))

        let webURL = URL(string: "https://www.bilibili.com/v/topic/detail/?topic_id=456&name=Web%E8%AF%9D%E9%A2%98")!
        let webRoute = AppLinkRouter.topicRoute(from: webURL)
        XCTAssertEqual(webRoute, TopicDetailRoute(topicID: 456, initialTitle: "Web话题"))

        let dynamicTopicURL = URL(string: "https://t.bilibili.com/topic/789")!
        XCTAssertEqual(AppLinkRouter.topicRoute(from: dynamicTopicURL)?.topicID, 789)

        let schemePathURL = URL(string: "bilibili://topic/321")!
        let unwrappedPath = AppLinkRouter.unwrappedExternalURL(schemePathURL)
        XCTAssertEqual(AppLinkRouter.topicRoute(from: unwrappedPath)?.topicID, 321)
        XCTAssertEqual(AppLinkRouter.topicRoute(from: schemePathURL)?.topicID, 321)

        let schemeQueryURL = URL(string: "bilibili://topic/detail?topic_id=654&topic_name=App%E8%AF%9D%E9%A2%98")!
        let unwrappedQuery = AppLinkRouter.unwrappedExternalURL(schemeQueryURL)
        XCTAssertEqual(AppLinkRouter.topicRoute(from: unwrappedQuery), TopicDetailRoute(topicID: 654, initialTitle: "App话题"))
        XCTAssertEqual(AppLinkRouter.topicRoute(from: schemeQueryURL), TopicDetailRoute(topicID: 654, initialTitle: "App话题"))
    }

    @MainActor func testTopicNameContainingBVIsNotMisclassifiedAsVideoDestination() async throws {
        let suiteName = "cc.bili.tests.topic.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: suiteName))
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral),
            sessionStore: sessionStore,
            libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        let url = URL(string: "https://m.bilibili.com/topic-detail?topic_id=555&topic_name=BV1xx411c7mD%E6%B5%8B%E8%AF%95")!
        let destination = await AppLinkRouter.destination(for: url, api: api)
        if case .topic(let route) = destination {
            XCTAssertEqual(route.topicID, 555)
            XCTAssertEqual(route.initialTitle, "BV1xx411c7mD测试")
        } else {
            XCTFail("Expected .topic destination instead of video/browser for \(url)")
        }
    }

    // MARK: - Dynamic rich text topic nodes

    func testDynamicRichTextTopicNodeWithJumpURLAndFallbackRID() throws {
        let json = """
        {
          "rich_text_nodes": [
            {
              "type": "RICH_TEXT_NODE_TYPE_TOPIC",
              "text": "#苹果生态#",
              "jump_url": "//www.bilibili.com/v/topic/detail?topic_id=101"
            },
            {
              "type": "RICH_TEXT_NODE_TYPE_TEXT",
              "text": " 和 "
            },
            {
              "type": "RICH_TEXT_NODE_TYPE_TOPIC",
              "text": "#SwiftUI#",
              "rid": "202"
            }
          ]
        }
        """
        let dynamicText = try JSONDecoder.bili.decode(DynamicText.self, from: Data(json.utf8))
        let links = dynamicText.segments.compactMap { segment -> (String, String)? in
            if case .link(let title, let url) = segment { return (title, url) }
            return nil
        }
        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(links[0].0, "#苹果生态#")
        XCTAssertEqual(links[0].1, "https://www.bilibili.com/v/topic/detail?topic_id=101")
        XCTAssertEqual(AppLinkRouter.topicRoute(from: URL(string: links[0].1)!)?.topicID, 101)

        XCTAssertEqual(links[1].0, "#SwiftUI#")
        XCTAssertEqual(AppLinkRouter.topicRoute(from: URL(string: links[1].1)!)?.topicID, 202)
        XCTAssertEqual(DynamicTextSegment.displayText(from: dynamicText.segments), "#苹果生态# 和 #SwiftUI#")
    }

    // MARK: - VideoDetailTagsFlowLayoutCalculator

    @MainActor func testVideoTagPrimaryActionPrefersNativeTopicAndPreservesExternalBrowserCopy() {
        let topicWithJump = VideoTag(
            tagID: 100,
            tagName: "摄影话题",
            tagType: "topic",
            jumpURL: "https://m.bilibili.com/topic-detail?topic_id=999")
        let actionWithJump = VideoDetailTagsFlowLayoutCalculator.resolvedPrimaryAction(for: topicWithJump)
        XCTAssertEqual(actionWithJump?.isNativeTopic, true)
        XCTAssertEqual(actionWithJump?.menuTitle, "打开话题页")
        XCTAssertEqual(actionWithJump?.url.absoluteString, "https://m.bilibili.com/topic-detail?topic_id=999")

        let topicFallback = VideoTag(tagID: 777, tagName: "数码讨论", tagType: "topic", jumpURL: nil)
        let actionFallback = VideoDetailTagsFlowLayoutCalculator.resolvedPrimaryAction(for: topicFallback)
        XCTAssertEqual(actionFallback?.isNativeTopic, true)
        XCTAssertEqual(actionFallback?.menuTitle, "打开话题页")
        XCTAssertEqual(AppLinkRouter.topicRoute(from: actionFallback!.url)?.topicID, 777)

        let externalTag = VideoTag(
            tagID: 55,
            tagName: "活动外链",
            tagType: "common",
            jumpURL: "https://www.bilibili.com/blackboard/activity.html")
        let externalAction = VideoDetailTagsFlowLayoutCalculator.resolvedPrimaryAction(for: externalTag)
        XCTAssertEqual(externalAction?.isNativeTopic, false)
        XCTAssertEqual(externalAction?.menuTitle, "在浏览器中打开")
    }

    // MARK: - TopicCountFormatter & TopicDetailLayoutPolicy

    func testTopicCountFormatterAndLayoutPolicyBoundaries() {
        XCTAssertEqual(TopicCountFormatter.compact(-5), "0")
        XCTAssertEqual(TopicCountFormatter.compact(9_999), "9999")
        XCTAssertEqual(TopicCountFormatter.compact(10_000), "1.0万")
        XCTAssertEqual(TopicCountFormatter.compact(100_000_000), "1.0亿")
        XCTAssertEqual(TopicCountFormatter.statSummary(viewCount: 12_345, discussCount: 678), "1.2万 浏览 · 678 讨论")

        XCTAssertFalse(TopicDetailLayoutPolicy.shouldOfferDescriptionExpansion(for: "   "))
        XCTAssertFalse(TopicDetailLayoutPolicy.shouldOfferDescriptionExpansion(for: "行1\n行2\n行3"))
        XCTAssertTrue(TopicDetailLayoutPolicy.shouldOfferDescriptionExpansion(for: "行1\n行2\n行3\n行4"))
        XCTAssertTrue(TopicDetailLayoutPolicy.shouldOfferDescriptionExpansion(for: String(repeating: "字", count: 69)))
        XCTAssertFalse(TopicDetailLayoutPolicy.showsInlineNavigationTitle(scrollOffset: 68))
        XCTAssertTrue(TopicDetailLayoutPolicy.showsInlineNavigationTitle(scrollOffset: 69))
        XCTAssertNil(TopicDetailLayoutPolicy.cardContentWidth(safeWidth: 0, horizontalInset: 16))
        XCTAssertEqual(
            TopicDetailLayoutPolicy.cardContentWidth(safeWidth: 1024, horizontalInset: 16, maxReadingWidth: 720),
            688)
    }
}

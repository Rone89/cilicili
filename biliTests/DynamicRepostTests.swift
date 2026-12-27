import XCTest

@testable import bili

final class DynamicRepostTests: XCTestCase {
    func testDynamicRepostPayloadEncodesScene4AndEmptyFallbackText() throws {
        let target = BiliRepostTarget.dynamic(
            DynamicRepostDynamicTarget(
                dynamicID: "987654321012345678",
                authorName: "影视飓风",
                summary: "旗舰横评",
                kindBadge: "视频动态",
                thumbnailURL: nil,
                shareURL: nil,
                isAlreadyForward: false,
                forwarderName: "影视飓风",
                forwarderText: "正文",
                commentOID: "987654321012345678",
                commentType: 17
            )
        )

        let emptyPayload = try DynamicRepostComposerPolicy.buildCreateDynRequestBody(target: target, rawText: "   \n ")
        XCTAssertEqual(emptyPayload.dynReq.scene, 4)
        XCTAssertEqual(emptyPayload.dynReq.content.contents.first?.rawText, "转发动态")
        XCTAssertEqual(emptyPayload.dynReq.content.contents.first?.type, 1)
        XCTAssertEqual(emptyPayload.webRepostSrc.dynIDStr, "987654321012345678")
        XCTAssertNil(emptyPayload.webRepostSrc.revsID)

        let customPayload = try DynamicRepostComposerPolicy.buildCreateDynRequestBody(
            target: target, rawText: "真不错[doge]")
        XCTAssertEqual(customPayload.dynReq.content.contents.first?.rawText, "真不错[doge]")

        let jsonData = try JSONEncoder().encode(customPayload)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        let dynReq = try XCTUnwrap(json["dyn_req"] as? [String: Any])
        XCTAssertEqual(dynReq["scene"] as? Int, 4)
        let webSrc = try XCTUnwrap(json["web_repost_src"] as? [String: Any])
        XCTAssertEqual(webSrc["dyn_id_str"] as? String, "987654321012345678")
        XCTAssertNil(webSrc["revs_id"])
    }

    func testVideoRepostPayloadEncodesScene5WithArchiveRevID() throws {
        let target = try XCTUnwrap(
            BiliRepostTarget.video(
                aid: 114514,
                bvid: "BV1xx411c7mD",
                title: "测试视频标题",
                authorName: "测试UP",
                coverURLString: "http://i0.hdslb.com/bfs/archive/test.jpg"
            )
        )

        let payload = try DynamicRepostComposerPolicy.buildCreateDynRequestBody(target: target, rawText: "推荐观看")
        XCTAssertEqual(payload.dynReq.scene, 5)
        XCTAssertNil(payload.webRepostSrc.dynIDStr)
        XCTAssertEqual(payload.webRepostSrc.revsID, DynamicCreateWebRepostRevID(dynType: 8, rid: 114514))

        let jsonData = try JSONEncoder().encode(payload)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        let webSrc = try XCTUnwrap(json["web_repost_src"] as? [String: Any])
        let revsID = try XCTUnwrap(webSrc["revs_id"] as? [String: Any])
        XCTAssertEqual(revsID["dyn_type"] as? Int, 8)
        XCTAssertEqual(revsID["rid"] as? Int, 114514)
    }

    func testOverLimitRepostTextThrowsValidationError() {
        let target = BiliRepostTarget.video(
            aid: 42, bvid: "BV1xx411c7mD", title: "测试", authorName: "UP", coverURLString: nil)!
        let tooLong = String(repeating: "a", count: DynamicRepostComposerPolicy.maxCharacterCount + 1)
        XCTAssertFalse(DynamicRepostComposerPolicy.isWithinCharacterLimit(tooLong))
        XCTAssertThrowsError(try DynamicRepostComposerPolicy.buildCreateDynRequestBody(target: target, rawText: tooLong))
    }

    func testChainRepostPrefillsForwarderPrefixAndRootPreview() throws {
        let json = """
        {
          "id_str": "555666777",
          "type": "DYNAMIC_TYPE_FORWARD",
          "basic": { "comment_id_str": "555666777", "comment_type": 17 },
          "modules": {
            "module_author": { "mid": 1001, "name": "科技美学" },
            "module_dynamic": { "desc": { "text": "重点看 08:20 的功耗曲线[doge]" } }
          },
          "orig": {
            "id_str": "111222333",
            "type": "DYNAMIC_TYPE_AV",
            "modules": {
              "module_author": { "mid": 1002, "name": "极客湾Geekerwan" },
              "module_dynamic": {
                "major": {
                  "type": "MAJOR_TYPE_ARCHIVE",
                  "archive": {
                    "aid": "998877",
                    "bvid": "BV1ab411c7mD",
                    "title": "移动端 GPU 能效天梯 2026 年度更新",
                    "cover": "https://i0.hdslb.com/bfs/archive/orig.jpg"
                  }
                }
              }
            }
          }
        }
        """
        let item = try JSONDecoder().decode(DynamicFeedItem.self, from: Data(json.utf8))
        let target = BiliRepostTarget.dynamic(from: item)

        XCTAssertEqual(target.kindBadge, "源视频")
        XCTAssertEqual(target.previewAuthorLine, "@极客湾Geekerwan")
        XCTAssertEqual(target.previewSummary, "移动端 GPU 能效天梯 2026 年度更新")

        let prefill = DynamicRepostComposerPolicy.initialPrefillText(for: target)
        XCTAssertEqual(prefill, "// @科技美学: 重点看 08:20 的功耗曲线[doge]")
        XCTAssertTrue(DynamicRepostComposerPolicy.shouldPlaceCursorAtStart(for: prefill))
    }

    func testAlsoCommentEligibilityAndToastMessages() {
        let videoTarget = BiliRepostTarget.video(
            aid: 100, bvid: "BV1xx411c7mD", title: "测试", authorName: "UP", coverURLString: nil)!
        XCTAssertFalse(DynamicRepostComposerPolicy.canEnableAlsoComment(target: videoTarget, rawText: ""))
        XCTAssertFalse(DynamicRepostComposerPolicy.canEnableAlsoComment(target: videoTarget, rawText: "   "))
        XCTAssertTrue(DynamicRepostComposerPolicy.canEnableAlsoComment(target: videoTarget, rawText: "不错"))

        let okOnly = DynamicRepostExecutionResult(
            createdDynamicID: "1", alsoCommentSucceeded: nil, alsoCommentErrorMessage: nil)
        XCTAssertEqual(okOnly.toastMessage, "已转发到动态")
        XCTAssertTrue(VideoDetailNoticePresentationPolicy.isPositiveConfirmation(okOnly.toastMessage))

        let okBoth = DynamicRepostExecutionResult(
            createdDynamicID: "1", alsoCommentSucceeded: true, alsoCommentErrorMessage: nil)
        XCTAssertEqual(okBoth.toastMessage, "已转发到动态并发表评论")
        XCTAssertTrue(VideoDetailNoticePresentationPolicy.isPositiveConfirmation(okBoth.toastMessage))

        let partial = DynamicRepostExecutionResult(
            createdDynamicID: "1", alsoCommentSucceeded: false, alsoCommentErrorMessage: "评论受限")
        XCTAssertEqual(partial.toastMessage, "已转发到动态，但同时评论失败")
        XCTAssertFalse(VideoDetailNoticePresentationPolicy.isPositiveConfirmation(partial.toastMessage))
    }

    func testRepostTextEditingHelperInsertsAtCursorAndDeletesWholeEmoteToken() {
        let prefill = "// @科技美学: 原文"
        let inserted = RepostTextEditingHelper.insertToken(
            "太强了[doge]", in: prefill, selectedRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(inserted.text, "太强了[doge]// @科技美学: 原文")
        XCTAssertEqual(inserted.nextRange.location, ("太强了[doge]" as NSString).length)

        let deletedEmote = RepostTextEditingHelper.deleteBackward(
            in: inserted.text, selectedRange: inserted.nextRange)
        XCTAssertEqual(deletedEmote.text, "太强了// @科技美学: 原文")
        XCTAssertEqual(deletedEmote.nextRange.location, ("太强了" as NSString).length)

        let deletedChar = RepostTextEditingHelper.deleteBackward(
            in: deletedEmote.text, selectedRange: deletedEmote.nextRange)
        XCTAssertEqual(deletedChar.text, "太强// @科技美学: 原文")
    }

    func testVideoStatDecodesShareCountAndOptimisticDelta() throws {
        let json = #"{"view":1000,"danmaku":20,"reply":30,"like":400,"coin":50,"favorite":60,"share":77}"#
        let stat = try JSONDecoder().decode(VideoStat.self, from: Data(json.utf8))
        XCTAssertEqual(stat.share, 77)
        let bumped = stat.updatingInteractionCounts(shareDelta: 1)
        XCTAssertEqual(bumped.share, 78)
    }

    @MainActor func testCompactFiveActionStripDistributesFiveButtonsEvenly() {
        let layout = VideoDetailCompactFiveActionStripLayout(contentWidth: 361)
        XCTAssertEqual(layout.columnWidth, 44, accuracy: 0.01)
        XCTAssertEqual(layout.actionSpacing, (361 - 220) / 4, accuracy: 0.01)
        XCTAssertEqual(layout.contentGroupWidth, 361, accuracy: 0.01)
    }

    func testDynamicDeletionOwnershipAndPayloadEncoding() throws {
        XCTAssertTrue(
            DynamicDeletionPolicy.isOwnedByCurrentUser(authorMID: 12345, currentUserMID: 12345, isLoggedIn: true))
        XCTAssertFalse(
            DynamicDeletionPolicy.isOwnedByCurrentUser(authorMID: 12345, currentUserMID: 99999, isLoggedIn: true))
        XCTAssertFalse(
            DynamicDeletionPolicy.isOwnedByCurrentUser(authorMID: 12345, currentUserMID: 12345, isLoggedIn: false))
        XCTAssertFalse(
            DynamicDeletionPolicy.isOwnedByCurrentUser(authorMID: nil, currentUserMID: 12345, isLoggedIn: true))
        XCTAssertFalse(
            DynamicDeletionPolicy.isOwnedByCurrentUser(authorMID: 0, currentUserMID: 0, isLoggedIn: true))

        let forwardBody = try DynamicDeletionPolicy.buildRemoveRequestBody(
            dynamicID: "1029384756", type: "DYNAMIC_TYPE_FORWARD", ridStr: nil)
        XCTAssertEqual(forwardBody.dynIDStr, "1029384756")
        XCTAssertEqual(forwardBody.dynType, 1)
        XCTAssertEqual(forwardBody.ridStr, "1029384756")

        let videoBody = try DynamicDeletionPolicy.buildRemoveRequestBody(
            dynamicID: "88887777", type: "DYNAMIC_TYPE_AV", ridStr: "114514")
        XCTAssertEqual(videoBody.dynType, 8)
        XCTAssertEqual(videoBody.ridStr, "114514")

        let jsonData = try JSONEncoder().encode(videoBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        XCTAssertEqual(json["dyn_id_str"] as? String, "88887777")
        XCTAssertEqual(json["dyn_type"] as? Int, 8)
        XCTAssertEqual(json["rid_str"] as? String, "114514")

        XCTAssertThrowsError(try DynamicDeletionPolicy.buildRemoveRequestBody(dynamicID: "   "))
        XCTAssertEqual(
            DynamicDeletionPolicy.friendlyDeleteErrorMessage(code: 4101144, fallback: ""),
            "只能删除自己发布的动态")
    }

    @MainActor func testDynamicDeletionBroadcastRemovesItemFromViewModels() async throws {
        let json = """
        {
          "id_str": "777888999",
          "type": "DYNAMIC_TYPE_WORD",
          "modules": {
            "module_author": { "mid": 42, "name": "我" },
            "module_dynamic": { "desc": { "text": "测试动态" } }
          }
        }
        """
        let item = try JSONDecoder().decode(DynamicFeedItem.self, from: Data(json.utf8))
        let deps = AppDependencies()
        let uploaderVM = UploaderViewModel(seedOwner: VideoOwner(mid: 42, name: "我", face: nil), api: deps.api)
        uploaderVM.dynamicItems = [item]

        let dynamicVM = DynamicViewModel(
            api: deps.api, libraryStore: deps.libraryStore, sessionStore: deps.sessionStore)
        dynamicVM.items = [item]

        DynamicMutationBroadcast.postDeleted(dynamicID: "777888999")
        try await Task.sleep(for: .milliseconds(60))

        XCTAssertTrue(uploaderVM.dynamicItems.isEmpty)
        XCTAssertTrue(dynamicVM.items.isEmpty)
    }
}

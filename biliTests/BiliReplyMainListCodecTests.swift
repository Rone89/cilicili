import XCTest

@testable import bili

/// 评论 gRPC 分页编解码的往返测试：构造假 MainListReply 报文 → decodePage，
/// 断言字段映射与现有 CommentPage 模型一致。
final class BiliReplyMainListCodecTests: XCTestCase {
    func testDecodePageMapsFieldsToCommentPage() throws {
        var main = BiliProtoWriter()
        // field 1 CursorReply: 1 next, 4 isEnd
        main.appendMessage(field: 1) { cursor in
            cursor.appendString(field: 1, value: "123456")
            cursor.appendVarint(field: 4, value: 0)
        }
        // field 2 replies
        main.appendMessage(field: 2) { reply in
            reply.appendVarint(field: 2, value: 1001)
            reply.appendVarint(field: 9, value: 23)
            reply.appendVarint(field: 10, value: 1_700_000_000)
            reply.appendVarint(field: 11, value: 4)
            reply.appendMessage(field: 12) { content in
                content.appendString(field: 1, value: "第一条评论[doge]")
                // field 9 picture
                content.appendMessage(field: 9) { picture in
                    picture.appendString(field: 1, value: "https://imgs.example/p1.jpg")
                    picture.appendVarint(field: 2, value: 800)
                    picture.appendVarint(field: 3, value: 600)
                }
                // field 3 emotes map entry: 1 key, 2 value
                content.appendMessage(field: 3) { entry in
                    entry.appendString(field: 1, value: "[doge]")
                    entry.appendMessage(field: 2) { emote in
                        emote.appendString(field: 2, value: "https://emo.example/doge.png")
                        emote.appendString(field: 8, value: "[doge]")
                    }
                }
            }
            reply.appendMessage(field: 13) { member in
                member.appendVarint(field: 1, value: 9_999)
                member.appendString(field: 2, value: "评论用户")
                member.appendString(field: 4, value: "https://faces.example/face.jpg")
                member.appendVarint(field: 5, value: 6)
            }
            reply.appendMessage(field: 14) { control in
                control.appendVarint(field: 1, value: 1)
                control.appendVarint(field: 2, value: 1)
                control.appendVarint(field: 3, value: 1)
            }
            // field 1 嵌套回复
            reply.appendMessage(field: 1) { nested in
                nested.appendVarint(field: 2, value: 2002)
                nested.appendMessage(field: 12) { content in content.appendString(field: 1, value: "嵌套回复内容") }
            }
        }
        // field 3 SubjectControl: 16 count
        main.appendMessage(field: 3) { subject in subject.appendVarint(field: 16, value: 60) }
        // field 14 topReplies
        main.appendMessage(field: 14) { reply in
            reply.appendVarint(field: 2, value: 3003)
            reply.appendMessage(field: 12) { content in content.appendString(field: 1, value: "置顶评论") }
        }
        // field 20 FeedPaginationReply: 1 nextOffset
        main.appendMessage(field: 20) { pagination in pagination.appendString(field: 1, value: "offset-token-abc") }
        let payload = try BiliListenerPlaylistCodec.unframe(BiliListenerPlaylistCodec.frame(main.data))
        let page = try BiliReplyMainListCodec.decodePage(payload)
        XCTAssertEqual(page.replies?.count, 1)
        let reply = try XCTUnwrap(page.replies?.first)
        XCTAssertEqual(reply.rpid, 1001)
        XCTAssertEqual(reply.like, 23)
        XCTAssertEqual(reply.ctime, 1_700_000_000)
        XCTAssertEqual(reply.replyCount, 4)
        XCTAssertEqual(reply.likeState, 1)
        XCTAssertFalse(reply.isPinned)
        XCTAssertTrue(reply.isUpLiked)
        XCTAssertTrue(reply.isUpReplied)
        XCTAssertEqual(reply.content?.message, "第一条评论[doge]")
        XCTAssertEqual(reply.member?.uname, "评论用户")
        XCTAssertEqual(reply.member?.mid, "9999")
        XCTAssertEqual(reply.member?.avatar, "https://faces.example/face.jpg")
        XCTAssertEqual(reply.member?.levelInfo?.currentLevel, 6)
        XCTAssertEqual(reply.replies?.first?.rpid, 2002)
        XCTAssertEqual(reply.replies?.first?.content?.message, "嵌套回复内容")
        let emote = try XCTUnwrap(reply.content?.emote(for: "[doge]"))
        XCTAssertEqual(emote.url, "https://emo.example/doge.png")
        XCTAssertEqual(emote.text, "[doge]")
        XCTAssertEqual(reply.content?.pictures.count, 1)
        XCTAssertEqual(reply.content?.pictures.first?.url, "https://imgs.example/p1.jpg")
        XCTAssertEqual(reply.content?.pictures.first?.width, 800)
        XCTAssertEqual(reply.content?.pictures.first?.height, 600)
        XCTAssertEqual(page.topReplies?.count, 1)
        XCTAssertEqual(page.topReplies?.first?.rpid, 3003)
        XCTAssertEqual(page.topReplies?.first?.content?.message, "置顶评论")
        XCTAssertEqual(page.topReplies?.first?.isPinned, true)
        let cursor = try XCTUnwrap(page.cursor)
        XCTAssertEqual(cursor.effectiveNext, "offset-token-abc")
        XCTAssertEqual(cursor.isEnd, false)
        XCTAssertEqual(page.page?.count, 60)
    }
    func testEncodeRequestWritesCursorAndMode() throws {
        let hotData = BiliReplyMainListCodec.encodeRequest(oid: 123, type: 1, sort: .hot, offset: "tok")
        var reader = BiliProtoReader(data: hotData)
        var oid = 0
        var type = 0
        var mode = 0
        var offset = ""
        var pageSize = 0
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint): oid = Int(try reader.readVarint())
            case (2, .varint): type = Int(try reader.readVarint())
            case (9, .varint): mode = Int(try reader.readVarint())
            case (10, .lengthDelimited):
                var pagination = BiliProtoReader(bytes: try reader.readLengthDelimited())
                while !pagination.isAtEnd {
                    let paginationKey = try pagination.readKey()
                    switch (paginationKey.field, paginationKey.wire) {
                    case (1, .varint): pageSize = Int(try pagination.readVarint())
                    case (2, .lengthDelimited): offset = try pagination.readString()
                    default: try pagination.skipField(wire: paginationKey.wire)
                    }
                }
            default: try reader.skipField(wire: key.wire)
            }
        }
        XCTAssertEqual(oid, 123)
        XCTAssertEqual(type, 1)
        XCTAssertEqual(mode, 3, "hot 对应 MAIN_LIST_HOT=3")
        XCTAssertEqual(pageSize, 20)
        XCTAssertEqual(offset, "tok")
        let timeData = BiliReplyMainListCodec.encodeRequest(oid: 123, type: 1, sort: .time, offset: nil)
        var timeMode = 0
        var timeReader = BiliProtoReader(data: timeData)
        while !timeReader.isAtEnd {
            let key = try timeReader.readKey()
            switch (key.field, key.wire) {
            case (9, .varint): timeMode = Int(try timeReader.readVarint())
            default: try timeReader.skipField(wire: key.wire)
            }
        }
        XCTAssertEqual(timeMode, 2, "time 对应 MAIN_LIST_TIME=2")
    }
    func testCommentDecodesPinnedAndUpSignalsFromHTTPJSON() throws {
        let json = """
            {
              "top_replies": [
                {
                  "rpid": 5001,
                  "content": { "message": "置顶内容" },
                  "up_action": { "like": true, "reply": false }
                }
              ],
              "replies": [
                {
                  "rpid": 5002,
                  "content": { "message": "普通评论" },
                  "up_action": { "like": false, "reply": true }
                },
                {
                  "rpid": 5003,
                  "content": { "message": "控制位置顶" },
                  "reply_control": { "up_like": true, "up_reply": true, "is_up_top": true }
                }
              ]
            }
            """
        let page = try JSONDecoder.bili.decode(CommentPage.self, from: Data(json.utf8))
        let top = try XCTUnwrap(page.topReplies?.first)
        XCTAssertEqual(top.rpid, 5001)
        XCTAssertTrue(top.isPinned)
        XCTAssertTrue(top.isUpLiked)
        XCTAssertFalse(top.isUpReplied)
        let normal = try XCTUnwrap(page.replies?.first)
        XCTAssertEqual(normal.rpid, 5002)
        XCTAssertFalse(normal.isPinned)
        XCTAssertFalse(normal.isUpLiked)
        XCTAssertTrue(normal.isUpReplied)
        let controlTop = try XCTUnwrap(page.replies?.last)
        XCTAssertEqual(controlTop.rpid, 5003)
        XCTAssertTrue(controlTop.isPinned)
        XCTAssertTrue(controlTop.isUpLiked)
        XCTAssertTrue(controlTop.isUpReplied)
    }
    func testDecodePageExtractsURLsGoodsAtNameToMidDoublePicturesAndSubjectControl() throws {
        var main = BiliProtoWriter()
        // field 1 CursorReply: 1 next (real server varint Int64), 4 isEnd
        main.appendMessage(field: 1) { cursor in
            cursor.appendVarint(field: 1, value: 987654)
            cursor.appendVarint(field: 4, value: 0)
        }
        // field 2 replies: 带货评论 + @提及 + double 宽高图片 + root/parent/dialog
        main.appendMessage(field: 2) { reply in
            reply.appendVarint(field: 2, value: 8001)
            reply.appendVarint(field: 5, value: 667788)
            reply.appendVarint(field: 6, value: 8000)
            reply.appendVarint(field: 7, value: 8000)
            reply.appendVarint(field: 8, value: 8000)
            reply.appendMessage(field: 12) { content in
                content.appendString(field: 1, value: "看这个好物 @小明 冲")
                // field 5 urls: map<string, Url> with Url_Extra.goodsCmControl = 1
                content.appendMessage(field: 5) { entry in
                    entry.appendString(field: 1, value: "好物")
                    entry.appendMessage(field: 2) { urlMsg in
                        urlMsg.appendString(field: 1, value: "精选好物")
                        urlMsg.appendString(field: 13, value: "https://mall.bilibili.com/item/1")
                        urlMsg.appendMessage(field: 10) { extra in
                            extra.appendVarint(field: 1, value: 998877)
                            extra.appendVarint(field: 5, value: 1)
                        }
                    }
                }
                // field 7 atNameToMid: map<string, Int64>
                content.appendMessage(field: 7) { entry in
                    entry.appendString(field: 1, value: "小明")
                    entry.appendVarint(field: 2, value: 778899)
                }
                // field 9 picture with protobuf double (fixed64) dimensions
                content.appendMessage(field: 9) { picture in
                    picture.appendString(field: 1, value: "https://imgs.example/double.jpg")
                    picture.appendDouble(field: 2, value: 1920.0)
                    picture.appendDouble(field: 3, value: 1080.0)
                    picture.appendDouble(field: 4, value: 256.5)
                }
            }
        }
        // field 3 SubjectControl
        main.appendMessage(field: 3) { subject in
            subject.appendVarint(field: 1, value: 42)
            subject.appendVarint(field: 13, value: 1)
            subject.appendString(field: 14, value: "UP主已关闭评论区")
            subject.appendVarint(field: 16, value: 123)
            subject.appendString(field: 17, value: "精选评论")
        }
        let page = try BiliReplyMainListCodec.decodePage(main.data)
        XCTAssertEqual(page.cursor?.effectiveNext, "987654")
        XCTAssertEqual(page.page?.count, 123)
        let subjectControl = try XCTUnwrap(page.subjectControl)
        XCTAssertEqual(subjectControl.upMid, 42)
        XCTAssertTrue(subjectControl.inputDisable)
        XCTAssertEqual(subjectControl.rootText, "UP主已关闭评论区")
        XCTAssertEqual(subjectControl.title, "精选评论")
        XCTAssertEqual(subjectControl.count, 123)
        let reply = try XCTUnwrap(page.replies?.first)
        XCTAssertEqual(reply.rpid, 8001)
        XCTAssertEqual(reply.rootID, 8000)
        XCTAssertEqual(reply.parentID, 8000)
        XCTAssertEqual(reply.dialogID, 8000)
        XCTAssertEqual(reply.member?.mid, "667788")
        XCTAssertTrue(reply.containsGoodsPromotion)
        XCTAssertNotNil(reply.content?.jumpURLs)
        let mention = try XCTUnwrap(reply.content?.mentions.first(where: { $0.name == "小明" }))
        XCTAssertEqual(mention.mid, 778899)
        XCTAssertTrue(mention.destinationURL?.absoluteString.contains("space.bilibili.com/778899") == true)
        let picture = try XCTUnwrap(reply.content?.pictures.first)
        XCTAssertEqual(picture.url, "https://imgs.example/double.jpg")
        XCTAssertEqual(picture.width, 1920)
        XCTAssertEqual(picture.height, 1080)
        XCTAssertEqual(picture.size, 256.5)
    }
    func testDecodeMainListFoldCardAndSubReplyDialogFoldCodecsRoundTrip() throws {
        // 1. MainList mixedCards FOLD
        var main = BiliProtoWriter()
        main.appendMessage(field: 27) { card in
            card.appendVarint(field: 1, value: 2)
            card.appendMessage(field: 5) { fold in
                fold.appendString(field: 1, value: "点击展开 3 条折叠评论")
                fold.appendMessage(field: 2) { pagination in
                    pagination.appendVarint(field: 1, value: 15)
                    pagination.appendString(field: 2, value: "fold-offset-1")
                }
            }
        }
        let mainPage = try BiliReplyMainListCodec.decodePage(main.data)
        XCTAssertEqual(mainPage.foldCard?.bottomText, "点击展开 3 条折叠评论")
        XCTAssertEqual(mainPage.foldCard?.pageSize, 15)
        XCTAssertEqual(mainPage.foldCard?.offset, "fold-offset-1")
        // 2. DetailListReq + DetailListReply
        let detailReq = BiliReplyDetailListCodec.encodeRequest(
            oid: 100, type: 1, root: 200, rpid: 300, sort: .time, offset: "sub-off")
        XCTAssertFalse(detailReq.isEmpty)
        var detailReply = BiliProtoWriter()
        detailReply.appendMessage(field: 1) { cursor in cursor.appendVarint(field: 4, value: 0) }
        detailReply.appendMessage(field: 3) { root in
            root.appendVarint(field: 2, value: 200)
            root.appendVarint(field: 11, value: 12)
            root.appendMessage(field: 12) { $0.appendString(field: 1, value: "楼层根评论") }
            root.appendMessage(field: 1) { sub in
                sub.appendVarint(field: 2, value: 300)
                sub.appendVarint(field: 6, value: 200)
                sub.appendVarint(field: 7, value: 200)
                sub.appendVarint(field: 8, value: 400)
                sub.appendMessage(field: 12) { $0.appendString(field: 1, value: "目标子评论") }
            }
        }
        detailReply.appendMessage(field: 8) { pagination in pagination.appendString(field: 1, value: "detail-next-1") }
        detailReply.appendMessage(field: 11) { card in
            card.appendVarint(field: 1, value: 2)
            card.appendMessage(field: 5) { fold in
                fold.appendString(field: 1, value: "查看被折叠回复")
                fold.appendMessage(field: 2) { $0.appendString(field: 2, value: "sub-fold-off") }
            }
        }
        let decodedDetail = try BiliReplyDetailListCodec.decodePage(detailReply.data)
        XCTAssertEqual(decodedDetail.root?.rpid, 200)
        XCTAssertEqual(decodedDetail.root?.replyCount, 12)
        XCTAssertEqual(decodedDetail.replies?.map(\.rpid), [300])
        XCTAssertEqual(decodedDetail.replies?.first?.dialogID, 400)
        XCTAssertEqual(decodedDetail.cursor?.effectiveNext, "detail-next-1")
        XCTAssertEqual(decodedDetail.cursor?.isEnd, false)
        XCTAssertEqual(decodedDetail.foldCard?.offset, "sub-fold-off")
        // 2b. upTop preserves prefix_icon and detects pinned lottery dynamic
        var upTopMain = BiliProtoWriter()
        upTopMain.appendMessage(field: 4) { upTop in
            upTop.appendVarint(field: 2, value: 9901)
            upTop.appendMessage(field: 12) { content in
                content.appendString(field: 1, value: "点这里查看置顶动态")
                content.appendMessage(field: 5) { urlEntry in
                    urlEntry.appendString(field: 1, value: "https://t.bilibili.com/987654321")
                    urlEntry.appendMessage(field: 2) { url in
                        url.appendString(field: 1, value: "互动抽奖")
                        url.appendString(field: 3, value: "https://i0.hdslb.com/bfs/activity-plat/static/lottery/icon.png")
                        url.appendString(field: 13, value: "https://t.bilibili.com/987654321")
                    }
                }
            }
        }
        let upTopPage = try BiliReplyMainListCodec.decodePage(upTopMain.data)
        let decodedTop = try XCTUnwrap(upTopPage.topReplies?.first)
        XCTAssertTrue(decodedTop.isPinned)
        XCTAssertTrue(decodedTop.containsPinnedLotteryDynamic)
        let prefixIcon = decodedTop.content?.jumpURLs?.objectValueForDynamicParsing?["https://t.bilibili.com/987654321"]?
            .objectValueForDynamicParsing?["prefix_icon"]?.textValueForDynamicParsing
        XCTAssertEqual(prefixIcon, "https://i0.hdslb.com/bfs/activity-plat/static/lottery/icon.png")
        // 3. DialogListReq + DialogListReply
        let dialogReq = BiliReplyDialogListCodec.encodeRequest(
            oid: 100, type: 1, root: 200, dialog: 400, offset: "dlg-off")
        XCTAssertFalse(dialogReq.isEmpty)
        var dialogReply = BiliProtoWriter()
        dialogReply.appendMessage(field: 1) { $0.appendVarint(field: 4, value: 1) }
        dialogReply.appendMessage(field: 3) { reply in
            reply.appendVarint(field: 2, value: 401)
            reply.appendMessage(field: 12) { $0.appendString(field: 1, value: "对话内回复") }
        }
        dialogReply.appendMessage(field: 5) { $0.appendString(field: 1, value: "") }
        let decodedDialog = try BiliReplyDialogListCodec.decodePage(dialogReply.data)
        XCTAssertEqual(decodedDialog.replies?.map(\.rpid), [401])
        XCTAssertEqual(decodedDialog.cursor?.isEnd, true)
        // 4. FoldListReq + FoldListResp
        let foldCard = try XCTUnwrap(mainPage.foldCard)
        let foldReq = BiliReplyFoldListCodec.encodeRequest(oid: 100, type: 1, foldCard: foldCard)
        XCTAssertFalse(foldReq.isEmpty)
        var foldResp = BiliProtoWriter()
        foldResp.appendMessage(field: 1) { reply in
            reply.appendVarint(field: 2, value: 901)
            reply.appendMessage(field: 12) { $0.appendString(field: 1, value: "展开的折叠评论") }
        }
        foldResp.appendString(field: 3, value: "部分评论已折叠")
        let decodedFold = try BiliReplyFoldListCodec.decodePage(foldResp.data)
        XCTAssertEqual(decodedFold.replies?.map(\.rpid), [901])
        XCTAssertEqual(decodedFold.subjectControl?.title, "部分评论已折叠")
    }
    func testDecodeMemberVIPFieldsAndJSONVIPNicknameColor() throws {
        var main = BiliProtoWriter()
        main.appendMessage(field: 2) { reply in
            reply.appendVarint(field: 2, value: 901)
            reply.appendMessage(field: 13) { member in
                member.appendVarint(field: 1, value: 1001)
                member.appendString(field: 2, value: "年度大会员")
                member.appendVarint(field: 7, value: 2)
                member.appendVarint(field: 8, value: 1)
            }
            reply.appendMessage(field: 12) { $0.appendString(field: 1, value: "年费评论") }
        }
        main.appendMessage(field: 2) { reply in
            reply.appendVarint(field: 2, value: 902)
            reply.appendMessage(field: 13) { member in
                member.appendVarint(field: 1, value: 1002)
                member.appendString(field: 2, value: "月度大会员")
                member.appendVarint(field: 7, value: 1)
                member.appendVarint(field: 8, value: 1)
            }
            reply.appendMessage(field: 12) { $0.appendString(field: 1, value: "月费评论") }
        }
        let page = try BiliReplyMainListCodec.decodePage(main.data)
        let annualMember = try XCTUnwrap(page.replies?.first?.member)
        let monthlyMember = try XCTUnwrap(page.replies?.last?.member)
        XCTAssertEqual(annualMember.vipType, 2)
        XCTAssertEqual(annualMember.vipStatus, 1)
        XCTAssertTrue(annualMember.hasVIPNicknameColor)
        XCTAssertEqual(monthlyMember.vipType, 1)
        XCTAssertEqual(monthlyMember.vipStatus, 1)
        XCTAssertFalse(monthlyMember.hasVIPNicknameColor)
        let explicitColorJSON = Data(
            ##"{"mid":1003,"uname":"粉名","vip":{"vipType":1,"vipStatus":0,"nickname_color":"#FB7299"}}"##.utf8)
        let monthlyJSON = Data(#"{"mid":1004,"uname":"月度","vip":{"vipType":1,"vipStatus":1,"nickname_color":""}}"#.utf8)
        let expiredJSON = Data(#"{"mid":1005,"uname":"过期年费","vip":{"vipType":2,"vipStatus":0}}"#.utf8)
        let explicitMember = try JSONDecoder().decode(CommentMember.self, from: explicitColorJSON)
        let monthlyDecoded = try JSONDecoder().decode(CommentMember.self, from: monthlyJSON)
        let expiredDecoded = try JSONDecoder().decode(CommentMember.self, from: expiredJSON)
        XCTAssertEqual(explicitMember.nicknameColor, "#FB7299")
        XCTAssertTrue(explicitMember.hasVIPNicknameColor)
        XCTAssertFalse(monthlyDecoded.hasVIPNicknameColor)
        XCTAssertFalse(expiredDecoded.hasVIPNicknameColor)
    }
    func testDetailAndDialogCodecsEndWhenNextOffsetIsEmptyDespiteLegacyCursorNext() throws {
        for legacyNext in [UInt64(0), UInt64(999)] {
            var detailReply = BiliProtoWriter()
            detailReply.appendMessage(field: 1) { cursor in
                cursor.appendVarint(field: 1, value: legacyNext)
                cursor.appendVarint(field: 4, value: 0)
            }
            detailReply.appendMessage(field: 3) { root in
                root.appendVarint(field: 2, value: 200)
                root.appendVarint(field: 11, value: 1)
                root.appendMessage(field: 12) { $0.appendString(field: 1, value: "根评论") }
                root.appendMessage(field: 1) { sub in
                    sub.appendVarint(field: 2, value: 300)
                    sub.appendMessage(field: 12) { $0.appendString(field: 1, value: "子评论") }
                }
            }
            detailReply.appendMessage(field: 8) { pagination in pagination.appendString(field: 1, value: "") }
            let decodedDetail = try BiliReplyDetailListCodec.decodePage(detailReply.data)
            XCTAssertEqual(decodedDetail.cursor?.isEnd, true)
            XCTAssertNil(decodedDetail.cursor?.effectiveNext)
        }
        var dialogReply = BiliProtoWriter()
        dialogReply.appendMessage(field: 1) { cursor in
            cursor.appendVarint(field: 1, value: 0)
            cursor.appendVarint(field: 4, value: 0)
        }
        dialogReply.appendMessage(field: 3) { reply in
            reply.appendVarint(field: 2, value: 401)
            reply.appendMessage(field: 12) { $0.appendString(field: 1, value: "对话回复") }
        }
        dialogReply.appendMessage(field: 5) { pagination in pagination.appendString(field: 1, value: "") }
        let decodedDialog = try BiliReplyDialogListCodec.decodePage(dialogReply.data)
        XCTAssertEqual(decodedDialog.cursor?.isEnd, true)
        XCTAssertNil(decodedDialog.cursor?.effectiveNext)
    }
    func testCommentListFooterDisplayStateMutuallyExcludesFoldCardAndNoMore() {
        let foldCard = CommentFoldCard(bottomText: "查看更多评论", pageSize: 20, offset: "fold-1")
        XCTAssertEqual(
            CommentListFooterDisplayState.resolve(
                loadMoreState: .loading, hasMoreComments: false, foldCard: foldCard, isLoadingFoldedComments: false),
            .loadingMore)
        XCTAssertEqual(
            CommentListFooterDisplayState.resolve(
                loadMoreState: .loaded, hasMoreComments: true, foldCard: foldCard, isLoadingFoldedComments: false),
            .loadMore)
        XCTAssertEqual(
            CommentListFooterDisplayState.resolve(
                loadMoreState: .loaded, hasMoreComments: false, foldCard: foldCard, isLoadingFoldedComments: false),
            .expandFolded("查看更多评论"))
        XCTAssertEqual(
            CommentListFooterDisplayState.resolve(
                loadMoreState: .loaded, hasMoreComments: false, foldCard: foldCard, isLoadingFoldedComments: true),
            .loadingFolded)
        XCTAssertEqual(
            CommentListFooterDisplayState.resolve(
                loadMoreState: .loaded, hasMoreComments: false, foldCard: nil, isLoadingFoldedComments: false),
            .noMore)
    }

    @MainActor
    func testDecodeCommentsGrpcResponseUnframesAndDecodesOffMainActor() async throws {
        var main = BiliProtoWriter()
        main.appendMessage(field: 2) { reply in
            reply.appendVarint(field: 2, value: 4242)
            reply.appendMessage(field: 12) { $0.appendString(field: 1, value: "后台解码主列表评论") }
        }
        let framedMain = BiliListenerPlaylistCodec.frame(main.data)
        let mainResult: (page: CommentPage, wasMainThread: Bool) = try await BiliAPIClient.decodeCommentsGrpcResponse(
            framedMain
        ) { payload in
            (try BiliReplyMainListCodec.decodePage(payload), Thread.isMainThread)
        }
        XCTAssertFalse(mainResult.wasMainThread)
        XCTAssertEqual(mainResult.page.replies?.first?.rpid, 4242)
        XCTAssertEqual(mainResult.page.replies?.first?.content?.message, "后台解码主列表评论")

        var translate = BiliProtoWriter()
        translate.appendMessage(field: 1) { entry in
            entry.appendVarint(field: 1, value: 4242)
            entry.appendMessage(field: 2) { reply in
                reply.appendMessage(field: 17) { $0.appendString(field: 1, value: "Translated off main") }
            }
        }
        let framedTranslate = BiliListenerPlaylistCodec.frame(translate.data)
        let translateResult: (map: [Int: CommentContent], wasMainThread: Bool) =
            try await BiliAPIClient.decodeCommentsGrpcResponse(framedTranslate) { payload in
                (try BiliReplyTranslateCodec.decodeResponse(payload), Thread.isMainThread)
            }
        XCTAssertFalse(translateResult.wasMainThread)
        XCTAssertEqual(translateResult.map[4242]?.message, "Translated off main")
    }

    @MainActor
    func testDiskCacheAsyncLoadStoreAndClearOffMainActor() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("api-disk-async-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let cache = BiliAPIResponseDiskCache(directoryURL: directory, capacityBytes: 8 * 1024 * 1024)
        let start = Date(timeIntervalSince1970: 5_000)
        let payload = Data(#"{"code":0,"data":{"bvid":"BV1async"}}"#.utf8)

        cache.store(payload, for: "brief-key", policy: .brief, now: start)
        cache.store(payload, for: "detail-key", policy: .detail, now: start)

        // Serial ioQueue guarantees loadAsync observes the preceding store without waitForPendingWrites().
        let briefHit = await cache.loadAsync(for: "brief-key", allowingStale: true, now: start)
        XCTAssertNil(briefHit)

        let freshLoaded = await cache.loadAsync(
            for: "detail-key", allowingStale: false, now: start.addingTimeInterval(60))
        let freshHit = try XCTUnwrap(freshLoaded)
        XCTAssertEqual(freshHit.data, payload)
        XCTAssertTrue(freshHit.isFresh)

        let staleRejected = await cache.loadAsync(
            for: "detail-key", allowingStale: false, now: start.addingTimeInterval(400))
        XCTAssertNil(staleRejected)

        let staleLoaded = await cache.loadAsync(
            for: "detail-key", allowingStale: true, now: start.addingTimeInterval(400))
        let staleHit = try XCTUnwrap(staleLoaded)
        XCTAssertEqual(staleHit.data, payload)
        XCTAssertFalse(staleHit.isFresh)

        let expiredHit = await cache.loadAsync(
            for: "detail-key", allowingStale: true, now: start.addingTimeInterval(4_000))
        XCTAssertNil(expiredHit)
        XCTAssertEqual(cache.currentDiskUsage, 0)

        cache.store(payload, for: "clear-key", policy: .detail, now: start)
        let reloaded = await Task.detached(priority: .userInitiated) {
            await cache.loadAsync(for: "clear-key", allowingStale: false, now: start.addingTimeInterval(10))
        }.value
        XCTAssertEqual(reloaded?.data, payload)

        await cache.clear()
        XCTAssertEqual(cache.currentDiskUsage, 0)
        let afterClear = await cache.loadAsync(for: "clear-key", allowingStale: true, now: start)
        XCTAssertNil(afterClear)
    }

    @MainActor
    func testAccountMessagePayloadDecoderSinglePassAndOffMain() async throws {
        let systemJSON = Data(
            #"{"code":0,"data":[{"id":11,"cursor":9001,"title":"系统通知","content":"{\"content\":\"测试内容\"}","time_at":"2026-11-25 12:34:56"},{"id":10,"cursor":9000,"title":"旧通知","content":"普通文本","time_at":"2026-11-25 12:00:00"}]}"#
                .utf8)
        let systemResult: (decoded: AccountMessagePayloadDecoder.SystemPageDecodeResult, wasMainThread: Bool) =
            try await AccountMessagePayloadDecoder.decodeOffMain(systemJSON) { data in
                (try AccountMessagePayloadDecoder.systemPageWithNewestCursor(from: data, pageSize: 20), Thread.isMainThread)
            }
        XCTAssertFalse(systemResult.wasMainThread)
        XCTAssertEqual(systemResult.decoded.newestCursor, 9001)
        XCTAssertEqual(systemResult.decoded.page.items.count, 2)
        XCTAssertEqual(systemResult.decoded.page.items.first?.body, "测试内容")
        XCTAssertEqual(systemResult.decoded.page.nextCursor?.id, 9000)

        let sessionJSON = Data(
            #"{"code":0,"data":{"session_list":[{"talker_id":123,"unread_count":2,"top_ts":10,"is_dnd":1,"session_ts":1700000000,"last_msg":{"sender_uid":123,"msg_type":1,"msg_seqno":55,"timestamp":1700000000,"content":"{\"content\":\"你好\"}"}},{"talker_id":456,"unread_count":0,"account_info":{"name":"内置昵称","pic_url":"https://i0.hdslb.com/a.jpg"},"last_msg":{"sender_uid":999,"msg_type":1,"msg_seqno":66,"timestamp":1700000100,"content":"{\"content\":\"收到\"}"}}]}}"#
                .utf8)
        let preparedResult: (prepared: AccountMessagePayloadDecoder.PreparedPrivateMessageSessions, wasMainThread: Bool) =
            try await AccountMessagePayloadDecoder.decodeOffMain(sessionJSON) { data in
                (
                    try AccountMessagePayloadDecoder.preparePrivateMessageSessions(from: data, currentUserMID: 999),
                    Thread.isMainThread
                )
            }
        XCTAssertFalse(preparedResult.wasMainThread)
        XCTAssertEqual(preparedResult.prepared.talkerIDs, [123, 456])
        let hydrated = preparedResult.prepared.applyingActors([
            123: AccountMessageActor(mid: 123, name: "远端卡片", avatarURLString: "https://i0.hdslb.com/b.jpg"),
        ])
        XCTAssertEqual(hydrated.count, 2)
        XCTAssertEqual(hydrated[0].actor.name, "远端卡片")
        XCTAssertEqual(hydrated[0].preview, "你好")
        XCTAssertTrue(hydrated[0].isPinned)
        XCTAssertTrue(hydrated[0].isMuted)
        XCTAssertEqual(hydrated[1].actor.name, "内置昵称")
        XCTAssertEqual(hydrated[1].preview, "我：收到")
    }
}

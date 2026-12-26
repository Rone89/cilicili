import Combine
import os
import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class CommentPhaseThreeEnhancementTests: XCTestCase {
    // MARK: - 1. Protobuf 扩展字段解码（大表情、话题、投票、笔记、标签、翻译开关、等级）
    func testDecodeMainListPhaseThreeFieldsEmoteSizeTopicVoteRichNoteLabelsAndTranslationSwitch() throws {
        var main = BiliProtoWriter()
        main.appendMessage(field: 2) { reply in
            reply.appendVarint(field: 2, value: 5001)
            reply.appendVarint(field: 9, value: 42)
            reply.appendVarint(field: 10, value: 1_700_000_500)
            reply.appendMessage(field: 12) { content in
                content.appendString(field: 1, value: "看这里 #测试话题# {vote:555} [大表情]")
                // field 3 emotes: [大表情] size=2
                content.appendMessage(field: 3) { entry in
                    entry.appendString(field: 1, value: "[大表情]")
                    entry.appendMessage(field: 2) { emote in
                        emote.appendVarint(field: 1, value: 2)
                        emote.appendString(field: 2, value: "https://emo.example/big.png")
                        emote.appendString(field: 3, value: "https://www.bilibili.com/h5/mall/emote?id=9")
                        emote.appendString(field: 4, value: "大表情包")
                        emote.appendString(field: 8, value: "[大表情]")
                        emote.appendString(field: 9, value: "https://emo.example/big.webp")
                    }
                }
                // field 4 topics
                content.appendMessage(field: 4) { entry in
                    entry.appendString(field: 1, value: "测试话题")
                    entry.appendMessage(field: 2) { topic in
                        topic.appendString(field: 1, value: "https://www.bilibili.com/v/topic/detail?topic_id=88")
                        topic.appendVarint(field: 2, value: 88)
                    }
                }
                // field 6 vote
                content.appendMessage(field: 6) { vote in
                    vote.appendVarint(field: 1, value: 555)
                    vote.appendString(field: 2, value: "哪个更好看？")
                    vote.appendVarint(field: 3, value: 1234)
                }
                // field 8 richText: field 2 opus(1 opusId)
                content.appendMessage(field: 8) { richText in
                    richText.appendMessage(field: 2) { opus in opus.appendVarint(field: 1, value: 999_888) }
                }
            }
            reply.appendMessage(field: 13) { member in
                member.appendVarint(field: 1, value: 777)
                member.appendString(field: 2, value: "硬核观众")
                member.appendVarint(field: 5, value: 6)
                member.appendVarint(field: 32, value: 1)
            }
            reply.appendMessage(field: 14) { control in
                control.appendVarint(field: 27, value: 1)  // isNoteV2
                control.appendMessage(field: 19) { label in
                    label.appendString(field: 1, value: "精选")
                    label.appendString(field: 11, value: "https://www.bilibili.com/h5/featured")
                }
                control.appendMessage(field: 30) { option in
                    option.appendVarint(field: 1, value: 1)  // .red
                    option.appendString(field: 2, value: "支持红方")
                    option.appendVarint(field: 3, value: 0)
                    option.appendVarint(field: 4, value: 555)
                }
                control.appendVarint(field: 37, value: 2)  // SHOW_TRANSLATION
            }
        }
        let page = try BiliReplyMainListCodec.decodePage(main.data)
        let comment = try XCTUnwrap(page.replies?.first)
        XCTAssertEqual(comment.member?.levelInfo?.currentLevel, 6)
        XCTAssertTrue(comment.member?.isSeniorMember == true)
        XCTAssertTrue(comment.isNote)
        XCTAssertTrue(comment.canTranslate)
        XCTAssertEqual(comment.translationSwitch, .showTranslation)
        XCTAssertEqual(comment.cardLabels.map(\.textContent), ["精选"])
        XCTAssertEqual(comment.voteOption?.labelKind, .red)
        XCTAssertEqual(comment.voteOption?.desc, "支持红方")
        XCTAssertEqual(comment.voteOption?.voteID, 555)
        let emote = try XCTUnwrap(comment.content?.emotes["[大表情]"])
        XCTAssertEqual(emote.effectiveSizeScale, 2)
        XCTAssertEqual(emote.jumpTitle, "大表情包")
        XCTAssertEqual(emote.webpURL, "https://emo.example/big.webp")
        XCTAssertEqual(comment.content?.topics["测试话题"]?.id, 88)
        XCTAssertEqual(comment.content?.vote?.title, "哪个更好看？")
        XCTAssertEqual(comment.content?.vote?.count, 1234)
        XCTAssertEqual(comment.content?.richNote?.resolvedURL?.absoluteString, "https://www.bilibili.com/opus/999888")
    }
    // MARK: - 2. gRPC 评论翻译请求与响应编解码
    func testTranslateReplyCodecRoundTripRequestAndResponse() throws {
        let reqData = BiliReplyTranslateCodec.encodeRequest(type: 1, oid: 12345, rpids: [7001, 7002])
        var reqReader = BiliProtoReader(data: reqData)
        var parsedType = 0
        var parsedOID = 0
        var parsedRPIDs: [Int] = []
        while !reqReader.isAtEnd {
            let key = try reqReader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint): parsedType = Int(try reqReader.readVarint())
            case (2, .varint): parsedOID = Int(try reqReader.readVarint())
            case (3, .varint): parsedRPIDs.append(Int(try reqReader.readVarint()))
            default: try reqReader.skipField(wire: key.wire)
            }
        }
        XCTAssertEqual(parsedType, 1)
        XCTAssertEqual(parsedOID, 12345)
        XCTAssertEqual(parsedRPIDs, [7001, 7002])
        var resp = BiliProtoWriter()
        resp.appendMessage(field: 1) { entry in
            entry.appendVarint(field: 1, value: 7001)
            entry.appendMessage(field: 2) { reply in
                reply.appendMessage(field: 17) { translated in translated.appendString(field: 1, value: "这是翻译后的中文评论") }
            }
        }
        resp.appendMessage(field: 1) { entry in
            entry.appendVarint(field: 1, value: 7002)
            entry.appendMessage(field: 2) { reply in
                reply.appendMessage(field: 12) { fallback in fallback.appendString(field: 1, value: "回退原文") }
            }
        }
        let decoded = try BiliReplyTranslateCodec.decodeResponse(resp.data)
        XCTAssertEqual(decoded[7001]?.message, "这是翻译后的中文评论")
        XCTAssertEqual(decoded[7002]?.message, "回退原文")
    }
    func testCommentTranslationStoreSwitchesAndEmitsToggleNotification() async {
        let store = CommentTranslationStore.shared
        store.clear()
        defer { store.clear() }
        let original = Comment(
            rpid: 8801, content: CommentContent(message: "Hello world"), translationSwitch: .showTranslation)
        let translated = CommentContent(message: "你好，世界")
        var toggledIDs: [Int] = []
        let cancellable = store.translationToggledPublisher.sink { toggledIDs.append($0) }
        defer { cancellable.cancel() }
        XCTAssertEqual(store.displayedContent(for: original)?.message, "Hello world")
        store.setCachedTranslation(translated, for: 8801, show: true)
        XCTAssertTrue(store.isShowingTranslation(for: 8801))
        XCTAssertEqual(store.displayedContent(for: original)?.message, "你好，世界")
        let (api, defaults, suiteName) = makeIsolatedAPI()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        await store.toggleTranslation(
            for: original, target: CommentLikeTarget(oid: "100", type: 1, referer: ""), api: api)
        XCTAssertFalse(store.isShowingTranslation(for: 8801))
        XCTAssertEqual(store.displayedContent(for: original)?.message, "Hello world")
        await store.toggleTranslation(
            for: original, target: CommentLikeTarget(oid: "100", type: 1, referer: ""), api: api)
        XCTAssertTrue(store.isShowingTranslation(for: 8801))
        XCTAssertEqual(toggledIDs, [8801, 8801, 8801])
    }
    // MARK: - 3. 楼中楼线程化树状模型（深度、占位符、折叠、对话链）
    func testDeepReplyTreeExpandsAndCollapsesWithoutRecursion() {
        let replies = (2...10_001).map { id in
            Comment(rpid: id, rootID: 1, parentID: id - 1, content: CommentContent(message: "回复"))
        }
        let visible = CommentReplyTreeBuilder.buildVisibleNodes(replies: replies, rootID: 1)
        XCTAssertEqual(visible.count, 10_000)
        XCTAssertEqual(visible.last?.depth, 9_999)
        XCTAssertEqual(visible.last?.parentID, 10_000)
        let collapsed = CommentReplyTreeBuilder.buildVisibleNodes(
            replies: replies, rootID: 1, collapsedNodeIDs: [2, 3])
        XCTAssertEqual(collapsed.map(\.id), [2])
        XCTAssertEqual(collapsed.first?.collapsedChildCount, 9_999)
    }

    func testCollapsedBranchesStayHiddenDuringOrphanAndCycleRecovery() {
        let replies = [(2, 1), (3, 2), (4, 1), (5, 4), (6, 7), (7, 6)].map { id, parent in
            Comment(rpid: id, rootID: 1, parentID: parent, content: CommentContent(message: "回复"))
        }
        let visible = CommentReplyTreeBuilder.buildVisibleNodes(
            replies: replies, rootID: 1, collapsedNodeIDs: [2, 4, 6])
        XCTAssertEqual(visible.map(\.id), [2, 4, 6])
        XCTAssertEqual(visible.map(\.collapsedChildCount), [1, 1, 1])
    }

    func testCommentReplyTreeBuilderBuildsHierarchyPlaceholdersCollapseAndChain() {
        let root = Comment(rpid: 100, content: CommentContent(message: "主评论"))
        let c1 = Comment(rpid: 101, rootID: 100, parentID: 100, content: CommentContent(message: "直接回复"), ctime: 10)
        let c2 = Comment(rpid: 102, rootID: 100, parentID: 101, content: CommentContent(message: "楼中楼嵌套"), ctime: 20)
        let orphanChild = Comment(
            rpid: 103, rootID: 100, parentID: 99, member: CommentMember(mid: "22", uname: "后辈", avatar: nil),
            content: CommentContent(message: "回复 @原层主 : 补全占位"), ctime: 30)
        let blockedAuthorReply = Comment(
            rpid: 104, rootID: 100, parentID: 999, member: CommentMember(mid: "888", uname: "被屏蔽作者", avatar: nil),
            content: CommentContent(message: "被引用但缺失的发言"), ctime: 40)
        let expanded = CommentReplyTreeBuilder.buildVisibleNodes(
            replies: [c2, orphanChild, c1, blockedAuthorReply], rootID: 100, collapsedNodeIDs: [], blockedMIDs: [888])
        // 先占位父(99)->103，其次 101(depth 0)->102(depth 1)，以及 999->104
        let id99Index = expanded.firstIndex { $0.id == 99 }
        let id103Index = expanded.firstIndex { $0.id == 103 }
        XCTAssertNotNil(id99Index)
        XCTAssertNotNil(id103Index)
        XCTAssertEqual(expanded[id99Index!].placeholderReason, .deleted)
        XCTAssertEqual(expanded[id99Index!].comment.member?.uname, "原层主")
        XCTAssertEqual(expanded[id103Index!].depth, 1)
        let id101Index = expanded.firstIndex { $0.id == 101 }!
        let id102Index = expanded.firstIndex { $0.id == 102 }!
        XCTAssertEqual(expanded[id101Index].depth, 0)
        XCTAssertEqual(expanded[id102Index].depth, 1)
        XCTAssertEqual(expanded[id102Index].parentID, 101)
        let collapsed = CommentReplyTreeBuilder.buildVisibleNodes(
            replies: [c1, c2], rootID: 100, collapsedNodeIDs: [101])
        XCTAssertEqual(collapsed.map(\.id), [101])
        XCTAssertEqual(collapsed.first?.collapsedChildCount, 1)
        let chain = CommentReplyTreeBuilder.replyChain(endingAt: c2, in: [c1, c2], rootComment: root)
        XCTAssertEqual(chain.map(\.rpid), [100, 101, 102])
        XCTAssertEqual(CommentThreadedLayout.indentWidth(for: 0), 0)
        XCTAssertEqual(CommentThreadedLayout.indentWidth(for: 1), 12)
        XCTAssertEqual(CommentThreadedLayout.indentWidth(for: 2), 22)
        XCTAssertEqual(CommentThreadedLayout.indentWidth(for: 3), 32)
        XCTAssertEqual(CommentThreadedLayout.indentWidth(for: 6), 32)
    }
    func testCommentReplyTreeCoordinatorTogglesConfirmationAndStagnantLoadGuard() async {
        let coordinator = CommentReplyTreeCoordinator()
        let rootNode = CommentReplyTreeNode(
            id: 201, comment: Comment(rpid: 201, rootID: 100, parentID: 200, content: CommentContent(message: "子评")),
            depth: 1, parentID: 200, placeholderReason: nil, hasChildren: false, collapsedChildCount: 0)
        // 超过 4 页未加载时弹出确认提示，选择先看已加载也能立即切入树状模式
        coordinator.toggleTreeModeTapped(
            totalCount: 160, stateProvider: { (loadedCount: 20, hasMore: true, hasFoldCard: false, isFailed: false) },
            loadMore: {}, loadFolded: {})
        XCTAssertTrue(coordinator.showLoadAllConfirmation)
        XCTAssertFalse(coordinator.isTreeMode)
        coordinator.enableTreeWithLoadedReplies()
        XCTAssertFalse(coordinator.showLoadAllConfirmation)
        XCTAssertTrue(coordinator.isTreeMode)
        coordinator.focusParent(of: rootNode)
        XCTAssertEqual(coordinator.focusedNodeID, 200)
        XCTAssertEqual(coordinator.focusScrollRevision, 1)
        // 切回线序应立即生效
        coordinator.toggleTreeModeTapped(
            totalCount: 160, stateProvider: { (loadedCount: 20, hasMore: true, hasFoldCard: false, isFailed: false) },
            loadMore: {}, loadFolded: {})
        XCTAssertFalse(coordinator.isTreeMode)
        // 剩余页数 <= 4 时立即启用树状模式且遇到停滞页不会死循环
        var loadCalls = 0
        coordinator.toggleTreeModeTapped(
            totalCount: 40, stateProvider: { (loadedCount: 20, hasMore: true, hasFoldCard: false, isFailed: false) },
            loadMore: { loadCalls += 1 }, loadFolded: {})
        XCTAssertTrue(coordinator.isTreeMode)
        for _ in 0..<40 where coordinator.isLoadingAllForTree { try? await Task.sleep(for: .milliseconds(50)) }
        XCTAssertLessThanOrEqual(loadCalls, 3)
        XCTAssertFalse(coordinator.isLoadingAllForTree)
    }
    // MARK: - 4. 大表情独立尺寸、预览属性与话题/投票正文链接
    func testRichInlineRenderingForBigEmoteTopicVoteAndNoteLink() throws {
        let smallEmote = CommentEmote(text: "[小]", url: "https://emo.example/s.png", size: 1)
        let bigEmote = CommentEmote(
            text: "[大]", url: "https://emo.example/b.png", gifURL: "https://emo.example/b.gif", size: 2,
            jumpURL: "https://www.bilibili.com/h5/mall/emote?id=1", jumpTitle: "套装")
        let font = UIFont.systemFont(ofSize: 15)
        let smallRender = BiliEmoteRenderInput(
            content: CommentContent(message: "普通 [小]", emotes: ["[小]": smallEmote]), inlineEmotes: [:], baseFont: font,
            textColor: .label, accentColor: .systemPink, leadingName: nil, leadingNameColor: .label,
            leadingNameFont: nil, emoteSize: 21, lineLimit: nil, lineSpacing: 3
        ).render()
        let bigRender = BiliEmoteRenderInput(
            content: CommentContent(
                message: "#热门话题# {vote:555} [大]", emotes: ["[大]": bigEmote],
                topics: ["热门话题": CommentTopic(title: "热门话题", link: "https://www.bilibili.com/topic/1", id: 1)],
                vote: CommentVoteRef(id: 555, title: "投一票", count: 10)), inlineEmotes: [:], baseFont: font,
            textColor: .label, accentColor: .systemPink, leadingName: nil, leadingNameColor: .label,
            leadingNameFont: nil, emoteSize: 21, lineLimit: nil, lineSpacing: 3
        ).render()
        let smallStyle =
            smallRender.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        let bigStyle =
            bigRender.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertGreaterThan(smallStyle?.maximumLineHeight ?? 0, 0)
        XCTAssertEqual(bigStyle?.maximumLineHeight, 0)
        var smallAttachmentHeight: CGFloat = 0
        smallRender.attributedString.enumerateAttribute(
            .attachment, in: NSRange(location: 0, length: smallRender.attributedString.length)
        ) { value, _, _ in
            if let attachment = value as? NSTextAttachment {
                smallAttachmentHeight = max(smallAttachmentHeight, attachment.bounds.height)
            }
        }
        var bigAttachmentHeight: CGFloat = 0
        var previewItem: BiliEmotePreviewItem?
        bigRender.attributedString.enumerateAttribute(
            .attachment, in: NSRange(location: 0, length: bigRender.attributedString.length)
        ) { value, _, _ in
            if let attachment = value as? NSTextAttachment {
                bigAttachmentHeight = max(bigAttachmentHeight, attachment.bounds.height)
            }
        }
        bigRender.attributedString.enumerateAttribute(
            .biliEmotePreview, in: NSRange(location: 0, length: bigRender.attributedString.length)
        ) { value, _, _ in if let item = value as? BiliEmotePreviewItem { previewItem = item } }
        XCTAssertGreaterThan(bigAttachmentHeight, smallAttachmentHeight)
        XCTAssertEqual(previewItem?.token, "[大]")
        XCTAssertEqual(previewItem?.sizeScale, 2)
        XCTAssertEqual(previewItem?.animatedURL?.absoluteString, "https://emo.example/b.gif")
        XCTAssertFalse(bigRender.attributedString.string.hasPrefix("[笔记]"))
        var linkURLs: [String] = []
        bigRender.attributedString.enumerateAttribute(
            .biliMentionURL, in: NSRange(location: 0, length: bigRender.attributedString.length)
        ) { value, _, _ in if let url = value as? URL { linkURLs.append(url.absoluteString) } }
        XCTAssertTrue(linkURLs.contains("https://www.bilibili.com/topic/1"))
        XCTAssertTrue(linkURLs.contains("https://t.bilibili.com/vote/h5/index/#/result?vote_id=555"))
    }
    // MARK: - 5. 列表离屏测高批处理窗口化
    func testHeightSeedPlannerPrioritizesViewportWindowAndDefersRemainingItems() {
        let items = Array(0..<120)
        let initial = VideoDetailCommentHeightSeedPlanner.partition(
            items: items, alreadySeeded: [], visibleIndices: nil)
        XCTAssertEqual(initial.immediate, Array(0..<24))
        XCTAssertEqual(initial.deferred.count, 96)
        let scrolled = VideoDetailCommentHeightSeedPlanner.partition(
            items: items, alreadySeeded: [], visibleIndices: 40...45)
        XCTAssertEqual(scrolled.immediate.count, 24)
        XCTAssertTrue(Set(40...45).isSubset(of: Set(scrolled.immediate)))
        XCTAssertEqual(scrolled.deferred.count, 96)
    }
    // MARK: - 6. 点击预览子回复弹窗并锚定跳转
    func testFocusedReplyPreservesPreviewReplyAndDetailRouteWhenOmittedFromFirstPage() async throws {
        let previewReply = Comment(rpid: 999, rootID: 100, parentID: 100, content: CommentContent(message: "热评预览回复"))
        let root = Comment(rpid: 100, content: CommentContent(message: "主评论"), replies: [previewReply], replyCount: 25)
        let presentation = VideoDetailCommentThreadSheetPresentation(
            rootComment: root, secondaryID: previewReply.id, opensDialogDirectly: false)
        XCTAssertEqual(presentation.secondaryID, 999)
        XCTAssertFalse(presentation.opensDialogDirectly)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CommentPhaseThreeFocusReplyURLProtocol.self]
        let suiteName = "CommentPhaseThreeFocusTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let api = BiliAPIClient(
            session: URLSession(configuration: config),
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: suiteName)),
            libraryStore: LibraryStore(userDefaults: defaults), homeRecommendDiagnosticsStore: .shared)
        let store = DynamicCommentReplyStore(commentOID: "12345", commentType: 1, api: api, blocksGoodsComments: false)
        await store.loadReplies(for: root, focusReplyID: previewReply.id)
        let loadedIDs = store.replies(for: root).map(\.id)
        XCTAssertTrue(loadedIDs.contains(201))
        XCTAssertTrue(loadedIDs.contains(999))
    }
    func testUpLikedCardLabelDeduplicationAndCommentPaletteDynamicColors() throws {
        let upLikedWithLabel = Comment(rpid: 1, isUpLiked: true, cardLabels: [CommentCardLabel(textContent: "UP主觉得很赞")])
        let upLikedWithSpacedLabel = Comment(
            rpid: 2, isUpLiked: true, cardLabels: [CommentCardLabel(textContent: "  UP主觉得很赞  ")])
        let upLikedWithoutLabel = Comment(rpid: 3, isUpLiked: true, cardLabels: [CommentCardLabel(textContent: "热门评论")])
        let plainComment = Comment(rpid: 4, isUpLiked: false)
        XCTAssertTrue(upLikedWithLabel.hasUpLikedCardLabel)
        XCTAssertTrue(upLikedWithSpacedLabel.hasUpLikedCardLabel)
        XCTAssertFalse(upLikedWithoutLabel.hasUpLikedCardLabel)
        XCTAssertFalse(plainComment.hasUpLikedCardLabel)
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        func srgbComponents(_ color: UIColor, traits: UITraitCollection) throws -> (r: Int, g: Int, b: Int, a: Double) {
            var r: CGFloat = 0
            var g: CGFloat = 0
            var b: CGFloat = 0
            var a: CGFloat = 0
            XCTAssertTrue(color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a))
            return (Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()), Double(a))
        }
        let bodyLight = try srgbComponents(CommentPalette.bodyTextUI, traits: lightTraits)
        let bodyDark = try srgbComponents(CommentPalette.bodyTextUI, traits: darkTraits)
        XCTAssertEqual(bodyLight.r, 20)
        XCTAssertEqual(bodyLight.g, 20)
        XCTAssertEqual(bodyLight.b, 22)
        XCTAssertEqual(bodyLight.a, 1.0, accuracy: 0.01)
        XCTAssertEqual(bodyDark.r, 242)
        XCTAssertEqual(bodyDark.g, 242)
        XCTAssertEqual(bodyDark.b, 247)
        XCTAssertEqual(bodyDark.a, 1.0, accuracy: 0.01)
        let authorLight = try srgbComponents(CommentPalette.authorNameUI, traits: lightTraits)
        let authorDark = try srgbComponents(CommentPalette.authorNameUI, traits: darkTraits)
        XCTAssertEqual(authorLight.r, 60)
        XCTAssertEqual(authorLight.a, 0.88, accuracy: 0.01)
        XCTAssertEqual(authorDark.r, 235)
        XCTAssertEqual(authorDark.a, 0.86, accuracy: 0.01)
        let previewLight = try srgbComponents(CommentPalette.previewAuthorNameUI, traits: lightTraits)
        let previewDark = try srgbComponents(CommentPalette.previewAuthorNameUI, traits: darkTraits)
        XCTAssertEqual(previewLight.r, 60)
        XCTAssertEqual(previewLight.a, 0.78, accuracy: 0.01)
        XCTAssertEqual(previewDark.r, 235)
        XCTAssertEqual(previewDark.a, 0.74, accuracy: 0.01)
        let replyLight = try srgbComponents(CommentPalette.replyActionUI, traits: lightTraits)
        let replyDark = try srgbComponents(CommentPalette.replyActionUI, traits: darkTraits)
        XCTAssertEqual(replyLight.r, 60)
        XCTAssertEqual(replyLight.a, 0.82, accuracy: 0.01)
        XCTAssertEqual(replyDark.r, 235)
        XCTAssertEqual(replyDark.a, 0.80, accuracy: 0.01)
        let metaLight = try srgbComponents(CommentPalette.secondaryMetaUI, traits: lightTraits)
        let metaDark = try srgbComponents(CommentPalette.secondaryMetaUI, traits: darkTraits)
        XCTAssertEqual(metaLight.r, 60)
        XCTAssertEqual(metaLight.a, 0.78, accuracy: 0.01)
        XCTAssertEqual(metaDark.r, 235)
        XCTAssertEqual(metaDark.a, 0.74, accuracy: 0.01)
        let tertiaryLight = try srgbComponents(CommentPalette.tertiaryMetaUI, traits: lightTraits)
        let tertiaryDark = try srgbComponents(CommentPalette.tertiaryMetaUI, traits: darkTraits)
        XCTAssertEqual(tertiaryLight.r, 60)
        XCTAssertEqual(tertiaryLight.a, 0.74, accuracy: 0.01)
        XCTAssertEqual(tertiaryDark.r, 235)
        XCTAssertEqual(tertiaryDark.a, 0.66, accuracy: 0.01)
        XCTAssertNotEqual(CommentPalette.replyActionUI.rgbaCacheKey, CommentPalette.authorNameUI.rgbaCacheKey)
        XCTAssertNotEqual(CommentPalette.bodyTextUI.rgbaCacheKey, CommentPalette.previewAuthorNameUI.rgbaCacheKey)
        XCTAssertNotEqual(CommentPalette.secondaryMetaUI.rgbaCacheKey, CommentPalette.tertiaryMetaUI.rgbaCacheKey)
        XCTAssertEqual(
            CommentReplyPreviewContainer<EmptyView>.replyCountTitle(replyCount: 11, isUpReplied: false), "共 11 条回复")
        XCTAssertEqual(
            CommentReplyPreviewContainer<EmptyView>.replyCountTitle(replyCount: 11, isUpReplied: true),
            "UP主等人 · 共 11 条回复")
        XCTAssertEqual(
            CommentReplyPreviewContainer<EmptyView>.replyCountTitle(replyCount: 1, isUpReplied: true), "UP主 · 共 1 条回复")
    }
    // MARK: - Helper
    private func makeIsolatedAPI() -> (BiliAPIClient, UserDefaults, String) {
        let suiteName = "CommentPhaseThreeEnhancementTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let keychain = KeychainStore.inMemory(service: suiteName)
        let sessionStore = SessionStore(keychain: keychain)
        let libraryStore = LibraryStore(userDefaults: defaults)
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        return (api, defaults, suiteName)
    }
    func testDirectDialogEligibilityAndSheetPresentations() {
        let root = Comment(rpid: 100, content: CommentContent(message: "根评论"))
        let dialogReply = Comment(
            rpid: 101, rootID: 100, parentID: 100, dialogID: 101, content: CommentContent(message: "带 dialogID 的回复"))
        let nestedParentReply = Comment(
            rpid: 102, rootID: 100, parentID: 101, content: CommentContent(message: "嵌套 parentID 回复"))
        let mentionReply = Comment(
            rpid: 103, rootID: 100, parentID: 100, content: CommentContent(message: "回复 @路人甲 : 确实"))
        let plainDirectReply = Comment(
            rpid: 104, rootID: 100, parentID: 100, content: CommentContent(message: "普通直接回复根评论"))
        XCTAssertEqual(
            VideoDetailCommentReplyDialogEligibility.initialDialogReply(for: dialogReply, rootComment: root),
            dialogReply)
        XCTAssertEqual(
            VideoDetailCommentReplyDialogEligibility.initialDialogReply(for: nestedParentReply, rootComment: root),
            nestedParentReply)
        XCTAssertEqual(
            VideoDetailCommentReplyDialogEligibility.initialDialogReply(for: mentionReply, rootComment: root),
            mentionReply)
        XCTAssertNil(
            VideoDetailCommentReplyDialogEligibility.initialDialogReply(for: plainDirectReply, rootComment: root))
        XCTAssertNil(VideoDetailCommentReplyDialogEligibility.initialDialogReply(for: root, rootComment: root))
        XCTAssertNil(VideoDetailCommentReplyDialogEligibility.initialDialogReply(for: nil, rootComment: root))
        let videoPresentation = VideoDetailCommentThreadSheetPresentation(
            rootComment: root, secondaryID: dialogReply.id, targetReply: dialogReply, opensDialogDirectly: true)
        XCTAssertEqual(videoPresentation.secondaryID, dialogReply.id)
        XCTAssertEqual(videoPresentation.targetReply, dialogReply)
        XCTAssertTrue(videoPresentation.opensDialogDirectly)
        let dynamicDirect = DynamicCommentRepliesSheetPresentation(
            rootComment: root, initialReplyID: dialogReply.id,
            initialDialogReply: VideoDetailCommentReplyDialogEligibility.initialDialogReply(
                for: dialogReply, rootComment: root))
        XCTAssertEqual(dynamicDirect.initialReplyID, dialogReply.id)
        XCTAssertEqual(dynamicDirect.initialDialogReply, dialogReply)
        let dynamicFallback = DynamicCommentRepliesSheetPresentation(
            rootComment: root, initialReplyID: plainDirectReply.id,
            initialDialogReply: VideoDetailCommentReplyDialogEligibility.initialDialogReply(
                for: plainDirectReply, rootComment: root))
        XCTAssertEqual(dynamicFallback.initialReplyID, plainDirectReply.id)
        XCTAssertNil(dynamicFallback.initialDialogReply)
    }
    @MainActor func testCommentInlineReplyExpandPolicyAndLibraryStorePersistence() {
        let replies = [
            Comment(rpid: 1, rootID: 100, parentID: 100, content: CommentContent(message: "第一条")),
            Comment(rpid: 2, rootID: 100, parentID: 100, content: CommentContent(message: "第二条")),
            Comment(rpid: 3, rootID: 100, parentID: 100, content: CommentContent(message: "第三条")),
        ]
        // threshold = 1 -> 展示前 1 条回复；共 3 条时保留「共 3 条回复」
        let onePreview = CommentInlineReplyExpandPolicy.resolve(
            embeddedReplies: replies, visibleReplyCount: 3, threshold: 1)
        XCTAssertEqual(onePreview.visibleReplies.map(\.id), [1])
        XCTAssertFalse(onePreview.isFullyExpandedInline)
        XCTAssertTrue(onePreview.showsReplyCountAction)
        // 旧值 threshold = 0 -> 归一化为默认 2 条
        XCTAssertEqual(CommentInlineReplyExpandPolicy.normalizedThreshold(0), 2)
        // threshold = 2, count = 2, embedded = 2 -> 直接展示全部且隐藏「共 xx 条回复」
        let expandedTwo = CommentInlineReplyExpandPolicy.resolve(
            embeddedReplies: Array(replies.prefix(2)), visibleReplyCount: 2, threshold: 2)
        XCTAssertEqual(expandedTwo.visibleReplies.map(\.id), [1, 2])
        XCTAssertTrue(expandedTwo.isFullyExpandedInline)
        XCTAssertFalse(expandedTwo.showsReplyCountAction)
        // threshold = 3, count = 3, embedded = 3 -> 直接展示 3 条且隐藏「共 xx 条回复」
        let expandedThree = CommentInlineReplyExpandPolicy.resolve(
            embeddedReplies: replies, visibleReplyCount: 3, threshold: 3)
        XCTAssertEqual(expandedThree.visibleReplies.map(\.id), [1, 2, 3])
        XCTAssertTrue(expandedThree.isFullyExpandedInline)
        XCTAssertFalse(expandedThree.showsReplyCountAction)
        // threshold = 3, count = 3, 但服务端只附带了 2 条 -> 安全回退，不隐藏入口
        let incompleteEmbedded = CommentInlineReplyExpandPolicy.resolve(
            embeddedReplies: Array(replies.prefix(2)), visibleReplyCount: 3, threshold: 3)
        XCTAssertEqual(incompleteEmbedded.visibleReplies.map(\.id), [1, 2])
        XCTAssertFalse(incompleteEmbedded.isFullyExpandedInline)
        XCTAssertTrue(incompleteEmbedded.showsReplyCountAction)
        // threshold = 2, count = 5, embedded = 3 -> 展示前 2 条预览 + 入口
        let aboveThreshold = CommentInlineReplyExpandPolicy.resolve(
            embeddedReplies: replies, visibleReplyCount: 5, threshold: 2)
        XCTAssertEqual(aboveThreshold.visibleReplies.map(\.id), [1, 2])
        XCTAssertFalse(aboveThreshold.isFullyExpandedInline)
        XCTAssertTrue(aboveThreshold.showsReplyCountAction)
        // threshold = 3, count = 5, embedded = 3 -> 展示前 3 条预览 + 入口
        let threeOfFive = CommentInlineReplyExpandPolicy.resolve(
            embeddedReplies: replies, visibleReplyCount: 5, threshold: 3)
        XCTAssertEqual(threeOfFive.visibleReplies.map(\.id), [1, 2, 3])
        XCTAssertFalse(threeOfFive.isFullyExpandedInline)
        XCTAssertTrue(threeOfFive.showsReplyCountAction)
        // threshold = 2, count = 1, embedded = 0 -> 保留「共 1 条回复」入口
        let emptyEmbedded = CommentInlineReplyExpandPolicy.resolve(
            embeddedReplies: [], visibleReplyCount: 1, threshold: 2)
        XCTAssertTrue(emptyEmbedded.visibleReplies.isEmpty)
        XCTAssertFalse(emptyEmbedded.isFullyExpandedInline)
        XCTAssertTrue(emptyEmbedded.showsReplyCountAction)
        // LibraryStore 持久化与非法值归一化
        let suite = "comment-inline-reply-expand.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.commentInlineReplyExpandThreshold, 2)
        for value in [1, 2, 3] {
            store.setCommentInlineReplyExpandThreshold(value)
            XCTAssertEqual(LibraryStore(userDefaults: defaults).commentInlineReplyExpandThreshold, value)
        }
        store.setCommentInlineReplyExpandThreshold(0)
        XCTAssertEqual(store.commentInlineReplyExpandThreshold, 2)
        store.setCommentInlineReplyExpandThreshold(99)
        XCTAssertEqual(store.commentInlineReplyExpandThreshold, 2)
    }
    func testCommentReplySheetDefaultViewModeDefaultsToTreeAndPersists() {
        let suite = "comment-reply-sheet-default-mode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(LibraryStore.defaultCommentReplySheetViewMode, .tree)
        XCTAssertEqual(store.defaultCommentReplySheetViewMode, .tree)
        let treeCoordinator = CommentReplyTreeCoordinator(initialMode: store.defaultCommentReplySheetViewMode)
        XCTAssertTrue(treeCoordinator.isTreeMode)
        store.setDefaultCommentReplySheetViewMode(.linear)
        XCTAssertEqual(store.defaultCommentReplySheetViewMode, .linear)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).defaultCommentReplySheetViewMode, .linear)
        let linearCoordinator = CommentReplyTreeCoordinator(
            initialMode: LibraryStore(userDefaults: defaults).defaultCommentReplySheetViewMode)
        XCTAssertFalse(linearCoordinator.isTreeMode)
        store.setDefaultCommentReplySheetViewMode(.tree)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).defaultCommentReplySheetViewMode, .tree)
        XCTAssertTrue(MineSearchCatalog.search("评论弹窗默认查看方式").contains(where: { $0.route == .detailAndCommentSettings }))
    }
    func testCommentReplyPreviewHydrationPolicyAndHydrator() async throws {
        XCTAssertTrue(
            CommentInlineReplyExpandPolicy.needsPreviewHydration(
                embeddedReplyCount: 0, visibleReplyCount: 3, threshold: 3))
        XCTAssertTrue(
            CommentInlineReplyExpandPolicy.needsPreviewHydration(
                embeddedReplyCount: 1, visibleReplyCount: 3, threshold: 3))
        XCTAssertFalse(
            CommentInlineReplyExpandPolicy.needsPreviewHydration(
                embeddedReplyCount: 3, visibleReplyCount: 5, threshold: 3))
        XCTAssertFalse(
            CommentInlineReplyExpandPolicy.needsPreviewHydration(
                embeddedReplyCount: 1, visibleReplyCount: 1, threshold: 3))
        XCTAssertFalse(
            CommentInlineReplyExpandPolicy.needsPreviewHydration(
                embeddedReplyCount: 0, visibleReplyCount: 0, threshold: 3))
        let hydrator = CommentReplyPreviewHydrator(
            maxConcurrent: 2, maxQueuedCount: 2, minRequestInterval: .zero)
        let finished = expectation(description: "Active and retained previews finish")
        finished.expectedFulfillmentCount = 4
        var executedIDs: [Int] = []
        for id in [1, 1, 2, 3, 4, 5] {
            hydrator.enqueue(rootID: id) {
                executedIDs.append(id)
                finished.fulfill()
            }
        }
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(executedIDs.sorted(), [1, 2, 4, 5])
        hydrator.reset()
        let retried = expectation(description: "Reset allows the same root again")
        hydrator.enqueue(rootID: 1) { retried.fulfill() }
        await fulfillment(of: [retried], timeout: 2)
    }

    func testReplyPreviewRoutesAndDeduplication() async throws {
        final class ReplyPreviewHydrateURLProtocol: URLProtocol {
            static let trace = OSAllocatedUnfairLock(initialState: (routes: [String](), cancel: false))
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                guard let url = request.url else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                    return
                }
                let route = (request.httpMethod ?? "") + " " + url.path
                let cancel = Self.trace.withLock {
                    $0.routes.append(route)
                    return $0.cancel
                }
                if url.path == BiliReplyDetailListCodec.endpointPath {
                    client?.urlProtocol(self, didFailWithError: URLError(cancel ? .cancelled : .badServerResponse))
                    return
                }
                guard url.path == "/x/v2/reply/reply" else {
                    client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
                    return
                }
                let payload = """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "page": {"num": 1, "size": 20, "count": 3},
                        "replies": [
                          {"rpid": 201, "oid": 12345, "type": 1, "mid": 81, "root": 1001, "parent": 1001, "rcount": 0, "like": 1, "ctime": 1700000001, "member": {"mid": "81", "uname": "A"}, "content": {"message": "第一条"}},
                          {"rpid": 202, "oid": 12345, "type": 1, "mid": 82, "root": 1001, "parent": 1001, "rcount": 0, "like": 2, "ctime": 1700000002, "member": {"mid": "82", "uname": "B"}, "content": {"message": "第二条"}},
                          {"rpid": 203, "oid": 12345, "type": 1, "mid": 83, "root": 1001, "parent": 1001, "rcount": 0, "like": 3, "ctime": 1700000003, "member": {"mid": "83", "uname": "C"}, "content": {"message": "第三条"}}
                        ]
                      }
                    }
                    """
                let response = HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(payload.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let trace = ReplyPreviewHydrateURLProtocol.trace
        trace.withLock { $0 = ([], false) }
        let grpc = "POST " + BiliReplyDetailListCodec.endpointPath
        let http = "GET /x/v2/reply/reply"
        let suite = "reply-preview-hydrate.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        libraryStore.setCommentInlineReplyExpandThreshold(3)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReplyPreviewHydrateURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        libraryStore.setGuestModeEnabled(true)
        let sessionStore = SessionStore(keychain: .inMemory(service: suite))
        let api = BiliAPIClient(
            session: session, sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        let video = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"bvid":"BVHydrateTest","aid":12345,"title":"Hydrate"}"#.utf8))
        let rootComment = try JSONDecoder.bili.decode(
            Comment.self,
            from: Data(
                """
                {
                  "rpid": 1001,
                  "oid": 12345,
                  "type": 1,
                  "mid": 77,
                  "root": 0,
                  "parent": 0,
                  "rcount": 3,
                  "like": 10,
                  "ctime": 1700000000,
                  "member": {"mid": "77", "uname": "主评论"},
                  "content": {"message": "这是一条主评论"},
                  "replies": []
                }
                """.utf8))
        let viewModel = VideoDetailViewModel(
            seedVideo: video, api: api, libraryStore: libraryStore, sessionStore: sessionStore,
            sponsorBlockService: AppDependencies().sponsorBlockService)
        viewModel.comments = [rootComment]
        let ready = expectation(description: "Preview published")
        let observer = viewModel.commentsRenderStore.$snapshot
            .filter { $0.comments.first?.replies?.count == 3 }
            .prefix(1).sink { _ in ready.fulfill() }
        defer { observer.cancel() }
        viewModel.hydrateReplyPreviewsIfNeeded(for: rootComment)
        viewModel.hydrateReplyPreviewsIfNeeded(for: rootComment)
        await fulfillment(of: [ready], timeout: 3)
        XCTAssertEqual(viewModel.comments.first?.replies?.map(\.id), [201, 202, 203])
        XCTAssertEqual(viewModel.replyThreads[rootComment.id]?.map(\.id), [201, 202, 203])
        XCTAssertEqual(trace.withLock { $0.routes }, [grpc, http])
        viewModel.hydrateReplyPreviewsIfNeeded(for: try XCTUnwrap(viewModel.comments.first))
        XCTAssertEqual(trace.withLock { $0.routes }, [grpc, http])

        trace.withLock { $0.routes = [] }
        let direct = try await api.fetchCommentReplies(aid: 12345, root: 1001, cookieHeader: "")
        XCTAssertEqual(direct.replies?.map(\.id), [201, 202, 203])
        XCTAssertEqual(trace.withLock { $0.routes }, [http])

        trace.withLock { $0 = ([], true) }
        do {
            _ = try await api.fetchCommentReplies(aid: 12345, root: 1001)
            XCTFail("Cancellation must not fall back to HTTP")
        } catch is CancellationError {}
        XCTAssertEqual(trace.withLock { $0.routes }, [grpc])
    }
    func testIncrementalCommentSnapshotAppendAndReplaceMatchFullBuild() {
        let c1 = Comment(rpid: 1, content: CommentContent(message: "第一条"))
        let c2 = Comment(rpid: 2, content: CommentContent(message: "第二条"))
        let c3 = Comment(rpid: 3, content: CommentContent(message: "第三条"))
        let updatedC2 = c2.withReplies([
            Comment(rpid: 20, rootID: 2, parentID: 2, content: CommentContent(message: "回复"))
        ])
        var incremental = VideoDetailCommentsRenderSnapshot(comments: [c1])
        incremental.appendComments([c2, c3])
        incremental.replaceComment(at: 1, with: updatedC2)
        let full = VideoDetailCommentsRenderSnapshot(comments: [c1, updatedC2, c3])
        XCTAssertEqual(incremental.commentItems, full.commentItems)
        XCTAssertEqual(incremental.commentsSignature, full.commentsSignature)
    }
    func testCommentTranslationStoreEmitsPerRPIDEntryChanged() {
        let store = CommentTranslationStore.shared
        var changedIDs: [Int] = []
        let cancellable = store.entryChangedPublisher.sink { changedIDs.append($0) }
        defer { cancellable.cancel() }
        store.setCachedTranslation(CommentContent(message: "Translated"), for: 987_654)
        XCTAssertTrue(changedIDs.contains(987_654))
    }
    func testSinglePassDownsampledImageWithSourcePixelSize() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: format)
        let image = renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }
        let data = try XCTUnwrap(image.pngData())
        let decoded = try XCTUnwrap(
            UIImage.downsampledImageWithSourcePixelSize(data: data, scale: 1, targetPixelSize: 160))
        XCTAssertEqual(decoded.sourcePixelSize, CGSize(width: 400, height: 300))
        XCTAssertTrue(decoded.didDecodeImmediately)
        XCTAssertLessThanOrEqual(max(decoded.image.size.width, decoded.image.size.height), 160)
    }
    @MainActor func testReloadPromptRowPreservesFullHeightAndNeverOverlapsHeaderAcrossCellReuse() async throws {
        let suiteName = "CommentPhaseThreeReloadPromptTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let store = VideoDetailCommentsRenderStore()
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [], state: .loaded, selectedSort: .hot, didCompleteInitialLoad: false))
        let actions = VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: {}, selectCommentSort: { _ in }, retryComments: {}, loadMoreComments: {},
            showReplies: { _ in }, replyToComment: nil, openCommentComposer: {}, showAllComments: nil)
        let context = VideoDetailCommentsPageContext(
            tab: .comments, topInset: 0, bottomInset: 96, minimumPlayerHeight: 56, standardHorizontalInset: 20,
            isActive: true, tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false,
            scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil)
        let hostView = VideoDetailCommentsTableViewHost(
            store: store, actions: actions, style: .plain, horizontalPadding: 20, ownerMID: nil,
            diagnosticsMetricsID: "BV1reloadPrompt",
            cellEnvironment: VideoDetailCommentsCellEnvironment(
                dependencies: dependencies, libraryStore: libraryStore, appTintColor: .pink,
                commentBodyCollapseLineLimit: 6, commentInlineReplyExpandThreshold: 3, commentLikeTarget: nil,
                commentTimestampJumpContext: nil, commentModerationContext: nil, commentActionCoordinator: nil,
                openAppURL: nil), context: context)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 440, height: 80))
        let hostController = UIHostingController(rootView: hostView)
        window.rootViewController = hostController
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func settleLayout() async {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            await Task.yield()
            try? await Task.sleep(nanoseconds: 30_000_000)
            window.layoutIfNeeded()
        }
        await settleLayout()
        window.frame = CGRect(x: 0, y: 0, width: 440, height: 648)
        await settleLayout()
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [Comment(rpid: 1, content: CommentContent(message: "热评一条"))], state: .loaded,
                selectedSort: .hot, didCompleteInitialLoad: true))
        await settleLayout()
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [], state: .loaded, selectedSort: .time, didCompleteInitialLoad: true,
                hasMoreComments: true))
        XCTAssertTrue(store.shouldShowCommentReloadPrompt)
        await settleLayout()
        func findTableView(in root: UIView) -> UITableView? {
            if let table = root as? UITableView { return table }
            for child in root.subviews { if let found = findTableView(in: child) { return found } }
            return nil
        }
        let tableView = try XCTUnwrap(findTableView(in: hostController.view))
        tableView.layoutIfNeeded()
        XCTAssertEqual(tableView.numberOfRows(inSection: 0), 2)
        let headerRect = tableView.rectForRow(at: IndexPath(row: 0, section: 0))
        let reloadRect = tableView.rectForRow(at: IndexPath(row: 1, section: 0))
        let expectedMinHeight = max(tableView.bounds.height - 96 - 120, 240)
        XCTAssertGreaterThanOrEqual(headerRect.height, 60)
        XCTAssertGreaterThanOrEqual(reloadRect.minY, headerRect.maxY - 0.5)
        XCTAssertGreaterThanOrEqual(reloadRect.height, expectedMinHeight - 0.5)
        let headerCell: UITableViewCell = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 0, section: 0)))
        let reloadCell: UITableViewCell = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 1, section: 0)))
        XCTAssertTrue(headerCell.clipsToBounds)
        XCTAssertTrue(reloadCell.clipsToBounds)
        XCTAssertTrue(reloadCell.contentView.clipsToBounds)
        XCTAssertNotEqual(headerCell.reuseIdentifier, reloadCell.reuseIdentifier)
    }
    @MainActor func testCommentsTableViewHostOffsetsOnlyLikeButtonWhenTrailingPaddingIs78AndPreservesFullBodyWidth()
        async throws
    {
        let suiteName = "CommentPhaseThreeTrailingPaddingTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let store = VideoDetailCommentsRenderStore()
        let longMessage =
            "这是一条用于验证折叠屏外屏开启右侧竖栏时仅点赞按钮向左避让而评论正文保持标准全宽的长评论测试文案，正文行宽与换行高度应与横向底栏完全一致。"
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [
                    Comment(
                        rpid: 101, member: CommentMember(mid: "1", uname: "甲", avatar: nil),
                        content: CommentContent(message: longMessage), like: 88)
                ], state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true))
        let actions = VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: {}, selectCommentSort: { _ in }, retryComments: {}, loadMoreComments: {},
            showReplies: { _ in }, replyToComment: nil, openCommentComposer: {}, showAllComments: nil)
        let likeTarget = CommentLikeTarget(oid: "12345", type: 1, referer: "https://www.bilibili.com/video/BV1duoOuter")
        let cellEnvironment = VideoDetailCommentsCellEnvironment(
            dependencies: dependencies, libraryStore: libraryStore, appTintColor: .pink,
            commentBodyCollapseLineLimit: 6, commentInlineReplyExpandThreshold: 3, commentLikeTarget: likeTarget,
            commentTimestampJumpContext: nil, commentModerationContext: nil, commentActionCoordinator: nil,
            openAppURL: nil)
        func makeHost(horizontalPadding: CGFloat = 16, trailingPadding: CGFloat) -> VideoDetailCommentsTableViewHost {
            let context = VideoDetailCommentsPageContext(
                tab: .comments, topInset: 0, bottomInset: 96, minimumPlayerHeight: 56,
                standardHorizontalInset: horizontalPadding, trailingHorizontalInset: trailingPadding, isActive: true,
                tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false, scrollAdjustment: nil,
                onScrollOffsetChange: nil, onScrollPhaseChange: nil)
            return VideoDetailCommentsTableViewHost(
                store: store, actions: actions, style: .plain, horizontalPadding: horizontalPadding,
                trailingPadding: trailingPadding, ownerMID: nil, diagnosticsMetricsID: "BV1duoOuterTrailing",
                cellEnvironment: cellEnvironment, context: context)
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        window.overrideUserInterfaceStyle = .light
        window.backgroundColor = .white
        let hostController = UIHostingController(rootView: makeHost(trailingPadding: 16))
        window.rootViewController = hostController
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func settleLayout() async {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            if let table = findTableView(in: hostController.view) {
                table.setNeedsLayout()
                table.layoutIfNeeded()
                for cell in table.visibleCells {
                    cell.setNeedsLayout()
                    cell.layoutIfNeeded()
                }
            }
            CATransaction.flush()
            await Task.yield()
            try? await Task.sleep(nanoseconds: 60_000_000)
            window.layoutIfNeeded()
            if let table = findTableView(in: hostController.view) {
                table.layoutIfNeeded()
                for cell in table.visibleCells {
                    cell.setNeedsLayout()
                    cell.layoutIfNeeded()
                }
            }
            CATransaction.flush()
        }
        func findTableView(in root: UIView) -> UITableView? {
            if let table = root as? UITableView { return table }
            for child in root.subviews { if let found = findTableView(in: child) { return found } }
            return nil
        }
        func countInkPixels(in cell: UITableViewCell, rect: CGRect) -> Int {
            cell.setNeedsLayout()
            cell.layoutIfNeeded()
            CATransaction.flush()
            let bounds = cell.bounds
            guard bounds.width > 1, bounds.height > 1 else { return 0 }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { ctx in
                UIColor.white.setFill()
                ctx.fill(bounds)
                cell.layer.render(in: ctx.cgContext)
            }
            guard let cgImage = image.cgImage,
                let data = cgImage.dataProvider?.data,
                let bytes = CFDataGetBytePtr(data)
            else { return 0 }
            let width = cgImage.width
            let height = cgImage.height
            let bytesPerRow = cgImage.bytesPerRow
            let bpp = cgImage.bitsPerPixel / 8
            let minX = max(0, Int(rect.minX.rounded(.down)))
            let maxX = min(width, Int(rect.maxX.rounded(.up)))
            let minY = max(0, Int(rect.minY.rounded(.down)))
            let maxY = min(height, Int(rect.maxY.rounded(.up)))
            var count = 0
            for y in minY..<maxY {
                for x in minX..<maxX {
                    let offset = y * bytesPerRow + x * bpp
                    let r = bytes[offset]
                    let g = bytes[offset + 1]
                    let b = bytes[offset + 2]
                    if r < 245 || g < 245 || b < 245 { count += 1 }
                }
            }
            return count
        }

        // 1. 骨架屏同样仅偏移点赞占位，正文保持全宽
        let skeletonMetrics = CommentSkeletonColumnMetrics(availableWidth: 390, likeButtonTrailingPadding: 62)
        XCTAssertEqual(skeletonMetrics.bodyFullWidth, 390, "骨架屏评论正文应保持全宽，不受 78pt 按钮避让影响")
        XCTAssertLessThanOrEqual(
            skeletonMetrics.nameWidth + skeletonMetrics.metaWidth + skeletonMetrics.likeWidth, 390 - 62)

        // 右侧悬浮竖栏避让区域（x ∈ [395, 455]）与避让后的点赞按钮区域（x ∈ [325, 390]）
        let headerRightRailZone = CGRect(x: 395, y: 8, width: 60, height: 28)
        let headerClearedLikeZone = CGRect(x: 325, y: 8, width: 65, height: 28)
        let bodyRightZone = CGRect(x: 395, y: 38, width: 58, height: 48)

        // 2. 横向底栏（trailingPadding = 16，额外按钮偏移 = 0）
        await settleLayout()
        let tableView = try XCTUnwrap(findTableView(in: hostController.view))
        tableView.layoutIfNeeded()
        XCTAssertEqual(tableView.bounds.width, 466, accuracy: 1.0)
        let horizontalRowHeight = tableView.rectForRow(at: IndexPath(row: 1, section: 0)).height
        XCTAssertGreaterThan(horizontalRowHeight, 40)
        let horizontalCell = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 1, section: 0)))
        XCTAssertGreaterThan(
            countInkPixels(in: horizontalCell, rect: headerRightRailZone), 15,
            "横向底栏下评论点赞按钮应位于标准右侧区域 (x=395..455)"
        )
        XCTAssertGreaterThan(
            countInkPixels(in: horizontalCell, rect: bodyRightZone), 20,
            "横向底栏下评论正文应延伸至标准右侧区域"
        )

        // 3. 切换至 Duo 外屏竖栏（trailingPadding = 78，仅点赞按钮左移 62pt，正文保持 16pt 全宽）
        hostController.rootView = makeHost(trailingPadding: 78)
        await settleLayout()
        tableView.layoutIfNeeded()
        let verticalRailRowHeight = tableView.rectForRow(at: IndexPath(row: 1, section: 0)).height
        XCTAssertEqual(
            verticalRailRowHeight, horizontalRowHeight, accuracy: 1.0,
            "评论正文不避让 78pt，长评论行高应与横向底栏保持一致 (16pt=\(horizontalRowHeight), 78pt=\(verticalRailRowHeight))"
        )
        let verticalCell = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 1, section: 0)))
        XCTAssertEqual(
            countInkPixels(in: verticalCell, rect: headerRightRailZone), 0,
            "Duo 外屏开启右侧竖栏后，评论点赞按钮应完全移出右侧悬浮竖栏区域 (x=395..455)"
        )
        XCTAssertGreaterThan(
            countInkPixels(in: verticalCell, rect: headerClearedLikeZone), 15,
            "Duo 外屏开启右侧竖栏后，评论点赞按钮应左移至避让区 (x=325..390)"
        )
        XCTAssertGreaterThan(
            countInkPixels(in: verticalCell, rect: bodyRightZone), 20,
            "Duo 外屏开启右侧竖栏后，评论正文仍应保持全宽延伸至右侧区域，不避让 78pt"
        )

        // 4. 切回 16pt 横向底栏：点赞按钮恢复原位，正文行高仍不变
        hostController.rootView = makeHost(trailingPadding: 16)
        await settleLayout()
        tableView.layoutIfNeeded()
        let restoredRowHeight = tableView.rectForRow(at: IndexPath(row: 1, section: 0)).height
        XCTAssertEqual(restoredRowHeight, horizontalRowHeight, accuracy: 1.0)
        let restoredCell = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 1, section: 0)))
        XCTAssertGreaterThan(
            countInkPixels(in: restoredCell, rect: headerRightRailZone), 15,
            "切回横向底栏后评论点赞按钮应恢复原右侧位置"
        )

        // 5. 正向对照：若正文宽度真的缩窄 62pt（左右各缩 31pt），行高会明显增大，反向证实步骤 3 正文确实未收缩
        hostController.rootView = makeHost(horizontalPadding: 47, trailingPadding: 47)
        await settleLayout()
        tableView.layoutIfNeeded()
        let narrowBodyRowHeight = tableView.rectForRow(at: IndexPath(row: 1, section: 0)).height
        XCTAssertGreaterThan(
            narrowBodyRowHeight, verticalRailRowHeight + 10,
            "正向对照：正文宽度缩窄 62pt 时长评论行高应明显增加 (full=\(verticalRailRowHeight), narrow=\(narrowBodyRowHeight))"
        )
    }

    @MainActor func testCommentRepliesHeaderBarHidesViewModePickerAndShowsSortControlOnlyInLinearMode() async throws {
        XCTAssertFalse(CommentRepliesHeaderBarPolicy.showsViewModePicker)
        XCTAssertFalse(CommentRepliesHeaderBarPolicy.showsSortControl(isTreeMode: true))
        XCTAssertTrue(CommentRepliesHeaderBarPolicy.showsSortControl(isTreeMode: false))

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 120)
        window.overrideUserInterfaceStyle = .light
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func countDarkPixels(in view: UIView, rect: CGRect) -> Int {
            let bounds = view.bounds
            guard bounds.width > 1, bounds.height > 1 else { return 0 }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { ctx in
                UIColor.white.setFill()
                ctx.fill(bounds)
                view.drawHierarchy(in: bounds, afterScreenUpdates: true)
            }
            guard let cgImage = image.cgImage else { return 0 }
            let width = cgImage.width
            let height = cgImage.height
            var rgba = [UInt8](repeating: 255, count: width * height * 4)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: &rgba, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return 0 }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            let minX = max(0, Int(rect.minX.rounded(.down)))
            let maxX = min(width, Int(rect.maxX.rounded(.up)))
            let minY = max(0, Int(rect.minY.rounded(.down)))
            let maxY = min(height, Int(rect.maxY.rounded(.up)))
            var count = 0
            for y in minY..<maxY {
                for x in minX..<maxX {
                    let offset = (y * width + x) * 4
                    if rgba[offset] < 235 || rgba[offset + 1] < 235 || rgba[offset + 2] < 235 {
                        count += 1
                    }
                }
            }
            return count
        }

        func containsSegmentedControl(in view: UIView) -> Bool {
            if view is UISegmentedControl { return true }
            return view.subviews.contains { containsSegmentedControl(in: $0) }
        }

        let makeHeader: (Bool) -> AnyView = { isTreeMode in
            AnyView(
                CommentRepliesHeaderBar(
                    totalCount: 18, selectedSort: .hot, isInteractive: true, isTreeMode: isTreeMode,
                    selectSort: { _ in }
                )
                .padding(.horizontal, 16)
                .frame(width: 390, height: 60, alignment: .leading)
                .background(Color.white)
                .environment(\.colorScheme, .light)
            )
        }

        let host = UIHostingController(rootView: makeHeader(true))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(120))
        host.view.layoutIfNeeded()

        let leadingZone = CGRect(x: 0, y: 0, width: 180, height: host.view.bounds.height)
        let trailingZone = CGRect(x: 220, y: 0, width: 170, height: host.view.bounds.height)
        XCTAssertFalse(containsSegmentedControl(in: host.view), "树状模式下评论回复弹窗头栏不应包含线性/树状分段控件")
        XCTAssertGreaterThan(
            countDarkPixels(in: host.view, rect: leadingZone), 40,
            "正向对照：树状模式下头栏左侧应正常渲染「全部回复 · 18」"
        )
        XCTAssertEqual(
            countDarkPixels(in: host.view, rect: trailingZone), 0,
            "树状模式下评论回复弹窗右侧不应显示线性/树状切换或热度/时间排序控件"
        )

        host.rootView = makeHeader(false)
        try await Task.sleep(for: .milliseconds(120))
        host.view.layoutIfNeeded()
        XCTAssertFalse(containsSegmentedControl(in: host.view), "线性模式下评论回复弹窗头栏也不应包含线性/树状分段控件")
        XCTAssertGreaterThan(
            countDarkPixels(in: host.view, rect: leadingZone), 40,
            "正向对照：线性模式下头栏左侧应正常渲染「全部回复 · 18」"
        )
        XCTAssertGreaterThan(
            countDarkPixels(in: host.view, rect: trailingZone), 40,
            "线性模式下评论回复弹窗右侧应显示热度/时间排序切换控件"
        )
    }

    @MainActor func testTreeModeVideoCommentReplyOpensThreadSheetAtTargetReplyInsteadOfDialog() async throws {
        let root = Comment(rpid: 100, content: CommentContent(message: "根评论"), replyCount: 25)
        let parentReply = Comment(
            rpid: 101, rootID: 100, parentID: 100, dialogID: 101, content: CommentContent(message: "一级回复"))
        let nestedReply = Comment(
            rpid: 999, rootID: 100, parentID: 101, dialogID: 101, content: CommentContent(message: "回复 @一级作者 : 嵌套二级回复"))
        let mentionReply = Comment(
            rpid: 103, rootID: 100, parentID: 100, content: CommentContent(message: "回复 @路人甲 : 确实"))
        let plainDirectReply = Comment(
            rpid: 104, rootID: 100, parentID: 100, content: CommentContent(message: "普通直接回复"))

        // 1. 策略层：树状模式下任何回复都不应直接打开「查看对话」；线性模式下可对话回复仍直达「查看对话」
        for candidate in [parentReply, nestedReply, mentionReply, plainDirectReply] {
            XCTAssertFalse(
                VideoDetailCommentReplyDialogEligibility.opensDialogDirectly(
                    for: candidate, rootComment: root, viewMode: .tree))
            XCTAssertNil(
                VideoDetailCommentReplyDialogEligibility.initialDialogReply(
                    for: candidate, rootComment: root, viewMode: .tree))
        }
        XCTAssertTrue(
            VideoDetailCommentReplyDialogEligibility.opensDialogDirectly(
                for: nestedReply, rootComment: root, viewMode: .linear))
        XCTAssertEqual(
            VideoDetailCommentReplyDialogEligibility.initialDialogReply(
                for: nestedReply, rootComment: root, viewMode: .linear),
            nestedReply)
        XCTAssertFalse(
            VideoDetailCommentReplyDialogEligibility.opensDialogDirectly(
                for: plainDirectReply, rootComment: root, viewMode: .linear))

        // 2. VideoDetailViewModel.makeCommentRepliesSheet 端到端校验
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CommentPhaseThreeFocusReplyURLProtocol.self]
        let suiteName = "CommentTreeJumpTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: suiteName))
        let libraryStore = LibraryStore(userDefaults: defaults)
        let api = BiliAPIClient(
            session: URLSession(configuration: config), sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"bvid":"BV1treejump1","aid":12345,"cid":67890,"title":"Tree Jump Test"}"#.utf8))
        let viewModel = VideoDetailViewModel(
            seedVideo: video, api: api, libraryStore: libraryStore, sessionStore: sessionStore,
            sponsorBlockService: SponsorBlockService())

        libraryStore.setDefaultCommentReplySheetViewMode(.tree)
        let treePresentation = VideoDetailCommentThreadSheetPresentation(
            rootComment: root, secondaryID: nestedReply.id, targetReply: nestedReply,
            opensDialogDirectly: VideoDetailCommentReplyDialogEligibility.opensDialogDirectly(
                for: nestedReply, rootComment: root, viewMode: libraryStore.defaultCommentReplySheetViewMode))
        XCTAssertFalse(treePresentation.opensDialogDirectly)
        let treeSheet = viewModel.makeCommentRepliesSheet(
            presentation: treePresentation, submitReply: { _, _, _ in }, submitReplyWithMetadata: nil)
        XCTAssertEqual(treeSheet.initialReplyID, nestedReply.id)
        XCTAssertNil(treeSheet.initialDialogReply, "树状模式下点击视频评论回复不得直接打开查看对话弹窗")

        // 即使调用方传入 opensDialogDirectly: true（如深链定位），树状模式下仍应在评论回复弹窗根页打开并跳到目标回复
        let forcedTruePresentation = VideoDetailCommentThreadSheetPresentation(
            rootComment: root, secondaryID: nestedReply.id, targetReply: nestedReply, opensDialogDirectly: true)
        let guardedTreeSheet = viewModel.makeCommentRepliesSheet(
            presentation: forcedTruePresentation, submitReply: { _, _, _ in }, submitReplyWithMetadata: nil)
        XCTAssertEqual(guardedTreeSheet.initialReplyID, nestedReply.id)
        XCTAssertNil(guardedTreeSheet.initialDialogReply)

        // 首屏回复接口未返回 nestedReply 且 root.replies 为空时，fallbackReply 仍能保底保留目标回复供树状跳转定位
        await treeSheet.loadReplies(root)
        let loadedReplies = viewModel.replies(for: root)
        XCTAssertTrue(loadedReplies.contains(where: { $0.id == 201 }))
        XCTAssertTrue(loadedReplies.contains(where: { $0.id == nestedReply.id }))

        // 若目标回复的祖先节点被折叠，expandAncestors 应展开祖先使目标节点可见
        let coordinator = CommentReplyTreeCoordinator(initialMode: .tree)
        coordinator.collapsedNodeIDs = [parentReply.id]
        coordinator.expandAncestors(of: nestedReply.id, in: [parentReply, nestedReply], rootID: root.rpid)
        XCTAssertFalse(coordinator.collapsedNodeIDs.contains(parentReply.id))
        let visibleNodes = CommentReplyTreeBuilder.buildVisibleNodes(
            replies: [parentReply, nestedReply], rootID: root.rpid, collapsedNodeIDs: coordinator.collapsedNodeIDs)
        XCTAssertTrue(visibleNodes.contains(where: { $0.id == nestedReply.id }))

        // 切回线性模式后，可对话回复仍正常直达查看对话
        libraryStore.setDefaultCommentReplySheetViewMode(.linear)
        let linearPresentation = VideoDetailCommentThreadSheetPresentation(
            rootComment: root, secondaryID: nestedReply.id, targetReply: nestedReply,
            opensDialogDirectly: VideoDetailCommentReplyDialogEligibility.opensDialogDirectly(
                for: nestedReply, rootComment: root, viewMode: libraryStore.defaultCommentReplySheetViewMode))
        XCTAssertTrue(linearPresentation.opensDialogDirectly)
        let linearSheet = viewModel.makeCommentRepliesSheet(
            presentation: linearPresentation, submitReply: { _, _, _ in }, submitReplyWithMetadata: nil)
        XCTAssertEqual(linearSheet.initialDialogReply, nestedReply)
    }
}

private final class CommentPhaseThreeFocusReplyURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url,
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let payload =
            #"{"code":0,"data":{"page":{"num":1,"size":20,"count":25},"replies":[{"rpid":201,"content":{"message":"最新回复"}}]}}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

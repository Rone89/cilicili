import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class PhaseNineCommentRenderingAndTableOptimizationTests: XCTestCase {
    func testHeightSeedingPolicyGatesInactiveTabAndSelectsForwardBoundedDeferredWindow() {
        XCTAssertFalse(VideoDetailCommentHeightSeedingPolicy.shouldSeedOffscreen(isActive: false, width: 390))
        XCTAssertFalse(VideoDetailCommentHeightSeedingPolicy.shouldSeedOffscreen(isActive: true, width: 10))
        XCTAssertTrue(VideoDetailCommentHeightSeedingPolicy.shouldSeedOffscreen(isActive: true, width: 390))

        let items = Array(0..<200)
        let alreadySeeded = Set(36...49)
        let scrolledWindow = VideoDetailCommentHeightSeedingPolicy.selectDeferredWindow(
            items: items, alreadySeeded: alreadySeeded, visibleIndices: 40...45)
        XCTAssertEqual(scrolledWindow.count, VideoDetailCommentHeightSeedingPolicy.maxDeferredSeedCount)
        XCTAssertEqual(scrolledWindow, Array(50..<(50 + VideoDetailCommentHeightSeedingPolicy.maxDeferredSeedCount)))

        let nearBottomWindow = VideoDetailCommentHeightSeedingPolicy.selectDeferredWindow(
            items: items, alreadySeeded: Set(190..<200), visibleIndices: 192...199, maxCount: 10)
        XCTAssertEqual(nearBottomWindow, Array(stride(from: 189, through: 180, by: -1)))
    }

    func testTablePrefetchPolicyExtractsDeduplicatedBoundedMediaFromCommentsAndPreviewReplies() {
        let sharedAvatar = "//i0.hdslb.com/bfs/face/shared.jpg"
        let sharedEmote = CommentEmote(text: "[doge]", url: "http://i0.hdslb.com/bfs/emote/doge.png")
        let comments: [Comment] = (1...12).map { index in
            let avatar = index <= 2 ? sharedAvatar : "https://i0.hdslb.com/bfs/face/user\(index).jpg"
            let preview = Comment(
                rpid: 1000 + index, rootID: index, parentID: index,
                member: CommentMember(
                    mid: "\(2000 + index)", uname: "回复者\(index)",
                    avatar: "https://i0.hdslb.com/bfs/face/preview\(index).jpg"),
                content: CommentContent(
                    message: "预览回复 [doge]",
                    emotes: [
                        "[doge]": sharedEmote,
                        "[p\(index)]": CommentEmote(text: "[p\(index)]", url: "https://i0.hdslb.com/bfs/emote/p\(index).png"),
                    ]))
            return Comment(
                rpid: index,
                member: CommentMember(mid: "\(index)", uname: "作者\(index)", avatar: avatar),
                content: CommentContent(
                    message: "主评论 \(index) [doge]",
                    emotes: [
                        "[doge]": sharedEmote,
                        "[e\(index)]": CommentEmote(text: "[e\(index)]", url: "https://i0.hdslb.com/bfs/emote/e\(index).png"),
                    ],
                    pictures: [
                        DynamicImageItem(
                            url: "http://i0.hdslb.com/bfs/new_dyn/pic\(index).jpg", width: 800, height: 600, size: 120)
                    ]),
                replies: [preview])
        }

        let batch = VideoDetailCommentTablePrefetchPolicy.extractMedia(from: comments)
        XCTAssertFalse(batch.isEmpty)
        XCTAssertEqual(batch.avatarSources.count, VideoDetailCommentTablePrefetchPolicy.maxAvatarsPerBatch)
        XCTAssertEqual(batch.emoteURLs.count, VideoDetailCommentTablePrefetchPolicy.maxEmotesPerBatch)
        XCTAssertEqual(batch.pictureSources.count, VideoDetailCommentTablePrefetchPolicy.maxPicturesPerBatch)
        XCTAssertEqual(Set(batch.avatarSources.map(\.url)).count, batch.avatarSources.count)
        XCTAssertEqual(Set(batch.emoteURLs).count, batch.emoteURLs.count)
        XCTAssertEqual(Set(batch.pictureSources.map(\.url)).count, batch.pictureSources.count)
        XCTAssertTrue(batch.avatarSources.first?.url.absoluteString.hasPrefix("https://") == true)
        XCTAssertTrue(batch.avatarSources.first?.url.absoluteString.contains("96w_96h") == true)
        XCTAssertTrue(batch.pictureSources.first?.url.absoluteString.contains("360w") == true)
    }

    func testCommentTranslatableBodyViewRequiresTranslationObserverOnlyWhenCanTranslate() {
        let nonTranslatable = Comment(rpid: 1, content: CommentContent(message: "这是一条中文评论"))
        let translatable = Comment(
            rpid: 2, content: CommentContent(message: "Hello world"), translationSwitch: .showTranslation)
        XCTAssertFalse(nonTranslatable.canTranslate)
        XCTAssertTrue(translatable.canTranslate)
        XCTAssertFalse(CommentTranslatableBodyView.requiresTranslationObserver(canTranslate: nonTranslatable.canTranslate))
        XCTAssertTrue(CommentTranslatableBodyView.requiresTranslationObserver(canTranslate: translatable.canTranslate))
    }

    func testCommentReplyTreeCoordinatorMemoizesVisibleNodesAndInvalidatesOnInputChanges() {
        let coordinator = CommentReplyTreeCoordinator(initialMode: .tree)
        let reply1 = Comment(
            rpid: 201, rootID: 100, parentID: 100, member: CommentMember(mid: "11", uname: "甲", avatar: nil),
            content: CommentContent(message: "一级回复"), like: 5)
        let reply2 = Comment(
            rpid: 202, rootID: 100, parentID: 201, member: CommentMember(mid: "12", uname: "乙", avatar: nil),
            content: CommentContent(message: "二级回复"), like: 2)
        let reply3 = Comment(
            rpid: 203, rootID: 100, parentID: 202, member: CommentMember(mid: "13", uname: "丙", avatar: nil),
            content: CommentContent(message: "三级回复"), like: 1)
        let reply4 = Comment(
            rpid: 204, rootID: 100, parentID: 100, member: CommentMember(mid: "14", uname: "丁", avatar: nil),
            content: CommentContent(message: "另一条一级回复"), like: 0)
        let replies = [reply1, reply2, reply3, reply4]

        let first = coordinator.visibleNodes(replies: replies, rootID: 100, blockedMIDs: [])
        XCTAssertEqual(coordinator.cachedTreeBuildCount, 1)
        XCTAssertEqual(first.map(\.id), [201, 202, 203, 204])

        // Same CoW array reference hits O(1) cache.
        let second = coordinator.visibleNodes(replies: replies, rootID: 100, blockedMIDs: [])
        XCTAssertEqual(coordinator.cachedTreeBuildCount, 1)
        XCTAssertEqual(second.map(\.id), first.map(\.id))

        // Distinct buffer with equal elements also hits cache without rebuilding tree.
        let cloned = Array(replies)
        let third = coordinator.visibleNodes(replies: cloned, rootID: 100, blockedMIDs: [])
        XCTAssertEqual(coordinator.cachedTreeBuildCount, 1)
        XCTAssertEqual(third.map(\.id), first.map(\.id))

        // Collapsing a parent invalidates cache and hides descendants.
        coordinator.toggleCollapse(nodeID: 201)
        let collapsed = coordinator.visibleNodes(replies: replies, rootID: 100, blockedMIDs: [])
        XCTAssertEqual(coordinator.cachedTreeBuildCount, 2)
        XCTAssertEqual(collapsed.map(\.id), [201, 204])

        // Changing blocked MIDs invalidates cache and updates placeholder reason for missing parents.
        let orphanReply = Comment(
            rpid: 205, rootID: 100, parentID: 999,
            member: CommentMember(mid: "15", uname: "戊", avatar: nil),
            content: CommentContent(message: "回复 @已屏蔽用户 : 接话"), like: 0)
        let withOrphan = replies + [orphanReply]
        _ = coordinator.visibleNodes(replies: withOrphan, rootID: 100, blockedMIDs: [])
        XCTAssertEqual(coordinator.cachedTreeBuildCount, 3)
        let blocked = coordinator.visibleNodes(replies: withOrphan, rootID: 100, blockedMIDs: [14])
        XCTAssertEqual(coordinator.cachedTreeBuildCount, 4)
        XCTAssertTrue(blocked.contains(where: { $0.id == 999 }))

        // Mutating a reply payload invalidates cache.
        let updatedReply1 = Comment(
            rpid: 201, rootID: 100, parentID: 100, member: CommentMember(mid: "11", uname: "甲", avatar: nil),
            content: CommentContent(message: "一级回复"), like: 6)
        _ = coordinator.visibleNodes(
            replies: [updatedReply1, reply2, reply3, reply4, orphanReply], rootID: 100, blockedMIDs: [14])
        XCTAssertEqual(coordinator.cachedTreeBuildCount, 5)
    }

    func testTableViewHostSkipsOffscreenSeedingWhileInactiveAndSeedsBoundedWindowOnActivation() async throws {
        let suiteName = "PhaseNineInactiveSeedTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let store = VideoDetailCommentsRenderStore()
        let comments = (1...45).map { idx in
            Comment(rpid: idx, content: CommentContent(message: "第 \(idx) 条测试评论内容"))
        }
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: comments, state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: true))
        let actions = VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: {}, selectCommentSort: { _ in }, retryComments: {}, loadMoreComments: {},
            showReplies: { _ in }, replyToComment: nil, openCommentComposer: {}, showAllComments: nil)
        let cellEnvironment = VideoDetailCommentsCellEnvironment(
            dependencies: dependencies, libraryStore: libraryStore, appTintColor: .pink,
            commentBodyCollapseLineLimit: 6, commentInlineReplyExpandThreshold: 3, commentLikeTarget: nil,
            commentTimestampJumpContext: nil, commentModerationContext: nil, commentActionCoordinator: nil,
            openAppURL: nil)

        func makeHost(isActive: Bool) -> VideoDetailCommentsTableViewHost {
            VideoDetailCommentsTableViewHost(
                store: store, actions: actions, style: .plain, horizontalPadding: 20, ownerMID: nil,
                diagnosticsMetricsID: "BV1phase9inactive", cellEnvironment: cellEnvironment,
                context: VideoDetailCommentsPageContext(
                    tab: .comments, topInset: 0, bottomInset: 96, minimumPlayerHeight: 56, standardHorizontalInset: 20,
                    isActive: isActive, tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false,
                    scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil))
        }

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 414, height: 700))
        let hostController = UIHostingController(rootView: makeHost(isActive: false))
        window.rootViewController = hostController
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func settleLayout(nanoseconds: UInt64 = 50_000_000) async {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            await Task.yield()
            try? await Task.sleep(nanoseconds: nanoseconds)
            window.layoutIfNeeded()
        }

        await settleLayout()
        let tableView = try XCTUnwrap(findTableView(in: hostController.view))
        let coordinator = try XCTUnwrap(tableView.delegate as? VideoDetailCommentsTableViewHost.Coordinator)
        XCTAssertTrue(tableView.prefetchDataSource === coordinator)
        XCTAssertEqual(coordinator.seededHeightCountForTesting, 0)

        hostController.rootView = makeHost(isActive: true)
        await settleLayout(nanoseconds: 120_000_000)
        XCTAssertGreaterThan(coordinator.seededHeightCountForTesting, 0)
        XCTAssertLessThanOrEqual(
            coordinator.seededHeightCountForTesting, 8 + VideoDetailCommentHeightSeedingPolicy.maxDeferredSeedCount)
    }

    func testTableViewHostMergesCommentMutationIntoSingleDiffableApply() async throws {
        let suiteName = "PhaseNineSingleApplyTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let store = VideoDetailCommentsRenderStore()
        let initialComments = (1...5).map { idx in
            Comment(rpid: idx, content: CommentContent(message: "评论 \(idx)"), like: idx)
        }
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: initialComments, state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: true))
        let actions = VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: {}, selectCommentSort: { _ in }, retryComments: {}, loadMoreComments: {},
            showReplies: { _ in }, replyToComment: nil, openCommentComposer: {}, showAllComments: nil)
        let hostView = VideoDetailCommentsTableViewHost(
            store: store, actions: actions, style: .plain, horizontalPadding: 20, ownerMID: nil,
            diagnosticsMetricsID: "BV1phase9singleapply",
            cellEnvironment: VideoDetailCommentsCellEnvironment(
                dependencies: dependencies, libraryStore: libraryStore, appTintColor: .pink,
                commentBodyCollapseLineLimit: 6, commentInlineReplyExpandThreshold: 3, commentLikeTarget: nil,
                commentTimestampJumpContext: nil, commentModerationContext: nil, commentActionCoordinator: nil,
                openAppURL: nil),
            context: VideoDetailCommentsPageContext(
                tab: .comments, topInset: 0, bottomInset: 96, minimumPlayerHeight: 56, standardHorizontalInset: 20,
                isActive: true, tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false,
                scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil))

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 414, height: 700))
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
            try? await Task.sleep(nanoseconds: 50_000_000)
            window.layoutIfNeeded()
        }

        await settleLayout()
        let tableView = try XCTUnwrap(findTableView(in: hostController.view))
        let coordinator = try XCTUnwrap(tableView.delegate as? VideoDetailCommentsTableViewHost.Coordinator)
        let applyCountBefore = coordinator.diffableApplyCountForTesting
        XCTAssertEqual(tableView.numberOfRows(inSection: 0), 7)  // header + 5 comments + footer

        var updatedComments = initialComments
        updatedComments[0] = Comment(rpid: 1, content: CommentContent(message: "评论 1 已更新"), like: 99, likeState: 1)
        updatedComments.append(Comment(rpid: 6, content: CommentContent(message: "新增评论 6"), like: 0))
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: updatedComments, state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: false))
        await settleLayout()

        XCTAssertEqual(coordinator.diffableApplyCountForTesting, applyCountBefore + 1)
        XCTAssertEqual(tableView.numberOfRows(inSection: 0), 8)  // header + 6 comments + footer
    }

    private func findTableView(in root: UIView) -> UITableView? {
        if let table = root as? UITableView { return table }
        for child in root.subviews {
            if let found = findTableView(in: child) { return found }
        }
        return nil
    }
}

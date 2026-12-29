import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class PhaseNineCommentRenderingAndTableOptimizationTests: XCTestCase {
    func testMediaPrefetcherDeduplicatesAndCancelsWhenGeometryOrBatchChanges() throws {
        let prefetcher = VideoDetailCommentMediaPrefetcher()
        let comment = Comment(
            rpid: 1, content: CommentContent(
                message: "图片", pictures: [
                    DynamicImageItem(url: "https://i0.hdslb.com/bfs/new_dyn/prefetch.jpg", width: 800, height: 600, size: nil)
                ]))
        func schedule(width: CGFloat = 390, scale: CGFloat = 3, padding: CGFloat = 16, offset: CGFloat = 40) {
            prefetcher.schedule(
                commentIDs: [comment.id], comments: [comment], tableWidth: width, horizontalPadding: padding,
                contentLeadingOffset: offset, displayScale: scale)
        }

        schedule()
        let first = try XCTUnwrap(prefetcher.task)
        schedule()
        XCTAssertFalse(first.isCancelled)
        XCTAssertFalse(prefetcher.needsGeometryUpdate(
            tableWidth: 390, horizontalPadding: 16, contentLeadingOffset: 40, displayScale: 3))

        schedule(width: 500)
        XCTAssertTrue(first.isCancelled)
        let wider = try XCTUnwrap(prefetcher.task)
        schedule(width: 500, scale: 2)
        XCTAssertTrue(wider.isCancelled)
        let scaled = try XCTUnwrap(prefetcher.task)
        schedule(width: 500, scale: 2, padding: 24)
        XCTAssertTrue(scaled.isCancelled)
        let padded = try XCTUnwrap(prefetcher.task)
        schedule(width: 500, scale: 2, padding: 24, offset: 64)
        XCTAssertTrue(padded.isCancelled)
        let shifted = try XCTUnwrap(prefetcher.task)
        prefetcher.schedule(
            commentIDs: [2], comments: [Comment(rpid: 2)], tableWidth: 500, horizontalPadding: 24,
            contentLeadingOffset: 64, displayScale: 2)
        XCTAssertTrue(shifted.isCancelled)
        XCTAssertNil(prefetcher.lastRequest)

        schedule()
        let restarted = try XCTUnwrap(prefetcher.task)
        prefetcher.cancel()
        XCTAssertTrue(restarted.isCancelled)
        XCTAssertNil(prefetcher.task)
        XCTAssertNil(prefetcher.lastRequest)
    }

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
        let visibleCount = max(tableView.indexPathsForVisibleRows?.count ?? 0, 8)
        XCTAssertGreaterThan(coordinator.seededHeightCountForTesting, 0)
        XCTAssertLessThan(coordinator.seededHeightCountForTesting, comments.count + 2)
        XCTAssertLessThanOrEqual(
            coordinator.seededHeightCountForTesting,
            visibleCount + 2 + VideoDetailCommentHeightSeedingPolicy.maxDeferredSeedCount)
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

    func testInactiveLoadThenActivationRelayoutsEveryVisibleCommentToExactSeededHeight() async throws {
        let suiteName = "PhaseNineInactiveRelayoutTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let store = VideoDetailCommentsRenderStore()
        let tallReplies = [
            Comment(
                rpid: 901, rootID: 2, parentID: 2, member: CommentMember(mid: "21", uname: "回复甲", avatar: nil),
                content: CommentContent(message: "第一条很长的内联预览回复，用于模拟真实评论区多行楼中楼高度展开效果")),
            Comment(
                rpid: 902, rootID: 2, parentID: 2, member: CommentMember(mid: "22", uname: "回复乙", avatar: nil),
                content: CommentContent(message: "第二条很长的内联预览回复，确保切换评论 Tab 后绝不会被裁切在 96pt 内")),
            Comment(
                rpid: 903, rootID: 2, parentID: 2, member: CommentMember(mid: "23", uname: "回复丙", avatar: nil),
                content: CommentContent(message: "第三条预览回复内容，附带足够多文字拉开行高差距")),
        ]
        let comments: [Comment] = [
            Comment(rpid: 1, member: CommentMember(mid: "1", uname: "置顶作者", avatar: nil), content: CommentContent(message: "简短置顶评论"), isPinned: true),
            Comment(
                rpid: 2, member: CommentMember(mid: "2", uname: "热评作者", avatar: nil),
                content: CommentContent(message: "这是一条包含多行正文与三条内联预览回复的长评论，检验非激活态加载后再激活的精确重排高度。"),
                replies: tallReplies, replyCount: 10),
            Comment(rpid: 3, member: CommentMember(mid: "3", uname: "普通观众", avatar: nil), content: CommentContent(message: "第三条普通短评")),
        ]
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: comments, state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: false))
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
                diagnosticsMetricsID: "BV1phase9relayout", cellEnvironment: cellEnvironment,
                context: VideoDetailCommentsPageContext(
                    tab: .comments, topInset: 0, bottomInset: 96, minimumPlayerHeight: 56, standardHorizontalInset: 20,
                    isActive: isActive, tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false,
                    scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil))
        }

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 414, height: 780))
        let hostController = UIHostingController(rootView: makeHost(isActive: false))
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
            try? await Task.sleep(nanoseconds: 60_000_000)
            window.layoutIfNeeded()
        }

        await settleLayout()
        let tableView = try XCTUnwrap(findTableView(in: hostController.view))
        let coordinator = try XCTUnwrap(tableView.delegate as? VideoDetailCommentsTableViewHost.Coordinator)
        XCTAssertEqual(coordinator.seededHeightCountForTesting, 0)
        XCTAssertEqual(coordinator.cachedHeightCountForTesting, 0)

        hostController.rootView = makeHost(isActive: true)
        await settleLayout()
        tableView.layoutIfNeeded()

        let tallSeeded = try XCTUnwrap(coordinator.seededHeightForTesting(commentID: 2))
        XCTAssertGreaterThan(tallSeeded, 160)
        let row1Rect = tableView.rectForRow(at: IndexPath(row: 1, section: 0))
        let row2Rect = tableView.rectForRow(at: IndexPath(row: 2, section: 0))
        let row3Rect = tableView.rectForRow(at: IndexPath(row: 3, section: 0))
        XCTAssertEqual(row2Rect.height, tallSeeded, accuracy: 1.0)
        XCTAssertEqual(row2Rect.minY, row1Rect.maxY, accuracy: 1.0)
        XCTAssertEqual(row3Rect.minY, row2Rect.maxY, accuracy: 1.0)
        if let tallCell = tableView.cellForRow(at: IndexPath(row: 2, section: 0)) {
            XCTAssertEqual(tallCell.frame.height, tallSeeded, accuracy: 1.0)
        }
    }

    func testReplyPreviewHydrationResizesReconfiguredCommentCellInSingleApply() async throws {
        let suiteName = "PhaseNineHydrationResizeTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let store = VideoDetailCommentsRenderStore()
        let initialComments = [
            Comment(rpid: 1, member: CommentMember(mid: "1", uname: "作者1", avatar: nil), content: CommentContent(message: "短评一条"), replyCount: 8),
            Comment(rpid: 2, member: CommentMember(mid: "2", uname: "作者2", avatar: nil), content: CommentContent(message: "紧随其后的第二条评论")),
        ]
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: initialComments, state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: false))
        let actions = VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: {}, selectCommentSort: { _ in }, retryComments: {}, loadMoreComments: {},
            showReplies: { _ in }, replyToComment: nil, openCommentComposer: {}, showAllComments: nil)
        let hostView = VideoDetailCommentsTableViewHost(
            store: store, actions: actions, style: .plain, horizontalPadding: 20, ownerMID: nil,
            diagnosticsMetricsID: "BV1phase9hydrateResize",
            cellEnvironment: VideoDetailCommentsCellEnvironment(
                dependencies: dependencies, libraryStore: libraryStore, appTintColor: .pink,
                commentBodyCollapseLineLimit: 6, commentInlineReplyExpandThreshold: 3, commentLikeTarget: nil,
                commentTimestampJumpContext: nil, commentModerationContext: nil, commentActionCoordinator: nil,
                openAppURL: nil),
            context: VideoDetailCommentsPageContext(
                tab: .comments, topInset: 0, bottomInset: 96, minimumPlayerHeight: 56, standardHorizontalInset: 20,
                isActive: true, tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false,
                scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil))

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 414, height: 780))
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
            try? await Task.sleep(nanoseconds: 60_000_000)
            window.layoutIfNeeded()
        }

        await settleLayout()
        let tableView = try XCTUnwrap(findTableView(in: hostController.view))
        let coordinator = try XCTUnwrap(tableView.delegate as? VideoDetailCommentsTableViewHost.Coordinator)
        let beforeRect = tableView.rectForRow(at: IndexPath(row: 1, section: 0))
        let applyCountBefore = coordinator.diffableApplyCountForTesting

        let hydratedReplies = [
            Comment(rpid: 501, rootID: 1, parentID: 1, member: CommentMember(mid: "11", uname: "甲", avatar: nil), content: CommentContent(message: "子回复一：自信点，把太去掉")),
            Comment(rpid: 502, rootID: 1, parentID: 1, member: CommentMember(mid: "12", uname: "乙", avatar: nil), content: CommentContent(message: "子回复二：为什么不可能，这么瞧不起马龙吗？")),
            Comment(rpid: 503, rootID: 1, parentID: 1, member: CommentMember(mid: "13", uname: "丙", avatar: nil), content: CommentContent(message: "子回复三：这是一条较长的回复用于验证动态补全预览回复后单元格行高必须同步撑开")),
        ]
        var updatedComments = initialComments
        updatedComments[0] = initialComments[0].withReplies(hydratedReplies)
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: updatedComments, state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: false))
        await settleLayout()
        tableView.layoutIfNeeded()

        XCTAssertEqual(coordinator.diffableApplyCountForTesting, applyCountBefore + 1)
        let afterRect = tableView.rectForRow(at: IndexPath(row: 1, section: 0))
        let nextRowRect = tableView.rectForRow(at: IndexPath(row: 2, section: 0))
        let seededAfter = try XCTUnwrap(coordinator.seededHeightForTesting(commentID: 1))
        XCTAssertGreaterThan(afterRect.height, beforeRect.height + 60)
        XCTAssertEqual(afterRect.height, seededAfter, accuracy: 1.0)
        XCTAssertEqual(nextRowRect.minY, afterRect.maxY, accuracy: 1.0)
        if let cell = tableView.cellForRow(at: IndexPath(row: 1, section: 0)) {
            XCTAssertEqual(cell.frame.height, seededAfter, accuracy: 1.0)
        }
    }

    func testFastJumpBeyondDeferredSeedWindowMeasuresOnDemandWithoutDefaultHeightClipping() async throws {
        let suiteName = "PhaseNineFastJumpTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let store = VideoDetailCommentsRenderStore()
        let deepReplies = [
            Comment(rpid: 801, rootID: 55, parentID: 55, member: CommentMember(mid: "81", uname: "深楼甲", avatar: nil), content: CommentContent(message: "深层评论回复第一行内容")),
            Comment(rpid: 802, rootID: 55, parentID: 55, member: CommentMember(mid: "82", uname: "深楼乙", avatar: nil), content: CommentContent(message: "深层评论回复第二行内容，用于撑高第 55 条评论行高")),
            Comment(rpid: 803, rootID: 55, parentID: 55, member: CommentMember(mid: "83", uname: "深楼丙", avatar: nil), content: CommentContent(message: "深层评论回复第三行内容，确保快速直跳绝不会退化为 96pt 裁切")),
        ]
        let comments: [Comment] = (1...60).map { idx in
            if idx == 55 {
                return Comment(
                    rpid: 55, member: CommentMember(mid: "55", uname: "深楼层作者", avatar: nil),
                    content: CommentContent(message: "第 55 条长评论，超过 24 条延迟测高窗口，快滑直跳必须按需精确测高。"),
                    replies: deepReplies, replyCount: 12)
            }
            return Comment(rpid: idx, member: CommentMember(mid: "\(idx)", uname: "用户\(idx)", avatar: nil), content: CommentContent(message: "第 \(idx) 条评论"))
        }
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: comments, state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: false))
        let actions = VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: {}, selectCommentSort: { _ in }, retryComments: {}, loadMoreComments: {},
            showReplies: { _ in }, replyToComment: nil, openCommentComposer: {}, showAllComments: nil)
        let hostView = VideoDetailCommentsTableViewHost(
            store: store, actions: actions, style: .plain, horizontalPadding: 20, ownerMID: nil,
            diagnosticsMetricsID: "BV1phase9fastJump",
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

        window.setNeedsLayout()
        window.layoutIfNeeded()
        await Task.yield()
        try? await Task.sleep(nanoseconds: 30_000_000)
        let tableView = try XCTUnwrap(findTableView(in: hostController.view))
        let coordinator = try XCTUnwrap(tableView.delegate as? VideoDetailCommentsTableViewHost.Coordinator)

        let targetIndexPath = IndexPath(row: 55, section: 0)  // header is row 0, comment 55 is row 55
        tableView.scrollToRow(at: targetIndexPath, at: .top, animated: false)
        tableView.layoutIfNeeded()

        let seeded55 = try XCTUnwrap(coordinator.seededHeightForTesting(commentID: 55))
        let rect55 = tableView.rectForRow(at: targetIndexPath)
        XCTAssertGreaterThan(seeded55, 160)
        XCTAssertEqual(rect55.height, seeded55, accuracy: 1.0)
        if let cell55 = tableView.cellForRow(at: targetIndexPath) {
            XCTAssertEqual(cell55.frame.height, seeded55, accuracy: 1.0)
            XCTAssertTrue(cell55 is VideoDetailCommentNativeTableViewCell)
        }
    }

    func testCommentTableViewHostUsesPureUIKitNativeCommentCellAndSupportsExpandPicturesAndReplies() async throws {
        let suiteName = "PhaseNinePureUIKitCommentCellTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let store = VideoDetailCommentsRenderStore()

        let longBody = (1...10).map { "第\($0)行长评论正文内容用于触发六行折叠与内联展开按钮测试" }.joined(separator: "\n")
        let reply = Comment(
            rpid: 9901, rootID: 1, parentID: 1,
            member: CommentMember(mid: "88", uname: "UP主本尊", avatar: nil),
            content: CommentContent(message: "楼中楼预览回复内容"))
        let pictures = [
            DynamicImageItem(url: "https://i0.hdslb.com/bfs/new_dyn/a.jpg", width: 800, height: 600, size: nil),
            DynamicImageItem(url: "https://i0.hdslb.com/bfs/new_dyn/b.jpg", width: 800, height: 600, size: nil),
        ]
        let comment = Comment(
            rpid: 1,
            member: CommentMember(mid: "88", uname: "UP主本尊", avatar: nil),
            content: CommentContent(message: longBody, pictures: pictures),
            like: 512,
            replies: [reply],
            replyCount: 6,
            isPinned: true,
            isUpLiked: true)
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [comment], state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: false))

        var openedRepliesRootID: Int?
        var openedThreadReplyID: Int?
        let actions = VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: {}, selectCommentSort: { _ in }, retryComments: {}, loadMoreComments: {},
            showReplies: { c in openedRepliesRootID = c.rpid },
            showReplyInThread: { _, target in openedThreadReplyID = target.rpid },
            replyToComment: nil, openCommentComposer: {}, showAllComments: nil)
        let hostView = VideoDetailCommentsTableViewHost(
            store: store, actions: actions, style: .plain, horizontalPadding: 16, ownerMID: 88,
            diagnosticsMetricsID: "BV1nativeCommentCell",
            cellEnvironment: VideoDetailCommentsCellEnvironment(
                dependencies: dependencies, libraryStore: libraryStore, appTintColor: .pink,
                commentBodyCollapseLineLimit: 3, commentInlineReplyExpandThreshold: 1, commentLikeTarget: nil,
                commentTimestampJumpContext: nil, commentModerationContext: nil, commentActionCoordinator: nil,
                openAppURL: nil),
            context: VideoDetailCommentsPageContext(
                tab: .comments, topInset: 0, bottomInset: 40, minimumPlayerHeight: 56, standardHorizontalInset: 16,
                isActive: true, tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false,
                scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil))

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 760))
        let hostController = UIHostingController(rootView: hostView)
        window.rootViewController = hostController
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        window.setNeedsLayout()
        window.layoutIfNeeded()
        await Task.yield()
        try? await Task.sleep(nanoseconds: 50_000_000)
        window.layoutIfNeeded()

        let tableView = try XCTUnwrap(findTableView(in: hostController.view))
        tableView.layoutIfNeeded()
        let coordinator = try XCTUnwrap(tableView.delegate as? VideoDetailCommentsTableViewHost.Coordinator)
        let rowIndexPath = IndexPath(row: 1, section: 0)
        let cell = try XCTUnwrap(tableView.cellForRow(at: rowIndexPath) as? VideoDetailCommentNativeTableViewCell)

        let collapsedSeeded = try XCTUnwrap(coordinator.seededHeightForTesting(commentID: 1))
        XCTAssertEqual(cell.frame.height, collapsedSeeded, accuracy: 1.0)
        XCTAssertGreaterThan(collapsedSeeded, 220)

        func collectControls(in view: UIView) -> [UIControl] {
            var all: [UIControl] = []
            if let c = view as? UIControl { all.append(c) }
            for sub in view.subviews { all.append(contentsOf: collectControls(in: sub)) }
            return all
        }
        let controls = collectControls(in: cell.contentView)
        let replyCountButton = try XCTUnwrap(controls.first(where: { ($0.accessibilityLabel ?? "").contains("条回复") }))
        replyCountButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(openedRepliesRootID, 1)

        func collectLabels(in view: UIView) -> [BiliInteractiveAttributedLabel] {
            var all: [BiliInteractiveAttributedLabel] = []
            if let l = view as? BiliInteractiveAttributedLabel { all.append(l) }
            for sub in view.subviews { all.append(contentsOf: collectLabels(in: sub)) }
            return all
        }
        let interactiveLabels = collectLabels(in: cell.contentView)
        let bodyLabel = try XCTUnwrap(interactiveLabels.first(where: { ($0.accessibilityCustomActions?.isEmpty == false) }))
        let expandAction = try XCTUnwrap(bodyLabel.accessibilityCustomActions?.first)
        if let handler = expandAction.actionHandler {
            _ = handler(expandAction)
        } else {
            _ = expandAction.target?.perform(expandAction.selector, with: expandAction)
        }

        await Task.yield()
        try? await Task.sleep(nanoseconds: 40_000_000)
        tableView.layoutIfNeeded()
        let expandedSeeded = try XCTUnwrap(coordinator.seededHeightForTesting(commentID: 1))
        XCTAssertGreaterThan(expandedSeeded, collapsedSeeded + 80)
        let expandedCell = try XCTUnwrap(tableView.cellForRow(at: rowIndexPath))
        XCTAssertEqual(expandedCell.frame.height, expandedSeeded, accuracy: 1.0)
        _ = openedThreadReplyID
    }

    func testCommentsTableViewHostUsesPureUIKitAuxiliaryCellsWithZeroHostingViews() async throws {
        let suiteName = "PhaseNinePureUIKitAuxCellsTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let store = VideoDetailCommentsRenderStore()

        var selectedSorts: [CommentSort] = []
        var composerOpenCount = 0
        var retryCount = 0
        var loadMoreCount = 0
        var loadFoldedCount = 0
        let actions = VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: {},
            selectCommentSort: { sort in selectedSorts.append(sort) },
            retryComments: { retryCount += 1 },
            loadMoreComments: { loadMoreCount += 1 },
            loadFoldedComments: { loadFoldedCount += 1 },
            showReplies: { _ in },
            replyToComment: nil,
            openCommentComposer: { composerOpenCount += 1 },
            showAllComments: nil)
        let hostView = VideoDetailCommentsTableViewHost(
            store: store, actions: actions, style: .plain, horizontalPadding: 16, ownerMID: nil,
            diagnosticsMetricsID: "BV1pureUIKitAux",
            cellEnvironment: VideoDetailCommentsCellEnvironment(
                dependencies: dependencies, libraryStore: libraryStore, appTintColor: .pink,
                commentBodyCollapseLineLimit: 6, commentInlineReplyExpandThreshold: 3, commentLikeTarget: nil,
                commentTimestampJumpContext: nil, commentModerationContext: nil, commentActionCoordinator: nil,
                openAppURL: nil),
            context: VideoDetailCommentsPageContext(
                tab: .comments, topInset: 0, bottomInset: 40, minimumPlayerHeight: 56, standardHorizontalInset: 16,
                isActive: true, tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false,
                scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil))

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 740))
        let hostController = UIHostingController(rootView: hostView)
        window.rootViewController = hostController
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func settle() async {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            await Task.yield()
            try? await Task.sleep(nanoseconds: 40_000_000)
            window.layoutIfNeeded()
        }

        func assertZeroHostingViews(in root: UIView, context: String) {
            func walk(_ view: UIView) {
                let className = NSStringFromClass(type(of: view))
                XCTAssertFalse(
                    className.contains("UIHostingView") || className.contains("HostingView"),
                    "\(context): found unexpected SwiftUI hosting view \(className)")
                for sub in view.subviews { walk(sub) }
            }
            walk(root)
        }

        func collectControls(in view: UIView) -> [UIControl] {
            var all: [UIControl] = []
            if let control = view as? UIControl { all.append(control) }
            for sub in view.subviews { all.append(contentsOf: collectControls(in: sub)) }
            return all
        }

        // 1. Loading skeleton state
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [], state: .loading, selectedSort: .hot, didCompleteInitialLoad: false))
        await settle()
        let tableView = try XCTUnwrap(findTableView(in: hostController.view))
        tableView.layoutIfNeeded()
        XCTAssertTrue(tableView.cellForRow(at: IndexPath(row: 0, section: 0)) is VideoDetailCommentHeaderNativeTableViewCell)
        XCTAssertTrue(tableView.cellForRow(at: IndexPath(row: 1, section: 0)) is VideoDetailCommentSkeletonNativeTableViewCell)
        assertZeroHostingViews(in: tableView, context: "loading")

        // Header composer & sort actions
        let headerCell = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 0, section: 0)))
        let headerControls = collectControls(in: headerCell.contentView)
        let composerControl = try XCTUnwrap(headerControls.first(where: { $0.accessibilityIdentifier == "comments.header" }))
        let sortControl = try XCTUnwrap(headerControls.first(where: { $0.accessibilityIdentifier == "comments.sort" }))
        composerControl.sendActions(for: .touchUpInside)
        sortControl.sendActions(for: .touchUpInside)
        await settle()
        XCTAssertEqual(composerOpenCount, 1)
        XCTAssertEqual(selectedSorts, [.time])

        // 2. Empty state
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [], state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: false))
        await settle()
        let emptyCell = try XCTUnwrap(
            tableView.cellForRow(at: IndexPath(row: 1, section: 0)) as? VideoDetailCommentUnavailableNativeTableViewCell)
        XCTAssertEqual(emptyCell.accessibilityIdentifier, "comments.empty")
        assertZeroHostingViews(in: tableView, context: "empty")
        let emptyButton = try XCTUnwrap(collectControls(in: emptyCell.contentView).first(where: { !$0.isHidden }))
        emptyButton.sendActions(for: .touchUpInside)
        await settle()
        XCTAssertEqual(composerOpenCount, 2)

        // 3. Error state
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [], state: .failed("网络开小差"), selectedSort: .hot, didCompleteInitialLoad: true))
        await settle()
        let errorCell = try XCTUnwrap(
            tableView.cellForRow(at: IndexPath(row: 1, section: 0)) as? VideoDetailCommentUnavailableNativeTableViewCell)
        assertZeroHostingViews(in: tableView, context: "error")
        let retryButton = try XCTUnwrap(collectControls(in: errorCell.contentView).first(where: { !$0.isHidden }))
        retryButton.sendActions(for: .touchUpInside)
        await settle()
        XCTAssertEqual(retryCount, 1)

        // 4. Loaded state with .loadMore footer
        let sampleComment = Comment(
            rpid: 10, member: CommentMember(mid: "1", uname: "用户A", avatar: nil),
            content: CommentContent(message: "纯 UIKit 评论页测试"))
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [sampleComment], state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: true))
        await settle()
        XCTAssertTrue(tableView.cellForRow(at: IndexPath(row: 1, section: 0)) is VideoDetailCommentNativeTableViewCell)
        let loadMoreFooterCell = try XCTUnwrap(
            tableView.cellForRow(at: IndexPath(row: 2, section: 0)) as? VideoDetailCommentFooterNativeTableViewCell)
        assertZeroHostingViews(in: tableView, context: "loaded.loadMore")
        let loadMoreBeforeTap = loadMoreCount
        let loadMoreButton = try XCTUnwrap(
            collectControls(in: loadMoreFooterCell.contentView).first(where: { $0.accessibilityIdentifier == "comments.loadMore" }))
        loadMoreButton.sendActions(for: .touchUpInside)
        await settle()
        XCTAssertEqual(loadMoreCount, loadMoreBeforeTap + 1)

        // 5. Loaded state with .expandFolded footer (auto-expands on display and preserves manual tap fallback)
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [sampleComment], state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: false,
                foldCard: CommentFoldCard(bottomText: "展开折叠评论", pageSize: 20, offset: "fold")))
        await settle()
        let foldFooterCell = try XCTUnwrap(
            tableView.cellForRow(at: IndexPath(row: 2, section: 0)) as? VideoDetailCommentFooterNativeTableViewCell)
        assertZeroHostingViews(in: tableView, context: "loaded.expandFolded")
        XCTAssertGreaterThanOrEqual(loadFoldedCount, 1, "出现折叠评论卡片时应自动触发展开，无需手动点击")
        let loadFoldedBeforeTap = loadFoldedCount
        let expandFoldedButton = try XCTUnwrap(
            collectControls(in: foldFooterCell.contentView).first(where: { $0.accessibilityIdentifier == "comments.expandFolded" }))
        expandFoldedButton.sendActions(for: .touchUpInside)
        await settle()
        XCTAssertEqual(loadFoldedCount, loadFoldedBeforeTap + 1)

        // 6. Loaded state with .noMore footer
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [sampleComment], state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: false))
        await settle()
        XCTAssertTrue(tableView.cellForRow(at: IndexPath(row: 2, section: 0)) is VideoDetailCommentFooterNativeTableViewCell)
        assertZeroHostingViews(in: tableView, context: "loaded.noMore")
    }

    func testComposerPillPreservesSecondarySystemFillAlphaAndPhaseThreePerfOptimizationsWork() async throws {
        // 1. Composer capsule color parity with UIColor.secondarySystemFill (never opaque 1.0 gray)
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let expectedEnabledAlpha = UIColor.secondarySystemFill.resolvedColor(with: lightTraits).cgColor.alpha
        XCTAssertLessThan(expectedEnabledAlpha, 0.35)

        let headerCell = VideoDetailCommentHeaderNativeTableViewCell(style: .default, reuseIdentifier: "header-color")
        headerCell.configure(
            selectedSort: .hot, replyCountText: "404", isInputDisabled: false, disabledPlaceholder: nil,
            horizontalPadding: 16, contentSizeCategory: .large, onOpenCommentComposer: {}, selectSort: { _ in })
        func findControl(id: String, in view: UIView) -> UIControl? {
            if let c = view as? UIControl, c.accessibilityIdentifier == id { return c }
            for sub in view.subviews { if let found = findControl(id: id, in: sub) { return found } }
            return nil
        }
        let composer = try XCTUnwrap(findControl(id: "comments.header", in: headerCell.contentView))
        let enabledResolvedAlpha = try XCTUnwrap(composer.backgroundColor?.resolvedColor(with: lightTraits).cgColor.alpha)
        XCTAssertEqual(enabledResolvedAlpha, expectedEnabledAlpha, accuracy: 0.005)

        headerCell.configure(
            selectedSort: .hot, replyCountText: "404", isInputDisabled: true, disabledPlaceholder: "已关闭",
            horizontalPadding: 16, contentSizeCategory: .large, onOpenCommentComposer: {}, selectSort: { _ in })
        let disabledResolvedAlpha = try XCTUnwrap(composer.backgroundColor?.resolvedColor(with: lightTraits).cgColor.alpha)
        XCTAssertEqual(disabledResolvedAlpha, expectedEnabledAlpha * 0.65, accuracy: 0.005)

        // 2. Single-line fast-path text height matches UILabel.sizeThatFits
        let font = UIFont.systemFont(ofSize: 15)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        let shortAttr = NSAttributedString(
            string: "哈哈哈哈太强了", attributes: [.font: font, .paragraphStyle: style])
        let fastHeight = VideoDetailCommentNativeLayoutCalculator.measureAttributedTextHeight(
            shortAttr, width: 320, lineLimit: 6, lineBreakMode: .byTruncatingTail, lineBreakStrategy: .pushOut,
            fallbackLineHeight: font.lineHeight)
        let refLabel = UILabel()
        refLabel.numberOfLines = 6
        refLabel.lineBreakMode = .byTruncatingTail
        refLabel.lineBreakStrategy = .pushOut
        refLabel.attributedText = shortAttr
        let refHeight = max(
            ceil(refLabel.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)).height),
            ceil(font.lineHeight))
        XCTAssertEqual(fastHeight, refHeight, accuracy: 0.5)

        // 3. Coordinator single-subscription like sync + active viewport media preheat + signature skip
        let suiteName = "PhaseThreePerfTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let store = VideoDetailCommentsRenderStore()
        let likeTarget = try XCTUnwrap(
            CommentLikeTarget(oid: "998877", type: 1, referer: "https://www.bilibili.com/video/BV1perf"))
        let comment = Comment(
            rpid: 7701,
            member: CommentMember(mid: "11", uname: "测试用户", avatar: "https://i0.hdslb.com/bfs/face/test7701.jpg"),
            content: CommentContent(message: "测试点赞分发与预热"),
            like: 12,
            likeState: 0)
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: [comment], state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: false))
        let actions = VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: {}, selectCommentSort: { _ in }, retryComments: {}, loadMoreComments: {},
            showReplies: { _ in }, replyToComment: nil, openCommentComposer: {}, showAllComments: nil)
        let cellEnv = VideoDetailCommentsCellEnvironment(
            dependencies: dependencies, libraryStore: libraryStore, appTintColor: .pink,
            commentBodyCollapseLineLimit: 6, commentInlineReplyExpandThreshold: 3, commentLikeTarget: likeTarget,
            commentTimestampJumpContext: nil, commentModerationContext: nil, commentActionCoordinator: nil,
            openAppURL: nil)
        let hostView = VideoDetailCommentsTableViewHost(
            store: store, actions: actions, style: .plain, horizontalPadding: 16, ownerMID: nil,
            diagnosticsMetricsID: "BV1phase3perf", cellEnvironment: cellEnv,
            context: VideoDetailCommentsPageContext(
                tab: .comments, topInset: 0, bottomInset: 40, minimumPlayerHeight: 56, standardHorizontalInset: 16,
                isActive: true, tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false,
                scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil))

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let hostController = UIHostingController(rootView: hostView)
        window.rootViewController = hostController
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        window.setNeedsLayout()
        window.layoutIfNeeded()
        await Task.yield()
        try? await Task.sleep(nanoseconds: 50_000_000)
        window.layoutIfNeeded()

        let tableView = try XCTUnwrap(findTableView(in: hostController.view))
        let coordinator = try XCTUnwrap(tableView.delegate as? VideoDetailCommentsTableViewHost.Coordinator)
        XCTAssertEqual(coordinator.lastPrefetchBatchIDsForTesting, [7701])

        let cell = try XCTUnwrap(
            tableView.cellForRow(at: IndexPath(row: 1, section: 0)) as? VideoDetailCommentNativeTableViewCell)
        let accountScope =
            dependencies.sessionStore.credentialSnapshot(
                for: .interaction, multiAccountEnabled: libraryStore.multiAccountEnabled
            ).accountMID.map(String.init) ?? "guest"
        let likeKey = CommentLikeEntryKey(accountScope: accountScope, oid: likeTarget.oid, type: likeTarget.type, rpid: 7701)
        CommentLikeStateStore.shared.setOverride(CommentLikeDisplayState(isLiked: true, likeCount: 13), for: likeKey)
        await Task.yield()

        func findLabel(containing text: String, in view: UIView) -> UILabel? {
            if let l = view as? UILabel, (l.text ?? "").contains(text) { return l }
            for sub in view.subviews { if let found = findLabel(containing: text, in: sub) { return found } }
            return nil
        }
        XCTAssertNotNil(findLabel(containing: "13", in: cell.contentView))

        // Verify redundant configure with identical signature skips heavy UI work (no avatar URL so no pending asset)
        let noAvatarItem = VideoDetailCommentDisplayItem(
            comment: Comment(
                rpid: 7702, member: CommentMember(mid: "12", uname: "纯文本", avatar: nil),
                content: CommentContent(message: "短评")))
        let typography = VideoDetailCommentNativeTypographyCache(contentSizeCategory: .large)
        let layout = VideoDetailCommentNativeLayoutCalculator.measure(
            displayItem: noAvatarItem, isTextExpanded: false, tableWidth: 390, horizontalPadding: 16,
            likeButtonTrailingPadding: 0, style: .plain, ownerMID: nil, typography: typography,
            appTintUIColor: .systemPink, collapseLineLimit: 6, inlineReplyExpandThreshold: 3,
            videoDurationSeconds: nil, displayScale: 3)
        let standaloneCell = VideoDetailCommentNativeTableViewCell(style: .default, reuseIdentifier: "skip-test")
        standaloneCell.configure(
            displayItem: noAvatarItem, layout: layout, typography: typography, cellEnvironment: cellEnv,
            ownerMID: nil, displayScale: 3, longPressActionsEnabled: false, interactionAccountScope: "guest",
            showReplies: {}, showReplyInThread: { _ in }, replyToComment: nil, onExpandText: nil,
            onTranslationStateChanged: {})
        XCTAssertEqual(standaloneCell.configureSkipCountForTesting, 0)
        standaloneCell.configure(
            displayItem: noAvatarItem, layout: layout, typography: typography, cellEnvironment: cellEnv,
            ownerMID: nil, displayScale: 3, longPressActionsEnabled: false, interactionAccountScope: "guest",
            showReplies: {}, showReplyInThread: { _ in }, replyToComment: nil, onExpandText: nil,
            onTranslationStateChanged: {})
        XCTAssertEqual(standaloneCell.configureSkipCountForTesting, 1)
    }

    func testReplyAndDialogThreadTableViewHostUsesPureUIKitWithLinearTreeAndDialogModes() async throws {
        let suiteName = "PhaseNinePureUIKitThreadHostTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()

        let root = Comment(
            rpid: 100, member: CommentMember(mid: "1", uname: "楼主", avatar: nil),
            content: CommentContent(message: "这是一条主评论"), replyCount: 3)
        let reply1 = Comment(
            rpid: 101, rootID: 100, parentID: 100,
            member: CommentMember(mid: "2", uname: "一级回复者", avatar: nil),
            content: CommentContent(message: "第一条回复"), like: 5)
        let reply2 = Comment(
            rpid: 102, rootID: 100, parentID: 101,
            member: CommentMember(mid: "3", uname: "二级回复者", avatar: nil),
            content: CommentContent(message: "回复 @一级回复者 : 接话内容"), like: 2)
        let replyDisplays = [
            VideoDetailCommentReplyDisplayItem(
                id: 101, reply: reply1, display: VideoDetailCommentDisplayModel(comment: reply1), canShowDialog: false),
            VideoDetailCommentReplyDisplayItem(
                id: 102, reply: reply2, display: VideoDetailCommentDisplayModel(comment: reply2), canShowDialog: true),
        ]
        let repliesSnapshot = VideoDetailCommentThreadRepliesSnapshot(
            state: .loaded, replies: [reply1, reply2], replyDisplays: replyDisplays,
            hasMoreReplies: true, foldCard: nil, isLoadingFoldedReplies: false)

        var selectedSorts: [CommentSort] = []
        var openedDialogReplyID: Int?
        var loadMoreCount = 0
        var toggledCollapseID: Int?
        var focusedParentNodeID: Int?
        let likeTarget = try XCTUnwrap(
            CommentLikeTarget(oid: "556677", type: 1, referer: "https://www.bilibili.com/video/BV1thread"))
        let env = VideoDetailCommentThreadCellEnvironment(
            dependencies: dependencies, libraryStore: libraryStore, appTintColor: .pink, ownerMID: 1,
            commentLikeTarget: likeTarget, commentTimestampJumpContext: nil, commentModerationContext: nil,
            commentActionCoordinator: nil, openAppURL: nil, openVideoOwnerRoute: nil, replyToComment: nil,
            replyChainProvider: nil, reduceMotion: true)

        func assertZeroHostingViews(in rootView: UIView, context: String) {
            func walk(_ v: UIView) {
                let name = NSStringFromClass(type(of: v))
                XCTAssertFalse(
                    name.contains("UIHostingView") || name.contains("HostingView"),
                    "\(context): found unexpected SwiftUI hosting view \(name)")
                for sub in v.subviews { walk(sub) }
            }
            walk(rootView)
        }

        func collectControls(in view: UIView) -> [UIControl] {
            var all: [UIControl] = []
            if let c = view as? UIControl { all.append(c) }
            for sub in view.subviews { all.append(contentsOf: collectControls(in: sub)) }
            return all
        }

        let linearHost = VideoDetailCommentThreadTableViewHost(
            mode: .replies(
                rootComment: root, snapshot: repliesSnapshot, totalReplyCount: 3, selectedSort: .hot,
                isTreeMode: false, isLoadingAllForTree: false, treeProgress: 0, treeNodes: [], collapsedNodeIDs: [],
                highlightedReplyID: 102, anchorHighlightTrigger: 1, focusedNodeID: nil, focusScrollRevision: 0,
                scrollTargetID: 102, scrollRequestToken: 1, scrollAnimated: false,
                selectSort: { selectedSorts.append($0) },
                showDialog: { openedDialogReplyID = $0.id },
                onToggleCollapse: { toggledCollapseID = $0 },
                onFocusParent: { focusedParentNodeID = $0.id },
                reload: {}, loadMore: { loadMoreCount += 1 }, loadFolded: {}),
            horizontalPadding: 16, cellEnvironment: env)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 740))
        let hostController = UIHostingController(rootView: linearHost)
        window.rootViewController = hostController
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func settle() async {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            await Task.yield()
            try? await Task.sleep(nanoseconds: 40_000_000)
            window.layoutIfNeeded()
        }

        await settle()
        let tableView = try XCTUnwrap(findTableView(in: hostController.view) as? VideoDetailCommentThreadTableView)
        tableView.layoutIfNeeded()
        // rootComment(0) + sectionBand(1) + repliesHeader(2) + reply1(3) + reply2(4) + footerExpand(5)
        XCTAssertEqual(tableView.numberOfRows(inSection: 0), 6)
        XCTAssertTrue(tableView.cellForRow(at: IndexPath(row: 0, section: 0)) is VideoDetailCommentThreadItemNativeTableViewCell)
        XCTAssertTrue(tableView.cellForRow(at: IndexPath(row: 1, section: 0)) is VideoDetailCommentThreadBandNativeCell)
        XCTAssertTrue(tableView.cellForRow(at: IndexPath(row: 2, section: 0)) is VideoDetailCommentThreadHeaderNativeCell)
        XCTAssertTrue(tableView.cellForRow(at: IndexPath(row: 3, section: 0)) is VideoDetailCommentThreadItemNativeTableViewCell)
        XCTAssertTrue(tableView.cellForRow(at: IndexPath(row: 5, section: 0)) is VideoDetailCommentThreadFooterNativeCell)
        assertZeroHostingViews(in: tableView, context: "replies.linear")

        // Header sort action
        let headerCell = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 2, section: 0)))
        let sortButton = try XCTUnwrap(
            collectControls(in: headerCell.contentView).first(where: { $0.accessibilityIdentifier == "comments.sort" }))
        sortButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(selectedSorts, [.time])

        // Dialog button on reply2
        let reply2Cell = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 4, section: 0)))
        let dialogButton = try XCTUnwrap(
            collectControls(in: reply2Cell.contentView).first(where: { $0.accessibilityLabel == "查看对话" }))
        dialogButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(openedDialogReplyID, 102)

        // Footer load more button
        let footerCell = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 5, section: 0)))
        let loadMoreBtn = try XCTUnwrap(
            collectControls(in: footerCell.contentView).first(where: { $0.accessibilityIdentifier == "comments.replies.loadMore" }))
        loadMoreBtn.sendActions(for: .touchUpInside)
        XCTAssertEqual(loadMoreCount, 1)

        // External CommentLikeStateStore single-subscription sync
        let accountScope =
            dependencies.sessionStore.credentialSnapshot(
                for: .interaction, multiAccountEnabled: libraryStore.multiAccountEnabled
            ).accountMID.map(String.init) ?? "guest"
        let likeKey = CommentLikeEntryKey(accountScope: accountScope, oid: likeTarget.oid, type: likeTarget.type, rpid: 101)
        CommentLikeStateStore.shared.setOverride(CommentLikeDisplayState(isLiked: true, likeCount: 6), for: likeKey)
        await Task.yield()
        let reply1Cell = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 3, section: 0)))
        func findLabel(containing text: String, in view: UIView) -> UILabel? {
            if let l = view as? UILabel, (l.text ?? "").contains(text) { return l }
            for sub in view.subviews { if let found = findLabel(containing: text, in: sub) { return found } }
            return nil
        }
        XCTAssertNotNil(findLabel(containing: "6", in: reply1Cell.contentView))

        // Tree mode with collapse & focusParent
        let treeCoordinator = CommentReplyTreeCoordinator(initialMode: .tree)
        // Overlapping pages can supply the same reply twice.
        let overlapping = VideoDetailCommentThreadRepliesSnapshot(
            state: .loaded, replies: [reply1, reply2, reply1], replyDisplays: replyDisplays + [replyDisplays[0]],
            hasMoreReplies: true, foldCard: nil, isLoadingFoldedReplies: false)
        let nodes = treeCoordinator.visibleNodes(replies: overlapping.replies, rootID: 100, blockedMIDs: [])
        XCTAssertEqual(nodes.map(\.id), [101, 102])
        hostController.rootView = VideoDetailCommentThreadTableViewHost(
            mode: .replies(
                rootComment: root, snapshot: overlapping, totalReplyCount: 3, selectedSort: .hot,
                isTreeMode: true, isLoadingAllForTree: false, treeProgress: 1.0, treeNodes: nodes, collapsedNodeIDs: [],
                highlightedReplyID: nil, anchorHighlightTrigger: 0, focusedNodeID: nil, focusScrollRevision: 0,
                scrollTargetID: nil, scrollRequestToken: 0, scrollAnimated: false,
                selectSort: { selectedSorts.append($0) },
                showDialog: { openedDialogReplyID = $0.id },
                onToggleCollapse: { toggledCollapseID = $0 },
                onFocusParent: { focusedParentNodeID = $0.id },
                reload: {}, loadMore: { loadMoreCount += 1 }, loadFolded: {}),
            horizontalPadding: 16, cellEnvironment: env)
        await settle()
        assertZeroHostingViews(in: tableView, context: "replies.tree")
        let treeRow1 = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 3, section: 0)))
        let collapseControl = try XCTUnwrap(
            collectControls(in: treeRow1.contentView).first(where: {
                ($0 as? UIButton)?.configuration?.title == "收起"
            }))
        collapseControl.sendActions(for: .touchUpInside)
        XCTAssertEqual(toggledCollapseID, 101)

        let treeRow2 = try XCTUnwrap(tableView.cellForRow(at: IndexPath(row: 4, section: 0)))
        let focusParentControl = try XCTUnwrap(
            collectControls(in: treeRow2.contentView).first(where: {
                ($0 as? UIButton)?.configuration?.title == "父评论"
            }))
        focusParentControl.sendActions(for: .touchUpInside)
        XCTAssertEqual(focusedParentNodeID, 102)

        // Dialog mode
        let dialogItems = [
            VideoDetailCommentDialogDisplayItem(reply: reply1),
            VideoDetailCommentDialogDisplayItem(reply: reply2),
        ]
        let dialogSnapshot = VideoDetailCommentThreadDialogSnapshot(state: .loaded, items: dialogItems, hasMore: false)
        hostController.rootView = VideoDetailCommentThreadTableViewHost(
            mode: .dialog(
                rootComment: root, focusReply: reply2, snapshot: dialogSnapshot,
                scrollTargetID: 102, scrollRequestToken: 2, scrollAnimated: false,
                reload: {}, loadMore: {}),
            horizontalPadding: 16, cellEnvironment: env)
        await settle()
        // rootComment(0) + sectionBand(1) + dialogHeader(2) + dialogReply1(3) + dialogReply2(4)
        XCTAssertEqual(tableView.numberOfRows(inSection: 0), 5)
        XCTAssertTrue(tableView.cellForRow(at: IndexPath(row: 2, section: 0)) is VideoDetailCommentThreadHeaderNativeCell)
        XCTAssertTrue(tableView.cellForRow(at: IndexPath(row: 4, section: 0)) is VideoDetailCommentThreadItemNativeTableViewCell)
        assertZeroHostingViews(in: tableView, context: "dialog")
    }

    func testCommentPaginationTriggerPolicyAndIncrementalStoreReuseEliminateFullRebuilds() {
        // 1. Predictive pagination trigger policy for main comments
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldTriggerMainListEarlyLoadMore(
                rowIndex: 10, totalRowCount: 22, commentCount: 20, hasMoreComments: true,
                isLoadingMore: false, consecutiveFailures: 0, isActive: true))
        XCTAssertTrue(
            VideoDetailCommentPaginationTriggerPolicy.shouldTriggerMainListEarlyLoadMore(
                rowIndex: 16, totalRowCount: 22, commentCount: 20, hasMoreComments: true,
                isLoadingMore: false, consecutiveFailures: 0, isActive: true))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldTriggerMainListEarlyLoadMore(
                rowIndex: 18, totalRowCount: 22, commentCount: 20, hasMoreComments: true,
                isLoadingMore: false, consecutiveFailures: 1, isActive: true))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldTriggerMainListEarlyLoadMore(
                rowIndex: 18, totalRowCount: 22, commentCount: 20, hasMoreComments: true,
                isLoadingMore: false, consecutiveFailures: 0, isActive: false))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldTriggerMainListEarlyLoadMore(
                rowIndex: 4, totalRowCount: 6, commentCount: 4, hasMoreComments: true,
                isLoadingMore: false, consecutiveFailures: 0, isActive: true))

        // 2. Predictive auto-pagination trigger policy for reply & dialog threads
        XCTAssertTrue(
            VideoDetailCommentPaginationTriggerPolicy.shouldTriggerThreadAutoLoadMore(
                rowIndex: 19, totalRowCount: 24, replyCount: 20, hasMore: true,
                isLoading: false, isFailed: false, isTreeLoadingAll: false))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldTriggerThreadAutoLoadMore(
                rowIndex: 19, totalRowCount: 24, replyCount: 20, hasMore: true,
                isLoading: false, isFailed: false, isTreeLoadingAll: true))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldTriggerThreadAutoLoadMore(
                rowIndex: 19, totalRowCount: 24, replyCount: 20, hasMore: true,
                isLoading: false, isFailed: true, isTreeLoadingAll: false))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldTriggerThreadAutoLoadMore(
                rowIndex: 4, totalRowCount: 6, replyCount: 2, hasMore: true,
                isLoading: false, isFailed: false, isTreeLoadingAll: false))

        // 2b. Auto-expand foldCard trigger policies for main list and reply threads
        let foldCard1 = CommentFoldCard(bottomText: "展开更多评论", pageSize: 20, offset: "fold-1")
        let foldCard2 = CommentFoldCard(bottomText: "展开更多评论", pageSize: 20, offset: "fold-2")
        let emptyFoldCard = CommentFoldCard(bottomText: "展开更多评论", pageSize: 20, offset: "")
        XCTAssertTrue(
            VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandMainListFoldCard(
                hasMoreComments: false, foldCard: foldCard1, isLoadingMore: false, isLoadingFoldedComments: false,
                isLoadMoreFailed: false, lastRequestedOffset: nil, isActive: true))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandMainListFoldCard(
                hasMoreComments: false, foldCard: foldCard1, isLoadingMore: false, isLoadingFoldedComments: false,
                isLoadMoreFailed: false, lastRequestedOffset: "fold-1", isActive: true))
        XCTAssertTrue(
            VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandMainListFoldCard(
                hasMoreComments: false, foldCard: foldCard2, isLoadingMore: false, isLoadingFoldedComments: false,
                isLoadMoreFailed: false, lastRequestedOffset: "fold-1", isActive: true))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandMainListFoldCard(
                hasMoreComments: true, foldCard: foldCard1, isLoadingMore: false, isLoadingFoldedComments: false,
                isLoadMoreFailed: false, lastRequestedOffset: nil, isActive: true))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandMainListFoldCard(
                hasMoreComments: false, foldCard: foldCard1, isLoadingMore: false, isLoadingFoldedComments: false,
                isLoadMoreFailed: true, lastRequestedOffset: nil, isActive: true))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandMainListFoldCard(
                hasMoreComments: false, foldCard: foldCard1, isLoadingMore: false, isLoadingFoldedComments: false,
                isLoadMoreFailed: false, lastRequestedOffset: nil, isActive: false))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandMainListFoldCard(
                hasMoreComments: false, foldCard: emptyFoldCard, isLoadingMore: false, isLoadingFoldedComments: false,
                isLoadMoreFailed: false, lastRequestedOffset: nil, isActive: true))
        XCTAssertTrue(
            VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandThreadFoldCard(
                hasMoreReplies: false, foldCard: foldCard1, isLoading: false, isLoadingFoldedReplies: false,
                isFailed: false, isTreeLoadingAll: false, lastRequestedOffset: nil))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandThreadFoldCard(
                hasMoreReplies: false, foldCard: foldCard1, isLoading: false, isLoadingFoldedReplies: false,
                isFailed: false, isTreeLoadingAll: false, lastRequestedOffset: "fold-1"))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandThreadFoldCard(
                hasMoreReplies: false, foldCard: foldCard1, isLoading: false, isLoadingFoldedReplies: false,
                isFailed: false, isTreeLoadingAll: true, lastRequestedOffset: nil))

        // 2c. Bottom proximity detection & stale loadMore token self-healing
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.isNearBottom(
                contentOffsetY: 100, contentHeight: 2000, boundsHeight: 700, bottomInset: 40))
        XCTAssertTrue(
            VideoDetailCommentPaginationTriggerPolicy.isNearBottom(
                contentOffsetY: 1120, contentHeight: 2000, boundsHeight: 700, bottomInset: 40))
        XCTAssertFalse(
            VideoDetailCommentPaginationTriggerPolicy.shouldAllowLoadMoreRetryAfterStaleToken(elapsedSinceRequest: 0.2))
        XCTAssertTrue(
            VideoDetailCommentPaginationTriggerPolicy.shouldAllowLoadMoreRetryAfterStaleToken(elapsedSinceRequest: 0.6))

        // 3. VideoDetailCommentsRenderStore.update incremental prefix reuse
        let commentsStore = VideoDetailCommentsRenderStore()
        let detail = VideoItem(
            bvid: "BV1incReuse", aid: 1001, title: "测试视频", pic: nil, desc: nil, duration: 120, pubdate: nil,
            owner: nil, stat: nil, cid: 2001, pages: nil, dimension: nil, ugcSeason: nil)
        let page1 = (1...20).map { idx in
            Comment(rpid: idx, content: CommentContent(message: "第 \(idx) 条评论"))
        }
        commentsStore.update(
            detail: detail, comments: page1, state: .loaded, loadMoreState: .idle,
            selectedSort: .hot, didCompleteInitialLoad: true, hasMoreComments: true)
        XCTAssertEqual(commentsStore.commentItems.count, 20)
        let firstItemSnapshot = commentsStore.commentItems[0]

        // Loading state transition with same comments buffer preserves items cleanly
        commentsStore.update(
            detail: detail, comments: page1, state: .loaded, loadMoreState: .loading,
            selectedSort: .hot, didCompleteInitialLoad: true, hasMoreComments: true)
        XCTAssertEqual(commentsStore.commentItems.count, 20)
        XCTAssertEqual(commentsStore.commentItems[0], firstItemSnapshot)

        // Pagination append reuses prefix 0..<20 and appends 21...30
        let page2 = page1 + (21...30).map { idx in
            Comment(rpid: idx, content: CommentContent(message: "第 \(idx) 条评论"))
        }
        commentsStore.update(
            detail: detail, comments: page2, state: .loaded, loadMoreState: .loaded,
            selectedSort: .hot, didCompleteInitialLoad: true, hasMoreComments: false)
        XCTAssertEqual(commentsStore.commentItems.count, 30)
        XCTAssertEqual(commentsStore.commentItems[0], firstItemSnapshot)
        XCTAssertEqual(commentsStore.commentItems[29].id, 30)

        // 4. VideoDetailCommentThreadRenderStore.replyDisplays incremental reuse builds only delta
        let threadStore = VideoDetailCommentThreadRenderStore()
        let root = Comment(rpid: 900, content: CommentContent(message: "楼主"))
        let repliesPage1 = (1...20).map { idx in
            Comment(rpid: 1000 + idx, rootID: 900, parentID: 900, content: CommentContent(message: "回复 \(idx)"))
        }
        let firstBuilt = threadStore.replyDisplays(for: root, replies: repliesPage1)
        XCTAssertEqual(firstBuilt.count, 20)
        XCTAssertEqual(threadStore.replyDisplayBuildItemCountForTesting, 20)

        // Exact cache hit builds 0 new items
        _ = threadStore.replyDisplays(for: root, replies: repliesPage1)
        XCTAssertEqual(threadStore.replyDisplayBuildItemCountForTesting, 20)

        // Appending 10 more replies builds ONLY 10 new display items (total 30, not 50)
        let repliesPage2 = repliesPage1 + (21...30).map { idx in
            Comment(rpid: 1000 + idx, rootID: 900, parentID: 900, content: CommentContent(message: "回复 \(idx)"))
        }
        let secondBuilt = threadStore.replyDisplays(for: root, replies: repliesPage2)
        XCTAssertEqual(secondBuilt.count, 30)
        XCTAssertEqual(threadStore.replyDisplayBuildItemCountForTesting, 30)

        // 5. Render cache count limit expanded to 480 while maintaining 24 MiB memory cap
        XCTAssertEqual(BiliEmoteCacheBudget.renderCountLimit, 480)
        XCTAssertEqual(BiliEmoteCacheBudget.renderCostLimit, 24 * 1024 * 1024)
    }

    func testCommentSheetSoftTopEdgeEffectTextHeightCacheAndPrefetchPrewarm() async throws {
        // 1. Multi-line text height cache hit
        VideoDetailCommentNativeLayoutCalculator.clearTextHeightCache()
        let hitsBefore = VideoDetailCommentNativeLayoutCalculator.textHeightCacheHitCountForTesting
        let font = UIFont.systemFont(ofSize: 15)
        let multiAttr = NSAttributedString(
            string: "第一行多行评论正文内容测试\n第二行多行评论正文内容测试\n第三行多行评论正文内容测试",
            attributes: [.font: font])
        let h1 = VideoDetailCommentNativeLayoutCalculator.measureAttributedTextHeight(
            multiAttr, width: 300, lineLimit: 6, lineBreakMode: .byWordWrapping, lineBreakStrategy: .pushOut,
            fallbackLineHeight: font.lineHeight, cacheKey: "unit-multiline-1")
        let h2 = VideoDetailCommentNativeLayoutCalculator.measureAttributedTextHeight(
            multiAttr, width: 300, lineLimit: 6, lineBreakMode: .byWordWrapping, lineBreakStrategy: .pushOut,
            fallbackLineHeight: font.lineHeight, cacheKey: "unit-multiline-1")
        XCTAssertEqual(h1, h2, accuracy: 0.01)
        XCTAssertEqual(VideoDetailCommentNativeLayoutCalculator.textHeightCacheHitCountForTesting, hitsBefore + 1)

        // 2. Plain vs rich BiliEmoteRenderInput cacheKey prefix isolation
        let plainInput = BiliEmoteRenderInput(
            content: CommentContent(message: "测试文本"), inlineEmotes: [:], plainText: nil, baseFont: font,
            textColor: CommentPalette.bodyTextUI, accentColor: .systemPink, linkColor: .systemPink,
            leadingName: nil, leadingNameColor: CommentPalette.previewAuthorNameUI, leadingNameFont: nil,
            emoteSize: 20, lineLimit: 6, lineSpacing: 3)
        let richInput = BiliEmoteRenderInput(
            content: CommentContent(message: "测试文本"), inlineEmotes: [:], plainText: nil, baseFont: font,
            textColor: CommentPalette.bodyTextUI, accentColor: .systemPink, linkColor: .systemPink,
            leadingName: "作者", leadingNameColor: CommentPalette.previewAuthorNameUI, leadingNameFont: font,
            emoteSize: 20, lineLimit: 6, lineSpacing: 3)
        XCTAssertTrue(plainInput.cacheKey.hasPrefix("P\u{1f}"))
        XCTAssertTrue(richInput.cacheKey.hasPrefix("R\u{1f}"))
        XCTAssertNotEqual(plainInput.cacheKey, richInput.cacheKey)

        // 3. Comment reply sheet pure UIKit UITableView enforces .soft top scroll edge effect
        let suiteName = "PhaseFiveSoftEdgeTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let root = Comment(rpid: 1, content: CommentContent(message: "主评"))
        let snap = VideoDetailCommentThreadRepliesSnapshot(
            state: .loaded, replies: [], replyDisplays: [], hasMoreReplies: false, foldCard: nil,
            isLoadingFoldedReplies: false)
        let env = VideoDetailCommentThreadCellEnvironment(
            dependencies: dependencies, libraryStore: libraryStore, appTintColor: .pink, ownerMID: nil,
            commentLikeTarget: nil, commentTimestampJumpContext: nil, commentModerationContext: nil,
            commentActionCoordinator: nil, openAppURL: nil, openVideoOwnerRoute: nil, replyToComment: nil,
            replyChainProvider: nil, reduceMotion: true)
        let threadHost = VideoDetailCommentThreadTableViewHost(
            mode: .replies(
                rootComment: root, snapshot: snap, totalReplyCount: 0, selectedSort: .hot, isTreeMode: false,
                isLoadingAllForTree: false, treeProgress: 0, treeNodes: [], collapsedNodeIDs: [],
                highlightedReplyID: nil, anchorHighlightTrigger: 0, focusedNodeID: nil, focusScrollRevision: 0,
                scrollTargetID: nil, scrollRequestToken: 0, scrollAnimated: false, selectSort: { _ in },
                showDialog: { _ in }, onToggleCollapse: { _ in }, onFocusParent: { _ in }, reload: {}, loadMore: {},
                loadFolded: {}),
            horizontalPadding: 16, cellEnvironment: env)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        let hostVC = UIHostingController(rootView: threadHost)
        window.rootViewController = hostVC
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        await Task.yield()
        let threadTable = try XCTUnwrap(findTableView(in: hostVC.view) as? VideoDetailCommentThreadTableView)
        XCTAssertEqual(threadTable.topEdgeEffect.style, .soft)
        XCTAssertFalse(threadTable.topEdgeEffect.isHidden)

        // 4. Prefetch prewarm policy budget bounds
        XCTAssertEqual(VideoDetailCommentHeightSeedingPolicy.prefetchMaxPrewarmRows, 2)
        XCTAssertLessThanOrEqual(VideoDetailCommentHeightSeedingPolicy.prefetchFrameBudgetSeconds, 0.0025)
    }

    func testDynamicCommentsSheetNativeHostUsesPureUIKitTableViewWithSoftTopEdgeEffect() async throws {
        let suiteName = "PhaseSixDynamicCommentsPureUIKitTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let dependencies = AppDependencies()
        let viewModel = DynamicCommentsViewModel(
            commentOID: "90001", commentType: 17, replyCount: 12, api: dependencies.api)

        let host = DynamicCommentsSheetNativeHost(
            viewModel: viewModel,
            ownerMID: 42,
            diagnosticsMetricsID: "dyn:test",
            selectSort: { _ in },
            showReplies: { _ in },
            showReplyInThread: { _, _ in },
            openCommentComposer: {},
            replyToComment: { _, _ in }
        )
        .environmentObject(dependencies)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let hostVC = UIHostingController(rootView: host)
        window.rootViewController = hostVC
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        window.layoutIfNeeded()
        await Task.yield()
        try? await Task.sleep(nanoseconds: 50_000_000)
        window.layoutIfNeeded()

        let tableView = try XCTUnwrap(findTableView(in: hostVC.view) as? VideoDetailCommentsTableView)
        XCTAssertEqual(tableView.accessibilityIdentifier, "dynamic.comments.scroll")
        XCTAssertEqual(tableView.contentInsetAdjustmentBehavior, .automatic)
        XCTAssertEqual(tableView.topEdgeEffect.style, .soft)
        XCTAssertFalse(tableView.topEdgeEffect.isHidden)

        // Ensure zero SwiftUI hosting views exist inside the dynamic comments UITableView
        func walk(_ view: UIView) {
            let className = NSStringFromClass(type(of: view))
            XCTAssertFalse(
                className.contains("UIHostingView") || className.contains("HostingView"),
                "Dynamic comments UITableView must contain zero SwiftUI hosting views, found \(className)")
            for sub in view.subviews { walk(sub) }
        }
        walk(tableView)

        // Verify O(1) display model bridge preserves all fields
        let sample = Comment(
            rpid: 501, member: CommentMember(mid: "42", uname: "动态作者", avatar: "https://i0.hdslb.com/bfs/face/a.jpg"),
            content: CommentContent(message: "动态评论测试"), like: 88, replyCount: 4, likeState: 1, isPinned: true,
            isUpLiked: true)
        let dynamicDisplay = DynamicCommentRowDisplayModel(comment: sample)
        let bridged = VideoDetailCommentDisplayModel(from: dynamicDisplay)
        XCTAssertEqual(bridged.authorName, dynamicDisplay.authorName)
        XCTAssertEqual(bridged.timeText, dynamicDisplay.timeText)
        XCTAssertEqual(bridged.likeText, dynamicDisplay.likeText)
        XCTAssertEqual(bridged.isLiked, dynamicDisplay.isLiked)
        XCTAssertEqual(bridged.isPinned, dynamicDisplay.isPinned)
        XCTAssertEqual(bridged.visibleReplyCount, dynamicDisplay.visibleReplyCount)
    }

    func testCommentPictureLayoutAndPrefetchAcrossWidthsAndCounts() throws {
        let images = (0..<10).map { index in
            DynamicImageItem(url: "https://i0.hdslb.com/bfs/new_dyn/grid_\(index).jpg", width: 800, height: 800, size: nil)
        }
        let invalid = DynamicImageItem(url: "", width: nil, height: nil, size: nil)
        for width: CGFloat in [120, 132, 320] {
            for count in 0...10 {
                let pictures = Array(images.prefix(count))
                let items = CompactDynamicImageDisplayItems.make(from: pictures)
                let layout = CommentPictureLayout.make(items: items, bodyWidth: width, singleWidth: min(132, width))
                XCTAssertEqual(layout.frames.count, min(9, count))
                if count == 0 {
                    XCTAssertEqual(layout.size, .zero)
                } else if count == 1 {
                    XCTAssertEqual(layout.size.width, min(132, width))
                    XCTAssertEqual(CommentPictureLayout.make(items: items, bodyWidth: width, singleWidth: 132).size.width, 132)
                } else {
                    let gridWidth = min(width, 300)
                    XCTAssertEqual(layout.size.width, gridWidth)
                    let last = try XCTUnwrap(layout.frames.last)
                    XCTAssertEqual(last.maxX, gridWidth, accuracy: 0.001)
                    XCTAssertEqual(last.maxY, layout.size.height, accuracy: 0.001)
                    if count == 3 { XCTAssertEqual(layout.frames[0].height, layout.size.height) }
                    if count == 7 { XCTAssertEqual(last.width, gridWidth) }
                    if count == 5 || count == 8 { XCTAssertEqual(last.width, (gridWidth - 4) / 2) }
                }
                for scale: CGFloat in [2, 3] {
                    let comment = Comment(rpid: 1, content: CommentContent(message: "图", pictures: [invalid] + pictures))
                    let requests = VideoDetailCommentTablePrefetchPolicy.extractAlignedPictureRequests(
                        from: [comment, comment], bodyWidth: width, displayScale: scale)
                    let tiles = layout.tiles(items: items, scale: scale).prefix(4)
                    XCTAssertEqual(requests.count, tiles.count)
                    for (request, tile) in zip(requests, tiles) {
                        XCTAssertEqual(request.source.url, tile.primaryURL)
                        XCTAssertEqual(request.targetPixelSize, tile.targetPixelSize)
                    }
                }
            }
        }
    }

    func testCommentAvatarAndMosaicPicturePrefetchMatchesDisplayTileCacheKeysExactly() throws {
        let avatarURL = "https://i0.hdslb.com/bfs/face/align-avatar.jpg"
        let singlePic = DynamicImageItem(
            url: "https://i0.hdslb.com/bfs/new_dyn/single-align.jpg", width: 800, height: 1200, size: nil)
        let multiPics = [
            DynamicImageItem(url: "https://i0.hdslb.com/bfs/new_dyn/m1.jpg", width: 800, height: 600, size: nil),
            DynamicImageItem(url: "https://i0.hdslb.com/bfs/new_dyn/m2.jpg", width: 800, height: 600, size: nil),
        ]
        let singleComment = Comment(
            rpid: 3001, member: CommentMember(mid: "1", uname: "甲", avatar: avatarURL),
            content: CommentContent(message: "单图评论", pictures: [singlePic]))
        let multiComment = Comment(
            rpid: 3002, member: CommentMember(mid: "2", uname: "乙", avatar: nil),
            content: CommentContent(message: "双图评论", pictures: multiPics))

        // 1. Avatar prefetch URL & pixel size exactly matches cell avatarRequest
        let batch = VideoDetailCommentTablePrefetchPolicy.extractMedia(from: [singleComment])
        let displayAvatarReq = VideoDetailCommentTablePrefetchPolicy.avatarRequest(for: avatarURL)
        XCTAssertEqual(batch.avatarSources.first?.url, displayAvatarReq.primaryURL)
        XCTAssertEqual(displayAvatarReq.targetPixelSize, VideoDetailCommentTablePrefetchPolicy.avatarTargetPixelSize)

        // 2. Picture prefetch URL & targetPixelSize exactly matches VideoDetailCommentNativeLayoutCalculator tiles
        let tableWidth: CGFloat = 390
        let hPad: CGFloat = 16
        let displayScale: CGFloat = 3
        let bodyWidth = tableWidth - hPad * 2 - CommentRowMetrics.contentLeadingOffset
        let typography = VideoDetailCommentNativeTypographyCache(contentSizeCategory: .large)

        let singleLayout = VideoDetailCommentNativeLayoutCalculator.measure(
            displayItem: VideoDetailCommentDisplayItem(comment: singleComment),
            isTextExpanded: false, tableWidth: tableWidth, horizontalPadding: hPad, likeButtonTrailingPadding: 0,
            style: .plain, ownerMID: nil, typography: typography, appTintUIColor: .systemPink,
            collapseLineLimit: 6, inlineReplyExpandThreshold: 3, videoDurationSeconds: nil, displayScale: displayScale)
        let multiLayout = VideoDetailCommentNativeLayoutCalculator.measure(
            displayItem: VideoDetailCommentDisplayItem(comment: multiComment),
            isTextExpanded: false, tableWidth: tableWidth, horizontalPadding: hPad, likeButtonTrailingPadding: 0,
            style: .plain, ownerMID: nil, typography: typography, appTintUIColor: .systemPink,
            collapseLineLimit: 6, inlineReplyExpandThreshold: 3, videoDurationSeconds: nil, displayScale: displayScale)

        let prefetched = VideoDetailCommentTablePrefetchPolicy.extractAlignedPictureRequests(
            from: [singleComment, multiComment], bodyWidth: bodyWidth, displayScale: displayScale)
        XCTAssertEqual(prefetched.count, 3)

        let singleTile = try XCTUnwrap(singleLayout.pictureTiles.first)
        XCTAssertEqual(prefetched[0].source.url, singleTile.primaryURL)
        XCTAssertEqual(prefetched[0].targetPixelSize, singleTile.targetPixelSize)

        XCTAssertEqual(multiLayout.pictureTiles.count, 2)
        XCTAssertEqual(prefetched[1].source.url, multiLayout.pictureTiles[0].primaryURL)
        XCTAssertEqual(prefetched[1].targetPixelSize, multiLayout.pictureTiles[0].targetPixelSize)
        XCTAssertEqual(prefetched[2].source.url, multiLayout.pictureTiles[1].primaryURL)
        XCTAssertEqual(prefetched[2].targetPixelSize, multiLayout.pictureTiles[1].targetPixelSize)
    }

    func testSharedCommentPictureTileControlRendersBadgesOverflowAndResetsCleanly() throws {
        let images = (0..<11).map { idx in
            DynamicImageItem(
                url: "https://i0.hdslb.com/bfs/new_dyn/shared_\(idx).jpg", width: 800, height: 800, size: nil)
        }
        let items = CompactDynamicImageDisplayItems.make(from: images)
        let group = ZoomyImagePreviewGroup()
        let tile = VideoDetailCommentNativePictureTileControl()
        let stubImage = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { ctx in
            UIColor.systemGreen.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        tile.setImageLoaderForTesting(
            BiliNativeRemoteImageLoader(
                memoryLookup: { _, _, _ in stubImage },
                asyncFetch: { _, _, _, _ in nil }))

        XCTAssertEqual(tile.placeholderIconView.tintColor, .tertiaryLabel)
        XCTAssertEqual(tile.accessibilityTraits, [.button, .image])

        let overflowSpec = VideoDetailCommentNativePictureTileFactory.makeSpec(
            item: items[8], totalCount: items.count,
            frame: CGRect(x: 0, y: 0, width: 84, height: 84), cornerRadius: 0, scale: 3)
        let customFont = UIFont.systemFont(ofSize: 21, weight: .bold)
        tile.configure(spec: overflowSpec, displayScale: 3, plusBadgeFont: customFont, previewGroup: group)
        tile.layoutIfNeeded()

        XCTAssertFalse(tile.isHidden)
        XCTAssertEqual(tile.overflowLabel.text, "+2")
        XCTAssertEqual(tile.overflowLabel.font, customFont)
        XCTAssertFalse(tile.overflowLabel.isHidden)
        XCTAssertTrue(tile.badgePill.isHidden)
        XCTAssertNotNil(tile.imageView.image)
        XCTAssertTrue(tile.placeholderIconView.isHidden)
        XCTAssertEqual(tile.accessibilityLabel, "第 9 张图片，共 11 张")

        tile.reset()
        XCTAssertTrue(tile.isHidden)
        XCTAssertEqual(tile.currentItemID, "")
        XCTAssertNil(tile.imageView.image)
        XCTAssertFalse(tile.placeholderIconView.isHidden)
        XCTAssertTrue(tile.badgePill.isHidden)
        XCTAssertTrue(tile.overflowLabel.isHidden)
        XCTAssertEqual(tile.alpha, 1)
    }

    func testSharedCommentContextMenuBuilderAlignsFreeCopyAndSupportsReplyChain() {
        let comment = Comment(
            rpid: 8801,
            member: CommentMember(mid: "42", uname: "测试用户", avatar: nil),
            content: CommentContent(message: "这是一条用于验证共享菜单的评论"))
        let coordinator = CommentActionCoordinator()
        var repliedComment: Comment?
        var chainInvoked = false

        let config = VideoDetailCommentNativeContextMenuBuilder.makeConfiguration(
            for: comment,
            replyToComment: { repliedComment = $0 },
            moderationContext: nil,
            coordinator: coordinator,
            replyChainProvider: { target in
                chainInvoked = true
                return [target]
            })
        XCTAssertNotNil(config)

        let menu = VideoDetailCommentNativeContextMenuBuilder.makeMenu(
            for: comment,
            copyText: "这是一条用于验证共享菜单的评论",
            replyToComment: { repliedComment = $0 },
            moderationContext: nil,
            coordinator: coordinator,
            replyChainProvider: { target in
                chainInvoked = true
                return [target]
            })
        let actions = menu.children.flatMap { element -> [UIAction] in
            if let inline = element as? UIMenu {
                return inline.children.compactMap { $0 as? UIAction }
            }
            return (element as? UIAction).map { [$0] } ?? []
        }
        let titles = actions.map(\.title)
        XCTAssertTrue(titles.contains("回复"))
        XCTAssertTrue(titles.contains("复制评论"))
        XCTAssertTrue(titles.contains("自由选择与过滤"))
        XCTAssertFalse(titles.contains("自由选择文字"))
        XCTAssertTrue(titles.contains(CommentContextMenuPolicy.saveCommentShareCardTitle))

        let freeCopyAction = actions.first { $0.title == "自由选择与过滤" }
        XCTAssertEqual(freeCopyAction?.image, UIImage(systemName: "text.viewfinder"))
        XCTAssertNil(repliedComment)
        XCTAssertFalse(chainInvoked)
    }

    func testMeasuredCommentLayoutLRUCacheRefreshesRecencyAndEvictsOldestEntries() {
        XCTAssertEqual(VideoDetailCommentMeasuredLayoutCache<Int>.defaultMaxEntries, 160)

        var cache = VideoDetailCommentMeasuredLayoutCache<String>(maxEntries: 3)
        cache.setValue("a", forKey: 1)
        cache.setValue("b", forKey: 2)
        cache.setValue("c", forKey: 3)
        XCTAssertEqual(cache.count, 3)
        XCTAssertEqual(cache.keysInRecencyOrder, [1, 2, 3])

        // Accessing key 1 refreshes its recency so key 2 becomes oldest.
        XCTAssertEqual(cache.value(forKey: 1), "a")
        XCTAssertEqual(cache.keysInRecencyOrder, [2, 3, 1])

        // Inserting key 4 evicts oldest entry (key 2).
        cache.setValue("d", forKey: 4)
        XCTAssertEqual(cache.count, 3)
        XCTAssertNil(cache.peek(2))
        XCTAssertEqual(cache.keysInRecencyOrder, [3, 1, 4])

        // Updating existing key 3 refreshes its recency without growing count.
        cache.setValue("c2", forKey: 3)
        XCTAssertEqual(cache.count, 3)
        XCTAssertEqual(cache.peek(3), "c2")
        XCTAssertEqual(cache.keysInRecencyOrder, [1, 4, 3])

        cache.removeValue(forKey: 4)
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.keysInRecencyOrder, [1, 3])

        cache.removeAll()
        XCTAssertTrue(cache.isEmpty)
        XCTAssertEqual(cache.count, 0)

        // Default capacity caps at 160 entries.
        var defaultCache = VideoDetailCommentMeasuredLayoutCache<Int>()
        for key in 1...200 {
            defaultCache.setValue(key, forKey: key)
        }
        XCTAssertEqual(defaultCache.count, 160)
        XCTAssertNil(defaultCache.peek(1))
        XCTAssertNil(defaultCache.peek(40))
        XCTAssertEqual(defaultCache.peek(41), 41)
        XCTAssertEqual(defaultCache.peek(200), 200)
    }

    func testCommentTableViewHostClearsMeasuredLayoutsOnMemoryWarningWhilePreservingRowHeights() async throws {
        let suiteName = "PhaseNineMemoryWarningLRU.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let dependencies = AppDependencies()
        let store = VideoDetailCommentsRenderStore()
        let comments = (1...8).map { idx in
            Comment(
                rpid: idx,
                member: CommentMember(mid: "\(idx)", uname: "观众\(idx)", avatar: nil),
                content: CommentContent(message: "第 \(idx) 条测试评论，用于验证内存警告仅清空测高布局缓存而保留行高稳定。"))
        }
        store.setSnapshot(
            VideoDetailCommentsRenderSnapshot(
                comments: comments, state: .loaded, selectedSort: .hot, didCompleteInitialLoad: true,
                hasMoreComments: false))
        let actions = VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: {}, selectCommentSort: { _ in }, retryComments: {}, loadMoreComments: {},
            showReplies: { _ in }, replyToComment: nil, openCommentComposer: {}, showAllComments: nil)
        let hostView = VideoDetailCommentsTableViewHost(
            store: store, actions: actions, style: .plain, horizontalPadding: 16, ownerMID: nil,
            diagnosticsMetricsID: "BV1memWarningLRU",
            cellEnvironment: VideoDetailCommentsCellEnvironment(
                dependencies: dependencies, libraryStore: libraryStore, appTintColor: .pink,
                commentBodyCollapseLineLimit: 6, commentInlineReplyExpandThreshold: 3, commentLikeTarget: nil,
                commentTimestampJumpContext: nil, commentModerationContext: nil, commentActionCoordinator: nil,
                openAppURL: nil),
            context: VideoDetailCommentsPageContext(
                tab: .comments, topInset: 0, bottomInset: 40, minimumPlayerHeight: 56, standardHorizontalInset: 16,
                isActive: true, tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false,
                scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil))

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let hostController = UIHostingController(rootView: hostView)
        window.rootViewController = hostController
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        window.setNeedsLayout()
        window.layoutIfNeeded()
        await Task.yield()
        try? await Task.sleep(nanoseconds: 60_000_000)
        window.layoutIfNeeded()

        let tableView = try XCTUnwrap(findTableView(in: hostController.view))
        let coordinator = try XCTUnwrap(tableView.delegate as? VideoDetailCommentsTableViewHost.Coordinator)
        let seededBefore = coordinator.seededHeightCountForTesting
        let firstCommentRectBefore = tableView.rectForRow(at: IndexPath(row: 1, section: 0))
        XCTAssertGreaterThan(coordinator.measuredCommentLayoutCountForTesting, 0)
        XCTAssertGreaterThan(seededBefore, 0)

        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        XCTAssertEqual(coordinator.measuredCommentLayoutCountForTesting, 0)
        XCTAssertEqual(coordinator.seededHeightCountForTesting, seededBefore)
        let firstCommentRectAfter = tableView.rectForRow(at: IndexPath(row: 1, section: 0))
        XCTAssertEqual(firstCommentRectAfter.height, firstCommentRectBefore.height, accuracy: 0.5)
    }

    func testVideoPlaybackStandbyPoolAutoReclaimsExpiredEntryByTTLAndCancelsOnConsumeOrReplace() async throws {
        let variant80 = PlayVariant(
            quality: 80, title: "1080P",
            videoURL: URL(string: "https://cdn.example.com/v80.m4s"),
            audioURL: URL(string: "https://cdn.example.com/a.m4s"),
            videoStream: nil, audioStream: nil,
            codec: "avc1", resolution: "1920x1080", frameRate: "60",
            bandwidth: 4_000_000, isHDR: false, badge: nil)

        // 1. Active TTL expiration tears down unconsumed standby player automatically.
        let expiringPool = VideoPlaybackStandbyPool(entryTTL: 0.05)
        let player1 = PlayerStateViewModel(
            videoURL: variant80.videoURL, audioURL: variant80.audioURL, title: "TTL1",
            referer: "https://www.bilibili.com/video/BV1ttl1", metricsID: "BV1ttl1")
        defer { player1.stop(reason: .navigation) }

        expiringPool.storeForTesting(
            bvid: "BV1ttl1", cid: 1001, variant: variant80, cdnPreference: .automatic,
            playerViewModel: player1)
        XCTAssertTrue(expiringPool.hasActiveEntry)
        XCTAssertTrue(expiringPool.hasScheduledTTLReclaimTaskForTesting)
        XCTAssertFalse(player1.isTerminated)

        try? await Task.sleep(nanoseconds: 140_000_000)
        XCTAssertFalse(expiringPool.hasActiveEntry)
        XCTAssertFalse(expiringPool.hasScheduledTTLReclaimTaskForTesting)
        XCTAssertTrue(player1.isTerminated)

        // 2. Replacing and consuming cancel prior TTL tasks so a consumed player is never torn down.
        let activePool = VideoPlaybackStandbyPool(entryTTL: 0.1)
        let playerA = PlayerStateViewModel(
            videoURL: variant80.videoURL, audioURL: variant80.audioURL, title: "TTLA",
            referer: "https://www.bilibili.com/video/BV1ttlA", metricsID: "BV1ttlA")
        let playerB = PlayerStateViewModel(
            videoURL: variant80.videoURL, audioURL: variant80.audioURL, title: "TTLB",
            referer: "https://www.bilibili.com/video/BV1ttlB", metricsID: "BV1ttlB")
        defer {
            playerA.stop(reason: .navigation)
            playerB.stop(reason: .navigation)
        }

        activePool.storeForTesting(
            bvid: "BV1ttlA", cid: 2001, variant: variant80, cdnPreference: .automatic,
            playerViewModel: playerA)
        try? await Task.sleep(nanoseconds: 30_000_000)
        activePool.storeForTesting(
            bvid: "BV1ttlB", cid: 2002, variant: variant80, cdnPreference: .automatic,
            playerViewModel: playerB)
        XCTAssertTrue(playerA.isTerminated)
        XCTAssertEqual(activePool.currentEntryBVID, "BV1ttlB")

        let consumed = activePool.consume(
            bvid: "BV1ttlB", cid: 2002, variant: variant80, cdnPreference: .automatic)
        XCTAssertTrue(consumed === playerB)
        XCTAssertFalse(activePool.hasActiveEntry)
        XCTAssertFalse(activePool.hasScheduledTTLReclaimTaskForTesting)

        try? await Task.sleep(nanoseconds: 160_000_000)
        XCTAssertFalse(playerB.isTerminated)
    }

    func testLiveRoomStallWatchdogExitsCleanlyWhenUnpresentedOrGenerationInvalidated() async throws {
        let suiteName = "PhaseNineWatchdogExit.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: suiteName))
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: sessionStore,
            libraryStore: libraryStore, homeRecommendDiagnosticsStore: .shared)
        let room = LiveRoom(
            roomID: 88991, title: "看门狗退出测试", uname: "主播", uid: 1, face: nil, cover: nil,
            keyframe: nil, online: 100, areaName: "测试", parentAreaName: "测试", liveStatus: 1)
        let viewModel = LiveRoomViewModel(seedRoom: room, api: api, libraryStore: libraryStore)
        let player = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/live.m3u8"), audioURL: nil, title: room.title,
            referer: "https://live.bilibili.com/88991", isLiveStream: true, isLiveHLS: true)
        defer {
            viewModel.playbackStallWatchdogTask?.cancel()
            player.stop(reason: .navigation)
        }
        viewModel.playerViewModel = player

        // 1. Player never presented playback: watchdog must exit after initial delay instead of looping forever.
        viewModel.schedulePlaybackStallWatchdog(
            for: player, generation: 0, initialDelayNanoseconds: 15_000_000, pollIntervalNanoseconds: 15_000_000)
        let unpresentedTask = try XCTUnwrap(viewModel.playbackStallWatchdogTask)
        let finishedUnpresented = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await unpresentedTask.value
                return true
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 500_000_000)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        XCTAssertTrue(finishedUnpresented, "Watchdog must exit cleanly when playback never presented")

        // 2. Stale generation must also exit cleanly without hanging in the poll loop.
        viewModel.schedulePlaybackStallWatchdog(
            for: player, generation: 999, initialDelayNanoseconds: 15_000_000, pollIntervalNanoseconds: 15_000_000)
        let staleGenerationTask = try XCTUnwrap(viewModel.playbackStallWatchdogTask)
        let finishedStale = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await staleGenerationTask.value
                return true
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 500_000_000)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        XCTAssertTrue(finishedStale, "Watchdog must exit cleanly when load generation is stale")
    }

    func testVideoDetailDeepStackEvictionReleasesSurfacePlayerAndRebuildableDanmakuCaches() async throws {
        defer { RelatedVideoSuspendedPlaybackRegistry.shared.reset() }
        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                """
                {"bvid":"BV1deepStackEvict","title":"深栈驱逐回归","cid":101,"dimension":{"width":1920,"height":1080,"rotate":0}}
                """.utf8))
        let viewModel = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService,
            playbackOptions: .performanceTest)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(dependencies.libraryStore)
        let containerModel = VideoDetailSwiftUIContainerModel(
            viewModel: viewModel, initialVideo: video, runtimeSettings: runtime,
            rotationCoordinator: PlaybackRotationCoordinator(), initialContentTab: .detail)

        let player = PlayerStateViewModel(
            videoURL: URL(string: "https://cdn.example.com/evict.m4s"),
            audioURL: URL(string: "https://cdn.example.com/evict_a.m4s"),
            title: video.title, referer: "https://www.bilibili.com/video/BV1deepStackEvict",
            metricsID: "BV1deepStackEvict")
        defer { player.stop(reason: .navigation) }

        viewModel.stablePlayerViewModel = player
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(containerModel.surfacePlayerViewModel === player)

        // Transient nil while NOT navigation-invalidated (e.g. quality switch) must retain surfacePlayerViewModel.
        viewModel.stablePlayerViewModel = nil
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(containerModel.surfacePlayerViewModel === player)

        // Restore player and populate rebuildable danmaku segment caches, then simulate deep push eviction.
        viewModel.stablePlayerViewModel = player
        let sampleDanmaku = DanmakuItem(id: "dm-1", time: 5, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "测试弹幕")
        viewModel.danmakuSegmentItems[1] = [sampleDanmaku]
        viewModel.loadedDanmakuSegments.insert(1)
        viewModel.updateDanmakuItems([sampleDanmaku])
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(viewModel.danmakuItems.count, 1)

        viewModel.markRelatedVideoNavigation()
        viewModel.stopPlaybackForNavigation()
        XCTAssertTrue(viewModel.isPlaybackInvalidatedForNavigation)
        XCTAssertFalse(viewModel.didTransferToSystemMiniPlayer)

        viewModel.evictSuspendedPlayerForDeepNavigationStack()
        try? await Task.sleep(nanoseconds: 40_000_000)

        XCTAssertTrue(player.isTerminated)
        XCTAssertNil(viewModel.stablePlayerViewModel)
        XCTAssertNil(containerModel.activePlayerViewModel)
        XCTAssertNil(containerModel.surfacePlayerViewModel)
        XCTAssertTrue(viewModel.danmakuItems.isEmpty)
        XCTAssertTrue(viewModel.danmakuSegmentItems.isEmpty)
        XCTAssertTrue(viewModel.loadedDanmakuSegments.isEmpty)
        XCTAssertTrue(viewModel.danmakuRenderStore.items.isEmpty)
    }

    private func findTableView(in root: UIView) -> UITableView? {
        if let table = root as? UITableView { return table }
        for child in root.subviews {
            if let found = findTableView(in: child) { return found }
        }
        return nil
    }
}

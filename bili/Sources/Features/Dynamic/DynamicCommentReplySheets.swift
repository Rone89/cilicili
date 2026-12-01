import SwiftUI

struct DynamicCommentRepliesSheetPresentation: Identifiable {
    let rootComment: Comment
    let initialReplyID: Int?
    var initialDialogReply: Comment? = nil

    var id: Int { rootComment.id }
}

struct DynamicCommentRepliesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let rootComment: Comment
    @ObservedObject var replyStore: DynamicCommentReplyStore
    let api: BiliAPIClient
    let initialReplyID: Int?
    let initialDialogReply: Comment?
    let composerExtras: RichCommentComposerExtras?
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let submitReplyWithMetadata: (
        (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
    )?
    @State private var dialogPath: [Comment]
    @State private var composerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()
    @StateObject private var treeCoordinator: CommentReplyTreeCoordinator
    @State private var didCompleteLoadedAnchorScroll = false

    init(
        rootComment: Comment,
        replyStore: DynamicCommentReplyStore,
        api: BiliAPIClient,
        initialReplyID: Int? = nil,
        initialDialogReply: Comment? = nil,
        composerExtras: RichCommentComposerExtras? = nil,
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
        submitReplyWithMetadata: (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
        )? = nil
    ) {
        self.rootComment = rootComment
        self.replyStore = replyStore
        self.api = api
        self.initialReplyID = initialReplyID
        self.initialDialogReply = initialDialogReply
        self.composerExtras = composerExtras
        self.submitReply = submitReply
        self.submitReplyWithMetadata = submitReplyWithMetadata
        _dialogPath = State(initialValue: initialDialogReply.map { [$0] } ?? [])
        _treeCoordinator = StateObject(
            wrappedValue: CommentReplyTreeCoordinator(initialMode: api.libraryStore.defaultCommentReplySheetViewMode)
        )
    }

    var body: some View {
        let horizontalPadding = LibraryStore.standardPageHorizontalInset
        let snapshot = replyStore.repliesSnapshot(for: rootComment)
        let totalReplyCount = max(
            rootComment.replyCount ?? 0,
            snapshot.replies.count
        )

        CommentThreadNavigationContainer(
            path: $dialogPath,
            onDismiss: { dismiss() },
            onRefreshRoot: { Task { await replyStore.reloadReplies(for: rootComment) } },
            onRefreshDestination: { reply in Task { await replyStore.reloadDialog(for: rootComment, reply: reply) } },
            rootContent: {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            DynamicCommentReplyRootView(
                                comment: rootComment,
                                reply: {
                                    composerTarget = .reply(root: rootComment, parent: rootComment)
                                }
                            )
                                .padding(.horizontal, horizontalPadding)
                                .padding(.vertical, 8)

                            CommentSheetSectionBand()

                            CommentRepliesHeaderBar(
                                totalCount: totalReplyCount,
                                selectedSort: replyStore.replySort(for: rootComment),
                                isInteractive: !snapshot.state.isLoading,
                                showsTreeToggle: true,
                                isTreeMode: treeCoordinator.isTreeMode,
                                isLoadingAllForTree: treeCoordinator.isLoadingAllForTree,
                                treeProgress: treeCoordinator.loadProgress,
                                onToggleTreeMode: {
                                    treeCoordinator.toggleTreeModeTapped(
                                        totalCount: totalReplyCount,
                                        stateProvider: {
                                            let current = replyStore.repliesSnapshot(for: rootComment)
                                            let failed: Bool
                                            if case .failed = current.state { failed = true } else { failed = false }
                                            return (current.replies.count, current.hasMoreReplies, current.foldCard != nil, failed)
                                        },
                                        loadMore: { await replyStore.loadMoreReplies(for: rootComment) },
                                        loadFolded: { await replyStore.loadFoldedReplies(for: rootComment) }
                                    )
                                },
                                selectSort: { sort in
                                    Task { await replyStore.selectReplySort(sort, for: rootComment) }
                                }
                            )
                            .padding(.horizontal, horizontalPadding)
                            .padding(.vertical, 10)

                            DynamicCommentRepliesContent(
                                rootComment: rootComment,
                                replyStore: replyStore,
                                highlightedReplyID: initialReplyID,
                                treeCoordinator: treeCoordinator,
                                blockedAuthorMIDs: Set(api.libraryStore.blockedCommentAuthorMIDs.map(Int.init)),
                                showDialog: { reply in
                                    dialogPath.append(reply)
                                },
                                replyToComment: { reply in
                                    composerTarget = .reply(root: rootComment, parent: reply)
                                }
                            )
                        }
                    }
                    .accessibilityIdentifier("dynamic.replies.scroll")
                    .defersRemoteImageLoadsDuringFastScroll()
                    .hiddenInlineNavigationTitle()
                    .nativeTopScrollEdgeEffect()
                    .task(id: "\(replyStore.contentRevision)-\(dialogPath.isEmpty)") {
                        guard dialogPath.isEmpty else { return }
                        await replyStore.loadReplies(for: rootComment, focusReplyID: initialReplyID)
                    }
                    .task(id: "\(dialogPath.isEmpty)-\(initialReplyID ?? -1)-\(snapshot.state)-\(snapshot.replies.count)") {
                        guard dialogPath.isEmpty,
                              let targetID = initialReplyID,
                              !didCompleteLoadedAnchorScroll,
                              snapshot.replies.contains(where: { $0.id == targetID })
                        else { return }
                        let isLoaded = snapshot.state == .loaded
                        try? await Task.sleep(for: .milliseconds(isLoaded ? 180 : 120))
                        guard !Task.isCancelled else { return }
                        if isLoaded {
                            didCompleteLoadedAnchorScroll = true
                        }
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(targetID, anchor: .center)
                        }
                    }
                    .onChange(of: treeCoordinator.focusScrollRevision) { _, _ in
                        guard let targetID = treeCoordinator.focusedNodeID else { return }
                        DispatchQueue.main.async {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(targetID, anchor: .center)
                            }
                        }
                    }
                }
                .environment(\.commentReplyChainProvider) { target in
                    CommentReplyTreeBuilder.replyChain(
                        endingAt: target,
                        in: replyStore.replies(for: rootComment),
                        rootComment: rootComment
                    )
                }
            },
            destinationContent: { reply in
                DynamicCommentDialogPageView(
                    rootComment: rootComment,
                    focusReply: reply,
                    replyStore: replyStore,
                    replyToComment: { target in
                        composerTarget = .reply(root: rootComment, parent: target)
                    }
                )
                .environment(\.commentReplyChainProvider) { target in
                    let combined = replyStore.dialogItems(for: rootComment, reply: reply).map(\.reply)
                        + replyStore.replies(for: rootComment)
                    return CommentReplyTreeBuilder.replyChain(
                        endingAt: target,
                        in: combined,
                        rootComment: rootComment
                    )
                }
            }
        )
        .commentTreeLoadConfirmation(coordinator: treeCoordinator) {
            treeCoordinator.startLoadingAllAndEnableTree(
                totalCount: totalReplyCount,
                stateProvider: {
                    let current = replyStore.repliesSnapshot(for: rootComment)
                    let failed: Bool
                    if case .failed = current.state { failed = true } else { failed = false }
                    return (current.replies.count, current.hasMoreReplies, current.foldCard != nil, failed)
                },
                loadMore: { await replyStore.loadMoreReplies(for: rootComment) },
                loadFolded: { await replyStore.loadFoldedReplies(for: rootComment) }
            )
        }
        .commentActionModals(
            coordinator: commentActionCoordinator,
            libraryStore: api.libraryStore
        )
        .commentSheetPresentation(
            level: .secondary,
            onDismiss: { dismiss() },
            onRefresh: {
                if let activeReply = dialogPath.last {
                    Task { await replyStore.reloadDialog(for: rootComment, reply: activeReply) }
                } else {
                    Task { await replyStore.reloadReplies(for: rootComment) }
                }
            }
        )
        .background {
            RichCommentComposerPresenter(
                target: $composerTarget,
                draft: richCommentDraftBinding,
                api: api,
                extras: composerExtras,
                submit: { submissionTarget, message, pictures in
                    if let activeReply = dialogPath.last {
                        let previousIDs = replyStore.dialogItems(for: rootComment, reply: activeReply).map(\.id)
                        try await submitReply(submissionTarget, message, pictures)
                        if replyStore.dialogItems(for: rootComment, reply: activeReply).map(\.id) == previousIDs {
                            await replyStore.reloadDialog(for: rootComment, reply: activeReply)
                        }
                    } else {
                        let previousIDs = replyStore.replies(for: rootComment).map(\.id)
                        try await submitReply(submissionTarget, message, pictures)
                        if replyStore.replies(for: rootComment).map(\.id) == previousIDs {
                            await replyStore.reloadReplies(for: rootComment)
                        }
                    }
                },
                submitWithMetadata: { submissionTarget, message, pictures, metadata in
                    if let activeReply = dialogPath.last {
                        let previousIDs = replyStore.dialogItems(for: rootComment, reply: activeReply).map(\.id)
                        if let submitReplyWithMetadata {
                            try await submitReplyWithMetadata(submissionTarget, message, pictures, metadata)
                        } else {
                            try await submitReply(submissionTarget, message, pictures)
                        }
                        if replyStore.dialogItems(for: rootComment, reply: activeReply).map(\.id) == previousIDs {
                            await replyStore.reloadDialog(for: rootComment, reply: activeReply)
                        }
                    } else {
                        let previousIDs = replyStore.replies(for: rootComment).map(\.id)
                        if let submitReplyWithMetadata {
                            try await submitReplyWithMetadata(submissionTarget, message, pictures, metadata)
                        } else {
                            try await submitReply(submissionTarget, message, pictures)
                        }
                        if replyStore.replies(for: rootComment).map(\.id) == previousIDs {
                            await replyStore.reloadReplies(for: rootComment)
                        }
                    }
                }
            )
            .allowsHitTesting(false)
        }
    }

    private func richCommentDraftBinding(for target: DynamicCommentComposerTarget) -> Binding<RichCommentDraft> {
        richCommentDrafts.binding(for: target)
    }
}

private struct DynamicCommentDialogPageView: View {
    let rootComment: Comment
    let focusReply: Comment
    @ObservedObject var replyStore: DynamicCommentReplyStore
    let replyToComment: (Comment) -> Void
    @State private var didScrollOnLoad = false

    var body: some View {
        let horizontalPadding = LibraryStore.standardPageHorizontalInset
        let snapshot = replyStore.dialogSnapshot(for: rootComment, reply: focusReply)
        let replyIDs = snapshot.items.map(\.id)

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    DynamicCommentReplyRootView(
                        comment: rootComment,
                        reply: { replyToComment(rootComment) }
                    )
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, 14)

                    Divider()

                    DynamicCommentDialogContent(
                        rootComment: rootComment,
                        focusReply: focusReply,
                        replyToComment: replyToComment,
                        replyStore: replyStore
                    )
                }
            }
            .defersRemoteImageLoadsDuringFastScroll()
            .hiddenInlineNavigationTitle()
            .nativeTopScrollEdgeEffect()
            .task(id: replyStore.contentRevision) {
                await replyStore.loadDialog(for: rootComment, reply: focusReply)
            }
            .onAppear {
                scrollToFocusedReply(using: proxy, replyIDs: replyIDs, animated: false)
            }
            .onChange(of: replyIDs) { _, newIDs in
                scrollToFocusedReply(using: proxy, replyIDs: newIDs, animated: true)
            }
            .task(id: "\(focusReply.id)-\(snapshot.state)-\(replyIDs.count)") {
                guard !didScrollOnLoad,
                      replyIDs.contains(focusReply.id)
                else { return }
                let isLoaded = snapshot.state == .loaded
                try? await Task.sleep(for: .milliseconds(isLoaded ? 140 : 90))
                guard !Task.isCancelled else { return }
                if isLoaded {
                    didScrollOnLoad = true
                }
                scrollToFocusedReply(using: proxy, replyIDs: replyIDs, animated: isLoaded)
            }
        }
    }

    private func scrollToFocusedReply(
        using proxy: ScrollViewProxy,
        replyIDs: [Int],
        animated: Bool
    ) {
        guard replyIDs.contains(focusReply.id) else { return }
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(focusReply.id, anchor: .center)
                }
            } else {
                proxy.scrollTo(focusReply.id, anchor: .center)
            }
        }
    }
}

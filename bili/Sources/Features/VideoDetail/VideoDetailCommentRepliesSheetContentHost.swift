import SwiftUI

struct CommentRepliesSheetContentHost: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    @Environment(\.commentModerationContext) private var moderationContext
    let rootComment: Comment
    @ObservedObject var store: VideoDetailCommentThreadRenderStore
    let highlightedReplyID: Int?
    let isActiveScreen: Bool
    let reloadReplies: (Comment) async -> Void
    let loadMoreReplies: (Comment) async -> Void
    let loadFoldedReplies: (Comment) async -> Void
    let selectReplySort: (CommentSort, Comment) async -> Void
    let showDialog: (Comment) -> Void
    let actions: CommentRepliesSheetContentHostActions
    @StateObject private var treeCoordinator: CommentReplyTreeCoordinator
    @State private var didCompleteLoadedAnchorScroll = false

    init(
        rootComment: Comment,
        store: VideoDetailCommentThreadRenderStore,
        highlightedReplyID: Int? = nil,
        isActiveScreen: Bool = true,
        defaultViewMode: CommentReplySheetViewMode = LibraryStore.defaultCommentReplySheetViewMode,
        reloadReplies: @escaping (Comment) async -> Void,
        loadMoreReplies: @escaping (Comment) async -> Void,
        loadFoldedReplies: @escaping (Comment) async -> Void = { _ in },
        selectReplySort: @escaping (CommentSort, Comment) async -> Void = { _, _ in },
        showDialog: @escaping (Comment) -> Void,
        loadReplies: @escaping (Comment) async -> Void
    ) {
        self.rootComment = rootComment
        self.store = store
        self.highlightedReplyID = highlightedReplyID
        self.isActiveScreen = isActiveScreen
        _treeCoordinator = StateObject(wrappedValue: CommentReplyTreeCoordinator(initialMode: defaultViewMode))
        self.reloadReplies = reloadReplies
        self.loadMoreReplies = loadMoreReplies
        self.loadFoldedReplies = loadFoldedReplies
        self.selectReplySort = selectReplySort
        self.showDialog = showDialog
        actions = CommentRepliesSheetContentHostActionsBuilder(
            rootComment: rootComment,
            loadReplies: loadReplies
        )
        .actions
    }

    var body: some View {
        let horizontalPadding = standardHorizontalInset
        let snapshot = store.repliesSnapshot(for: rootComment)
        let totalReplyCount = max(
            rootComment.replyCount ?? 0,
            snapshot.replies.count
        )

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CommentReplyRootView(comment: rootComment)
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, 8)

                    CommentSheetSectionBand()

                    CommentRepliesHeaderBar(
                        totalCount: totalReplyCount,
                        selectedSort: store.replySort(for: rootComment),
                        isInteractive: !snapshot.state.isLoading,
                        showsTreeToggle: true,
                        isTreeMode: treeCoordinator.isTreeMode,
                        isLoadingAllForTree: treeCoordinator.isLoadingAllForTree,
                        treeProgress: treeCoordinator.loadProgress,
                        onToggleTreeMode: {
                            treeCoordinator.toggleTreeModeTapped(
                                totalCount: totalReplyCount,
                                stateProvider: {
                                    let current = store.repliesSnapshot(for: rootComment)
                                    let failed: Bool
                                    if case .failed = current.state { failed = true } else { failed = false }
                                    return (current.replies.count, current.hasMoreReplies, current.foldCard != nil, failed)
                                },
                                loadMore: { await loadMoreReplies(rootComment) },
                                loadFolded: { await loadFoldedReplies(rootComment) }
                            )
                        },
                        selectSort: { sort in
                            Task { await selectReplySort(sort, rootComment) }
                        }
                    )
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, 10)

                    CommentRepliesContent(
                        rootComment: rootComment,
                        store: store,
                        highlightedReplyID: highlightedReplyID,
                        treeCoordinator: treeCoordinator,
                        blockedAuthorMIDs: blockedAuthorMIDs,
                        reloadReplies: reloadReplies,
                        loadMoreReplies: loadMoreReplies,
                        loadFoldedReplies: loadFoldedReplies,
                        showDialog: showDialog
                    )
                }
            }
            .defersRemoteImageLoadsDuringFastScroll()
            .hiddenInlineNavigationTitle()
            .nativeTopScrollEdgeEffect()
            .task(id: "\(store.contentRevision)-\(isActiveScreen)") {
                guard isActiveScreen else { return }
                await actions.load()
            }
            .task(id: "\(isActiveScreen)-\(highlightedReplyID ?? -1)-\(snapshot.state)-\(snapshot.replies.count)") {
                guard isActiveScreen,
                      let targetID = highlightedReplyID,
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
        .commentTreeLoadConfirmation(coordinator: treeCoordinator) {
            treeCoordinator.startLoadingAllAndEnableTree(
                totalCount: totalReplyCount,
                stateProvider: {
                    let current = store.repliesSnapshot(for: rootComment)
                    let failed: Bool
                    if case .failed = current.state { failed = true } else { failed = false }
                    return (current.replies.count, current.hasMoreReplies, current.foldCard != nil, failed)
                },
                loadMore: { await loadMoreReplies(rootComment) },
                loadFolded: { await loadFoldedReplies(rootComment) }
            )
        }
    }

    private var blockedAuthorMIDs: Set<Int> {
        Set(moderationContext?.api.libraryStore.blockedCommentAuthorMIDs.map(Int.init) ?? [])
    }
}

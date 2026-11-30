import SwiftUI

struct DynamicFeedCard: View {
    @Environment(\.dynamicArticleFeedContext) private var articleFeedContext
    @Environment(\.dynamicDetailNavigationPath) private var detailNavigationPath
    @Environment(\.preloadedOriginalDynamicDetails) private var preloadedOriginalDynamicDetails
    let item: DynamicFeedItem
    let api: BiliAPIClient
    let contentWidth: CGFloat?
    let usesExternalHorizontalInsets: Bool
    let allowsDetailNavigation: Bool
    let allowsOriginalDetailNavigation: Bool
    let showsActionBar: Bool
    private let display: DynamicFeedCardDisplayModel
    @State private var commentsTarget: DynamicFeedItem?
    @State private var isTextExpanded: Bool

    init(
        item: DynamicFeedItem,
        display: DynamicFeedCardDisplayModel? = nil,
        api: BiliAPIClient,
        contentWidth: CGFloat? = nil,
        usesExternalHorizontalInsets: Bool? = nil,
        allowsDetailNavigation: Bool = true,
        allowsOriginalDetailNavigation: Bool = true,
        showsActionBar: Bool = true
    ) {
        self.item = item
        self.api = api
        self.contentWidth = contentWidth
        self.usesExternalHorizontalInsets = usesExternalHorizontalInsets ?? (contentWidth != nil)
        self.allowsDetailNavigation = allowsDetailNavigation
        self.allowsOriginalDetailNavigation = allowsOriginalDetailNavigation
        self.showsActionBar = showsActionBar
        self.display = display ?? DynamicFeedCardDisplayModel(item: item)
        _isTextExpanded = State(initialValue: !allowsDetailNavigation)
    }

    var body: some View {
        let article = item.article ?? (articleFeedContext ? item.opusArticle : nil)
        Group {
            if let video = display.video, display.usesHomeVideoCardStyle {
                DynamicHomeVideoFeedCard(
                    video: video,
                    display: display,
                    initialIsLiked: item.isLiked,
                    contentWidth: contentWidth,
                    usesExternalHorizontalInsets: usesExternalHorizontalInsets,
                    onShowComments: showComments
                )
            } else if display.usesSeparatedDynamicLayout && article == nil {
                DynamicSeparatedFeedCardContent(
                    item: item,
                    display: display,
                    contentWidth: contentWidth,
                    usesExternalHorizontalInsets: usesExternalHorizontalInsets,
                    allowsTextCollapsing: allowsDetailNavigation,
                    isTextExpanded: $isTextExpanded,
                    onShowComments: showComments,
                    onOpenDetail: openDetailAction(for: display),
                    onOpenOriginalDetail: openOriginalDetailAction,
                    showsActionBar: showsActionBar
                )
            } else {
                DynamicStandardFeedCardContent(
                    item: item,
                    display: display,
                    contentWidth: contentWidth,
                    usesExternalHorizontalInsets: usesExternalHorizontalInsets,
                    allowsTextCollapsing: allowsDetailNavigation,
                    isTextExpanded: $isTextExpanded,
                    onShowComments: showComments,
                    onOpenDetail: openDetailAction(for: display),
                    onOpenOriginalDetail: openOriginalDetailAction,
                    showsActionBar: showsActionBar,
                    article: article
                )
            }
        }
        .sheet(item: $commentsTarget) { target in
            DynamicCommentsSheet(item: target, api: api)
        }
    }

    private func showComments() {
        commentsTarget = item
    }

    private func openDetailAction(for display: DynamicFeedCardDisplayModel) -> (() -> Void)? {
        guard allowsDetailNavigation,
              let detailNavigationPath,
              display.supportsDetailNavigation
        else { return nil }
        if !item.isForward,
           item.original == nil,
           let article = item.article,
           let route = article.route(from: item),
           route.supportsNativeReader {
            return { detailNavigationPath.wrappedValue.append(route) }
        }
        return { detailNavigationPath.wrappedValue.append(DynamicDetailTarget.loaded(item)) }
    }

    private var openOriginalDetailAction: ((DynamicOriginalItem) -> Void)? {
        guard allowsOriginalDetailNavigation,
              let detailNavigationPath
        else { return nil }

        return { original in
            guard original.visible != false,
                  original.hasDisplayableContent,
                  DynamicFeedCardDisplayModel.supportsDetailNavigation(original: original)
            else { return }
            let major = original.modules?.moduleDynamic?.major
            let originalArticle = major?.article
                ?? major?.opus.map { DynamicArticle(opus: $0, dynamicID: original.idStr) }
            if let originalArticle,
               let route = originalArticle.route(from: nil),
               route.supportsNativeReader {
                let enrichedRoute = ArticleRoute(
                    source: route.source,
                    title: route.title,
                    coverURL: route.coverURL,
                    authorName: original.author?.name ?? route.authorName,
                    authorMID: original.author?.mid ?? route.authorMID,
                    authorAvatarURL: original.author?.face.map { $0.normalizedBiliURL() }.flatMap(URL.init(string:))
                        ?? route.authorAvatarURL,
                    commentOID: route.commentOID,
                    commentType: route.commentType,
                    webURL: route.webURL,
                    dynamicID: original.idStr
                )
                detailNavigationPath.wrappedValue.append(enrichedRoute)
                return
            }
            if let preloadedItem = preloadedOriginalDynamicDetails[original.idStr] {
                detailNavigationPath.wrappedValue.append(DynamicDetailTarget.loaded(preloadedItem))
            } else {
                detailNavigationPath.wrappedValue.append(DynamicDetailTarget.remote(id: original.idStr))
            }
        }
    }
}

private struct DynamicDetailNavigationPathKey: EnvironmentKey {
    static let defaultValue: Binding<NavigationPath>? = nil
}

private struct PreloadedOriginalDynamicDetailsKey: EnvironmentKey {
    static let defaultValue = [String: DynamicFeedItem]()
}

extension EnvironmentValues {
    var dynamicDetailNavigationPath: Binding<NavigationPath>? {
        get { self[DynamicDetailNavigationPathKey.self] }
        set { self[DynamicDetailNavigationPathKey.self] = newValue }
    }

    var preloadedOriginalDynamicDetails: [String: DynamicFeedItem] {
        get { self[PreloadedOriginalDynamicDetailsKey.self] }
        set { self[PreloadedOriginalDynamicDetailsKey.self] = newValue }
    }
}

extension View {
    func dynamicDetailDestinations(
        path: Binding<NavigationPath>,
        api: BiliAPIClient,
        preloadedOriginalDetails: [String: DynamicFeedItem] = [:]
    ) -> some View {
        navigationDestination(for: DynamicDetailTarget.self) { target in
            DynamicDetailDestination(
                target: target,
                api: api,
                navigationPath: path
            )
            .environment(\.preloadedOriginalDynamicDetails, preloadedOriginalDetails)
        }
        .environment(\.dynamicDetailNavigationPath, path)
        .environment(\.preloadedOriginalDynamicDetails, preloadedOriginalDetails)
    }
}

enum DynamicDetailTarget: Identifiable, Hashable {
    case loaded(DynamicFeedItem)
    case remote(id: String)

    var id: String {
        switch self {
        case .loaded(let item):
            return "loaded:\(item.idStr)"
        case .remote(let id):
            return "remote:\(id)"
        }
    }
}

private struct DynamicDetailDestination: View {
    let target: DynamicDetailTarget
    let api: BiliAPIClient
    let navigationPath: Binding<NavigationPath>
    @State private var remoteItem: DynamicFeedItem?
    @State private var loadedDetailItem: DynamicFeedItem?
    @State private var errorMessage: String?
    @State private var retryID = 0
    @State private var isNavigationTitleHidden = false

    var body: some View {
        Group {
            switch target {
            case .loaded(let item):
                DynamicDetailView(
                    item: loadedDetailItem ?? item,
                    api: api,
                    navigationPath: navigationPath,
                    isNavigationTitleHidden: $isNavigationTitleHidden
                )
                .task(id: item.idStr) {
                    await refreshLoadedDetail(id: item.idStr)
                }
            case .remote(let id):
                if let remoteItem {
                    DynamicDetailView(
                        item: remoteItem,
                        api: api,
                        navigationPath: navigationPath,
                        isNavigationTitleHidden: $isNavigationTitleHidden
                    )
                } else {
                    Group {
                        if let errorMessage {
                            ErrorStateView(title: "动态详情加载失败", message: errorMessage) {
                                retryID &+= 1
                            }
                            .padding(24)
                        } else {
                            DelayedLoadingContent {
                                ProgressView("正在加载动态详情")
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                    .task(id: retryID) {
                        errorMessage = nil
                        do {
                            remoteItem = try await api.fetchDynamicDetail(id: id)
                        } catch is CancellationError {
                            return
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("动态详情")
                    .opacity(isNavigationTitleHidden ? 0 : 1)
                    .accessibilityHidden(isNavigationTitleHidden)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationHistoryTitle("动态详情")
    }

    private func refreshLoadedDetail(id: String) async {
        do {
            loadedDetailItem = try await api.fetchDynamicDetail(id: id)
        } catch is CancellationError {
            return
        } catch {
            // The feed item remains usable when a background state refresh fails.
        }
    }
}

private struct DynamicDetailView: View {
    let item: DynamicFeedItem
    let api: BiliAPIClient
    let navigationPath: Binding<NavigationPath>
    @Binding private var isNavigationTitleHidden: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var libraryStore: LibraryStore
    @StateObject private var commentsViewModel: DynamicCommentsViewModel
    @State private var replySheetPresentation: DynamicCommentRepliesSheetPresentation?
    @State private var richCommentComposerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()
    @State private var detailContentWidth: CGFloat?
    private let display: DynamicFeedCardDisplayModel

    init(
        item: DynamicFeedItem,
        api: BiliAPIClient,
        navigationPath: Binding<NavigationPath>,
        isNavigationTitleHidden: Binding<Bool>
    ) {
        self.item = item
        self.api = api
        self.navigationPath = navigationPath
        self._isNavigationTitleHidden = isNavigationTitleHidden
        self.display = DynamicFeedCardDisplayModel(item: item)
        _commentsViewModel = StateObject(wrappedValue: DynamicCommentsViewModel(item: item, api: api))
    }

    var body: some View {
        let detailInset = standardDetailInset

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DynamicFeedCard(
                    item: item,
                    display: display,
                    api: api,
                    contentWidth: detailContentWidth,
                    usesExternalHorizontalInsets: true,
                    allowsDetailNavigation: false,
                    showsActionBar: false
                )
                .environment(\.dynamicDetailNavigationPath, navigationPath)
                .padding(.horizontal, detailInset)
                .padding(.top, 12)
                .padding(.bottom, 16)

                Divider()

                DynamicCommentsSheetContent(
                    viewModel: commentsViewModel,
                    highlightedCommentID: nil,
                    selectSort: selectCommentSort,
                    showReplies: { comment in
                        replySheetPresentation = DynamicCommentRepliesSheetPresentation(
                            rootComment: comment,
                            initialReplyID: nil
                        )
                    },
                    showReplyInThread: { root, reply in
                        replySheetPresentation = DynamicCommentRepliesSheetPresentation(
                            rootComment: root,
                            initialReplyID: reply.id,
                            initialDialogReply: VideoDetailCommentReplyDialogEligibility.initialDialogReply(
                                for: reply,
                                rootComment: root
                            )
                        )
                    },
                    openCommentComposer: {
                        richCommentComposerTarget = .dynamic
                    },
                    replyToComment: replyToCommentAction
                )
                .padding(.horizontal, detailCommentHorizontalAdjustment)
                .padding(.top, 10)
                .accessibilityIdentifier("dynamic.detail.inlineComments")
            }
            .adaptiveReadableWidth()
        }
        .defersRemoteImageLoadsDuringFastScroll()
        .accessibilityIdentifier("dynamic.detail.scroll")
        .scrollIndicators(.hidden)
        .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
        .nativeBottomScrollEdgeBlurVisibility(isHidden: richCommentComposerTarget != nil)
        .onGeometryChange(for: CGFloat.self) { geometry in
            let availableWidth = AdaptiveLayoutPolicy.safeContentWidth(for: geometry)
            let maxWidth = min(availableWidth, AdaptiveLayoutPolicy.readingColumnMaxWidth)
            return max(floor(maxWidth - detailInset * 2), 0)
        } action: { _, width in
            guard width > 1 else { return }
            detailContentWidth = width
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 18
        } action: { _, isHidden in
            guard isNavigationTitleHidden != isHidden else { return }
            if reduceMotion {
                isNavigationTitleHidden = isHidden
            } else {
                withAnimation(.smooth(duration: 0.18)) {
                    isNavigationTitleHidden = isHidden
                }
            }
        }
        .refreshable(action: refreshDetail)
        .background(Color(.systemBackground))
        .toolbar {
            if richCommentComposerTarget == nil {
                DynamicDetailBottomInteractionBar(
                    display: display,
                    initialIsLiked: item.isLiked,
                    initialLikeCount: display.initialLikeCount,
                    commentCount: commentsViewModel.displayedReplyCount ?? 0,
                    canComment: commentsViewModel.canLoadComments,
                    openComment: {
                        richCommentComposerTarget = .dynamic
                    }
                )
            }
        }
        .toolbar(
            richCommentComposerTarget != nil
                ? .hidden
                : .automatic,
            for: .bottomBar
        )
        .background {
            RichCommentComposerPresenter(
                target: $richCommentComposerTarget,
                draft: richCommentDraftBinding,
                api: api,
                contentTarget: CommentLikeTarget(oid: item.commentOID, type: item.commentType, referer: ""),
                extras: composerExtras,
                submit: { submissionTarget, message, pictures in
                    try await submitComment(submissionTarget, message, pictures: pictures)
                },
                submitWithMetadata: { submissionTarget, message, pictures, metadata in
                    try await submitComment(
                        submissionTarget,
                        message,
                        pictures: pictures,
                        metadata: metadata
                    )
                }
            )
            .allowsHitTesting(false)
        }
        .environment(
            \.dynamicCommentHitAreaVisualizationEnabled,
            libraryStore.dynamicCommentHitAreaVisualizationExperimentEnabled
        )
        .environment(\.commentContentOwnerMID, item.author?.mid)
        .environment(
            \.commentModerationContext,
            commentsViewModel.makeCommentModerationContext(
                contentOwnerMID: item.author?.mid,
                referer: "https://t.bilibili.com/\(item.idStr)",
                onToast: { message in
                    commentActionCoordinator.showToast(message)
                }
            )
        )
        .commentActionModals(
            coordinator: commentActionCoordinator,
            libraryStore: libraryStore
        )
        .commentLikeTarget(
            oid: item.commentOID,
            type: item.commentType,
            referer: "https://t.bilibili.com/\(item.idStr)"
        )
        .task {
            commentsViewModel.setFilterPolicy(libraryStore.commentFilterPolicy)
            await commentsViewModel.loadInitial()
        }
        .onChange(of: libraryStore.commentFilterPolicy) { _, policy in
            commentsViewModel.setFilterPolicy(policy)
        }
        .sheet(item: $replySheetPresentation) { presentation in
            DynamicCommentRepliesSheet(
                rootComment: presentation.rootComment,
                replyStore: commentsViewModel.replyStore,
                api: api,
                initialReplyID: presentation.initialReplyID,
                initialDialogReply: presentation.initialDialogReply,
                composerExtras: composerExtras,
                submitReply: submitReplyAction,
                submitReplyWithMetadata: { target, message, pictures, metadata in
                    try await submitComment(target, message, pictures: pictures, metadata: metadata)
                }
            )
                .environment(
                    \.dynamicCommentHitAreaVisualizationEnabled,
                    libraryStore.dynamicCommentHitAreaVisualizationExperimentEnabled
                )
                .environment(\.commentContentOwnerMID, item.author?.mid)
                .environment(
                    \.commentModerationContext,
                    commentsViewModel.makeCommentModerationContext(
                        contentOwnerMID: item.author?.mid,
                        referer: "https://t.bilibili.com/\(item.idStr)",
                        onToast: { message in
                            commentActionCoordinator.showToast(message)
                        }
                    )
                )
                .commentLikeTarget(
                    oid: item.commentOID,
                    type: item.commentType,
                    referer: "https://t.bilibili.com/\(item.idStr)"
                )
        }
    }

    private func selectCommentSort(_ sort: CommentSort) {
        Task { await commentsViewModel.selectSort(sort) }
    }

    private func refreshDetail() async {
        await commentsViewModel.reload()
    }

    private var composerExtras: RichCommentComposerExtras {
        RichCommentComposerExtras.suggestedAuthor(
            mid: item.author?.mid,
            name: item.author?.name,
            face: item.author?.face
        )
    }

    private func submitComment(
        _ target: DynamicCommentComposerTarget,
        _ message: String,
        pictures: [DynamicCommentImage]? = nil,
        metadata: RichCommentSubmissionMetadata = .empty
    ) async throws {
        guard let oid = item.commentOID, let type = item.commentType else {
            throw BiliAPIError.missingPayload
        }
        let inserted = try await api.addDynamicComment(
            oid: oid,
            type: type,
            message: message,
            root: target.rootID,
            parent: target.parentID,
            pictures: target.rootID == nil ? pictures : nil,
            atNameToMid: metadata.atNameToMid.isEmpty ? nil : metadata.atNameToMid,
            syncToDynamic: metadata.syncToDynamic
        )
        if let inserted {
            commentsViewModel.insertSubmittedComment(inserted, target: target)
        } else {
            commentsViewModel.registerSubmittedComment()
            await commentsViewModel.reload()
        }
    }

    private var replyToCommentAction: (Comment, Comment) -> Void {
        { root, parent in
            let target = DynamicCommentComposerTarget.reply(root: root, parent: parent)
            richCommentComposerTarget = target
        }
    }

    private var submitReplyAction: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void {
        { target, message, pictures in
            try await submitComment(target, message, pictures: pictures)
        }
    }

    private func richCommentDraftBinding(for target: DynamicCommentComposerTarget) -> Binding<RichCommentDraft> {
        richCommentDrafts.binding(for: target)
    }

    private var detailCommentHorizontalAdjustment: CGFloat {
        standardDetailInset - 14
    }

    private var standardDetailInset: CGFloat {
        libraryStore.standardPageHorizontalInset
    }
}

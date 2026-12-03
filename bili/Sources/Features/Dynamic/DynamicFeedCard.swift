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
        let activeItem: DynamicFeedItem? = switch target {
        case .loaded(let item):
            loadedDetailItem ?? item
        case .remote:
            remoteItem
        }
        let activeDisplay = activeItem.map(DynamicFeedCardDisplayModel.init(item:))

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
                ZStack(alignment: .center) {
                    Text("动态详情")
                        .font(.headline)
                        .opacity(isNavigationTitleHidden ? 0 : 1)
                        .accessibilityHidden(isNavigationTitleHidden)

                    if let activeDisplay {
                        stickyAuthorContext(for: activeDisplay)
                            .opacity(isNavigationTitleHidden ? 1 : 0)
                            .allowsHitTesting(isNavigationTitleHidden)
                            .accessibilityHidden(!isNavigationTitleHidden)
                    }
                }
            }
        }
        .softTopScrollEdgeContainer()
        .navigationHistoryTitle("动态详情")
    }

    @ViewBuilder
    private func stickyAuthorContext(for display: DynamicFeedCardDisplayModel) -> some View {
        let content = AvatarRemoteImage(urlString: display.authorAvatarURLString, pixelSize: 108) {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .foregroundStyle(.secondary)
        }
        .frame(width: 36, height: 36)
        .clipShape(Circle())
        .overlay {
            Circle()
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
        .accessibilityLabel(display.authorName)

        if let owner = display.authorOwner, owner.mid > 0 {
            VideoOwnerRouteLink(owner: owner) {
                content
            }
            .buttonStyle(.plain)
        } else {
            content
        }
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

nonisolated private struct DynamicDetailViewportGeometry: Equatable, Sendable {
    let safeSize: CGSize
    let trailingChromeClearance: CGFloat
}

private struct DynamicDetailView: View {
    let item: DynamicFeedItem
    let api: BiliAPIClient
    let navigationPath: Binding<NavigationPath>
    @Binding private var isNavigationTitleHidden: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var libraryStore: LibraryStore
    @StateObject private var commentsViewModel: DynamicCommentsViewModel
    @State private var replySheetPresentation: DynamicCommentRepliesSheetPresentation?
    @State private var richCommentComposerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()
    @State private var viewportGeometry: DynamicDetailViewportGeometry?
    @State private var currentLikeCount: Int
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
        let displayModel = DynamicFeedCardDisplayModel(item: item)
        self.display = displayModel
        _currentLikeCount = State(initialValue: displayModel.initialLikeCount)
        _commentsViewModel = StateObject(wrappedValue: DynamicCommentsViewModel(item: item, api: api))
    }

    private var detailInset: CGFloat {
        guard let viewportGeometry else {
            return libraryStore.standardPageHorizontalInset
        }
        return AdaptiveLayoutPolicy.horizontalInset(
            for: viewportGeometry.safeSize.width,
            horizontalSizeClass: horizontalSizeClass,
            containerHeight: viewportGeometry.safeSize.height,
            adaptiveEnabled: true
        )
    }

    private var detailContentWidth: CGFloat? {
        guard let viewportGeometry else { return nil }
        let maxWidth = min(viewportGeometry.safeSize.width, AdaptiveLayoutPolicy.readingColumnMaxWidth)
        let resolved = floor(maxWidth - detailInset * 2)
        return resolved > 1 ? resolved : nil
    }

    private var trailingChromeClearance: CGFloat {
        viewportGeometry?.trailingChromeClearance ?? 0
    }

    var body: some View {
        let inset = detailInset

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
                .padding(.horizontal, inset)
                .padding(.top, 12)
                .padding(.bottom, 10)

                detailMetaFooter
                    .padding(.horizontal, inset)
                    .padding(.bottom, 14)

                CommentSheetSectionBand()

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
                    contentHorizontalPadding: inset,
                    showsInlineComposer: false,
                    openCommentComposer: {
                        richCommentComposerTarget = .dynamic
                    },
                    replyToComment: replyToCommentAction
                )
                .padding(.top, 10)
                .accessibilityIdentifier("dynamic.detail.inlineComments")
            }
            .adaptiveReadableWidth()
            .padding(.trailing, trailingChromeClearance)
        }
        .defersRemoteImageLoadsDuringFastScroll()
        .accessibilityIdentifier("dynamic.detail.scroll")
        .scrollIndicators(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
        .nativeBottomScrollEdgeBlurVisibility(isHidden: richCommentComposerTarget != nil)
        .onGeometryChange(for: DynamicDetailViewportGeometry.self) { geometry in
            DynamicDetailViewportGeometry(
                safeSize: AdaptiveLayoutPolicy.safeContentSize(for: geometry),
                trailingChromeClearance: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: geometry)
            )
        } action: { _, nextGeometry in
            if viewportGeometry != nextGeometry {
                viewportGeometry = nextGeometry
            }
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
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let shareURL = detailShareURL {
                        Button("复制链接", systemImage: "link") {
                            UIPasteboard.general.string = shareURL.absoluteString
                            commentActionCoordinator.showToast("已复制链接")
                        }
                        Button("在浏览器中打开", systemImage: "safari") {
                            openURL(shareURL)
                        }
                    }
                    Button("刷新", systemImage: "arrow.clockwise") {
                        Task { await refreshDetail() }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .foregroundStyle(.primary)
                .tint(.primary)
                .accessibilityIdentifier("dynamic.detail.more")
                .accessibilityLabel("更多操作")
            }

            if richCommentComposerTarget == nil {
                DynamicDetailBottomInteractionBar(
                    display: display,
                    initialIsLiked: item.isLiked,
                    initialLikeCount: display.initialLikeCount,
                    commentCount: commentsViewModel.displayedReplyCount ?? 0,
                    canComment: commentsViewModel.canLoadComments,
                    openComment: {
                        richCommentComposerTarget = .dynamic
                    },
                    onLikeStateChange: { state in
                        currentLikeCount = state.likeCount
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

    private var detailShareURL: URL? {
        display.shareURL ?? URL(string: "https://t.bilibili.com/\(display.dynamicID)")
    }

    @ViewBuilder
    private var detailMetaFooter: some View {
        let repostCount = item.repostCount ?? 0
        let hasStats = repostCount > 0 || currentLikeCount > 0
        if !display.publishTimeText.isEmpty || hasStats {
            HStack(spacing: 8) {
                if !display.publishTimeText.isEmpty {
                    Text(display.publishTimeText)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if hasStats {
                    HStack(spacing: 8) {
                        if repostCount > 0 {
                            Text("\(BiliFormatters.compactCount(repostCount)) 转发")
                        }
                        if currentLikeCount > 0 {
                            Text("\(BiliFormatters.compactCount(currentLikeCount)) 赞")
                        }
                    }
                    .monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

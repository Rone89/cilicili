import SwiftUI
import UIKit

// MARK: - Display Model & Cell Store

struct DynamicFeedCellModel: Identifiable {
    var id: String { item.id }
    let item: DynamicFeedItem
    let display: DynamicFeedCardDisplayModel
    init(item: DynamicFeedItem, display: DynamicFeedCardDisplayModel? = nil) {
        self.item = item
        self.display = display ?? DynamicFeedCardDisplayModel(item: item)
    }
}

struct DynamicFeedCellStore {
    private struct CacheEntry {
        let item: DynamicFeedItem
        let cell: DynamicFeedCellModel
    }
    private var cache: [String: CacheEntry] = [:]
    private(set) var buildCount = 0
    private(set) var reuseCount = 0
    mutating func invalidate() { cache.removeAll(keepingCapacity: true) }
    mutating func update(with items: [DynamicFeedItem]) -> [DynamicFeedCellModel] {
        var nextCache = [String: CacheEntry](minimumCapacity: items.count)
        let cells = items.map { item -> DynamicFeedCellModel in
            if let cached = cache[item.id], cached.item == item {
                nextCache[item.id] = cached
                reuseCount += 1
                return cached.cell
            }
            let cell = DynamicFeedCellModel(item: item)
            nextCache[item.id] = CacheEntry(item: item, cell: cell)
            buildCount += 1
            return cell
        }
        cache = nextCache
        return cells
    }
}

struct DynamicFeedCardDisplayModel {
    let dynamicID: String
    let dynamicType: String?
    let ridStr: String?
    let pgc: DynamicPGC?
    let video: VideoItem?
    let videoDisplay: VideoCardDisplayModel?
    let live: DynamicLive?
    let liveRoom: LiveRoom?
    let paidContent: DynamicPaidContent?
    let paidVideo: VideoItem?
    let paidContentRendersAsTextOnly: Bool
    let paidChargeURL: URL?
    let authorOwner: VideoOwner?
    let authorAvatarURLString: String?
    let authorName: String
    let imageItems: [DynamicImageItem]
    let textSegments: [DynamicTextSegment]
    let collapsedTextInput, expandedTextInput: DynamicAttributedTextInput
    let topLevelDisplayText: String?
    let publishTimeText: String
    let usesHomeVideoCardStyle, usesSeparatedDynamicLayout, supportsDetailNavigation: Bool
    let initialLikeCount: Int
    let rawReplyCount, rawRepostCount: Int?
    let commentTitle, repostTitle: String
    let repostTarget: BiliRepostTarget
    let shareURL: URL?
    let shareTitle, shareMessage: String
    init(item: DynamicFeedItem) {
        let pgc = item.pgc
        let video = pgc == nil ? item.archive?.asVideoItem(author: item.author) : nil
        let live = item.live
        let paidContent = item.paidContent
        let imageItems = pgc?.bodyImages(from: item.imageItems) ?? item.imageItems.filter { $0.normalizedURL != nil }
        let textSegments = pgc != nil ? (item.modules?.moduleDynamic?.desc?.segments ?? []) : item.textSegments
        let topLevelDisplayText = DynamicTextSegment.displayText(from: textSegments)
        let authorName = item.author?.name ?? "未知用户"
        let isPureTextDynamic =
            pgc == nil && video == nil && live == nil && paidContent == nil && imageItems.isEmpty
            && item.original == nil && !item.isForward && !(topLevelDisplayText?.isEmpty ?? true)
        self.dynamicID = item.idStr
        self.dynamicType = item.type
        self.ridStr = item.basic?.ridStr
        self.pgc = pgc
        self.video = video
        self.videoDisplay = video.map(VideoCardDisplayModel.init(video:))
        self.live = live
        self.liveRoom = live?.asLiveRoom(author: item.author)
        self.paidContent = paidContent
        self.paidVideo = paidContent?.asVideoItem(author: item.author)
        self.paidContentRendersAsTextOnly = paidContent?.isChargeArticleLike == true
        self.paidChargeURL = paidContent?.chargePageURL(author: item.author)
        self.authorOwner = item.author?.owner
        self.authorAvatarURLString = item.author?.face?.normalizedBiliURL()
        self.authorName = authorName
        self.imageItems = imageItems
        self.textSegments = textSegments
        self.collapsedTextInput = .dynamicFeedBody(segments: textSegments, emoteSize: 23, maxLines: 6)
        self.expandedTextInput = .dynamicFeedBody(segments: textSegments, emoteSize: 23, maxLines: nil)
        self.topLevelDisplayText = topLevelDisplayText
        self.publishTimeText =
            if let ts = item.author?.pubTS, ts > 0 { BiliFormatters.relativeTime(ts) } else {
                item.author?.pubTime ?? ""
            }
        self.usesHomeVideoCardStyle = video != nil && paidContent == nil && item.original == nil && !item.isForward
        self.usesSeparatedDynamicLayout =
            item.original != nil || item.isForward || (!imageItems.isEmpty && video == nil && pgc == nil)
            || isPureTextDynamic
        self.supportsDetailNavigation = Self.supportsDetailNavigation(
            hasTopLevelText: !(topLevelDisplayText?.isEmpty ?? true), imageCount: imageItems.count,
            isForward: item.isForward || item.original != nil, hasVideo: video != nil || pgc != nil,
            hasLive: live != nil, hasPaidContent: paidContent != nil, hasArticle: item.article != nil)
        self.initialLikeCount = item.likeCount ?? 0
        self.rawReplyCount = item.replyCount
        self.rawRepostCount = item.repostCount
        self.commentTitle = Self.statTitle(count: item.replyCount, fallback: "评论")
        self.repostTitle = Self.statTitle(count: item.repostCount, fallback: "转发")
        self.repostTarget = .dynamic(from: item)
        self.shareURL = Self.shareURL(item: item, video: video, live: live, paidContent: paidContent) ?? pgc?.jumpURL
        let titleCandidates = [topLevelDisplayText ?? pgc?.title, video?.title, live?.displayTitle, paidContent?.title]
        self.shareTitle =
            titleCandidates.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }.first
            ?? "\(authorName) 的动态"
        self.shareMessage = "\(authorName)：\(self.shareTitle)"
    }
    static func statTitle(count: Int?, fallback: String) -> String {
        guard let count, count > 0 else { return fallback }
        return BiliFormatters.compactCount(count)
    }
    static func supportsDetailNavigation(
        hasTopLevelText: Bool, imageCount: Int, isForward: Bool, hasVideo: Bool, hasLive: Bool, hasPaidContent: Bool,
        hasArticle: Bool = false
    ) -> Bool {
        if isForward { return true }
        if hasArticle && !hasVideo && !hasLive && !hasPaidContent { return true }
        return !hasVideo && !hasLive && !hasPaidContent && (hasTopLevelText || imageCount > 0)
    }
    static func supportsDetailNavigation(original: DynamicOriginalItem) -> Bool {
        let major = original.modules?.moduleDynamic?.major
        return supportsDetailNavigation(
            hasTopLevelText: DynamicTextSegment.displayText(from: original.textSegments)?.isEmpty == false,
            imageCount: original.imageItems.count, isForward: original.type == "DYNAMIC_TYPE_FORWARD",
            hasVideo: original.archive != nil, hasLive: original.live != nil,
            hasPaidContent: original.paidContent != nil, hasArticle: major?.article != nil || major?.opus != nil)
    }
    private static func shareURL(
        item: DynamicFeedItem, video: VideoItem?, live: DynamicLive?, paidContent: DynamicPaidContent?
    ) -> URL? {
        let trimmedID = item.idStr.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedID.count >= 6, trimmedID.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) == nil {
            return URL(string: "https://t.bilibili.com/\(trimmedID)")
        }
        if let bvid = video?.bvid.trimmingCharacters(in: .whitespacesAndNewlines), !bvid.isEmpty {
            return URL(string: "https://www.bilibili.com/video/\(bvid)")
        }
        if let liveURL = live?.normalizedLinkURL { return liveURL }
        if let roomID = live?.roomID, roomID > 0 { return URL(string: "https://live.bilibili.com/\(roomID)") }
        return paidContent?.normalizedJumpURL
    }
}

// MARK: - Feed Card & Detail Navigation

struct DynamicFeedCard: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.dynamicArticleFeedContext) private var articleFeedContext
    @Environment(\.dynamicDetailNavigationPath) private var detailNavigationPath
    @Environment(\.preloadedOriginalDynamicDetails) private var preloadedOriginalDynamicDetails
    let item: DynamicFeedItem
    let api: BiliAPIClient
    let contentWidth: CGFloat?
    let usesExternalHorizontalInsets, allowsDetailNavigation, allowsOriginalDetailNavigation, showsActionBar: Bool
    private let display: DynamicFeedCardDisplayModel
    @State private var commentsTarget: DynamicFeedItem?
    @State private var isTextExpanded: Bool
    @State private var isShowingDeleteConfirmation = false
    @State private var isDeletingDynamic = false
    @State private var deleteErrorMessage: String?
    init(
        item: DynamicFeedItem, display: DynamicFeedCardDisplayModel? = nil, api: BiliAPIClient,
        contentWidth: CGFloat? = nil, usesExternalHorizontalInsets: Bool? = nil, allowsDetailNavigation: Bool = true,
        allowsOriginalDetailNavigation: Bool = true, showsActionBar: Bool = true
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
    private var isOwnedByCurrentUser: Bool {
        let account = dependencies.sessionStore.credentialSnapshot(
            for: .interaction, multiAccountEnabled: dependencies.libraryStore.multiAccountEnabled)
        return DynamicDeletionPolicy.isOwnedByCurrentUser(
            authorMID: display.authorOwner?.mid,
            currentUserMID: account.accountMID,
            isLoggedIn: account.isLoggedIn
        )
    }
    var body: some View {
        let article = item.article ?? (articleFeedContext ? item.opusArticle : nil)
        let onRequestDelete: (() -> Void)? =
            (showsActionBar && isOwnedByCurrentUser)
            ? {
                guard !isDeletingDynamic else { return }
                isShowingDeleteConfirmation = true
            }
            : nil
        Group {
            if let video = display.video, display.usesHomeVideoCardStyle {
                DynamicHomeVideoFeedCard(
                    video: video, display: display, initialIsLiked: item.isLiked, contentWidth: contentWidth,
                    usesExternalHorizontalInsets: usesExternalHorizontalInsets,
                    onShowComments: { commentsTarget = item },
                    onRequestDelete: onRequestDelete)
            } else if display.usesSeparatedDynamicLayout && article == nil {
                DynamicSeparatedFeedCardContent(
                    item: item, display: display, contentWidth: contentWidth,
                    usesExternalHorizontalInsets: usesExternalHorizontalInsets,
                    allowsTextCollapsing: allowsDetailNavigation, isTextExpanded: $isTextExpanded,
                    onShowComments: { commentsTarget = item }, onOpenDetail: openDetailAction(for: display),
                    onOpenOriginalDetail: openOriginalDetailAction, showsActionBar: showsActionBar,
                    onRequestDelete: onRequestDelete)
            } else {
                DynamicStandardFeedCardContent(
                    item: item, display: display, contentWidth: contentWidth,
                    usesExternalHorizontalInsets: usesExternalHorizontalInsets,
                    allowsTextCollapsing: allowsDetailNavigation, isTextExpanded: $isTextExpanded,
                    onShowComments: { commentsTarget = item }, onOpenDetail: openDetailAction(for: display),
                    onOpenOriginalDetail: openOriginalDetailAction, showsActionBar: showsActionBar, article: article,
                    onRequestDelete: onRequestDelete)
            }
        }
        .appFullWidthCommentSheet(item: $commentsTarget) { DynamicCommentsSheet(item: $0, api: api) }
        .alert("删除动态", isPresented: $isShowingDeleteConfirmation) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { performDeleteDynamic() }
        } message: {
            Text("删除后将无法恢复，确定要删除这条动态吗？")
        }
        .alert(
            "删除失败",
            isPresented: Binding(get: { deleteErrorMessage != nil }, set: { if !$0 { deleteErrorMessage = nil } })
        ) {
            Button("好", role: .cancel) { deleteErrorMessage = nil }
        } message: {
            Text(deleteErrorMessage ?? "请稍后重试")
        }
    }
    private func performDeleteDynamic() {
        guard !isDeletingDynamic else { return }
        isDeletingDynamic = true
        Haptics.light()
        Task { @MainActor in
            defer { isDeletingDynamic = false }
            do {
                try await api.deleteDynamic(
                    dynamicID: display.dynamicID, type: display.dynamicType, ridStr: display.ridStr)
                Haptics.success()
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                deleteErrorMessage = error.localizedDescription
            }
        }
    }
    private func openDetailAction(for display: DynamicFeedCardDisplayModel) -> (() -> Void)? {
        guard allowsDetailNavigation, let detailNavigationPath, display.supportsDetailNavigation else { return nil }
        if !item.isForward, item.original == nil, let route = item.article?.route(from: item),
            route.supportsNativeReader
        {
            return { detailNavigationPath.wrappedValue.append(route) }
        }
        return { detailNavigationPath.wrappedValue.append(DynamicDetailTarget.loaded(item)) }
    }
    private var openOriginalDetailAction: ((DynamicOriginalItem) -> Void)? {
        guard allowsOriginalDetailNavigation, let detailNavigationPath else { return nil }
        return { original in
            guard original.visible != false, original.hasDisplayableContent,
                DynamicFeedCardDisplayModel.supportsDetailNavigation(original: original)
            else { return }
            let major = original.modules?.moduleDynamic?.major
            let originalArticle =
                major?.article ?? major?.opus.map { DynamicArticle(opus: $0, dynamicID: original.idStr) }
            if let route = originalArticle?.route(from: nil), route.supportsNativeReader {
                let enrichedRoute = ArticleRoute(
                    source: route.source, title: route.title, coverURL: route.coverURL,
                    authorName: original.author?.name ?? route.authorName,
                    authorMID: original.author?.mid ?? route.authorMID,
                    authorAvatarURL: original.author?.face.map { $0.normalizedBiliURL() }.flatMap(URL.init(string:))
                        ?? route.authorAvatarURL, commentOID: route.commentOID, commentType: route.commentType,
                    webURL: route.webURL, dynamicID: original.idStr)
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
        path: Binding<NavigationPath>, api: BiliAPIClient, preloadedOriginalDetails: [String: DynamicFeedItem] = [:]
    ) -> some View {
        navigationDestination(for: DynamicDetailTarget.self) { target in
            DynamicDetailDestination(target: target, api: api, navigationPath: path).environment(
                \.preloadedOriginalDynamicDetails, preloadedOriginalDetails)
        }.environment(\.dynamicDetailNavigationPath, path).environment(
            \.preloadedOriginalDynamicDetails, preloadedOriginalDetails)
    }
    @ViewBuilder func dynamicDetailTapAction(
        _ action: (() -> Void)?, identifier: String, accessibilityLabel: String = "查看动态详情"
    ) -> some View {
        if let action {
            background {
                Button(action: action) { Color.clear.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(
                    accessibilityLabel
                ).accessibilityIdentifier(identifier)
            }.accessibilityAction(named: Text(accessibilityLabel), action)
        } else {
            self
        }
    }
}

enum DynamicDetailTarget: Identifiable, Hashable {
    case loaded(DynamicFeedItem)
    case remote(id: String)
    var id: String {
        switch self {
        case .loaded(let item): "loaded:\(item.idStr)"
        case .remote(let id): "remote:\(id)"
        }
    }
}

private struct DynamicDetailDestination: View {
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoInnerDisplay
    @Environment(\.isDuoFoldedCoverDisplay) private var isDuoFoldedCoverDisplay
    @Environment(\.disablesDuoVerticalBar) private var disablesDuoVerticalBar
    let target: DynamicDetailTarget
    let api: BiliAPIClient
    let navigationPath: Binding<NavigationPath>
    @State private var remoteItem: DynamicFeedItem?
    @State private var loadedDetailItem: DynamicFeedItem?
    @State private var errorMessage: String?
    @State private var retryID = 0
    @State private var isNavigationTitleHidden = false
    var body: some View {
        let activeItem: DynamicFeedItem? =
            switch target {
            case .loaded(let item): loadedDetailItem ?? item
            case .remote: remoteItem
            }
        let activeDisplay = activeItem.map(DynamicFeedCardDisplayModel.init(item:))
        Group {
            switch target {
            case .loaded(let item):
                DynamicDetailView(
                    item: loadedDetailItem ?? item, api: api, navigationPath: navigationPath,
                    isNavigationTitleHidden: $isNavigationTitleHidden
                ).task(id: item.idStr) {
                    if let refreshed = try? await api.fetchDynamicDetail(id: item.idStr) {
                        loadedDetailItem = refreshed
                    }
                }
            case .remote(let id):
                if let remoteItem {
                    DynamicDetailView(
                        item: remoteItem, api: api, navigationPath: navigationPath,
                        isNavigationTitleHidden: $isNavigationTitleHidden)
                } else {
                    Group {
                        if let errorMessage {
                            ErrorStateView(title: "动态详情加载失败", message: errorMessage) { retryID &+= 1 }.padding(24)
                        } else {
                            DelayedLoadingContent {
                                ProgressView("正在加载动态详情").frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }.task(id: retryID) {
                        errorMessage = nil
                        do { remoteItem = try await api.fetchDynamicDetail(id: id) } catch is CancellationError {
                            return
                        } catch { errorMessage = error.localizedDescription }
                    }
                }
            }
        }.navigationTitle("").navigationBarTitleDisplayMode(.inline).toolbar {
            DetailStickyAuthorPrincipalToolbar(
                title: "动态详情", isNavigationTitleHidden: isNavigationTitleHidden, owner: activeDisplay?.authorOwner,
                avatarURLString: activeDisplay?.authorAvatarURLString,
                avatarAccessibilityLabel: activeDisplay?.authorName ?? "")
        }.softTopScrollEdgeContainer().bottomBarBackButton(showsToolbar: activeItem == nil)
            .adaptiveDuoFullscreenChrome(
                isHidden: disablesDuoVerticalBar,
                statusBarHidden: isDuoInnerDisplay || isDuoFoldedCoverDisplay || UIDevice.current.userInterfaceIdiom == .pad,
                persistentOverlaysHidden: false
            ).navigationHistoryTitle("动态详情")
    }
}

private struct DynamicDetailView: View {
    let item: DynamicFeedItem
    let api: BiliAPIClient
    let navigationPath: Binding<NavigationPath>
    @Binding private var isNavigationTitleHidden: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @StateObject private var commentsViewModel: DynamicCommentsViewModel
    @StateObject private var runtimeSettings: DynamicCommentsRuntimeSettingsStore
    @State private var replySheetPresentation: DynamicCommentRepliesSheetPresentation?
    @State private var richCommentComposerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()
    @State private var viewportGeometry: AdaptiveViewportGeometry?
    @State private var currentLikeCount: Int
    @State private var currentRepostCount: Int
    @State private var repostComposerTarget: BiliRepostTarget?
    @State private var isShowingDeleteConfirmation = false
    @State private var isDeletingDynamic = false
    private let display: DynamicFeedCardDisplayModel
    init(
        item: DynamicFeedItem, api: BiliAPIClient, navigationPath: Binding<NavigationPath>,
        isNavigationTitleHidden: Binding<Bool>
    ) {
        self.item = item
        self.api = api
        self.navigationPath = navigationPath
        self._isNavigationTitleHidden = isNavigationTitleHidden
        let displayModel = DynamicFeedCardDisplayModel(item: item)
        self.display = displayModel
        _currentLikeCount = State(initialValue: displayModel.initialLikeCount)
        _currentRepostCount = State(initialValue: item.repostCount ?? 0)
        _commentsViewModel = StateObject(wrappedValue: DynamicCommentsViewModel(item: item, api: api))
        _runtimeSettings = StateObject(
            wrappedValue: DynamicCommentsRuntimeSettingsStore(libraryStore: api.libraryStore))
    }
    private var detailInset: CGFloat {
        guard let viewportGeometry else { return api.libraryStore.standardPageHorizontalInset }
        return AdaptiveLayoutPolicy.horizontalInset(
            for: viewportGeometry.safeSize.width, horizontalSizeClass: horizontalSizeClass,
            containerHeight: viewportGeometry.safeSize.height, adaptiveEnabled: true)
    }
    private var detailContentWidth: CGFloat? {
        guard let viewportGeometry else { return nil }
        let resolved = floor(
            min(viewportGeometry.safeSize.width, AdaptiveLayoutPolicy.readingColumnMaxWidth) - detailInset * 2)
        return resolved > 1 ? resolved : nil
    }
    private var referer: String { "https://t.bilibili.com/\(item.idStr)" }
    private var composerExtras: RichCommentComposerExtras {
        .suggestedAuthor(mid: item.author?.mid, name: item.author?.name, face: item.author?.face)
    }
    private var isOwnedByCurrentUser: Bool {
        let account = api.sessionStore.credentialSnapshot(
            for: .interaction, multiAccountEnabled: api.libraryStore.multiAccountEnabled)
        return DynamicDeletionPolicy.isOwnedByCurrentUser(
            authorMID: item.author?.mid,
            currentUserMID: account.accountMID,
            isLoggedIn: account.isLoggedIn
        )
    }
    private var hasModalComposerPresented: Bool {
        richCommentComposerTarget != nil || repostComposerTarget != nil
    }
    var body: some View {
        let inset = detailInset
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DynamicFeedCard(
                    item: item, display: display, api: api, contentWidth: detailContentWidth,
                    usesExternalHorizontalInsets: true, allowsDetailNavigation: false, showsActionBar: false
                ).environment(\.dynamicDetailNavigationPath, navigationPath).padding(.horizontal, inset).padding(
                    .top, 12
                ).padding(.bottom, 10)
                detailMetaFooter.padding(.horizontal, inset).padding(.bottom, 14)
                CommentSheetSectionBand()
                DynamicCommentsSheetContent(
                    viewModel: commentsViewModel, highlightedCommentID: nil,
                    selectSort: { sort in Task { await commentsViewModel.selectSort(sort) } },
                    showReplies: {
                        replySheetPresentation = DynamicCommentRepliesSheetPresentation(
                            rootComment: $0, initialReplyID: nil)
                    },
                    showReplyInThread: { root, reply in
                        replySheetPresentation = DynamicCommentRepliesSheetPresentation.thread(root: root, reply: reply)
                    }, contentHorizontalPadding: inset, showsInlineComposer: false,
                    openCommentComposer: { richCommentComposerTarget = .dynamic },
                    replyToComment: { root, parent in richCommentComposerTarget = .reply(root: root, parent: parent) }
                ).padding(.top, 10).accessibilityIdentifier("dynamic.detail.inlineComments")
            }.adaptiveReadableWidth().padding(.trailing, viewportGeometry?.trailingChromeClearance ?? 0)
        }.duoCoverFullWidthContainer().defersRemoteImageLoadsDuringFastScroll().accessibilityIdentifier("dynamic.detail.scroll").scrollIndicators(
            .hidden
        ).scrollEdgeEffectStyle(.soft, for: .top).nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
            .nativeBottomScrollEdgeBlurVisibility(isHidden: hasModalComposerPresented).onAdaptiveViewportChange(.content) { nextGeometry in
                if viewportGeometry != nextGeometry { viewportGeometry = nextGeometry }
            }.onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.y + $0.contentInsets.top > 18
            } action: { _, isHidden in
                guard isNavigationTitleHidden != isHidden else { return }
                if reduceMotion {
                    isNavigationTitleHidden = isHidden
                } else {
                    withAnimation(.smooth(duration: 0.18)) { isNavigationTitleHidden = isHidden }
                }
            }.refreshable { await commentsViewModel.reload() }.background(Color(.systemBackground)).toolbarBackground(
                .automatic, for: .bottomBar
            ).toolbar {
                DetailMoreToolbarMenu(
                    shareURL: display.shareURL ?? URL(string: "https://t.bilibili.com/\(display.dynamicID)"),
                    shareLabel: "分享动态",
                    identifier: "dynamic.detail.more", onCopyToast: { commentActionCoordinator.showToast("已复制链接") },
                    onRefresh: { await commentsViewModel.reload() },
                    onDelete: isOwnedByCurrentUser ? {
                        guard !isDeletingDynamic else { return }
                        isShowingDeleteConfirmation = true
                    } : nil)
                if !hasModalComposerPresented {
                    DetailBottomInteractionToolbar(
                        idPrefix: "dynamic.detail.composer", initialIsLiked: item.isLiked,
                        initialLikeCount: display.initialLikeCount,
                        commentCount: commentsViewModel.displayedReplyCount ?? 0,
                        repostCount: currentRepostCount,
                        multiAccountEnabled: { api.libraryStore.multiAccountEnabled },
                        canComment: commentsViewModel.canLoadComments,
                        openComment: { richCommentComposerTarget = .dynamic },
                        openRepost: { repostComposerTarget = display.repostTarget },
                        onLikeStateChange: { currentLikeCount = $0.likeCount },
                        onShowToast: { commentActionCoordinator.showToast($0) },
                        performLike: { try await api.setDynamicLike(dynamicID: display.dynamicID, liked: $0) }
                    )
                }
            }.toolbar(hasModalComposerPresented ? .hidden : .automatic, for: .bottomBar).background {
                RichCommentComposerPresenter(
                    target: $richCommentComposerTarget, draft: { richCommentDrafts.binding(for: $0) }, api: api,
                    contentTarget: CommentLikeTarget(oid: item.commentOID, type: item.commentType, referer: ""),
                    extras: composerExtras,
                    submit: { target, message, pictures in
                        try await submitDynamicComment(
                            api: api, oid: item.commentOID, type: item.commentType, viewModel: commentsViewModel,
                            target: target, message: message, pictures: pictures)
                    },
                    submitWithMetadata: { target, message, pictures, metadata in
                        try await submitDynamicComment(
                            api: api, oid: item.commentOID, type: item.commentType, viewModel: commentsViewModel,
                            target: target, message: message, pictures: pictures, metadata: metadata)
                    }
                ).allowsHitTesting(false)
                DynamicRepostComposerPresenter(target: $repostComposerTarget) { result in
                    currentRepostCount += 1
                    commentActionCoordinator.showToast(result.toastMessage)
                    if result.alsoCommentSucceeded == true {
                        Task { await commentsViewModel.reload() }
                    }
                }.allowsHitTesting(false)
            }.modifier(
                DynamicCommentEnvironmentModifier(
                    item: item, viewModel: commentsViewModel, referer: referer,
                    hitAreaEnabled: runtimeSettings.dynamicCommentHitAreaVisualizationExperimentEnabled,
                    onToast: { commentActionCoordinator.showToast($0) })
            ).commentActionModals(coordinator: commentActionCoordinator, libraryStore: api.libraryStore).task {
                commentsViewModel.setFilterPolicy(runtimeSettings.filterPolicy)
                await commentsViewModel.loadInitial()
            }.onChange(of: runtimeSettings.filterPolicy) { _, policy in commentsViewModel.setFilterPolicy(policy) }
            .appFullWidthCommentSheet(item: $replySheetPresentation) { presentation in
                DynamicCommentRepliesSheet(
                    rootComment: presentation.rootComment, replyStore: commentsViewModel.replyStore, api: api,
                    initialReplyID: presentation.initialReplyID, initialDialogReply: presentation.initialDialogReply,
                    composerExtras: composerExtras,
                    submitReply: { target, message, pictures in
                        try await submitDynamicComment(
                            api: api, oid: item.commentOID, type: item.commentType, viewModel: commentsViewModel,
                            target: target, message: message, pictures: pictures)
                    },
                    submitReplyWithMetadata: { target, message, pictures, metadata in
                        try await submitDynamicComment(
                            api: api, oid: item.commentOID, type: item.commentType, viewModel: commentsViewModel,
                            target: target, message: message, pictures: pictures, metadata: metadata)
                    }
                ).modifier(
                    DynamicCommentEnvironmentModifier(
                        item: item, viewModel: commentsViewModel, referer: referer,
                        hitAreaEnabled: runtimeSettings.dynamicCommentHitAreaVisualizationExperimentEnabled,
                        onToast: { commentActionCoordinator.showToast($0) }))
            }
            .alert("删除动态", isPresented: $isShowingDeleteConfirmation) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) { performDeleteDetailDynamic() }
            } message: {
                Text("删除后将无法恢复，确定要删除这条动态吗？")
            }
    }
    private func performDeleteDetailDynamic() {
        guard !isDeletingDynamic else { return }
        isDeletingDynamic = true
        Haptics.light()
        Task { @MainActor in
            defer { isDeletingDynamic = false }
            do {
                try await api.deleteDynamic(
                    dynamicID: display.dynamicID, type: display.dynamicType, ridStr: display.ridStr)
                Haptics.success()
                dismiss()
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                commentActionCoordinator.showToast(error.localizedDescription)
            }
        }
    }
    @ViewBuilder private var detailMetaFooter: some View {
        let repostCount = currentRepostCount
        let hasStats = repostCount > 0 || currentLikeCount > 0
        if !display.publishTimeText.isEmpty || hasStats {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        if !display.publishTimeText.isEmpty { Text(display.publishTimeText) }
                        if hasStats {
                            HStack(spacing: 10) {
                                if repostCount > 0 { Text("\(BiliFormatters.compactCount(repostCount)) 转发") }
                                if currentLikeCount > 0 { Text("\(BiliFormatters.compactCount(currentLikeCount)) 赞") }
                            }
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        if !display.publishTimeText.isEmpty { Text(display.publishTimeText).lineLimit(1) }
                        Spacer(minLength: 8)
                        if hasStats {
                            HStack(spacing: 8) {
                                if repostCount > 0 { Text("\(BiliFormatters.compactCount(repostCount)) 转发") }
                                if currentLikeCount > 0 { Text("\(BiliFormatters.compactCount(currentLikeCount)) 赞") }
                            }
                        }
                    }
                }
            }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

struct DynamicCommentEnvironmentModifier: ViewModifier {
    let ownerMID: Int?
    let commentOID: String?
    let commentType: Int?
    let viewModel: DynamicCommentsViewModel
    let referer: String
    let hitAreaEnabled: Bool
    let onToast: @MainActor (String) -> Void
    init(
        subject: CommentsSheetSubject, viewModel: DynamicCommentsViewModel, referer: String, hitAreaEnabled: Bool,
        onToast: @escaping @MainActor (String) -> Void
    ) {
        ownerMID = subject.ownerMID
        commentOID = subject.commentOID
        commentType = subject.commentType
        self.viewModel = viewModel
        self.referer = referer
        self.hitAreaEnabled = hitAreaEnabled
        self.onToast = onToast
    }
    init(
        item: DynamicFeedItem, viewModel: DynamicCommentsViewModel, referer: String, hitAreaEnabled: Bool,
        onToast: @escaping @MainActor (String) -> Void
    ) {
        self.init(
            subject: CommentsSheetSubject(item: item), viewModel: viewModel, referer: referer,
            hitAreaEnabled: hitAreaEnabled, onToast: onToast)
    }
    func body(content: Content) -> some View {
        content.environment(\.dynamicCommentHitAreaVisualizationEnabled, hitAreaEnabled).environment(
            \.commentContentOwnerMID, ownerMID
        ).environment(
            \.commentModerationContext,
            viewModel.makeCommentModerationContext(
                contentOwnerMID: ownerMID, referer: referer, onToast: onToast)
        ).commentLikeTarget(oid: commentOID, type: commentType, referer: referer)
    }
}

// MARK: - Feed Card Variants & Subviews

struct DynamicFeedAuthorHeader: View {
    let authorOwner: VideoOwner?
    let avatarURLString: String?
    let authorName, publishTimeText: String
    var onRequestDelete: (() -> Void)? = nil
    init(
        authorOwner: VideoOwner?, avatarURLString: String?, authorName: String, publishTimeText: String,
        onRequestDelete: (() -> Void)? = nil
    ) {
        self.authorOwner = authorOwner
        self.avatarURLString = avatarURLString
        self.authorName = authorName
        self.publishTimeText = publishTimeText
        self.onRequestDelete = onRequestDelete
    }
    init(display: DynamicFeedCardDisplayModel, onRequestDelete: (() -> Void)? = nil) {
        self.init(
            authorOwner: display.authorOwner, avatarURLString: display.authorAvatarURLString,
            authorName: display.authorName, publishTimeText: display.publishTimeText,
            onRequestDelete: onRequestDelete)
    }
    var body: some View {
        HStack(spacing: 9) {
            if let authorOwner, authorOwner.mid > 0 {
                VideoOwnerRouteLink(owner: authorOwner) { authorIdentity }
                    .accessibilityLabel("查看 \(authorName) 的个人空间")
            } else {
                authorIdentity
            }
            Spacer(minLength: 10)
            if !publishTimeText.isEmpty {
                Text(publishTimeText).appTypography(.homeCardMeta, fallback: .caption).monospacedDigit()
                    .foregroundStyle(CommentPalette.secondaryMeta).lineLimit(1).minimumScaleFactor(0.85)
            }
            if let onRequestDelete {
                Menu {
                    Button("删除动态", systemImage: "trash", role: .destructive) {
                        Haptics.light()
                        onRequestDelete()
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("动态更多操作")
                .accessibilityIdentifier("dynamic.card.more")
            }
        }
    }
    private var authorIdentity: some View {
        HStack(spacing: 9) {
            AvatarRemoteImage(urlString: avatarURLString, pixelSize: 96) {
                Image(systemName: "person.crop.circle.fill").foregroundStyle(.secondary)
            }.frame(width: 36, height: 36).clipShape(Circle())
            Text(authorName).appTypography(.author, fallback: .subheadline.weight(.semibold)).fontWeight(.semibold)
                .foregroundStyle(CommentPalette.bodyText).lineLimit(1)
        }.frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
    }
}

private struct DynamicVideoPostContextMenu: ViewModifier {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    let video: VideoItem
    let onRequestDelete: (() -> Void)?
    let onNotice: ((String) -> Void)?
    func body(content: Content) -> some View {
        let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video)
        let bvid = HomeVideoCardContextMenuPolicy.normalizedBVID(for: video)
        content.contextMenu {
            Section {
                if let aid = video.aid, aid > 0, dependencies.sessionStore.isLoggedIn {
                    Button {
                        Task { @MainActor in
                            do {
                                let ctx = try await dependencies.api.libraryManagementContext(purpose: .historyRead)
                                try await dependencies.api.setWatchLater(aid: aid, added: true, context: ctx)
                                Haptics.success()
                                AccessibilityNotification.Announcement("已添加到稍后再看").post()
                                onNotice?("已添加到稍后再看")
                            } catch {
                                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                AccessibilityNotification.Announcement("添加到稍后再看失败").post()
                                onNotice?("添加到稍后再看失败")
                            }
                        }
                    } label: {
                        Label("添加到稍后再看", systemImage: "clock.badge.plus")
                    }
                }
                if let owner = video.owner, owner.mid > 0, let openVideoOwnerRoute {
                    Button {
                        openVideoOwnerRoute(owner)
                    } label: {
                        Label("查看 UP 主空间", systemImage: "person.crop.rectangle")
                    }
                }
            }
            if shareURL != nil || bvid != nil {
                Section {
                    if let shareURL {
                        Button {
                            UIPasteboard.general.string = shareURL.absoluteString
                            Haptics.success()
                            AccessibilityNotification.Announcement("已复制视频链接").post()
                            onNotice?("已复制视频链接")
                        } label: {
                            Label("复制视频链接", systemImage: "link")
                        }
                    }
                    if let bvid {
                        Button {
                            UIPasteboard.general.string = bvid
                            Haptics.success()
                            AccessibilityNotification.Announcement("已复制 \(bvid)").post()
                            onNotice?("已复制 \(bvid)")
                        } label: {
                            Label("复制 BV 号", systemImage: "number")
                        }
                    }
                    if let shareURL {
                        ShareLink(item: shareURL, subject: Text(video.title)) {
                            Label("分享视频", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            if let onRequestDelete {
                Section {
                    Button(role: .destructive) {
                        Haptics.light()
                        onRequestDelete()
                    } label: {
                        Label("删除动态", systemImage: "trash")
                    }
                }
            }
        }
    }
}

struct DynamicHomeVideoFeedCard: View {
    let video: VideoItem
    let display: DynamicFeedCardDisplayModel
    let initialIsLiked: Bool
    let contentWidth: CGFloat?
    let usesExternalHorizontalInsets: Bool
    let onShowComments: () -> Void
    var onRequestDelete: (() -> Void)? = nil
    @State private var externalNotice: String?
    private var horizontalContentInset: CGFloat { usesExternalHorizontalInsets ? 0 : 12 }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DynamicFeedAuthorHeader(display: display, onRequestDelete: onRequestDelete).padding(
                .horizontal, horizontalContentInset)
            VideoRouteLink(video) {
                VStack(alignment: .leading, spacing: 9) {
                    VStack(alignment: .leading, spacing: 0) {
                        DynamicVideoTitleText(
                            video.title, style: .feed, lineLimit: HomeSingleColumnTitlePolicy.defaultLineLimit)
                    }.padding(.horizontal, horizontalContentInset)
                    if let videoDisplay = display.videoDisplay { DynamicFeedVideoCover(display: videoDisplay) }
                }.contentShape(Rectangle()).accessibilityElement(children: .combine).accessibilityLabel(
                    "视频 \(video.title)")
            }.modifier(
                DynamicVideoPostContextMenu(video: video, onRequestDelete: onRequestDelete) { externalNotice = $0 })
            DynamicFeedActionBar(
                display: display, initialIsLiked: initialIsLiked, initialLikeCount: display.initialLikeCount,
                externalNotice: $externalNotice, onShowComments: onShowComments)
        }.padding(.top, 5).padding(.bottom, 7).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DynamicGeneralPostContextMenu: ViewModifier {
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    let display: DynamicFeedCardDisplayModel
    let onOpenDetail: (() -> Void)?
    let onRequestDelete: (() -> Void)?
    let onNotice: ((String) -> Void)?
    func body(content: Content) -> some View {
        let shareURL = display.shareURL ?? URL(string: "https://t.bilibili.com/\(display.dynamicID)")
        let hasOwner = (display.authorOwner?.mid ?? 0) > 0 && openVideoOwnerRoute != nil
        if onOpenDetail != nil || hasOwner || shareURL != nil || onRequestDelete != nil {
            content.contextMenu {
                Section {
                    if let onOpenDetail {
                        Button {
                            Haptics.light()
                            onOpenDetail()
                        } label: {
                            Label("查看动态详情", systemImage: "doc.text.magnifyingglass")
                        }
                    }
                    if let owner = display.authorOwner, owner.mid > 0, let openVideoOwnerRoute {
                        Button {
                            Haptics.light()
                            openVideoOwnerRoute(owner)
                        } label: {
                            Label("查看 UP 主空间", systemImage: "person.crop.rectangle")
                        }
                    }
                }
                if let shareURL {
                    Section {
                        Button {
                            UIPasteboard.general.string = shareURL.absoluteString
                            Haptics.success()
                            AccessibilityNotification.Announcement("已复制动态链接").post()
                            onNotice?("已复制动态链接")
                        } label: {
                            Label("复制动态链接", systemImage: "link")
                        }
                        ShareLink(item: shareURL, subject: Text(display.shareTitle), message: Text(display.shareMessage)) {
                            Label("分享动态", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                if let onRequestDelete {
                    Section {
                        Button(role: .destructive) {
                            Haptics.light()
                            onRequestDelete()
                        } label: {
                            Label("删除动态", systemImage: "trash")
                        }
                    }
                }
            }
        } else {
            content
        }
    }
}

struct DynamicStandardFeedCardContent: View {
    let item: DynamicFeedItem
    let display: DynamicFeedCardDisplayModel
    let contentWidth: CGFloat?
    let usesExternalHorizontalInsets, allowsTextCollapsing: Bool
    @Binding var isTextExpanded: Bool
    let onShowComments: () -> Void
    let onOpenDetail: (() -> Void)?
    let onOpenOriginalDetail: ((DynamicOriginalItem) -> Void)?
    let showsActionBar: Bool
    var article: DynamicArticle?
    var onRequestDelete: (() -> Void)? = nil
    @State private var externalNotice: String?
    private var horizontalContentInset: CGFloat { usesExternalHorizontalInsets ? 0 : 12 }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                DynamicFeedAuthorHeader(display: display, onRequestDelete: onRequestDelete).padding(
                    .horizontal, horizontalContentInset)
                if article == nil
                    || (display.topLevelDisplayText != article?.summary
                        && display.topLevelDisplayText != article?.title),
                    let text = display.topLevelDisplayText, !text.isEmpty
                {
                    DynamicFeedTextContent(
                        collapsedInput: display.collapsedTextInput, expandedInput: display.expandedTextInput,
                        copyText: text, preferredWidth: contentWidth, onOpenDetail: onOpenDetail,
                        allowsCollapsing: allowsTextCollapsing,
                        onCopiedText: { externalNotice = "已复制正文" },
                        isExpanded: $isTextExpanded
                    ).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, horizontalContentInset)
                }
                if let pgc = display.pgc {
                    DynamicPGCRouteLink(pgc: pgc).padding(.horizontal, horizontalContentInset)
                } else if let paidContent = display.paidContent, display.paidContentRendersAsTextOnly {
                    DynamicPaidArticleTextRouteLink(content: paidContent, chargeURL: display.paidChargeURL) {
                        DynamicPaidArticleTextPreview(content: paidContent)
                    }.padding(.horizontal, horizontalContentInset)
                } else if let paidContent = display.paidContent {
                    DynamicPaidContentRouteLink(content: paidContent, video: display.paidVideo) {
                        DynamicPaidContentPreview(content: paidContent, style: .large)
                    }
                } else if let article {
                    DynamicArticlePreview(article: article, item: item).padding(.horizontal, horizontalContentInset)
                } else if let video = display.video {
                    VideoRouteLink(video) { DynamicArchivePreview(video: video, style: .large, showsHeader: false) }
                }
                if let live = display.live {
                    DynamicLiveRouteLink(room: display.liveRoom) { DynamicLivePreview(live: live, style: .large) }
                }
                if article == nil && !display.imageItems.isEmpty {
                    DynamicImageThumbnailStrip(
                        images: display.imageItems, availableWidth: contentWidth,
                        usesDetailSingleImageLayout: !allowsTextCollapsing)
                }
                if let original = item.original {
                    DynamicOriginalPreview(
                        item: original, parentID: item.id, contentWidth: contentWidth,
                        maxTextLines: allowsTextCollapsing ? 5 : nil,
                        onOpenDetail: onOpenOriginalDetail.map { action in { action(original) } }
                    ).padding(.horizontal, horizontalContentInset)
                } else if item.isForward {
                    DynamicForwardUnavailableView().padding(.horizontal, horizontalContentInset)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).dynamicDetailTapAction(
                onOpenDetail, identifier: "dynamic.feed.detailTapArea.\(display.dynamicID).content"
            ).modifier(
                DynamicGeneralPostContextMenu(
                    display: display, onOpenDetail: onOpenDetail, onRequestDelete: onRequestDelete
                ) { externalNotice = $0 })
            if showsActionBar {
                DynamicFeedActionBar(
                    display: display, initialIsLiked: item.isLiked, initialLikeCount: display.initialLikeCount,
                    externalNotice: $externalNotice,
                    onShowComments: onShowComments)
            }
        }.padding(.top, 5).padding(.bottom, 7).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DynamicSeparatedFeedCardContent: View {
    let item: DynamicFeedItem
    let display: DynamicFeedCardDisplayModel
    let contentWidth: CGFloat?
    let usesExternalHorizontalInsets, allowsTextCollapsing: Bool
    @Binding var isTextExpanded: Bool
    let onShowComments: () -> Void
    let onOpenDetail: (() -> Void)?
    let onOpenOriginalDetail: ((DynamicOriginalItem) -> Void)?
    let showsActionBar: Bool
    var onRequestDelete: (() -> Void)? = nil
    @State private var externalNotice: String?
    private var horizontalContentInset: CGFloat { usesExternalHorizontalInsets ? 0 : 12 }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            DynamicFeedAuthorHeader(display: display, onRequestDelete: onRequestDelete).padding(
                .horizontal, horizontalContentInset
            )
            .dynamicDetailTapAction(
                onOpenDetail, identifier: "dynamic.feed.detailTapArea.\(display.dynamicID).author")
            VStack(alignment: .leading, spacing: 10) {
                if let text = display.topLevelDisplayText, !text.isEmpty {
                    DynamicFeedTextContent(
                        collapsedInput: display.collapsedTextInput, expandedInput: display.expandedTextInput,
                        copyText: text, preferredWidth: contentWidth, onOpenDetail: onOpenDetail,
                        allowsCollapsing: allowsTextCollapsing,
                        onCopiedText: { externalNotice = "已复制正文" },
                        isExpanded: $isTextExpanded
                    ).frame(maxWidth: .infinity, alignment: .leading)
                }
                if let pgc = display.pgc {
                    DynamicPGCRouteLink(pgc: pgc, compact: true)
                } else if let paidContent = display.paidContent, display.paidContentRendersAsTextOnly {
                    DynamicPaidArticleTextRouteLink(content: paidContent, chargeURL: display.paidChargeURL) {
                        DynamicPaidArticleTextPreview(content: paidContent)
                    }
                } else if let paidContent = display.paidContent {
                    DynamicPaidContentRouteLink(content: paidContent, video: display.paidVideo) {
                        DynamicPaidContentPreview(content: paidContent, style: .compact)
                    }
                }
                if !display.imageItems.isEmpty {
                    DynamicImageThumbnailStrip(
                        images: display.imageItems, availableWidth: contentWidth,
                        usesDetailSingleImageLayout: !allowsTextCollapsing)
                }
                if let original = item.original {
                    DynamicOriginalPreview(
                        item: original, parentID: item.id, contentWidth: contentWidth,
                        maxTextLines: allowsTextCollapsing ? 5 : nil,
                        onOpenDetail: onOpenOriginalDetail.map { action in { action(original) } })
                } else if item.isForward {
                    DynamicForwardUnavailableView()
                }
            }.frame(maxWidth: .infinity, alignment: .leading).dynamicDetailTapAction(
                onOpenDetail, identifier: "dynamic.feed.detailTapArea.\(display.dynamicID).content"
            ).modifier(
                DynamicGeneralPostContextMenu(
                    display: display, onOpenDetail: onOpenDetail, onRequestDelete: onRequestDelete
                ) { externalNotice = $0 }
            ).padding(.horizontal, horizontalContentInset).padding(.top, 1)
            if showsActionBar {
                DynamicFeedActionBar(
                    display: display, initialIsLiked: item.isLiked, initialLikeCount: display.initialLikeCount,
                    externalNotice: $externalNotice,
                    onShowComments: onShowComments
                ).padding(.top, 1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Feed Action Controls

nonisolated struct DynamicLikeDisplayState: Equatable, Sendable {
    let isLiked: Bool
    let likeCount: Int
    func toggled() -> DynamicLikeDisplayState {
        DynamicLikeDisplayState(isLiked: !isLiked, likeCount: max(0, likeCount + (isLiked ? -1 : 1)))
    }
}

nonisolated enum DynamicActionBarAccessibilityPolicy {
    static func likeSystemImage(isLiked: Bool) -> String {
        isLiked ? "hand.thumbsup.fill" : "hand.thumbsup"
    }

    static func shareAccessibilityLabel(count: Int?) -> String {
        guard let count, count > 0 else { return "分享动态" }
        return "分享动态，\(BiliFormatters.compactCount(count)) 次转发"
    }

    static func repostAccessibilityLabel(count: Int?) -> String {
        guard let count, count > 0 else { return "转发动态" }
        return "转发动态，\(BiliFormatters.compactCount(count)) 次转发"
    }

    static func commentAccessibilityLabel(count: Int?) -> String {
        guard let count, count > 0 else { return "评论" }
        return "评论，\(BiliFormatters.compactCount(count)) 条"
    }

    static func likeAccessibilityLabel(isLiked: Bool, count: Int) -> String {
        let verb = isLiked ? "已点赞" : "点赞"
        return count > 0 ? "\(verb)，\(BiliFormatters.compactCount(count))" : verb
    }

    static func noticeDurationSeconds(isAssistiveTechnologyRunning: Bool) -> Double {
        isAssistiveTechnologyRunning ? 5.0 : 2.8
    }

    static let noticeMinimumHitHeight: CGFloat = 44
}

struct DynamicActionPillLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title, systemImage: String
    var body: some View {
        Label(title, systemImage: systemImage).font(.caption.weight(.semibold)).labelStyle(.titleAndIcon)
            .monospacedDigit().contentTransition(reduceMotion ? .identity : .numericText())
            .lineLimit(1).minimumScaleFactor(0.78).allowsTightening(true)
            .frame(maxWidth: .infinity, minHeight: 32).padding(.horizontal, 3).dynamicActionHitTarget()
    }
}

struct DynamicActionPill: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.videoDetailActionButtonStyle) private var actionButtonStyle
    let title, systemImage: String
    var accessibilityTitle: String? = nil
    let isSelected: Bool
    var isDisabled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) { DynamicActionPillLabel(title: title, systemImage: systemImage) }
            .dynamicActionButtonAppearance(usesPlainStyle: actionButtonStyle.usesPlainStyle, prominent: isSelected)
            .tint(isSelected ? appTintColor : .secondary).disabled(isDisabled)
            .accessibilityLabel(accessibilityTitle ?? title)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension View {
    @ViewBuilder func dynamicActionButtonAppearance(usesPlainStyle: Bool, prominent: Bool) -> some View {
        if usesPlainStyle {
            buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.regular)
        } else {
            biliGlassButtonStyle(prominent: prominent).controlSize(.small)
        }
    }
    func dynamicActionHitTarget() -> some View {
        padding(.vertical, 8).contentShape(Rectangle()).padding(.vertical, -8)
    }
}

struct DynamicFeedActionBar: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.videoDetailActionButtonStyle) private var actionButtonStyle
    let display: DynamicFeedCardDisplayModel
    let initialIsLiked: Bool
    let initialLikeCount: Int
    var externalNotice: Binding<String?>?
    let onShowComments: () -> Void
    @State private var likeState: DynamicLikeDisplayState
    @State private var isMutatingLike = false
    @State private var repostCountOffset = 0
    @State private var repostComposerTarget: BiliRepostTarget?
    @State private var actionMessage: String?
    @State private var actionMessageTask: Task<Void, Never>?
    init(
        display: DynamicFeedCardDisplayModel, initialIsLiked: Bool, initialLikeCount: Int,
        externalNotice: Binding<String?>? = nil,
        onShowComments: @escaping () -> Void
    ) {
        self.display = display
        self.initialIsLiked = initialIsLiked
        self.initialLikeCount = initialLikeCount
        self.externalNotice = externalNotice
        self.onShowComments = onShowComments
        _likeState = State(initialValue: DynamicLikeDisplayState(isLiked: initialIsLiked, likeCount: initialLikeCount))
    }
    private var sourceLikeState: DynamicLikeDisplayState {
        DynamicLikeDisplayState(isLiked: initialIsLiked, likeCount: initialLikeCount)
    }
    var body: some View {
        let noticeTransition: AnyTransition =
            reduceMotion
            ? .opacity : .opacity.combined(with: .scale(scale: 0.94, anchor: .bottomTrailing))
        Group {
            if actionButtonStyle.usesPlainStyle { actionRow } else { GlassEffectContainer(spacing: 8) { actionRow } }
        }.frame(maxWidth: .infinity).padding(.top, 3).overlay(alignment: .bottomTrailing) {
            if let actionMessage {
                let isWarning = actionMessage.contains("失败") || actionMessage.contains("请先登录")
                    || actionMessage.contains("暂无")
                let forcesOpaque = colorSchemeContrast == .increased || reduceTransparency
                Button {
                    Haptics.light()
                    dismissActionMessage()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isWarning ? Color.orange : Color.green)
                            .accessibilityHidden(true)
                        Text(actionMessage).font(.caption.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                        Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }.padding(.horizontal, 12).padding(.vertical, 6)
                        .frame(minHeight: DynamicActionBarAccessibilityPolicy.noticeMinimumHitHeight)
                        .background {
                            if forcesOpaque {
                                Capsule().fill(Color(.secondarySystemGroupedBackground))
                            }
                        }
                        .biliGlassEffect(interactive: true, in: Capsule())
                        .overlay {
                            if forcesOpaque {
                                Capsule().strokeBorder(Color(.separator).opacity(0.5), lineWidth: 1)
                            }
                        }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityLabel(actionMessage).accessibilityHint("轻点关闭提示")
                    .accessibilityAction(named: Text("关闭提示")) { dismissActionMessage() }
                    .padding(.trailing, 12).padding(.bottom, 6)
                    .transition(noticeTransition)
            }
        }.onDisappear {
            actionMessageTask?.cancel()
            actionMessageTask = nil
        }.onChange(of: sourceLikeState) { _, state in if !isMutatingLike { likeState = state } }
            .onChange(of: display.dynamicID) { _, _ in repostCountOffset = 0 }
            .onChange(of: externalNotice?.wrappedValue) { _, incoming in
                guard let incoming, !incoming.isEmpty else { return }
                showActionMessage(incoming, playsFeedback: false)
                externalNotice?.wrappedValue = nil
            }
            .background {
                DynamicRepostComposerPresenter(target: $repostComposerTarget) { result in
                    repostCountOffset += 1
                    showActionMessage(result.toastMessage, playsFeedback: false)
                }
                .allowsHitTesting(false)
            }
    }
    private var displayedRepostCount: Int? {
        let base = display.rawRepostCount ?? 0
        let total = base + repostCountOffset
        return total > 0 ? total : display.rawRepostCount
    }
    private var actionRow: some View {
        let effectiveRepostCount = displayedRepostCount
        let effectiveRepostTitle = DynamicFeedCardDisplayModel.statTitle(count: effectiveRepostCount, fallback: "转发")
        return HStack(spacing: 8) {
            DynamicActionPill(
                title: effectiveRepostTitle, systemImage: "arrow.2.squarepath",
                accessibilityTitle: DynamicActionBarAccessibilityPolicy.repostAccessibilityLabel(
                    count: effectiveRepostCount),
                isSelected: false
            ) {
                Haptics.light()
                repostComposerTarget = display.repostTarget
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("dynamic.card.repost")
            DynamicActionPill(
                title: display.commentTitle, systemImage: "bubble.left",
                accessibilityTitle: DynamicActionBarAccessibilityPolicy.commentAccessibilityLabel(
                    count: display.rawReplyCount),
                isSelected: false
            ) {
                Haptics.light()
                onShowComments()
            }.frame(maxWidth: .infinity)
            DynamicActionPill(
                title: DynamicFeedCardDisplayModel.statTitle(count: likeState.likeCount, fallback: "点赞"),
                systemImage: DynamicActionBarAccessibilityPolicy.likeSystemImage(isLiked: likeState.isLiked),
                accessibilityTitle: DynamicActionBarAccessibilityPolicy.likeAccessibilityLabel(
                    isLiked: likeState.isLiked, count: likeState.likeCount),
                isSelected: likeState.isLiked, isDisabled: isMutatingLike,
                action: toggleLike
            ).frame(maxWidth: .infinity)
        }.frame(maxWidth: .infinity)
    }
    private func toggleLike() {
        Haptics.light()
        let account = dependencies.sessionStore.credentialSnapshot(
            for: .interaction, multiAccountEnabled: dependencies.libraryStore.multiAccountEnabled)
        guard account.isLoggedIn else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showActionMessage("请先登录账号", playsFeedback: false)
            return
        }
        guard !isMutatingLike else { return }
        let previousState = likeState
        let targetState = previousState.toggled()
        isMutatingLike = true
        if reduceMotion {
            likeState = targetState
        } else {
            withAnimation(.snappy(duration: 0.2)) { likeState = targetState }
        }
        Task { @MainActor in
            do {
                try await dependencies.api.setDynamicLike(dynamicID: display.dynamicID, liked: targetState.isLiked)
            } catch {
                if reduceMotion {
                    likeState = previousState
                } else {
                    withAnimation(.snappy(duration: 0.2)) { likeState = previousState }
                }
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                showActionMessage("操作失败：\(error.localizedDescription)", playsFeedback: false)
            }
            isMutatingLike = false
        }
    }
    private func showActionMessage(_ message: String, playsFeedback: Bool = true) {
        if playsFeedback { Haptics.light() }
        AccessibilityNotification.Announcement(message).post()
        actionMessageTask?.cancel()
        if reduceMotion {
            actionMessage = message
        } else {
            withAnimation(.snappy(duration: 0.18)) { actionMessage = message }
        }
        let isAssistive = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        let durationSeconds = DynamicActionBarAccessibilityPolicy.noticeDurationSeconds(
            isAssistiveTechnologyRunning: isAssistive)
        actionMessageTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(durationSeconds))
            guard !Task.isCancelled else { return }
            dismissActionMessage()
        }
    }
    private func dismissActionMessage() {
        actionMessageTask?.cancel()
        actionMessageTask = nil
        if reduceMotion {
            actionMessage = nil
        } else {
            withAnimation(.snappy(duration: 0.18)) { actionMessage = nil }
        }
    }
}

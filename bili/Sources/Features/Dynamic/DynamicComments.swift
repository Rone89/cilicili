import Combine
import SwiftUI

typealias DynamicCommentAvatar = CommentAvatar

struct DynamicCommentImageGrid: View {
    let images: [DynamicImageItem]
    var body: some View {
        if !images.isEmpty {
            CompactDynamicImageMosaicGrid(
                images: images, accessibilityName: "评论图片", placeholderFill: Color(.secondarySystemGroupedBackground)
            ).dynamicCommentHitArea(.control)
        }
    }
}

// MARK: - Hit Area Visualization & State Views

private struct DynamicCommentHitAreaVisualizationKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var dynamicCommentHitAreaVisualizationEnabled: Bool {
        get { self[DynamicCommentHitAreaVisualizationKey.self] }
        set { self[DynamicCommentHitAreaVisualizationKey.self] = newValue }
    }
}

enum DynamicCommentHitAreaKind: Equatable {
    case reply, control
    fileprivate var color: Color { self == .reply ? .pink.opacity(0.18) : .purple.opacity(0.22) }
    fileprivate var cornerRadius: CGFloat { self == .reply ? 8 : 10 }
}

extension View {
    func dynamicCommentHitArea(_ kind: DynamicCommentHitAreaKind) -> some View {
        modifier(DynamicCommentHitAreaVisualization(kind: kind))
    }
}

private struct DynamicCommentHitAreaVisualization: ViewModifier {
    @Environment(\.dynamicCommentHitAreaVisualizationEnabled) private var isEnabled
    let kind: DynamicCommentHitAreaKind
    func body(content: Content) -> some View {
        content.background {
            if isEnabled, kind == .reply {
                RoundedRectangle(cornerRadius: kind.cornerRadius, style: .continuous).fill(kind.color).allowsHitTesting(
                    false
                ).accessibilityHidden(true)
            }
        }.overlay {
            if isEnabled, kind == .control {
                RoundedRectangle(cornerRadius: kind.cornerRadius, style: .continuous).fill(kind.color).allowsHitTesting(
                    false
                ).accessibilityHidden(true)
            }
        }
    }
}

struct DynamicCommentPlainEmptyStateView: View {
    let title, systemImage, message: String
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage).font(.system(size: 28, weight: .semibold)).foregroundStyle(.secondary)
            VStack(spacing: 5) {
                Text(title).font(.headline).foregroundStyle(.primary).multilineTextAlignment(.center)
                Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(
                    horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.vertical, 24).accessibilityElement(
            children: .combine)
    }
}

struct DynamicCommentErrorView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let message: String
    let retry: () -> Void
    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                Text("评论加载失败").font(.subheadline.weight(.semibold))
            }
            Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Button {
                Haptics.light()
                retry()
            } label: {
                Label("重试", systemImage: "arrow.clockwise").font(.caption.weight(.semibold))
                    .padding(.horizontal, 12).frame(minHeight: 36)
            }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(appTintColor)
                .frame(minHeight: 44).contentShape(Rectangle())
        }.frame(maxWidth: .infinity, alignment: .leading).padding(13).background(
            Color(.secondarySystemGroupedBackground), in: cardShape
        ).overlay { cardShape.strokeBorder(Color(.separator).opacity(0.24), lineWidth: 0.6) }
            .onAppear { AccessibilityNotification.Announcement("评论加载失败").post() }
    }
}

// MARK: - Comment Text & Reply Target Detection

struct DynamicCommentText: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appThemeTintColor) private var appTintColor
    let content: CommentContent?
    let font: Font
    let textColor: Color
    let emoteSize: CGFloat
    let leadingName: String?
    let leadingNameColor: Color
    let showsLeadingUPBadge: Bool
    let typographyRole, leadingNameTypographyRole: AppTypography.Role?
    let onNonLinkTap: (() -> Void)?
    let onExpand: (() -> Void)?
    init(
        content: CommentContent?, font: Font, textColor: Color, emoteSize: CGFloat, leadingName: String? = nil,
        leadingNameColor: Color = CommentPalette.previewAuthorName, showsLeadingUPBadge: Bool = false,
        typographyRole: AppTypography.Role? = nil, leadingNameTypographyRole: AppTypography.Role? = nil,
        onNonLinkTap: (() -> Void)? = nil, onExpand: (() -> Void)? = nil
    ) {
        self.content = content
        self.font = font
        self.textColor = textColor
        self.emoteSize = emoteSize
        self.leadingName = leadingName
        self.leadingNameColor = leadingNameColor
        self.showsLeadingUPBadge = showsLeadingUPBadge
        self.typographyRole = typographyRole
        self.leadingNameTypographyRole = leadingNameTypographyRole
        self.onNonLinkTap = onNonLinkTap
        self.onExpand = onExpand
    }
    var body: some View {
        let resolvedFont =
            typographyRole.map { Font($0.uiFont(contentSizeCategory: dynamicTypeSize.uiContentSizeCategory)) } ?? font
        BiliEmoteText(
            content: content, font: resolvedFont, textColor: textColor, emoteSize: emoteSize, leadingName: leadingName,
            leadingNameColor: leadingNameColor, linkColor: appTintColor, showsLeadingUPBadge: showsLeadingUPBadge,
            lineSpacing: CommentTypography.bodyLineSpacing, typographyRole: typographyRole,
            leadingNameTypographyRole: leadingNameTypographyRole, onNonLinkTap: onNonLinkTap, onExpand: onExpand
        ).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
    }
}

enum DynamicCommentTextBuilder {
    static func hasReplyTarget(in message: String?) -> Bool {
        guard let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines),
            let verb = ["回复", "回覆", "回復"].first(where: { trimmed.hasPrefix($0) })
        else { return false }
        var cursor = trimmed.index(trimmed.startIndex, offsetBy: verb.count)
        while cursor < trimmed.endIndex, trimmed[cursor].isWhitespace { cursor = trimmed.index(after: cursor) }
        guard cursor < trimmed.endIndex, trimmed[cursor] == "@",
            let colon = trimmed[cursor...].firstIndex(where: { $0 == ":" || $0 == "：" })
        else { return false }
        return !String(trimmed[cursor..<colon]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - Top-Level Comments Sheet, Header, List, Row & Footer

/// Whose comments a comment sheet shows: a dynamic post, or a video in the portrait player (Issue #78).
struct CommentsSheetSubject: Identifiable {
    let id: String
    let commentOID: String?
    let commentType: Int?
    let replyCount: Int?
    let ownerMID: Int?
    let ownerName, ownerFace: String?
    let referer: String
    init(
        id: String, commentOID: String?, commentType: Int?, replyCount: Int?, ownerMID: Int?, ownerName: String?,
        ownerFace: String?, referer: String
    ) {
        self.id = id
        self.commentOID = commentOID
        self.commentType = commentType
        self.replyCount = replyCount
        self.ownerMID = ownerMID
        self.ownerName = ownerName
        self.ownerFace = ownerFace
        self.referer = referer
    }
    init(item: DynamicFeedItem) {
        self.init(
            id: item.idStr, commentOID: item.commentOID, commentType: item.commentType, replyCount: item.replyCount,
            ownerMID: item.author?.mid, ownerName: item.author?.name, ownerFace: item.author?.face,
            referer: "https://t.bilibili.com/\(item.idStr)")
    }
}

/// Mirror successful moderation in the already-loaded detail list, without issuing a second mutation.
private struct PortraitCommentModeration: ViewModifier {
    @Environment(\.commentModerationContext) private var sheet
    let video: VideoDetailViewModel?
    let subject: CommentsSheetSubject

    func body(content: Content) -> some View {
        if let video, let sheet {
            let currentVideo = { [weak video, subject] () -> VideoDetailViewModel? in
                guard let video, let target = video.commentTarget,
                    target.oid == subject.commentOID, target.type == subject.commentType
                else { return nil }
                return video
            }
            content.environment(\.commentModerationContext, CommentModerationContext(
                target: sheet.target, api: sheet.api, contentOwnerMID: sheet.contentOwnerMID,
                onDeleteLocal: { comment in
                    sheet.onDeleteLocal(comment)
                    currentVideo()?.removeCommentLocally(rpid: comment.rpid)
                }, onPinLocal: { comment, pinned in
                    sheet.onPinLocal(comment, pinned)
                    currentVideo()?.updatePinnedCommentLocally(rpid: comment.rpid, pinned: pinned)
                }, onBlockAuthorLocal: { mid in
                    sheet.onBlockAuthorLocal(mid)
                    currentVideo()?.removeCommentsByAuthorLocally(mid: mid)
                }, onToast: sheet.onToast))
        } else {
            content
        }
    }
}

struct DynamicCommentsSheet: View {
    let subject: CommentsSheetSubject
    private let video: VideoDetailViewModel?
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: DynamicCommentsViewModel
    @StateObject private var runtimeSettings: DynamicCommentsRuntimeSettingsStore
    @State private var replySheetPresentation: DynamicCommentRepliesSheetPresentation?
    @State private var composerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()
    init(subject: CommentsSheetSubject, api: BiliAPIClient, video: VideoDetailViewModel? = nil) {
        self.subject = subject
        self.video = video
        _viewModel = StateObject(
            wrappedValue: DynamicCommentsViewModel(
                commentOID: subject.commentOID, commentType: subject.commentType, replyCount: subject.replyCount,
                api: api))
        _runtimeSettings = StateObject(
            wrappedValue: DynamicCommentsRuntimeSettingsStore(libraryStore: api.libraryStore))
    }
    init(item: DynamicFeedItem, api: BiliAPIClient) {
        self.init(subject: CommentsSheetSubject(item: item), api: api)
    }
    private var referer: String { subject.referer }
    private var composerExtras: RichCommentComposerExtras {
        video?.makeRichCommentComposerExtras()
            ?? .suggestedAuthor(mid: subject.ownerMID, name: subject.ownerName, face: subject.ownerFace)
    }
    private func submit(
        _ target: DynamicCommentComposerTarget, _ message: String, _ pictures: [DynamicCommentImage]?,
        _ metadata: RichCommentSubmissionMetadata = .empty
    ) async throws {
        if let video {
            guard !video.isPlaybackInvalidatedForNavigation,
                video.portraitComments.matches(subject, target: video.commentTarget)
            else { throw BiliAPIError.api(code: -1, message: "当前视频已切换，请重新打开评论") }
        }
        try await submitDynamicComment(
            api: dependencies.api, oid: subject.commentOID, type: subject.commentType, viewModel: viewModel,
            target: target, message: message, pictures: pictures, metadata: metadata)
        // A video detail list can already have a different sort, cursor and loaded thread set.
        guard let video, video.didCompleteInitialCommentLoad || !video.comments.isEmpty || video.commentState.isLoading
        else { return }
        Task { @MainActor [weak video, subject] in
            guard let video, !video.isPlaybackInvalidatedForNavigation, let current = video.commentTarget,
                current.oid == subject.commentOID, current.type == subject.commentType
            else { return }
            await video.retryComments()
        }
    }
    var body: some View {
        CommentOwnerProfileNavigationContainer(title: "评论") {
            DynamicCommentsSheetNativeHost(
                viewModel: viewModel,
                ownerMID: subject.ownerMID,
                diagnosticsMetricsID: "dyn:\(subject.id)",
                selectSort: { sort in await viewModel.selectSort(sort) },
                showReplies: {
                    replySheetPresentation = DynamicCommentRepliesSheetPresentation(
                        rootComment: $0, initialReplyID: nil)
                },
                showReplyInThread: { root, reply in
                    replySheetPresentation = DynamicCommentRepliesSheetPresentation.thread(root: root, reply: reply)
                },
                openCommentComposer: { composerTarget = .dynamic },
                replyToComment: { root, parent in composerTarget = .reply(root: root, parent: parent) }
            )
            .task {
                runtimeSettings.bind(dependencies.libraryStore)
                viewModel.setFilterPolicy(runtimeSettings.filterPolicy)
                await viewModel.loadInitial()
            }
        }.modifier(PortraitCommentModeration(video: video, subject: subject)).modifier(
            DynamicCommentEnvironmentModifier(
                subject: subject, viewModel: viewModel, referer: referer,
                hitAreaEnabled: runtimeSettings.dynamicCommentHitAreaVisualizationExperimentEnabled,
                onToast: { commentActionCoordinator.showToast($0) })
        ).commentActionModals(coordinator: commentActionCoordinator, libraryStore: dependencies.libraryStore).onChange(
            of: runtimeSettings.filterPolicy
        ) { _, policy in viewModel.setFilterPolicy(policy) }.commentSheetPresentation(
            onDismiss: { dismiss() }, onRefresh: { Task { await viewModel.reload() } }
        ).appFullWidthCommentSheet(item: $replySheetPresentation) { presentation in
            DynamicCommentRepliesSheet(
                rootComment: presentation.rootComment, replyStore: viewModel.replyStore, api: dependencies.api,
                initialReplyID: presentation.initialReplyID, initialDialogReply: presentation.initialDialogReply,
                composerExtras: composerExtras,
                submitReply: { try await submit($0, $1, $2) },
                submitReplyWithMetadata: { try await submit($0, $1, $2, $3) }
            ).modifier(PortraitCommentModeration(video: video, subject: subject)).modifier(
                DynamicCommentEnvironmentModifier(
                    subject: subject, viewModel: viewModel, referer: referer,
                    hitAreaEnabled: runtimeSettings.dynamicCommentHitAreaVisualizationExperimentEnabled,
                    onToast: { commentActionCoordinator.showToast($0) }))
        }.background {
            RichCommentComposerPresenter(
                target: $composerTarget, draft: { richCommentDrafts.binding(for: $0) }, api: dependencies.api,
                contentTarget: CommentLikeTarget(oid: subject.commentOID, type: subject.commentType, referer: ""),
                extras: composerExtras,
                submit: { try await submit($0, $1, $2) },
                submitWithMetadata: { try await submit($0, $1, $2, $3) }
            ).allowsHitTesting(false)
        }
    }
}

struct DynamicCommentsSheetNativeHost: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.commentBodyCollapseLineLimit) private var commentBodyCollapseLineLimit
    @Environment(\.commentInlineReplyExpandThreshold) private var commentInlineReplyExpandThreshold
    @Environment(\.commentLikeTarget) private var commentLikeTarget
    @Environment(\.commentTimestampJumpContext) private var commentTimestampJumpContext
    @Environment(\.commentModerationContext) private var commentModerationContext
    @Environment(\.commentActionCoordinator) private var commentActionCoordinator
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @ObservedObject var viewModel: DynamicCommentsViewModel
    let ownerMID: Int?
    let diagnosticsMetricsID: String
    let selectSort: (CommentSort) async -> Void
    let showReplies: (Comment) -> Void
    let showReplyInThread: (Comment, Comment) -> Void
    let openCommentComposer: () -> Void
    let replyToComment: (Comment, Comment) -> Void
    @StateObject private var renderStore = VideoDetailCommentsRenderStore()

    private func syncRenderStore() {
        let replyCountText: String? = {
            guard let count = viewModel.displayedReplyCount, count > 0 else { return nil }
            return BiliFormatters.compactCount(count)
        }()
        let canLoad = viewModel.canLoadComments
        let resolvedState: LoadingState = canLoad ? viewModel.state : .loaded
        let didFinishInitial: Bool = {
            if !canLoad { return true }
            if !viewModel.comments.isEmpty { return true }
            switch viewModel.state {
            case .loaded, .failed: return true
            case .idle, .loading: return false
            }
        }()
        renderStore.updateSnapshot { next in
            next.setComments(canLoad ? viewModel.comments : [])
            next.state = resolvedState
            next.loadMoreState = canLoad ? viewModel.loadMoreState : .idle
            next.selectedSort = viewModel.selectedSort
            next.didCompleteInitialLoad = didFinishInitial
            next.hasMoreComments = canLoad && viewModel.hasMoreComments
            next.foldCard = canLoad ? viewModel.foldCard : nil
            next.isLoadingFoldedComments = canLoad && viewModel.isLoadingFoldedComments
            next.replyCountText = replyCountText
            next.inputDisable = !canLoad
            next.inputDisableText = canLoad ? nil : "该动态暂未开放评论"
        }
    }

    var body: some View {
        let pad = LibraryStore.standardPageHorizontalInset
        let actions = VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: { Task { await viewModel.loadInitial() } },
            selectCommentSort: selectSort,
            retryComments: { await viewModel.reload() },
            loadMoreComments: { await viewModel.loadMore() },
            loadFoldedComments: { await viewModel.loadFoldedComments() },
            showReplies: showReplies,
            showReplyInThread: showReplyInThread,
            replyToComment: { comment in replyToComment(comment, comment) },
            openCommentComposer: viewModel.canLoadComments ? openCommentComposer : nil,
            showAllComments: nil,
            hydrateReplyPreviews: { comment in viewModel.hydrateReplyPreviewsIfNeeded(for: comment) })
        let cellEnvironment = VideoDetailCommentsCellEnvironment(
            dependencies: dependencies,
            libraryStore: dependencies.libraryStore,
            appTintColor: appTintColor,
            commentBodyCollapseLineLimit: commentBodyCollapseLineLimit,
            commentInlineReplyExpandThreshold: commentInlineReplyExpandThreshold,
            commentLikeTarget: commentLikeTarget,
            commentTimestampJumpContext: commentTimestampJumpContext,
            commentModerationContext: commentModerationContext,
            commentActionCoordinator: commentActionCoordinator,
            openAppURL: openAppURL,
            openVideoOwnerRoute: openVideoOwnerRoute)
        let context = VideoDetailCommentsPageContext(
            tab: .comments,
            topInset: 0,
            bottomInset: 0,
            minimumPlayerHeight: 0,
            standardHorizontalInset: pad,
            isActive: true,
            showsInlineHeader: true,
            usesAutomaticSheetSafeArea: true,
            tableAccessibilityIdentifier: "dynamic.comments.scroll",
            tabSwipeDriver: nil,
            sheetDriver: nil,
            showsBottomEdgeEffect: false,
            scrollAdjustment: nil,
            onScrollOffsetChange: nil,
            onScrollPhaseChange: nil)

        VideoDetailCommentsTableViewHost(
            store: renderStore,
            actions: actions,
            style: .plain,
            horizontalPadding: pad,
            ownerMID: ownerMID,
            diagnosticsMetricsID: diagnosticsMetricsID,
            cellEnvironment: cellEnvironment,
            context: context
        )
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .onAppear { syncRenderStore() }
        .onReceive(viewModel.objectWillChange) { _ in
            DispatchQueue.main.async { syncRenderStore() }
        }
    }
}

struct DynamicCommentsSheetContent: View {
    let viewModel: DynamicCommentsViewModel
    let highlightedCommentID: Int?
    let selectSort: @MainActor @Sendable (CommentSort) -> Void
    let showReplies: (Comment) -> Void
    var showReplyInThread: ((Comment, Comment) -> Void)?
    var contentHorizontalPadding: CGFloat = 14
    var dividerHorizontalPadding: CGFloat?
    var showsInlineComposer = true
    var openCommentComposer: (() -> Void)?
    var replyToComment: ((Comment, Comment) -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DynamicCommentsHeaderSection(
                viewModel: viewModel, selectSort: selectSort, showsInlineComposer: showsInlineComposer,
                openCommentComposer: openCommentComposer
            ).padding(.horizontal, contentHorizontalPadding).padding(.top, 8).padding(.bottom, 6)
            DynamicCommentsListContent(
                viewModel: viewModel, highlightedCommentID: highlightedCommentID, showReplies: showReplies,
                showReplyInThread: showReplyInThread, contentHorizontalPadding: contentHorizontalPadding,
                dividerHorizontalPadding: dividerHorizontalPadding ?? contentHorizontalPadding,
                replyToComment: replyToComment)
        }
    }
}

private struct DynamicCommentsHeaderSection: View {
    @ObservedObject var viewModel: DynamicCommentsViewModel
    let selectSort: @MainActor @Sendable (CommentSort) -> Void
    let showsInlineComposer: Bool
    let openCommentComposer: (() -> Void)?
    var body: some View {
        DynamicCommentsHeader(
            selectedSort: Binding(get: { viewModel.selectedSort }, set: selectSort),
            canCompose: viewModel.canLoadComments, showsInlineComposer: showsInlineComposer,
            commentCount: viewModel.displayedReplyCount, openCommentComposer: openCommentComposer)
    }
}

struct DynamicCommentsHeader: View {
    @Binding var selectedSort: CommentSort
    var canCompose = true
    var showsInlineComposer = true
    var commentCount: Int?
    var openCommentComposer: (() -> Void)?
    private var formattedCountText: String? {
        guard let commentCount, commentCount > 0 else { return nil }
        return BiliFormatters.compactCount(commentCount)
    }
    var body: some View {
        if showsInlineComposer {
            CommentHeaderBar(
                selectedSort: selectedSort, replyCountText: formattedCountText, canCompose: canCompose,
                isInputDisabled: !canCompose, onOpenCommentComposer: openCommentComposer,
                selectSort: { selectedSort = $0 })
        } else {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("评论").font(.headline).foregroundStyle(.primary)
                    if let commentCount, commentCount > 0 {
                        Text(BiliFormatters.compactCount(commentCount)).font(.subheadline.weight(.medium))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                CommentSortControl(
                    selectedSort: selectedSort, isInteractive: true, style: .compact, selectSort: { selectedSort = $0 }
                ).dynamicActionHitTarget()
            }.accessibilityElement(children: .contain).accessibilityIdentifier("comments.header")
        }
    }
}

struct DynamicCommentsListContent: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var viewModel: DynamicCommentsViewModel
    let highlightedCommentID: Int?
    let showReplies: (Comment) -> Void
    let showReplyInThread: ((Comment, Comment) -> Void)?
    let contentHorizontalPadding, dividerHorizontalPadding: CGFloat
    var replyToComment: ((Comment, Comment) -> Void)?
    init(
        viewModel: DynamicCommentsViewModel, highlightedCommentID: Int?, showReplies: @escaping (Comment) -> Void,
        showReplyInThread: ((Comment, Comment) -> Void)? = nil, contentHorizontalPadding: CGFloat = 14,
        dividerHorizontalPadding: CGFloat? = nil, replyToComment: ((Comment, Comment) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.highlightedCommentID = highlightedCommentID
        self.showReplies = showReplies
        self.showReplyInThread = showReplyInThread
        self.contentHorizontalPadding = contentHorizontalPadding
        self.dividerHorizontalPadding = dividerHorizontalPadding ?? contentHorizontalPadding
        self.replyToComment = replyToComment
    }
    @ViewBuilder var body: some View {
        if !viewModel.canLoadComments {
            EmptyStateView(title: "暂不支持评论", systemImage: "bubble.left", message: "该动态暂未开放评论。").padding(
                .horizontal, contentHorizontalPadding
            ).padding(.vertical, 16)
        } else if viewModel.comments.isEmpty && viewModel.state.isLoading {
            CommentLoadingSkeletonList().padding(.horizontal, contentHorizontalPadding).padding(.vertical, 6)
        } else if viewModel.comments.isEmpty, case .failed(let message) = viewModel.state {
            DynamicCommentErrorView(message: message) { Task { await viewModel.reload() } }.padding(
                .horizontal, contentHorizontalPadding
            ).padding(.vertical, 14)
        } else if viewModel.comments.isEmpty, viewModel.loadMoreState != .idle {
            DynamicCommentsFooter(viewModel: viewModel).padding(.horizontal, contentHorizontalPadding)
        } else if viewModel.comments.isEmpty {
            DynamicCommentPlainEmptyStateView(title: "暂无评论", systemImage: "bubble.left", message: "这里还没有可展示的评论。")
                .padding(.horizontal, contentHorizontalPadding).padding(.vertical, 14)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(viewModel.commentItems) { item in
                    DynamicCommentRow(
                        item: item, showReplies: { showReplies(item.comment) },
                        showReplyInThread: showReplyInThread.map { handler in { handler(item.comment, $0) } },
                        replyToComment: replyToComment
                    ).padding(.horizontal, contentHorizontalPadding).frame(maxWidth: .infinity, alignment: .leading)
                        .background(item.id == highlightedCommentID ? appTintColor.opacity(0.10) : Color.clear).id(
                            item.id
                        ).onAppear { viewModel.hydrateReplyPreviewsIfNeeded(for: item.comment) }
                    Divider().padding(.leading, contentHorizontalPadding + CommentRowMetrics.contentLeadingOffset)
                        .padding(.trailing, dividerHorizontalPadding)
                }
                DynamicCommentsFooter(viewModel: viewModel).padding(.horizontal, contentHorizontalPadding).padding(
                    .vertical, 10)
            }
        }
    }
}

struct DynamicCommentsFooter: View {
    @ObservedObject var viewModel: DynamicCommentsViewModel
    @ViewBuilder var body: some View {
        if viewModel.loadMoreState.isLoading {
            InlineLoadingStateView(title: "正在加载更多评论").padding(.vertical, 10)
        } else if case .failed(let message) = viewModel.loadMoreState {
            Button {
                Haptics.light()
                Task { await viewModel.loadMore() }
            } label: {
                Label("评论加载失败，点按重试", systemImage: "arrow.clockwise").font(.caption.weight(.semibold)).foregroundStyle(
                    .secondary
                ).lineLimit(1).minimumScaleFactor(0.82).frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(message)
        } else if viewModel.hasMoreComments {
            Color.clear.frame(height: 18).onAppear { Task { await viewModel.loadMore() } }.id(
                viewModel.commentItems.last?.id ?? -1)
        } else if let foldCard = viewModel.foldCard {
            if viewModel.isLoadingFoldedComments {
                InlineLoadingStateView(title: "正在展开折叠评论").padding(.vertical, 10)
            } else {
                Button {
                    Haptics.light()
                    Task { await viewModel.loadFoldedComments() }
                } label: {
                    Label(foldCard.bottomText, systemImage: "chevron.down").font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(CommentPalette.replyAction)
                    .accessibilityIdentifier("comments.expandFolded")
            }
        } else {
            Text("没有更多评论了").font(.caption).foregroundStyle(CommentPalette.tertiaryMeta).frame(maxWidth: .infinity)
                .padding(.vertical, 10)
        }
    }
}

struct DynamicCommentRow: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey) private var longPressCommentActionsEnabled =
        false
    @Environment(\.commentInlineReplyExpandThreshold) private var inlineReplyExpandThreshold
    @State private var isTextExpanded = false
    let item: DynamicCommentRowItem
    let showReplies: () -> Void
    let showReplyInThread: ((Comment) -> Void)?
    let replyToComment: ((Comment, Comment) -> Void)?
    private var comment: Comment { item.comment }
    private var display: DynamicCommentRowDisplayModel { item.display }
    init(
        item: DynamicCommentRowItem, showReplies: @escaping () -> Void, showReplyInThread: ((Comment) -> Void)? = nil,
        replyToComment: ((Comment, Comment) -> Void)? = nil
    ) {
        self.item = item
        self.showReplies = showReplies
        self.showReplyInThread = showReplyInThread
        self.replyToComment = replyToComment
    }
    private var replyAction: (() -> Void)? { replyToComment.map { action in { action(comment, comment) } } }
    private var contentReplyAction: (() -> Void)? {
        if let replyAction { return longPressCommentActionsEnabled ? nil : replyAction }
        return showReplies
    }
    var body: some View {
        CommentRowLayout(
            fullRowReplyAction: contentReplyAction, fullRowReplyAccessibilityLabel: "回复 \(display.authorName) 的评论"
        ) {
            DynamicCommentAvatar(
                urlString: display.avatarURLString, owner: display.authorOwner, size: CommentRowMetrics.avatarSize)
        } header: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    CommentAuthorIdentity(
                        name: display.authorName, owner: display.authorOwner, isVIP: display.isVIPAuthor)
                    if display.isPinned {
                        CommentPinnedBadge().alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }.fixedSize()
                    }
                    if !display.timeText.isEmpty {
                        Text(display.timeText).appTypography(.commentMeta, fallback: .caption).foregroundStyle(
                            CommentPalette.secondaryMeta
                        ).monospacedDigit().fixedSize(horizontal: true, vertical: false)
                    }
                }
                Spacer(minLength: 8)
                CommentLikeButton(comment: comment)
            }
        } bodyContent: {
            CommentTranslatableBodyView(
                comment: comment, font: .subheadline, textColor: CommentPalette.bodyText, emoteSize: 21,
                typographyRole: .commentBody, onNonLinkTap: contentReplyAction,
                onExpand: isTextExpanded ? nil : { isTextExpanded = true }
            ).frame(maxWidth: .infinity, alignment: .leading)
        } media: {
            DynamicCommentImageGrid(images: display.pictures)
        } reply: {
            if display.visibleReplyCount > 0 {
                let resolution = CommentInlineReplyExpandPolicy.resolve(
                    embeddedReplies: display.replyPreviews, visibleReplyCount: display.visibleReplyCount,
                    threshold: inlineReplyExpandThreshold)
                CommentReplyPreviewContainer(
                    replyCount: display.visibleReplyCount, isUpReplied: display.isUpReplied,
                    showsPreview: !resolution.visibleReplies.isEmpty,
                    showsReplyCountAction: resolution.showsReplyCountAction, showReplies: showReplies
                ) {
                    ForEach(resolution.visibleReplies) { reply in
                        DynamicReplyPreviewRow(
                            reply: reply, isFullyExpandedInline: resolution.isFullyExpandedInline,
                            replyAction: replyToComment.map { action in { action(comment, reply) } },
                            showReplies: { showReplyInThread?(reply) ?? showReplies() })
                    }
                }.dynamicCommentHitArea(.control)
            }
        }.commentActionsMenu(
            longPressEnabled: longPressCommentActionsEnabled, text: comment.content?.message, copyTitle: "复制评论",
            replyAction: replyAction, comment: comment)
    }
}

struct DynamicReplyPreviewRow: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey) private var longPressCommentActionsEnabled =
        false
    @Environment(\.commentContentOwnerMID) private var contentOwnerMID
    let reply: Comment
    var isFullyExpandedInline = false
    var replyAction: (() -> Void)?
    let showReplies: () -> Void
    var body: some View {
        let isOwner = (contentOwnerMID ?? 0) > 0 && reply.member?.videoOwner?.mid == contentOwnerMID
        DynamicCommentText(
            content: reply.content, font: .caption, textColor: CommentPalette.bodyText, emoteSize: 18,
            leadingName: reply.member?.uname ?? "未知用户", leadingNameColor: CommentPalette.previewAuthorName,
            showsLeadingUPBadge: isOwner, typographyRole: .metadata, leadingNameTypographyRole: .commentPreviewAuthor,
            onNonLinkTap: showReplies
        ).lineLimit(isFullyExpandedInline ? nil : 2).fixedSize(horizontal: false, vertical: true).commentActionsMenu(
            longPressEnabled: longPressCommentActionsEnabled, text: reply.content?.message, copyTitle: "复制评论",
            replyAction: replyAction, comment: reply)
    }
}

// MARK: - Replies & Dialog Sheets & Rows

struct DynamicCommentRepliesSheetPresentation: Identifiable {
    let rootComment: Comment
    let initialReplyID: Int?
    var initialDialogReply: Comment?
    var id: Int { rootComment.id }
    static func thread(root: Comment, reply: Comment) -> DynamicCommentRepliesSheetPresentation {
        DynamicCommentRepliesSheetPresentation(
            rootComment: root, initialReplyID: reply.id,
            initialDialogReply: VideoDetailCommentReplyDialogEligibility.initialDialogReply(
                for: reply, rootComment: root))
    }
}

struct DynamicCommentRepliesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let rootComment: Comment
    let replyStore: DynamicCommentReplyStore
    let api: BiliAPIClient
    let initialReplyID: Int?
    let initialDialogReply: Comment?
    let composerExtras: RichCommentComposerExtras?
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let submitReplyWithMetadata:
        (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )?
    @State private var dialogPath: [Comment]
    @State private var composerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()
    init(
        rootComment: Comment, replyStore: DynamicCommentReplyStore, api: BiliAPIClient, initialReplyID: Int? = nil,
        initialDialogReply: Comment? = nil, composerExtras: RichCommentComposerExtras? = nil,
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
        submitReplyWithMetadata: (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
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
        let effectiveInitialDialogReply =
            api.libraryStore.defaultCommentReplySheetViewMode == .tree ? nil : initialDialogReply
        _dialogPath = State(initialValue: effectiveInitialDialogReply.map { [$0] } ?? [])
    }
    private func performReplySubmission(
        target: DynamicCommentComposerTarget, message: String, pictures: [DynamicCommentImage]?,
        metadata: RichCommentSubmissionMetadata?
    ) async throws {
        let invoke: () async throws -> Void = {
            if let metadata, let submitReplyWithMetadata {
                try await submitReplyWithMetadata(target, message, pictures, metadata)
            } else {
                try await submitReply(target, message, pictures)
            }
        }
        if let activeReply = dialogPath.last {
            let previousIDs = replyStore.dialogItems(for: rootComment, reply: activeReply).map(\.id)
            try await invoke()
            if replyStore.dialogItems(for: rootComment, reply: activeReply).map(\.id) == previousIDs {
                await replyStore.reloadDialog(for: rootComment, reply: activeReply)
            }
        } else {
            let previousIDs = replyStore.replies(for: rootComment).map(\.id)
            try await invoke()
            if replyStore.replies(for: rootComment).map(\.id) == previousIDs {
                await replyStore.reloadReplies(for: rootComment)
            }
        }
    }
    var body: some View {
        CommentThreadNavigationContainer(
            path: $dialogPath, onDismiss: { dismiss() },
            onRefreshRoot: { Task { await replyStore.reloadReplies(for: rootComment) } },
            onRefreshDestination: { reply in Task { await replyStore.reloadDialog(for: rootComment, reply: reply) } },
            rootContent: {
                DynamicCommentRepliesRootHost(
                    rootComment: rootComment, replyStore: replyStore, api: api, initialReplyID: initialReplyID,
                    isActiveScreen: dialogPath.isEmpty,
                    defaultViewMode: api.libraryStore.defaultCommentReplySheetViewMode,
                    showDialog: { dialogPath.append($0) },
                    replyToComment: { composerTarget = .reply(root: rootComment, parent: $0) }
                ).environment(\.commentReplyChainProvider) { target in
                    CommentReplyTreeBuilder.replyChain(
                        endingAt: target, in: replyStore.replies(for: rootComment), rootComment: rootComment)
                }
            },
            destinationContent: { reply in
                DynamicCommentDialogPageView(
                    rootComment: rootComment, focusReply: reply, replyStore: replyStore,
                    replyToComment: { composerTarget = .reply(root: rootComment, parent: $0) }
                ).environment(\.commentReplyChainProvider) { target in
                    let combined =
                        replyStore.dialogItems(for: rootComment, reply: reply).map(\.reply)
                        + replyStore.replies(for: rootComment)
                    return CommentReplyTreeBuilder.replyChain(endingAt: target, in: combined, rootComment: rootComment)
                }
            }
        ).commentActionModals(coordinator: commentActionCoordinator, libraryStore: api.libraryStore)
            .commentSheetPresentation(
                level: .secondary, onDismiss: { dismiss() },
                onRefresh: {
                    if let activeReply = dialogPath.last {
                        Task { await replyStore.reloadDialog(for: rootComment, reply: activeReply) }
                    } else {
                        Task { await replyStore.reloadReplies(for: rootComment) }
                    }
                }
            ).background {
                RichCommentComposerPresenter(
                    target: $composerTarget, draft: { richCommentDrafts.binding(for: $0) }, api: api,
                    extras: composerExtras,
                    submit: { target, message, pictures in
                        try await performReplySubmission(
                            target: target, message: message, pictures: pictures, metadata: nil)
                    },
                    submitWithMetadata: { target, message, pictures, metadata in
                        try await performReplySubmission(
                            target: target, message: message, pictures: pictures, metadata: metadata)
                    }
                ).allowsHitTesting(false)
            }
    }
}

private struct DynamicCommentRepliesRootHost: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.commentContentOwnerMID) private var commentContentOwnerMID
    @Environment(\.commentLikeTarget) private var commentLikeTarget
    @Environment(\.commentTimestampJumpContext) private var commentTimestampJumpContext
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.commentActionCoordinator) private var commentActionCoordinator
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.commentReplyChainProvider) private var replyChainProvider
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let rootComment: Comment
    @ObservedObject var replyStore: DynamicCommentReplyStore
    let api: BiliAPIClient
    let initialReplyID: Int?
    let isActiveScreen: Bool
    let showDialog: (Comment) -> Void
    let replyToComment: (Comment) -> Void
    @StateObject private var treeCoordinator: CommentReplyTreeCoordinator
    @State private var didCompleteLoadedAnchorScroll = false
    @State private var anchorHighlightTrigger = 0
    @State private var scrollTargetID: Int?
    @State private var scrollRequestToken = 0
    @State private var scrollAnimated = true
    init(
        rootComment: Comment, replyStore: DynamicCommentReplyStore, api: BiliAPIClient, initialReplyID: Int?,
        isActiveScreen: Bool, defaultViewMode: CommentReplySheetViewMode, showDialog: @escaping (Comment) -> Void,
        replyToComment: @escaping (Comment) -> Void
    ) {
        self.rootComment = rootComment
        self.replyStore = replyStore
        self.api = api
        self.initialReplyID = initialReplyID
        self.isActiveScreen = isActiveScreen
        self.showDialog = showDialog
        self.replyToComment = replyToComment
        _treeCoordinator = StateObject(wrappedValue: CommentReplyTreeCoordinator(initialMode: defaultViewMode))
    }
    private func treeStateSnapshot() -> (Int, Bool, Bool, Bool) {
        let current = replyStore.repliesSnapshot(for: rootComment)
        let failed = if case .failed = current.state { true } else { false }
        return (current.replies.count, current.hasMoreReplies, current.foldCard != nil, failed)
    }
    var body: some View {
        let horizontalPadding = LibraryStore.standardPageHorizontalInset
        let snapshot = replyStore.repliesSnapshot(for: rootComment)
        let totalReplyCount = max(rootComment.replyCount ?? 0, snapshot.replies.count)
        let blockedAuthorMIDs = Set(api.libraryStore.blockedCommentAuthorMIDs.map(Int.init))
        let bridgedDisplays = snapshot.replyItems.map { item in
            VideoDetailCommentReplyDisplayItem(
                id: item.id, reply: item.reply, display: VideoDetailCommentDisplayModel(from: item.display),
                canShowDialog: item.canShowDialog)
        }
        let bridgedSnapshot = VideoDetailCommentThreadRepliesSnapshot(
            state: snapshot.state, replies: snapshot.replies, replyDisplays: bridgedDisplays,
            hasMoreReplies: snapshot.hasMoreReplies, foldCard: snapshot.foldCard,
            isLoadingFoldedReplies: snapshot.isLoadingFoldedReplies)
        let treeNodes: [CommentReplyTreeNode] =
            treeCoordinator.isTreeMode
            ? treeCoordinator.visibleNodes(
                replies: snapshot.replies, rootID: rootComment.rpid, blockedMIDs: blockedAuthorMIDs)
            : []
        let cellEnvironment = VideoDetailCommentThreadCellEnvironment(
            dependencies: dependencies,
            libraryStore: dependencies.libraryStore,
            appTintColor: appTintColor,
            ownerMID: commentContentOwnerMID,
            commentLikeTarget: commentLikeTarget,
            commentTimestampJumpContext: commentTimestampJumpContext,
            commentModerationContext: moderationContext,
            commentActionCoordinator: commentActionCoordinator,
            openAppURL: openAppURL,
            openVideoOwnerRoute: openVideoOwnerRoute,
            replyToComment: replyToComment,
            replyChainProvider: replyChainProvider,
            reduceMotion: reduceMotion)

        VideoDetailCommentThreadTableViewHost(
            mode: .replies(
                rootComment: rootComment,
                snapshot: bridgedSnapshot,
                totalReplyCount: totalReplyCount,
                selectedSort: replyStore.replySort(for: rootComment),
                isTreeMode: treeCoordinator.isTreeMode,
                isLoadingAllForTree: treeCoordinator.isLoadingAllForTree,
                treeProgress: treeCoordinator.loadProgress,
                treeNodes: treeNodes,
                collapsedNodeIDs: treeCoordinator.collapsedNodeIDs,
                highlightedReplyID: initialReplyID,
                anchorHighlightTrigger: anchorHighlightTrigger,
                focusedNodeID: treeCoordinator.focusedNodeID,
                focusScrollRevision: treeCoordinator.focusScrollRevision,
                scrollTargetID: scrollTargetID,
                scrollRequestToken: scrollRequestToken,
                scrollAnimated: scrollAnimated,
                selectSort: { sort in Task { await replyStore.selectReplySort(sort, for: rootComment) } },
                showDialog: showDialog,
                onToggleCollapse: { id in treeCoordinator.toggleCollapse(nodeID: id) },
                onFocusParent: { node in treeCoordinator.focusParent(of: node) },
                reload: { Task { await replyStore.reloadReplies(for: rootComment) } },
                loadMore: { Task { await replyStore.loadMoreReplies(for: rootComment) } },
                loadFolded: { Task { await replyStore.loadFoldedReplies(for: rootComment) } }),
            horizontalPadding: horizontalPadding,
            cellEnvironment: cellEnvironment,
            accessibilityIdentifier: "dynamic.replies.scroll"
        )
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .visibleInlineNavigationTitle("评论详情")
        .task(id: "\(replyStore.contentRevision)-\(isActiveScreen)") {
            if isActiveScreen {
                await replyStore.loadReplies(for: rootComment, focusReplyID: initialReplyID)
            }
        }
        .task(id: "\(isActiveScreen)-\(initialReplyID ?? -1)-\(snapshot.state)-\(snapshot.replies.count)") {
            guard isActiveScreen, let targetID = initialReplyID, !didCompleteLoadedAnchorScroll,
                snapshot.replies.contains(where: { $0.id == targetID })
            else { return }
            let isLoaded = snapshot.state == .loaded
            if treeCoordinator.isTreeMode {
                treeCoordinator.expandAncestors(of: targetID, in: snapshot.replies, rootID: rootComment.rpid)
            }
            try? await Task.sleep(for: .milliseconds(isLoaded ? 180 : 120))
            guard !Task.isCancelled else { return }
            if isLoaded { didCompleteLoadedAnchorScroll = true }
            scrollTargetID = targetID
            scrollAnimated = !reduceMotion
            scrollRequestToken &+= 1
            if isLoaded {
                anchorHighlightTrigger &+= 1
            }
        }
        .onChange(of: treeCoordinator.focusScrollRevision) { _, _ in
            guard let targetID = treeCoordinator.focusedNodeID else { return }
            scrollTargetID = targetID
            scrollAnimated = !reduceMotion
            scrollRequestToken &+= 1
        }
        .commentTreeLoadConfirmation(coordinator: treeCoordinator) {
            treeCoordinator.startLoadingAllAndEnableTree(
                totalCount: totalReplyCount, stateProvider: treeStateSnapshot,
                loadMore: { await replyStore.loadMoreReplies(for: rootComment) },
                loadFolded: { await replyStore.loadFoldedReplies(for: rootComment) })
        }
    }
}

private struct DynamicCommentDialogPageView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.commentContentOwnerMID) private var commentContentOwnerMID
    @Environment(\.commentLikeTarget) private var commentLikeTarget
    @Environment(\.commentTimestampJumpContext) private var commentTimestampJumpContext
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.commentActionCoordinator) private var commentActionCoordinator
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.commentReplyChainProvider) private var replyChainProvider
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let rootComment, focusReply: Comment
    @ObservedObject var replyStore: DynamicCommentReplyStore
    let replyToComment: (Comment) -> Void
    @State private var didScrollOnLoad = false
    @State private var scrollTargetID: Int?
    @State private var scrollRequestToken = 0
    @State private var scrollAnimated = false
    var body: some View {
        let horizontalPadding = LibraryStore.standardPageHorizontalInset
        let snapshot = replyStore.dialogSnapshot(for: rootComment, reply: focusReply)
        let replyIDs = snapshot.items.map(\.id)
        let bridgedItems = snapshot.items.map { item in
            VideoDetailCommentDialogDisplayItem(
                reply: item.reply, display: VideoDetailCommentDisplayModel(from: item.display))
        }
        let bridgedSnapshot = VideoDetailCommentThreadDialogSnapshot(
            state: snapshot.state, items: bridgedItems, hasMore: snapshot.hasMore)
        let cellEnvironment = VideoDetailCommentThreadCellEnvironment(
            dependencies: dependencies,
            libraryStore: dependencies.libraryStore,
            appTintColor: appTintColor,
            ownerMID: commentContentOwnerMID,
            commentLikeTarget: commentLikeTarget,
            commentTimestampJumpContext: commentTimestampJumpContext,
            commentModerationContext: moderationContext,
            commentActionCoordinator: commentActionCoordinator,
            openAppURL: openAppURL,
            openVideoOwnerRoute: openVideoOwnerRoute,
            replyToComment: replyToComment,
            replyChainProvider: replyChainProvider,
            reduceMotion: reduceMotion)

        VideoDetailCommentThreadTableViewHost(
            mode: .dialog(
                rootComment: rootComment,
                focusReply: focusReply,
                snapshot: bridgedSnapshot,
                scrollTargetID: scrollTargetID,
                scrollRequestToken: scrollRequestToken,
                scrollAnimated: scrollAnimated,
                reload: { Task { await replyStore.reloadDialog(for: rootComment, reply: focusReply) } },
                loadMore: { Task { await replyStore.loadMoreDialog(for: rootComment, reply: focusReply) } }),
            horizontalPadding: horizontalPadding,
            cellEnvironment: cellEnvironment
        )
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .visibleInlineNavigationTitle("对话详情")
        .task(id: replyStore.contentRevision) {
            await replyStore.loadDialog(for: rootComment, reply: focusReply)
        }
        .onAppear {
            requestFocusScrollIfPresent(replyIDs: replyIDs, animated: false)
        }
        .onChange(of: replyIDs) { _, newIDs in
            requestFocusScrollIfPresent(replyIDs: newIDs, animated: true)
        }
        .task(id: "\(focusReply.id)-\(snapshot.state)-\(replyIDs.count)") {
            guard !didScrollOnLoad, replyIDs.contains(focusReply.id) else { return }
            let isLoaded = snapshot.state == .loaded
            try? await Task.sleep(for: .milliseconds(isLoaded ? 140 : 90))
            guard !Task.isCancelled else { return }
            if isLoaded { didScrollOnLoad = true }
            requestFocusScrollIfPresent(replyIDs: replyIDs, animated: isLoaded)
        }
    }
    private func requestFocusScrollIfPresent(replyIDs: [Int], animated: Bool) {
        guard replyIDs.contains(focusReply.id) else { return }
        scrollTargetID = focusReply.id
        scrollAnimated = animated
        scrollRequestToken &+= 1
    }
}

struct DynamicCommentRepliesContent: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let rootComment: Comment
    let snapshot: DynamicCommentRepliesSnapshot
    let replyStore: DynamicCommentReplyStore
    let highlightedReplyID: Int?
    let treeCoordinator: CommentReplyTreeCoordinator
    var blockedAuthorMIDs: Set<Int> = []
    let showDialog: (Comment) -> Void
    let replyToComment: (Comment) -> Void
    var body: some View {
        let horizontalPadding = LibraryStore.standardPageHorizontalInset
        if snapshot.replies.isEmpty && snapshot.state.isLoading {
            CommentLoadingSkeletonList().padding(.horizontal, horizontalPadding).padding(.vertical, 6)
        } else if snapshot.replies.isEmpty, case .failed(let message) = snapshot.state {
            DynamicCommentErrorView(message: message) { Task { await replyStore.reloadReplies(for: rootComment) } }
                .padding(.horizontal, horizontalPadding).padding(.vertical, 16)
        } else if snapshot.replies.isEmpty {
            EmptyStateView(title: "暂无回复", systemImage: "bubble.left.and.bubble.right", message: "这条评论还没有可展示的回复。")
                .padding(.horizontal, horizontalPadding).padding(.vertical, 16)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                if treeCoordinator.isTreeMode {
                    let itemsByID = Dictionary(uniqueKeysWithValues: snapshot.replyItems.map { ($0.id, $0) })
                    let nodes = treeCoordinator.visibleNodes(
                        replies: snapshot.replies, rootID: rootComment.rpid, blockedMIDs: blockedAuthorMIDs)
                    if !nodes.isEmpty && nodes.allSatisfy({ $0.depth == 0 && !$0.hasChildren }) {
                        Text("当前为树状视图（当前回复均为直接回复主评论，暂无嵌套分支）").font(.caption2).foregroundStyle(
                            CommentPalette.secondaryMeta
                        ).padding(.horizontal, horizontalPadding).padding(.vertical, 6)
                    }
                    ForEach(nodes) { node in
                        let replyItem =
                            itemsByID[node.id] ?? DynamicCommentReplyItem(reply: node.comment, rootComment: rootComment)
                        CommentThreadedNodeRow(
                            node: node, isCollapsed: treeCoordinator.collapsedNodeIDs.contains(node.id),
                            isHighlighted: node.id == highlightedReplyID || node.id == treeCoordinator.focusedNodeID,
                            onToggleCollapse: node.hasChildren
                                ? { treeCoordinator.toggleCollapse(nodeID: node.id) } : nil,
                            onFocusParent: node.parentID != nil ? { treeCoordinator.focusParent(of: node) } : nil
                        ) {
                            DynamicCommentReplyDetailRow(
                                item: replyItem,
                                avatarSize: node.depth > 0
                                    ? CommentRowMetrics.nestedSubReplyAvatarSize : CommentRowMetrics.subReplyAvatarSize,
                                showDialog: nil, reply: { replyToComment(replyItem.reply) })
                        }.padding(.horizontal, horizontalPadding).frame(maxWidth: .infinity, alignment: .leading).id(
                            node.id)
                        Divider().padding(
                            .leading,
                            horizontalPadding
                                + (node.depth > 0
                                    ? CommentRowMetrics.nestedSubReplyContentLeadingOffset
                                    : CommentRowMetrics.subReplyContentLeadingOffset)
                                + CommentThreadedLayout.indentWidth(for: node.depth)
                        ).padding(.trailing, horizontalPadding)
                    }
                } else {
                    ForEach(snapshot.replyItems) { replyItem in
                        DynamicCommentReplyDetailRow(
                            item: replyItem,
                            showDialog: replyItem.canShowDialog ? { showDialog(replyItem.reply) } : nil,
                            reply: { replyToComment(replyItem.reply) }
                        ).padding(.horizontal, horizontalPadding).frame(maxWidth: .infinity, alignment: .leading)
                            .commentHighlightFlash(
                                isHighlighted: replyItem.id == highlightedReplyID, tintColor: appTintColor,
                                steadyOpacity: 0.0
                            ).id(replyItem.id)
                        Divider().padding(.leading, horizontalPadding + CommentRowMetrics.subReplyContentLeadingOffset)
                            .padding(.trailing, horizontalPadding)
                    }
                }
                repliesFooter(snapshot: snapshot).padding(.horizontal, horizontalPadding).padding(.vertical, 12)
            }
        }
    }
    @ViewBuilder private func repliesFooter(snapshot: DynamicCommentRepliesSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if snapshot.hasLoadedReplies, snapshot.state.isLoading {
                InlineLoadingStateView(title: "正在加载更多回复")
            } else if case .failed(let message) = snapshot.state {
                DynamicCommentErrorView(message: message) {
                    Task { await replyStore.loadMoreReplies(for: rootComment) }
                }
            } else if snapshot.hasMoreReplies {
                Button {
                    Task { await replyStore.loadMoreReplies(for: rootComment) }
                } label: {
                    Label("查看更多回复", systemImage: "chevron.down").font(.caption.weight(.semibold)).frame(
                        maxWidth: .infinity, alignment: .leading
                    ).padding(.vertical, 8)
                }.buttonStyle(.plain).foregroundStyle(CommentPalette.replyAction)
            } else if let foldCard = snapshot.foldCard {
                if snapshot.isLoadingFoldedReplies {
                    InlineLoadingStateView(title: "正在展开折叠回复")
                } else {
                    Button {
                        Task { await replyStore.loadFoldedReplies(for: rootComment) }
                    } label: {
                        Label(foldCard.bottomText, systemImage: "chevron.down").font(.caption.weight(.semibold)).frame(
                            maxWidth: .infinity, alignment: .leading
                        ).padding(.vertical, 8)
                    }.buttonStyle(.plain).foregroundStyle(CommentPalette.replyAction)
                }
            }
        }
    }
}

struct DynamicCommentDialogContent: View {
    let rootComment, focusReply: Comment
    let snapshot: DynamicCommentDialogSnapshot
    let replyToComment: (Comment) -> Void
    let replyStore: DynamicCommentReplyStore
    var body: some View {
        if snapshot.items.isEmpty && snapshot.state.isLoading {
            CommentLoadingSkeletonList().padding(.horizontal, 20).padding(.vertical, 6)
        } else if snapshot.items.isEmpty, case .failed(let message) = snapshot.state {
            DynamicCommentErrorView(message: message) {
                Task { await replyStore.reloadDialog(for: rootComment, reply: focusReply) }
            }.padding(.horizontal, 20).padding(.vertical, 16)
        } else if snapshot.items.isEmpty {
            EmptyStateView(title: "暂无对话", systemImage: "text.bubble", message: "暂时没有找到这条回复的上下文。").padding(
                .horizontal, 20
            ).padding(.vertical, 16)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(snapshot.items) { item in
                    DynamicCommentDialogRow(
                        item: item, isFocused: item.id == focusReply.id, reply: { replyToComment(item.reply) }
                    ).id(item.id)
                    Divider().padding(.leading, 20 + CommentRowMetrics.subReplyContentLeadingOffset)
                }
                if case .failed(let message) = snapshot.state {
                    DynamicCommentErrorView(message: message) {
                        Task { await replyStore.reloadDialog(for: rootComment, reply: focusReply) }
                    }.padding(.horizontal, 20).padding(.vertical, 16)
                } else if snapshot.state.isLoading {
                    InlineLoadingStateView(title: "正在加载更多对话").padding(.horizontal, 20).padding(.vertical, 10)
                } else if snapshot.hasMore {
                    Button {
                        Task { await replyStore.loadMoreDialog(for: rootComment, reply: focusReply) }
                    } label: {
                        Label("查看更多对话", systemImage: "chevron.down").font(.caption.weight(.semibold)).frame(
                            maxWidth: .infinity, alignment: .leading
                        ).padding(.horizontal, 20).padding(.vertical, 12)
                    }.buttonStyle(.plain).foregroundStyle(CommentPalette.replyAction)
                }
            }
        }
    }
}

struct DynamicCommentReplyAuthorLine: View {
    let comment: Comment
    let display: DynamicCommentRowDisplayModel
    let showsLike: Bool
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            CommentAuthorIdentity(name: display.authorName, owner: display.authorOwner, isVIP: display.isVIPAuthor)
            if !display.timeText.isEmpty {
                Text(display.timeText).appTypography(.commentMeta, fallback: .caption).foregroundStyle(
                    CommentPalette.secondaryMeta
                ).monospacedDigit().fixedSize(horizontal: true, vertical: false)
            }
            if showsLike {
                Spacer(minLength: 8)
                CommentLikeButton(comment: comment)
            }
        }
    }
}

private struct DynamicCommentReplyRowBody: View {
    let comment: Comment
    let display: DynamicCommentRowDisplayModel
    let avatarSize: CGFloat
    var authorAccessibilityID: String?
    var dialogButtonID: Int?
    var showDialog: (() -> Void)?
    let commentTapAction: (() -> Void)?
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            DynamicCommentAvatar(urlString: display.avatarURLString, owner: display.authorOwner, size: avatarSize)
            VStack(alignment: .leading, spacing: 0) {
                let authorLine = DynamicCommentReplyAuthorLine(comment: comment, display: display, showsLike: true)
                if let authorAccessibilityID {
                    authorLine.accessibilityIdentifier(authorAccessibilityID)
                } else {
                    authorLine
                }
                CommentTranslatableBodyView(
                    comment: comment, font: .subheadline, textColor: CommentPalette.bodyText, emoteSize: 20,
                    typographyRole: .commentBody, onNonLinkTap: commentTapAction
                ).padding(.top, 4).frame(maxWidth: .infinity, alignment: .leading).fixedSize(
                    horizontal: false, vertical: true)
                if !display.pictures.isEmpty { DynamicCommentImageGrid(images: display.pictures).padding(.top, 8) }
                if let showDialog, let dialogButtonID {
                    Button(action: showDialog) {
                        CommentInlineActionLabel(title: "查看对话", systemImage: "text.bubble").contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(CommentPalette.replyAction).padding(.top, 8).zIndex(1)
                        .dynamicCommentHitArea(.control).accessibilityIdentifier(
                            "dynamic.comment.reply.showDialog.\(dialogButtonID)")
                }
            }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
        }
    }
}

struct DynamicCommentReplyRootView: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey) private var longPressCommentActionsEnabled =
        false
    let comment: Comment
    let reply: (() -> Void)?
    private let display: DynamicCommentRowDisplayModel
    init(comment: Comment, reply: (() -> Void)? = nil) {
        self.comment = comment
        self.reply = reply
        self.display = DynamicCommentRowDisplayModel(comment: comment)
    }
    var body: some View {
        let tapAction = longPressCommentActionsEnabled ? nil : reply
        DynamicCommentFullRowReplyTarget(action: tapAction, accessibilityLabel: "回复 \(display.authorName) 的评论") {
            DynamicCommentReplyRowBody(
                comment: comment, display: display, avatarSize: CommentRowMetrics.replyRootAvatarSize,
                commentTapAction: tapAction
            ).padding(.vertical, 10)
        }.commentActionsMenu(
            longPressEnabled: longPressCommentActionsEnabled, text: comment.content?.message, copyTitle: "复制评论",
            replyAction: reply, comment: comment)
    }
}

struct DynamicCommentReplyDetailRow: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey) private var longPressCommentActionsEnabled =
        false
    let item: DynamicCommentReplyItem
    var avatarSize: CGFloat = CommentRowMetrics.subReplyAvatarSize
    let showDialog: (() -> Void)?
    let replyAction: (() -> Void)?
    init(
        item: DynamicCommentReplyItem, avatarSize: CGFloat = CommentRowMetrics.subReplyAvatarSize,
        showDialog: (() -> Void)?, reply: (() -> Void)? = nil
    ) {
        self.item = item
        self.avatarSize = avatarSize
        self.showDialog = showDialog
        self.replyAction = reply
    }
    var body: some View {
        let tapAction = longPressCommentActionsEnabled ? nil : replyAction
        DynamicCommentFullRowReplyTarget(action: tapAction, accessibilityLabel: "回复 \(item.display.authorName) 的评论") {
            DynamicCommentReplyRowBody(
                comment: item.reply, display: item.display, avatarSize: avatarSize,
                authorAccessibilityID: "ui.dynamicComments.reply.author.\(item.id)", dialogButtonID: item.id,
                showDialog: showDialog, commentTapAction: tapAction
            ).padding(.vertical, 10)
        }.commentActionsMenu(
            longPressEnabled: longPressCommentActionsEnabled, text: item.reply.content?.message, copyTitle: "复制评论",
            replyAction: replyAction, comment: item.reply)
    }
}

struct DynamicCommentDialogRow: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey) private var longPressCommentActionsEnabled =
        false
    @Environment(\.appThemeTintColor) private var appTintColor
    let item: DynamicCommentDialogItem
    let isFocused: Bool
    let replyAction: (() -> Void)?
    init(item: DynamicCommentDialogItem, isFocused: Bool, reply: (() -> Void)? = nil) {
        self.item = item
        self.isFocused = isFocused
        self.replyAction = reply
    }
    var body: some View {
        let tapAction = longPressCommentActionsEnabled ? nil : replyAction
        DynamicCommentFullRowReplyTarget(action: tapAction, accessibilityLabel: "回复 \(item.display.authorName) 的评论") {
            DynamicCommentReplyRowBody(
                comment: item.reply, display: item.display, avatarSize: CommentRowMetrics.subReplyAvatarSize,
                authorAccessibilityID: "ui.dynamicComments.dialog.author.\(item.id)", commentTapAction: tapAction)
        }.padding(.vertical, 10).padding(.horizontal, 20).frame(maxWidth: .infinity, alignment: .leading)
            .commentHighlightFlash(isHighlighted: isFocused, tintColor: appTintColor, steadyOpacity: 0.06)
            .commentActionsMenu(
                longPressEnabled: longPressCommentActionsEnabled, text: item.reply.content?.message, copyTitle: "复制评论",
                replyAction: replyAction, comment: item.reply)
    }
}

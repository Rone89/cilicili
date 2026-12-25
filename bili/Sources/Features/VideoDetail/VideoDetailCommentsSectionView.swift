import SwiftUI
import UIKit

extension EnvironmentValues { @Entry var videoDetailCommentsEmptyStateMinimumHeight: CGFloat = 0 }

struct VideoDetailToolbarDanmakuAction: View {
    let onOpenDanmaku: () -> Void
    var body: some View {
        Button(action: onOpenDanmaku) { Image("DanmakuCompose").frame(width: 38, height: 38) }.accessibilityLabel("发弹幕")
            .accessibilityIdentifier("video.detail.toolbar-danmaku").tint(.primary)
    }
}

struct VideoDetailToolbarCommentAction: View {
    let onComment: () -> Void
    var body: some View {
        Button(action: onComment) { Image(systemName: "square.and.pencil").frame(width: 38, height: 38) }
            .accessibilityLabel("发表评论").accessibilityIdentifier("video.detail.toolbar-comment").tint(.primary)
    }
}

struct CommentImageButton: View {
    private let visibleImages: [DynamicImageItem]
    init(images: [DynamicImageItem], transitionScope: String) {
        self.visibleImages = images.filter { $0.normalizedURL != nil }
        _ = transitionScope
    }
    var body: some View {
        if !visibleImages.isEmpty {
            CompactDynamicImageMosaicGrid(
                images: visibleImages, accessibilityName: "图片", placeholderFill: VideoDetailTheme.secondarySurface
            ).padding(.top, 2)
        }
    }
}

struct CommentSkeletonColumnMetrics: Equatable {
    let nameWidth: CGFloat
    let metaWidth: CGFloat
    let likeWidth: CGFloat
    let bodyFullWidth: CGFloat
    let bodyShortWidth: CGFloat
    let replyWidth: CGFloat

    init(availableWidth: CGFloat, likeButtonTrailingPadding: CGFloat = 0) {
        let width = max(availableWidth, 0)
        let headerWidth = max(width - max(likeButtonTrailingPadding, 0), 0)
        let spacing = VideoDetailSkeletonStyle.commentLineSpacing
        let resolvedName = min(VideoDetailSkeletonStyle.commentNameWidth, (headerWidth * 0.43).rounded())
        let rawMeta = min(VideoDetailSkeletonStyle.commentMetaWidth, (headerWidth * 0.27).rounded())
        let resolvedMeta = min(rawMeta, max(headerWidth - resolvedName - spacing, 0))
        let remainingForLike = max(headerWidth - resolvedName - resolvedMeta - spacing * 3, 0)
        let desiredLike = min(VideoDetailSkeletonStyle.commentLikeWidth, max(28, (headerWidth * 0.17).rounded()))
        self.nameWidth = resolvedName
        self.metaWidth = resolvedMeta
        self.likeWidth = min(desiredLike, remainingForLike)
        self.bodyFullWidth = width
        self.bodyShortWidth = min(VideoDetailSkeletonStyle.commentBodyShortWidth, (width * 0.75).rounded())
        self.replyWidth = min(VideoDetailSkeletonStyle.commentReplyWidth, (width * 0.45).rounded())
    }
}

private struct CommentSkeletonTextColumnLayout: Layout {
    var likeButtonTrailingPadding: CGFloat = 0
    private static let headerHeight: CGFloat = max(
        VideoDetailSkeletonStyle.commentNameHeight, VideoDetailSkeletonStyle.commentMetaHeight)
    private static let totalHeight: CGFloat =
        headerHeight
        + VideoDetailSkeletonStyle.commentLineSpacing
        + VideoDetailSkeletonStyle.commentBodyHeight
        + VideoDetailSkeletonStyle.commentLineSpacing
        + VideoDetailSkeletonStyle.commentBodyHeight
        + VideoDetailSkeletonStyle.commentLineSpacing
        + VideoDetailSkeletonStyle.commentReplyHeight

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
        let resolvedWidth: CGFloat
        if let proposedWidth = proposal.width {
            resolvedWidth = proposedWidth.isFinite ? max(proposedWidth, 0) : 10_000
        } else {
            resolvedWidth = VideoDetailSkeletonStyle.commentNameWidth
        }
        return CGSize(width: resolvedWidth, height: Self.totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        guard subviews.count == 6 else { return }
        let trailingOffset = max(likeButtonTrailingPadding, 0)
        let metrics = CommentSkeletonColumnMetrics(
            availableWidth: bounds.width, likeButtonTrailingPadding: trailingOffset)
        let lineSpacing = VideoDetailSkeletonStyle.commentLineSpacing
        let headerMidY = bounds.minY + Self.headerHeight / 2

        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: headerMidY),
            anchor: .leading,
            proposal: ProposedViewSize(width: metrics.nameWidth, height: VideoDetailSkeletonStyle.commentNameHeight))
        let metaX = min(bounds.minX + metrics.nameWidth + lineSpacing, bounds.maxX)
        subviews[1].place(
            at: CGPoint(x: metaX, y: headerMidY),
            anchor: .leading,
            proposal: ProposedViewSize(width: metrics.metaWidth, height: VideoDetailSkeletonStyle.commentMetaHeight))
        subviews[2].place(
            at: CGPoint(x: max(bounds.minX, bounds.maxX - trailingOffset), y: headerMidY),
            anchor: .trailing,
            proposal: ProposedViewSize(width: metrics.likeWidth, height: VideoDetailSkeletonStyle.commentMetaHeight))

        let bodyLine1Y = bounds.minY + Self.headerHeight + lineSpacing
        subviews[3].place(
            at: CGPoint(x: bounds.minX, y: bodyLine1Y),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: metrics.bodyFullWidth, height: VideoDetailSkeletonStyle.commentBodyHeight)
        )

        let bodyLine2Y = bodyLine1Y + VideoDetailSkeletonStyle.commentBodyHeight + lineSpacing
        subviews[4].place(
            at: CGPoint(x: bounds.minX, y: bodyLine2Y),
            anchor: .topLeading,
            proposal: ProposedViewSize(
                width: metrics.bodyShortWidth, height: VideoDetailSkeletonStyle.commentBodyHeight))

        let replyY = bodyLine2Y + VideoDetailSkeletonStyle.commentBodyHeight + lineSpacing
        subviews[5].place(
            at: CGPoint(x: bounds.minX, y: replyY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: metrics.replyWidth, height: VideoDetailSkeletonStyle.commentReplyHeight))
    }
}

private func skeletonBar() -> some View {
    RoundedRectangle(cornerRadius: VideoDetailSkeletonStyle.commentLineCornerRadius, style: .continuous).fill(
        VideoDetailTheme.secondarySurface)
}

struct CommentsSkeletonContent: View {
    var rowCount = 4
    let horizontalPadding: CGFloat
    var likeButtonTrailingPadding: CGFloat = 0
    var body: some View {
        let dividerLeading =
            horizontalPadding + VideoDetailSkeletonStyle.commentAvatarSize + VideoDetailSkeletonStyle.commentRowSpacing
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<rowCount, id: \.self) { _ in
                HStack(alignment: .top, spacing: VideoDetailSkeletonStyle.commentRowSpacing) {
                    Circle().fill(VideoDetailTheme.secondarySurface).frame(
                        width: VideoDetailSkeletonStyle.commentAvatarSize,
                        height: VideoDetailSkeletonStyle.commentAvatarSize)
                    CommentSkeletonTextColumnLayout(likeButtonTrailingPadding: likeButtonTrailingPadding) {
                        skeletonBar()
                        skeletonBar()
                        skeletonBar()
                        skeletonBar()
                        skeletonBar()
                        skeletonBar()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(
                    .vertical, VideoDetailSkeletonStyle.commentRowVerticalPadding
                ).padding(.horizontal, horizontalPadding)
                Divider().padding(.leading, dividerLeading).padding(.trailing, horizontalPadding)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("正在加载评论")
    }
}

struct CommentUnavailableStateView: View {
    enum Kind {
        case empty(openCommentComposer: (() -> Void)?)
        case reloadPrompt(retry: () -> Void)
        case failed(message: String, retry: () -> Void)
    }
    @Environment(\.appThemeTintColor) private var appTintColor
    let kind: Kind
    var body: some View {
        switch kind {
        case .empty(let openCommentComposer):
            unavailableView(
                "还没有评论", icon: "bubble.left.and.bubble.right", message: "还没有人留下看法，来发表第一条评论吧。",
                actionTitle: openCommentComposer != nil ? "写评论" : nil, actionIcon: "square.and.pencil",
                prominent: true, action: openCommentComposer)
        case .reloadPrompt(let retry):
            unavailableView(
                "暂无可显示的评论", icon: "text.bubble", message: "评论可能被 UP 主隐藏、筛选，或暂未返回内容。",
                actionTitle: "重新加载", action: retry)
        case .failed(let message, let retry):
            unavailableView(
                "评论加载失败", icon: "exclamationmark.triangle", message: message, actionTitle: "重试", action: retry)
        }
    }
    @ViewBuilder private func unavailableView(
        _ title: String, icon: String, message: String, actionTitle: String? = nil,
        actionIcon: String = "arrow.clockwise", prominent: Bool = false, action: (() -> Void)? = nil
    ) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                let button = Button(action: action) { Label(actionTitle, systemImage: actionIcon) }
                if prominent {
                    button.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(appTintColor)
                } else {
                    button.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(appTintColor)
                }
            }
        }
    }
}

struct CommentErrorView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                Text("评论加载失败").font(.subheadline.weight(.semibold))
            }
            Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Button(action: retry) { Label("重试", systemImage: "arrow.clockwise").font(.caption.weight(.semibold)) }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(appTintColor)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(13).background(VideoDetailTheme.secondarySurface)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(
                    Color(.separator).opacity(0.08), lineWidth: 0.6)
            }
    }
}

enum CommentSectionStyle: Equatable {
    case grouped, plain
    var horizontalPadding: CGFloat { self == .grouped ? 11 : 13 }
    var showsReplyPreviewContainer: Bool { true }
}

enum CommentsSectionContentState: Equatable {
    case loading
    case failed(String)
    case empty
    case reloadPrompt
    case spacer
    case loaded
    init(store: VideoDetailCommentsRenderStore, shouldShowLoadingPlaceholder: Bool) {
        if store.comments.isEmpty && shouldShowLoadingPlaceholder {
            self = .loading
        } else if store.comments.isEmpty, case .failed(let message) = store.state {
            self = .failed(message)
        } else if store.loadMoreState.isLoading {
            self = .loaded
        } else if case .failed = store.loadMoreState {
            self = .loaded
        } else if store.shouldShowEmptyCommentsState {
            self = .empty
        } else if store.shouldShowCommentReloadPrompt {
            self = .reloadPrompt
        } else if store.comments.isEmpty {
            self = .spacer
        } else {
            self = .loaded
        }
    }
}

struct VideoDetailCommentsSectionActions {
    let beginInitialCommentsLoad: () -> Void
    let selectCommentSort: (CommentSort) async -> Void
    let retryComments: () async -> Void
    let loadMoreComments: () async -> Void
    var loadFoldedComments: () async -> Void = {}
    let showReplies: (Comment) -> Void
    var showReplyInThread: ((Comment, Comment) -> Void)? = nil
    let replyToComment: ((Comment) -> Void)?
    let openCommentComposer: (() -> Void)?
    let showAllComments: (() -> Void)?
    var hydrateReplyPreviews: ((Comment) -> Void)? = nil
    @MainActor static func embedded(
        viewModel: VideoDetailViewModel, onReply: @escaping (Comment) -> Void,
        onReplyInThread: ((Comment, Comment) -> Void)? = nil, onComposeReply: ((Comment) -> Void)?,
        onOpenCommentComposer: (() -> Void)? = nil
    ) -> VideoDetailCommentsSectionActions {
        VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: { [weak viewModel] in viewModel?.beginInitialCommentsLoadIfNeeded() },
            selectCommentSort: { [weak viewModel] sort in await viewModel?.selectCommentSort(sort) },
            retryComments: { [weak viewModel] in await viewModel?.retryComments() },
            loadMoreComments: { [weak viewModel] in await viewModel?.loadMoreComments() },
            loadFoldedComments: { [weak viewModel] in await viewModel?.loadFoldedComments() }, showReplies: onReply,
            showReplyInThread: onReplyInThread, replyToComment: onComposeReply,
            openCommentComposer: onOpenCommentComposer, showAllComments: nil,
            hydrateReplyPreviews: { [weak viewModel] comment in viewModel?.hydrateReplyPreviewsIfNeeded(for: comment) })
    }
    @MainActor func showReply(_ rootComment: Comment, targetReply: Comment) {
        if let showReplyInThread { showReplyInThread(rootComment, targetReply) } else { showReplies(rootComment) }
    }
    @MainActor func selectCommentSortAction(_ sort: CommentSort) { Task { await selectCommentSort(sort) } }
    @MainActor func retryCommentsAction() { Task { await retryComments() } }
    @MainActor func loadMoreCommentsAction() { Task { await loadMoreComments() } }
    @MainActor func loadFoldedCommentsAction() { Task { await loadFoldedComments() } }
}

private struct ReplyPreviewRow: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey) private var longPressCommentActionsEnabled =
        false
    @Environment(\.commentContentOwnerMID) private var contentOwnerMID
    let reply: Comment
    var isFullyExpandedInline = false
    let replyToComment: ((Comment) -> Void)?
    let showReplies: () -> Void
    var body: some View {
        let isOwner = (contentOwnerMID ?? 0) > 0 && reply.member?.videoOwner?.mid == contentOwnerMID
        let replyAction = replyToComment.map { action in { action(reply) } }
        CommentBodyText(
            content: reply.content, font: .caption, textColor: CommentPalette.bodyText, emoteSize: 18,
            leadingName: reply.member?.uname ?? "未知用户", leadingNameColor: CommentPalette.previewAuthorName,
            showsLeadingUPBadge: isOwner, showsLinkButtons: false, typographyRole: .metadata,
            leadingNameTypographyRole: .commentPreviewAuthor, onNonLinkTap: showReplies
        ).lineLimit(isFullyExpandedInline ? nil : 2).fixedSize(horizontal: false, vertical: true).commentActionsMenu(
            longPressEnabled: longPressCommentActionsEnabled, text: reply.content?.message, copyTitle: "复制评论",
            replyAction: replyAction, comment: reply)
    }
}

struct CommentRow: View, Equatable {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey) private var longPressCommentActionsEnabled =
        false
    @Environment(\.commentInlineReplyExpandThreshold) private var inlineReplyExpandThreshold
    let item: VideoDetailCommentDisplayItem
    let style: CommentSectionStyle
    var likeButtonTrailingPadding: CGFloat = 0
    let showReplies: () -> Void
    var showReplyInThread: ((Comment) -> Void)? = nil
    var replyToComment: ((Comment) -> Void)? = nil
    var onExpandText: (() -> Void)? = nil
    private var comment: Comment { item.comment }
    private var display: VideoDetailCommentDisplayModel { item.display }
    static func == (lhs: CommentRow, rhs: CommentRow) -> Bool {
        lhs.item == rhs.item && lhs.style == rhs.style
            && lhs.likeButtonTrailingPadding == rhs.likeButtonTrailingPadding
            && lhs.longPressCommentActionsEnabled == rhs.longPressCommentActionsEnabled
            && (lhs.showReplyInThread != nil) == (rhs.showReplyInThread != nil)
            && (lhs.replyToComment != nil) == (rhs.replyToComment != nil)
            && (lhs.onExpandText != nil) == (rhs.onExpandText != nil)
    }
    var body: some View {
        let replyAction = replyToComment.map { action in { action(comment) } }
        let commentTapAction = longPressCommentActionsEnabled ? nil : replyAction
        CommentRowLayout(
            fullRowReplyAction: commentTapAction, fullRowReplyAccessibilityLabel: "回复 \(display.authorName) 的评论"
        ) {
            CommentAvatar(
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
            }.padding(.trailing, max(likeButtonTrailingPadding, 0))
        } bodyContent: {
            CommentTranslatableBodyView(
                comment: comment, font: .subheadline, textColor: CommentPalette.bodyText, emoteSize: 21,
                typographyRole: .commentBody, onNonLinkTap: commentTapAction, onExpand: onExpandText
            ).fixedSize(horizontal: false, vertical: true)
        } media: {
            CommentImageButton(images: display.pictures, transitionScope: comment.id.description)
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
                        ReplyPreviewRow(
                            reply: reply, isFullyExpandedInline: resolution.isFullyExpandedInline,
                            replyToComment: replyToComment,
                            showReplies: {
                                if let showReplyInThread { showReplyInThread(reply) } else { showReplies() }
                            })
                    }
                }.disabled(!style.showsReplyPreviewContainer)
            }
        }.commentActionsMenu(
            longPressEnabled: longPressCommentActionsEnabled, text: comment.content?.message, copyTitle: "复制评论",
            replyAction: replyAction, comment: comment)
    }
}

private struct CommentsSectionView: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    @Environment(\.videoDetailCommentsTrailingInset) private var commentsTrailingInset
    @Environment(\.videoDetailCommentsEmptyStateMinimumHeight) private var emptyStateMinimumHeight
    @ObservedObject var store: VideoDetailCommentsRenderStore
    let style: CommentSectionStyle
    let actions: VideoDetailCommentsSectionActions
    var body: some View {
        let pad = standardHorizontalInset
        let likeButtonTrailingPad = max((commentsTrailingInset ?? pad) - pad, 0)
        let shouldShowLoading = store.state.isLoading || store.state == .idle
        let state = CommentsSectionContentState(store: store, shouldShowLoadingPlaceholder: shouldShowLoading)
        VStack(alignment: .leading, spacing: 10) {
            CommentHeaderBar(
                selectedSort: store.selectedSort,
                replyCountText: store.replyCountText,
                isInputDisabled: store.inputDisable,
                disabledPlaceholder: store.inputDisableText,
                onOpenCommentComposer: actions.openCommentComposer,
                selectSort: actions.selectCommentSortAction
            ).padding(.horizontal, pad)
            switch state {
            case .loading:
                CommentsSkeletonContent(horizontalPadding: pad, likeButtonTrailingPadding: likeButtonTrailingPad)
            case .failed(let message):
                CommentUnavailableStateView(kind: .failed(message: message, retry: actions.retryCommentsAction))
                    .padding(.horizontal, pad).frame(minHeight: max(emptyStateMinimumHeight, 240), alignment: .center)
                    .clipped()
            case .empty:
                CommentUnavailableStateView(
                    kind: .empty(openCommentComposer: store.inputDisable ? nil : actions.openCommentComposer)
                ).padding(
                    .horizontal, pad
                ).frame(minHeight: max(emptyStateMinimumHeight, 240), alignment: .center).clipped()
            case .reloadPrompt:
                CommentUnavailableStateView(kind: .reloadPrompt(retry: actions.retryCommentsAction)).padding(
                    .horizontal, pad
                ).frame(minHeight: max(emptyStateMinimumHeight, 240), alignment: .center).clipped()
            case .spacer: Color.clear.frame(height: 1)
            case .loaded:
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(store.commentItems) { item in
                        CommentRow(
                            item: item, style: style, likeButtonTrailingPadding: likeButtonTrailingPad,
                            showReplies: { actions.showReplies(item.comment) },
                            showReplyInThread: { actions.showReply(item.comment, targetReply: $0) },
                            replyToComment: actions.replyToComment
                        ).equatable().padding(.horizontal, pad)
                        Divider().padding(.leading, pad + CommentRowMetrics.contentLeadingOffset).padding(
                            .trailing, pad)
                    }
                    loadMoreFooter.padding(.horizontal, pad).padding(.top, 8)
                }
            }
        }.background(style == .grouped ? VideoDetailTheme.surface : Color.clear).task(
            id: store.commentsLoadTaskID(autoLoads: true)
        ) { actions.beginInitialCommentsLoad() }
    }
    @ViewBuilder private var loadMoreFooter: some View {
        if store.loadMoreState.isLoading {
            InlineLoadingStateView(title: "正在加载评论")
        } else if case .failed(let message) = store.loadMoreState {
            Button(action: actions.loadMoreCommentsAction) {
                Label("评论加载失败，轻点重试", systemImage: "arrow.clockwise").font(.caption.weight(.semibold)).foregroundStyle(
                    .secondary
                ).lineLimit(1).minimumScaleFactor(0.82).frame(maxWidth: .infinity, minHeight: 44).padding(.vertical, 6)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(message)
            nearViewportLoadTrigger(Color.clear.frame(height: 1))
        } else if store.hasMoreComments {
            nearViewportLoadTrigger(
                Button(action: actions.loadMoreCommentsAction) {
                    Text("继续下滑加载更多评论").font(.caption).foregroundStyle(.secondary).frame(
                        maxWidth: .infinity, minHeight: 44
                    ).padding(.vertical, 12).contentShape(Rectangle())
                }.buttonStyle(.plain)
            ).accessibilityIdentifier("comments.loadMore")
        } else if let foldCard = store.foldCard {
            if store.isLoadingFoldedComments {
                InlineLoadingStateView(title: "正在展开折叠评论").padding(.vertical, 10)
            } else {
                Button(action: actions.loadFoldedCommentsAction) {
                    Label(foldCard.bottomText, systemImage: "chevron.down").font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44).padding(.vertical, 6).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(CommentPalette.replyAction)
                    .accessibilityIdentifier("comments.expandFolded")
            }
        } else {
            Text("没有更多评论了").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 14)
        }
    }
    private func nearViewportLoadTrigger<V: View>(_ content: V) -> some View {
        content.onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: { _, frame in
            guard
                let screenHeight = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }
                ).first?.bounds.height, frame.minY < screenHeight + 300, frame.maxY > 0, !store.loadMoreState.isLoading
            else { return }
            actions.loadMoreCommentsAction()
        }
    }
}

struct InitialVideoDetailCommentsContentPage: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    @Environment(\.videoDetailCommentsTrailingInset) private var commentsTrailingInset
    var body: some View {
        let likeButtonTrailingPad = max((commentsTrailingInset ?? standardHorizontalInset) - standardHorizontalInset, 0)
        VStack(alignment: .leading, spacing: 12) {
            CommentHeaderBar(selectedSort: .hot, isInteractive: false, onOpenCommentComposer: nil, selectSort: { _ in })
                .padding(.horizontal, standardHorizontalInset)
            CommentsSkeletonContent(
                horizontalPadding: standardHorizontalInset, likeButtonTrailingPadding: likeButtonTrailingPad)
        }.padding(.vertical, 10).allowsHitTesting(false).padding(.top, VideoDetailContentPageMetrics.commentsTopPadding)
    }
}

struct VideoDetailLoadedCommentsContentPage: View {
    let viewModel: VideoDetailViewModel
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    let onComposeReply: ((Comment) -> Void)?
    var onOpenCommentComposer: (() -> Void)? = nil
    var body: some View {
        CommentsSectionView(
            store: viewModel.commentsRenderStore, style: .plain,
            actions: .embedded(
                viewModel: viewModel, onReply: onReply, onReplyInThread: onReplyInThread,
                onComposeReply: onComposeReply, onOpenCommentComposer: onOpenCommentComposer)
        ).environment(\.commentContentOwnerMID, viewModel.detail.owner?.mid).padding(.top, 0)
    }
}

@MainActor struct VideoDetailCommentsPageContext {
    let tab: VideoDetailContentTab
    let topInset: CGFloat
    let bottomInset: CGFloat
    let minimumPlayerHeight, standardHorizontalInset: CGFloat
    var trailingHorizontalInset: CGFloat? = nil
    let isActive: Bool
    var showsInlineHeader: Bool = true
    var usesAutomaticSheetSafeArea: Bool = false
    var tableAccessibilityIdentifier: String = "comments.list"
    let tabSwipeDriver: VideoDetailTabSwipeDriver?
    var contentTapGuard: VideoDetailContentTapGuard? = nil
    let sheetDriver: VideoDetailContentSheetDriver?
    let showsBottomEdgeEffect: Bool
    let scrollAdjustment: VideoDetailScrollAdjustment?
    let onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
    let onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?
    var effectiveTrailingHorizontalInset: CGFloat { trailingHorizontalInset ?? standardHorizontalInset }
}

@MainActor struct VideoDetailCommentsUIKitPage: View {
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
    @Environment(\.shouldAllowVideoRouteTap) private var shouldAllowVideoRouteTap
    let viewModel: VideoDetailViewModel
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    let onComposeReply: ((Comment) -> Void)?
    var onOpenCommentComposer: (() -> Void)? = nil
    let context: VideoDetailCommentsPageContext
    var body: some View {
        let store = viewModel.commentsRenderStore
        let actions = VideoDetailCommentsSectionActions.embedded(
            viewModel: viewModel, onReply: onReply, onReplyInThread: onReplyInThread, onComposeReply: onComposeReply,
            onOpenCommentComposer: onOpenCommentComposer)
        VideoDetailCommentsTableViewHost(
            store: store, actions: actions, style: .plain, horizontalPadding: context.standardHorizontalInset,
            trailingPadding: context.effectiveTrailingHorizontalInset,
            ownerMID: viewModel.detail.owner?.mid, diagnosticsMetricsID: viewModel.detail.bvid,
            cellEnvironment: VideoDetailCommentsCellEnvironment(
                dependencies: dependencies, libraryStore: dependencies.libraryStore, appTintColor: appTintColor,
                commentBodyCollapseLineLimit: commentBodyCollapseLineLimit,
                commentInlineReplyExpandThreshold: commentInlineReplyExpandThreshold,
                commentLikeTarget: commentLikeTarget, commentTimestampJumpContext: commentTimestampJumpContext,
                commentModerationContext: commentModerationContext, commentActionCoordinator: commentActionCoordinator,
                openAppURL: openAppURL, openVideoOwnerRoute: openVideoOwnerRoute,
                shouldAllowVideoRouteTap: shouldAllowVideoRouteTap), context: context
        ).background {
            Color.clear.allowsHitTesting(false).accessibilityHidden(true).task(
                id: store.commentsLoadTaskID(autoLoads: true)
            ) { actions.beginInitialCommentsLoad() }
        }
    }
}

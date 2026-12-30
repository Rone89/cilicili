import SwiftUI
import UIKit

@MainActor private struct VideoDetailSplitVerticalScrollHost<Content: View>: UIViewRepresentable {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    func makeCoordinator() -> Coordinator { Coordinator(rootView: content) }
    func makeUIView(context: Context) -> VideoDetailEdgeEffectScrollView {
        let scrollView = VideoDetailEdgeEffectScrollView(frame: .zero)
        scrollView.backgroundColor = .clear
        scrollView.alwaysBounceVertical = true
        scrollView.alwaysBounceHorizontal = false
        scrollView.showsVerticalScrollIndicator = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.topEdgeEffect.style = .automatic
        scrollView.topEdgeEffect.isHidden = false
        let hostedView = context.coordinator.hostingController.view!
        hostedView.backgroundColor = .clear
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(hostedView)
        NSLayoutConstraint.activate([
            hostedView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            hostedView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            hostedView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            hostedView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            hostedView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
        return scrollView
    }
    func updateUIView(_ scrollView: VideoDetailEdgeEffectScrollView, context: Context) {
        context.coordinator.hostingController.rootView = content
        context.coordinator.hostingController.view.invalidateIntrinsicContentSize()
    }
    static func dismantleUIView(_ scrollView: VideoDetailEdgeEffectScrollView, coordinator: Coordinator) {
        coordinator.hostingController.view.removeFromSuperview()
    }
    @MainActor final class Coordinator {
        let hostingController: UIHostingController<Content>
        init(rootView: Content) {
            let controller = UIHostingController(rootView: rootView)
            controller.sizingOptions = [.intrinsicContentSize]
            controller.safeAreaRegions = []
            controller.view.backgroundColor = .clear
            self.hostingController = controller
        }
    }
}

struct VideoDetailSplitDetailPane: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.appThemeTintColor) private var appThemeTintColor
    @Environment(\.videoDetailActionButtonStyle) private var actionButtonStyle
    @Environment(\.showsVideoDetailActionCounts) private var showsActionCounts
    @Environment(\.markRelatedVideoNavigation) private var markRelatedVideoNavigation
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.openSearchKeywordAction) private var openSearchKeyword
    let dependencies: AppDependencies
    let viewModel: VideoDetailViewModel
    @ObservedObject var updateGate: VideoDetailContentUpdateGate
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    @ObservedObject var state: VideoDetailShellContentView.State
    let layoutWidth: CGFloat
    let standardHorizontalInset: CGFloat
    let bottomInset: CGFloat
    let onShowNetworkDiagnostics: () -> Void
    let onShowFavoriteFolders: () -> Void
    let onShowCoinPicker: () -> Void
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    var onOpenDanmakuComposer: (() -> Void)? = nil
    private var allowsContentTap: Bool {
        !state.suppressesInteractiveContentActions && state.contentTapGuard.shouldAllowContentTap()
    }
    var body: some View {
        let _ = updateGate.revision
        let mountsSecondaryContent =
            !runtimeSettings.defersVideoDetailSecondaryContent || state.mountsSecondaryContent
        let summaryBlocks = VideoDetailSummaryBlockBuilder.makeBlocks(
            viewModel: viewModel, detail: viewModel.detail, layoutWidth: layoutWidth,
            standardHorizontalInset: standardHorizontalInset, runtimeSettings: runtimeSettings.snapshot,
            onShowNetworkDiagnostics: onShowNetworkDiagnostics,
            onShowFavoriteFolders: onShowFavoriteFolders, onShowCoinPicker: onShowCoinPicker,
            onOpenDanmakuComposer: onOpenDanmakuComposer)
        VideoDetailDetailUIKitPage(
            viewModel: viewModel, runtimeSettings: runtimeSettings.snapshot,
            summaryBlocks: summaryBlocks,
            context: VideoDetailDetailPageContext(
                tab: .detail, layoutWidth: layoutWidth, topInset: 0, bottomInset: max(bottomInset, 20) + 12,
                minimumPlayerHeight: 0, standardHorizontalInset: standardHorizontalInset,
                topContentPadding: PlaybackDetailContentMetrics.topPadding, isActive: true,
                mountsSecondaryContent: mountsSecondaryContent, contentRevision: updateGate.revision,
                tabSwipeDriver: nil, contentTapGuard: nil, sheetDriver: nil, showsBottomEdgeEffect: false,
                showsTopEdgeEffect: true, showsVerticalScrollIndicator: true, usesSheetChrome: false,
                scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil),
            retryRelated: { [weak viewModel] in await viewModel?.retryRelated() }
        )
            .environmentObject(dependencies)
            .environmentObject(dependencies.libraryStore).environment(dependencies.libraryStore)
            .environmentObject(dependencies.sessionStore)
            .environment(\.colorScheme, appContentColorScheme ?? colorScheme)
            .environment(\.appContentColorScheme, appContentColorScheme)
            .environment(\.appThemeTintColor, appThemeTintColor)
            .environment(\.videoDetailActionButtonStyle, actionButtonStyle)
            .environment(\.showsVideoDetailActionCounts, showsActionCounts)
            .environment(\.markRelatedVideoNavigation, markRelatedVideoNavigation)
            .environment(\.openAppURLAction, openAppURL)
            .environment(\.openSearchKeywordAction, openSearchKeyword)
            .environment(\.videoDetailStandardHorizontalInset, standardHorizontalInset)
            .environment(\.videoCoverAspectRatio, dependencies.libraryStore.videoCoverAspectRatio)
            .environment(\.shouldAllowVideoRouteTap, .init { allowsContentTap })
            .environment(\.openVideoOwnerRouteAction, EnvironmentHandler.wrapping(openVideoOwnerRoute))
            .environment(\.commentContentOwnerMID, viewModel.detail.owner?.mid)
        .background(VideoDetailTheme.background)
        .allowsHitTesting(!state.suppressesInteractiveContentActions)
        .accessibilityIdentifier("video.detail.split.detailPane")
    }
}

private struct VideoDetailSplitCommentsHeaderBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: VideoDetailCommentsRenderStore
    let horizontalPadding: CGFloat
    let topSafeArea: CGFloat
    let selectSort: (CommentSort) -> Void
    var body: some View {
        let countText = CommentComposerAccessPolicy.normalizedActiveCountText(store.replyCountText)
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("评论")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if let countText {
                        Text(countText)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .contentTransition(reduceMotion ? .identity : .numericText())
                    }
                }
                Spacer(minLength: 8)
                CommentSortControl(
                    selectedSort: store.selectedSort, isInteractive: true, style: .compact,
                    selectSort: selectSort)
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, max(topSafeArea, 0) + 10)
            .padding(.bottom, 10)
            Divider()
        }
        .background(VideoDetailTheme.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("video.detail.split.commentsHeader")
    }
}

struct VideoDetailSplitCommentsPane: View {
    let viewModel: VideoDetailViewModel
    @ObservedObject var state: VideoDetailShellContentView.State
    let standardHorizontalInset: CGFloat
    let topSafeArea: CGFloat
    let bottomInset: CGFloat
    let onOpenCommentComposer: (Comment?) -> Void
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    private var allowsContentTap: Bool {
        !state.suppressesInteractiveContentActions && state.contentTapGuard.shouldAllowContentTap()
    }
    var body: some View {
        let bvid = viewModel.detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        let referer = bvid.isEmpty ? "https://www.bilibili.com" : "https://www.bilibili.com/video/\(bvid)"
        let guardedReply: (Comment) -> Void = { comment in
            guard allowsContentTap else { return }
            onReply(comment)
        }
        let guardedReplyInThread: (Comment, Comment) -> Void = { rootComment, targetReply in
            guard allowsContentTap else { return }
            if let onReplyInThread { onReplyInThread(rootComment, targetReply) } else { onReply(rootComment) }
        }
        let guardedOpenRootComposer: () -> Void = {
            guard allowsContentTap else { return }
            onOpenCommentComposer(nil)
        }
        VStack(spacing: 0) {
            VideoDetailSplitCommentsHeaderBar(
                store: viewModel.commentsRenderStore, horizontalPadding: standardHorizontalInset,
                topSafeArea: topSafeArea,
                selectSort: { [weak viewModel] sort in Task { await viewModel?.selectCommentSort(sort) } })
            VideoDetailCommentsUIKitPage(
                viewModel: viewModel, onReply: guardedReply, onReplyInThread: guardedReplyInThread,
                onComposeReply: { onOpenCommentComposer($0) }, onOpenCommentComposer: guardedOpenRootComposer,
                context: VideoDetailCommentsPageContext(
                    tab: .comments, topInset: 4, bottomInset: bottomInset, minimumPlayerHeight: 0,
                    standardHorizontalInset: standardHorizontalInset, isActive: true, showsInlineHeader: false,
                    tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false, scrollAdjustment: nil,
                    onScrollOffsetChange: nil, onScrollPhaseChange: nil)
            ).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(VideoDetailTheme.background)
        .allowsHitTesting(!state.suppressesInteractiveContentActions)
        .commentLikeTarget(oid: viewModel.commentTarget?.oid, type: viewModel.commentTarget?.type, referer: referer)
        .environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext)
        .environment(\.commentModerationContext, viewModel.makeCommentModerationContext())
        .environment(\.commentActionCoordinator, viewModel.commentActionCoordinator)
        .environment(\.openVideoOwnerRouteAction, EnvironmentHandler.wrapping(openVideoOwnerRoute))
        .environment(\.commentContentOwnerMID, viewModel.detail.owner?.mid)
        .environment(\.shouldAllowVideoRouteTap, .init { allowsContentTap })
        .accessibilityIdentifier("video.detail.split.commentsPane")
    }
}

nonisolated enum VideoDetailSplitCommentsChromePolicy: Sendable {
    static let controlHeight: CGFloat = 44
    static let topPadding: CGFloat = 8
    static let minimumBottomPadding: CGFloat = 16
    static let extraScrollClearance: CGFloat = 16
    static let scrimFadeAboveToolbar: CGFloat = 28
    static let compactComposerColumnBreakpoint: CGFloat = 380

    static func toolbarBottomPadding(bottomSafeArea: CGFloat) -> CGFloat {
        max(max(bottomSafeArea, 0), minimumBottomPadding)
    }

    static func toolbarOccupiedHeight(bottomSafeArea: CGFloat) -> CGFloat {
        topPadding + controlHeight + toolbarBottomPadding(bottomSafeArea: bottomSafeArea)
    }

    static func bottomScrimHeight(bottomSafeArea: CGFloat) -> CGFloat {
        toolbarOccupiedHeight(bottomSafeArea: bottomSafeArea) + scrimFadeAboveToolbar
    }

    static func commentsBottomInset(bottomSafeArea: CGFloat, usesVerticalRail: Bool) -> CGFloat {
        let normalizedSafeArea = max(bottomSafeArea, 0)
        if usesVerticalRail {
            return max(normalizedSafeArea, minimumBottomPadding)
        }
        return toolbarOccupiedHeight(bottomSafeArea: normalizedSafeArea) + extraScrollClearance
    }

    static func showsDanmakuInSplitDetailActionStrip(usesVerticalRail: Bool) -> Bool {
        _ = usesVerticalRail
        return false
    }

    static func showsDanmakuInSplitCommentsBottomToolbar(usesVerticalRail: Bool) -> Bool {
        !usesVerticalRail
    }

    static func resolvedHorizontalPadding(for standardHorizontalInset: CGFloat) -> CGFloat {
        max(standardHorizontalInset, 16)
    }

    static func composerPlaceholder(
        replyCountText: String?, isInputDisabled: Bool = false, disabledPlaceholder: String? = nil,
        columnWidth: CGFloat
    ) -> String {
        _ = columnWidth
        if isInputDisabled {
            return CommentComposerAccessPolicy.resolvedComposerPlaceholder(
                replyCountText: replyCountText, isInputDisabled: true,
                disabledPlaceholder: disabledPlaceholder)
        }
        return CommentComposerTriggerButton.placeholder
    }
}

struct VideoDetailSplitColumnBottomToolbar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bottomScrollEdgeBlurEnabled) private var bottomScrollEdgeBlurEnabled
    @ObservedObject var commentsStore: VideoDetailCommentsRenderStore
    let navigationHistory: NavigationHistoryContext?
    var horizontalPadding: CGFloat = 16
    var bottomSafeArea: CGFloat = 0
    var columnWidth: CGFloat = 0
    var onNavigateBack: (() -> Void)? = nil
    let onOpenCommentComposer: (() -> Void)?
    var onOpenDanmakuComposer: (() -> Void)? = nil
    private var composerPlaceholder: String {
        VideoDetailSplitCommentsChromePolicy.composerPlaceholder(
            replyCountText: commentsStore.replyCountText,
            isInputDisabled: commentsStore.inputDisable,
            disabledPlaceholder: commentsStore.inputDisableText,
            columnWidth: columnWidth)
    }
    private var resolvedHorizontalPadding: CGFloat {
        VideoDetailSplitCommentsChromePolicy.resolvedHorizontalPadding(for: horizontalPadding)
    }
    private var resolvedBottomPadding: CGFloat {
        VideoDetailSplitCommentsChromePolicy.toolbarBottomPadding(bottomSafeArea: bottomSafeArea)
    }
    private var scrimHeight: CGFloat {
        VideoDetailSplitCommentsChromePolicy.bottomScrimHeight(bottomSafeArea: bottomSafeArea)
    }
    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if let onNavigateBack {
                    if let navigationHistory {
                        VideoDetailHistoryBackMenu(
                            history: navigationHistory, onBack: onNavigateBack,
                            circularControlSize: VideoDetailSplitCommentsChromePolicy.controlHeight
                        ).biliGlassEffect(interactive: true, in: Circle())
                    } else {
                        Button(action: onNavigateBack) {
                            Image(systemName: "chevron.backward").font(.system(size: 17, weight: .medium)).frame(
                                width: VideoDetailSplitCommentsChromePolicy.controlHeight,
                                height: VideoDetailSplitCommentsChromePolicy.controlHeight
                            ).contentShape(Circle())
                        }.buttonStyle(.plain).foregroundStyle(.primary).tint(.primary).accessibilityLabel("返回")
                            .accessibilityIdentifier("video.detail.history-back").biliGlassEffect(
                                interactive: true, in: Circle())
                    }
                }
                if let onOpenCommentComposer {
                    let isInputDisabled = commentsStore.inputDisable
                    Button(action: onOpenCommentComposer) {
                        HStack(spacing: 8) {
                            if isInputDisabled {
                                Image(systemName: "lock.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            Text(composerPlaceholder)
                                .font(.subheadline)
                                .foregroundStyle(isInputDisabled ? .tertiary : .secondary)
                                .monospacedDigit()
                                .contentTransition(reduceMotion ? .identity : .numericText())
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                            if !isInputDisabled {
                                Image(systemName: "square.and.pencil")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.primary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: VideoDetailSplitCommentsChromePolicy.controlHeight,
                            maxHeight: VideoDetailSplitCommentsChromePolicy.controlHeight
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isInputDisabled)
                    .tint(.primary)
                    .accessibilityLabel(composerPlaceholder)
                    .accessibilityHint(isInputDisabled ? "评论区已关闭输入" : "轻点打开评论输入弹窗")
                    .accessibilityIdentifier("comments.header")
                    .biliGlassEffect(interactive: !isInputDisabled, in: Capsule())
                } else {
                    Spacer(minLength: 8)
                }
                if let onOpenDanmakuComposer {
                    Button(action: onOpenDanmakuComposer) {
                        Image("DanmakuCompose").font(.system(size: 17, weight: .medium)).frame(
                            width: VideoDetailSplitCommentsChromePolicy.controlHeight,
                            height: VideoDetailSplitCommentsChromePolicy.controlHeight
                        ).contentShape(Circle())
                    }.buttonStyle(.plain).foregroundStyle(.primary).tint(.primary).accessibilityLabel("发弹幕")
                        .accessibilityIdentifier("video.detail.toolbar-danmaku").biliGlassEffect(
                            interactive: true, in: Circle())
                }
            }
            .padding(.horizontal, resolvedHorizontalPadding)
            .padding(.top, VideoDetailSplitCommentsChromePolicy.topPadding)
            .padding(.bottom, resolvedBottomPadding)
        }
        .background(alignment: .bottom) {
            if bottomScrollEdgeBlurEnabled {
                LinearGradient(
                    stops: [
                        .init(color: VideoDetailTheme.background.opacity(0), location: 0),
                        .init(color: VideoDetailTheme.background.opacity(0.42), location: 0.28),
                        .init(color: VideoDetailTheme.background.opacity(0.80), location: 0.60),
                        .init(color: VideoDetailTheme.background.opacity(0.94), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: scrimHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}


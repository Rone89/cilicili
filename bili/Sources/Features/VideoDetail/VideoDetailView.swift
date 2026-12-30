import Combine
import CoreGraphics
import Foundation
import SwiftUI
import UIKit

enum VideoDetailTheme {
    static let background = Color(.systemBackground)
    static let surface = Color(.secondarySystemBackground)
    static let secondarySurface = Color(.secondarySystemBackground)
}

nonisolated enum VideoDetailSkeletonStyle {
    static let actionStripFillOpacity = 0.92
    /// Matches `CommentRowMetrics.avatarSize` (34pt) to prevent a 4pt horizontal shift when comments load.
    static let commentAvatarSize: CGFloat = 34
    static let commentRowVerticalPadding: CGFloat = 12
    static let commentRowSpacing: CGFloat = 10
    static let commentLineSpacing: CGFloat = 8
    static let commentLineCornerRadius: CGFloat = 4
    static let commentNameWidth: CGFloat = 132
    static let commentMetaWidth: CGFloat = 82
    static let commentLikeWidth: CGFloat = 52
    static let commentBodyShortWidth: CGFloat = 230
    static let commentReplyWidth: CGFloat = 136
    static let commentNameHeight: CGFloat = 16
    static let commentMetaHeight: CGFloat = 14
    static let commentBodyHeight: CGFloat = 18
    static let commentReplyHeight: CGFloat = 16
}

struct NativeLoadingIndicator: View {
    var body: some View { DelayedLoadingContent { ProgressView().progressViewStyle(.circular) } }
}

struct VideoDetailStatusBarBackdrop: View {
    let isHidden: Bool
    var body: some View {
        GeometryReader { proxy in
            if !isHidden {
                Color.black.frame(height: proxy.safeAreaInsets.top).frame(
                    maxWidth: .infinity, maxHeight: .infinity, alignment: .top
                ).ignoresSafeArea(.container, edges: .top)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct VideoDetailStatusBarContrastPreferenceKey: PreferenceKey {
    static var defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension EnvironmentValues {
    @Entry var videoDetailUsesTransparentNavigationBar = false
    @Entry var videoDetailStandardHorizontalInset: CGFloat = 20
    @Entry var videoDetailCommentsTrailingInset: CGFloat? = nil
    @Entry var videoDetailActionButtonStyle: VideoDetailActionButtonStyle = .plain
    @Entry var showsVideoDetailActionCounts: Bool = LibraryStore.defaultShowsVideoDetailActionCounts
}

enum VideoDetailContentPageMetrics { static let commentsTopPadding: CGFloat = 4 }

enum VideoDetailContentTab: String, CaseIterable, Identifiable {
    case detail, comments
    var id: Self { self }
    var title: String { self == .detail ? "简介" : "评论" }
    var pickerTitle: String { self == .detail ? "简介" : "评论" }
    var systemImage: String { self == .detail ? "text.alignleft" : "bubble.left.and.bubble.right" }
}

enum VideoDetailInitialVideoGeometry {
    static let defaultAspectRatio: CGFloat = 16.0 / 9.0
    static func metadataAspectRatio(for video: VideoItem) -> CGFloat? {
        for candidate in [video.dimension?.aspectRatio, video.pages?.first?.dimension?.aspectRatio] {
            guard let candidate else { continue }
            let ratio = CGFloat(candidate)
            if ratio.isFinite, ratio > 0.1 { return ratio }
        }
        return nil
    }
}

private struct InitialRelatedSection: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    let layoutWidth: CGFloat
    var body: some View {
        let layout = VideoDetailRelatedListLayout(
            layoutWidth: layoutWidth, horizontalPadding: standardHorizontalInset,
            coverAspectRatio: videoCoverAspectRatio)
        VStack(alignment: .leading, spacing: VideoDetailRelatedStyle.sectionSpacing) {
            VideoDetailRelatedHeader(isLoading: true).padding(.horizontal, layout.horizontalPadding)
            VideoDetailRelatedPlaceholderList(layout: layout).padding(.horizontal, layout.horizontalPadding)
        }.frame(width: layoutWidth, alignment: .leading).padding(.top, VideoDetailRelatedStyle.sectionTopPadding)
            .padding(.bottom, VideoDetailRelatedStyle.sectionBottomPadding).allowsHitTesting(false)
    }
}

private struct VideoDetailInitialContent: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    let seedVideo: VideoItem
    @Binding var selectedContentTab: VideoDetailContentTab
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    let portraitVideoDefaultStandardAspectEnabled: Bool
    var body: some View {
        GeometryReader { proxy in
            let aspectRatio =
                VideoDetailInitialVideoGeometry.metadataAspectRatio(for: seedVideo)
                ?? VideoDetailInitialVideoGeometry.defaultAspectRatio
            let width = PlaybackDetailStableLayout.portraitWidth(
                containerSize: proxy.size, fullscreenSize: proxy.fullscreenContainerGeometry.size,
                windowSize: UIApplication.shared.playbackDetailForegroundKeyWindow?.bounds.size)
            let resolvedHorizontalInset =
                width > 0
                ? AdaptiveLayoutPolicy.horizontalInset(
                    for: width, horizontalSizeClass: horizontalSizeClass, containerHeight: proxy.size.height,
                    adaptiveEnabled: true)
                : standardHorizontalInset
            let standardHeight = PlaybackDetailPlayerMetrics.standardHeight(for: width)
            let playerHeight: CGFloat = {
                if VideoDetailShellLayout.usesFullWidthAspectRatioVideo(videoAspectRatio: aspectRatio) {
                    return width / aspectRatio
                } else if aspectRatio < 0.9 {
                    if portraitVideoDefaultStandardAspectEnabled {
                        return standardHeight
                    }
                    return max(
                        standardHeight,
                        min(max(proxy.size.height * 0.65, width), max(standardHeight, proxy.size.height * 0.72)))
                }
                return standardHeight
            }()
            let commentsTrailingInset = AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                for: UIApplication.shared.playbackDetailForegroundKeyWindow, baseInset: resolvedHorizontalInset,
                containerSize: proxy.size, userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
                adaptiveMode: .compactStacked, barAxis: runtimeSettings.duoBarAxis)
            PlaybackDetailPlayerStage(
                screenSize: CGSize(width: width, height: proxy.size.height), background: VideoDetailTheme.background
            ) {
                VideoDetailNativeContentTabView(
                    selection: $selectedContentTab, layoutWidth: width, topInset: playerHeight,
                    standardHorizontalInset: resolvedHorizontalInset, commentsTrailingInset: commentsTrailingInset,
                    mountsSecondaryContent: !runtimeSettings.defersVideoDetailSecondaryContent,
                    defaultContentTab: runtimeSettings.defaultContentTab,
                    onScrollOffsetChange: nil
                ) { tab, mountsSecondaryContent in
                    PlaybackDetailContentPage(
                        layoutWidth: width, topPadding: PlaybackDetailContentMetrics.topPadding,
                        spacing: PlaybackDetailContentMetrics.spacing, background: VideoDetailTheme.background
                    ) { _ in
                        initialPageBody(
                            layoutWidth: width, horizontalInset: resolvedHorizontalInset, tab: tab,
                            mountsSecondaryContent: mountsSecondaryContent)
                    }
                }
            } player: {
                PlaybackDetailPlayerSurface(width: width, height: playerHeight) {
                    PlayerLoadingPlaceholder(
                        progress: 0.08, message: "加载视频信息", isFinishing: false, showsChromeSkeleton: true,
                        showsProgress: false
                    ).overlay(alignment: .bottom) {
                        if runtimeSettings.showsPinnedProgressBar {
                            VideoDetailPinnedStaticProgressTrack(progress: 0).accessibilityHidden(true).frame(
                                width: width, height: VideoDetailPinnedProgressBar.height)
                        }
                    }
                }
            }.overlay(alignment: .top) {
                VideoDetailStatusBarBackdrop(
                    isHidden: AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(
                        for: UIApplication.shared.playbackDetailForegroundKeyWindow))
            }.background(
                VideoDetailTheme.background)
        }
    }
    @ViewBuilder private func initialPageBody(
        layoutWidth: CGFloat, horizontalInset: CGFloat, tab: VideoDetailContentTab, mountsSecondaryContent: Bool
    ) -> some View {
        switch tab {
        case .detail:
            let inset = PlaybackDetailContentMetrics.horizontalPadding(for: horizontalInset)
            let contentWidth = PlaybackDetailContentMetrics.contentWidth(for: layoutWidth, horizontalInset: inset)
            let stripLayout = VideoDetailActionStripLayout(contentWidth: contentWidth)
            let fill = VideoDetailTheme.secondarySurface.opacity(VideoDetailSkeletonStyle.actionStripFillOpacity)
            VStack(alignment: .leading, spacing: 12) {
                VideoDetailInfoLoadingPlaceholder(titleText: seedVideo.title)
                HStack(spacing: stripLayout.actionSpacing) {
                    Circle().fill(fill).frame(width: stripLayout.avatarImageSide, height: stripLayout.avatarImageSide)
                        .frame(width: stripLayout.avatarColumnWidth, height: stripLayout.rowHeight).padding(
                            .trailing, stripLayout.avatarActionSpacing - stripLayout.actionSpacing)
                    ForEach(0..<4, id: \.self) { _ in
                        Circle().fill(fill).frame(
                            width: stripLayout.actionLabelSide, height: stripLayout.actionLabelSide
                        ).frame(width: stripLayout.columnWidth, height: stripLayout.rowHeight)
                    }
                }.frame(width: contentWidth, height: stripLayout.rowHeight, alignment: .leading).accessibilityHidden(
                    true)
            }.frame(width: contentWidth, alignment: .leading).allowsHitTesting(false).padding(.horizontal, inset)
            let showsPGCPlaceholder = seedVideo.usesPGCPlaceholderPresentation
            if showsPGCPlaceholder {
                VideoDetailCompactEpisodePlaceholderCard().padding(.horizontal, inset)
            } else {
                if (seedVideo.pages?.count ?? 1) > 1 {
                    HStack(spacing: 10) {
                        Text("分P").font(.headline).foregroundStyle(.secondary)
                        if let pageCount = seedVideo.pages?.count {
                            Text("\(pageCount) P").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        SkeletonBlock(width: 120, height: 14, shape: .capsule)
                    }.padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .allowsHitTesting(false).accessibilityHidden(true).padding(.horizontal, inset)
                }
                InitialRelatedSection(layoutWidth: layoutWidth)
                    .environment(\.videoDetailStandardHorizontalInset, horizontalInset)
            }
        case .comments:
            if mountsSecondaryContent {
                InitialVideoDetailCommentsContentPage()
            } else {
                Color.clear.frame(minHeight: 320).accessibilityHidden(true)
            }
        }
    }
}

struct VideoDetailSummaryCard: View {
    let viewModel: VideoDetailViewModel
    let contentWidth: CGFloat
    let showsNetworkDiagnosticsButton: Bool
    var showsVideoInfo = true
    var defaultExpandDescription = LibraryStore.defaultVideoDetailDefaultExpandDescriptionEnabled
    var showsTags = LibraryStore.defaultShowsVideoDetailTags
    let onShowNetworkDiagnostics: () -> Void
    let onShowFavoriteFolders: () -> Void
    let onShowCoinPicker: () -> Void
    var onOpenDanmakuComposer: (() -> Void)? = nil
    var body: some View {
        let actionHandlers = VideoDetailActionStripHandlers.make(
            viewModel: viewModel,
            onShowFavoriteFolders: onShowFavoriteFolders,
            onShowCoinPicker: onShowCoinPicker,
            onOpenDanmakuComposer: onOpenDanmakuComposer)
        VStack(alignment: .leading, spacing: 0) {
            if showsVideoInfo {
                VideoDetailInfoBlock(
                    store: viewModel.descriptionRenderStore, defaultExpanded: defaultExpandDescription,
                    hidesOwnerInMetadata: true, omitsExpandedContent: defaultExpandDescription,
                    showsTags: showsTags, contentWidth: contentWidth,
                    onToast: { [weak viewModel] message in
                        viewModel?.transientFeedbackToast = VideoDetailTransientToast(message: message)
                    })
            }
            VideoDetailActionStripContainer(
                descriptionStore: viewModel.descriptionRenderStore, store: viewModel.interactionRenderStore,
                contentWidth: contentWidth, aid: viewModel.detail.aid,
                onFollow: actionHandlers.onFollow,
                onFollowMID: actionHandlers.onFollowMID,
                onLike: actionHandlers.onLike,
                onCoin: actionHandlers.onCoin,
                onFavorite: actionHandlers.onFavorite,
                onRepost: actionHandlers.onRepost,
                onTripleAction: actionHandlers.onTripleAction,
                onOpenDanmakuComposer: actionHandlers.onOpenDanmakuComposer,
                onNoticeMessage: actionHandlers.onNoticeMessage)
            .padding(.top, showsVideoInfo ? VideoDetailSummarySpacingPolicy.infoToActions : 0)
            if showsVideoInfo && defaultExpandDescription {
                VideoDetailExpandedDescriptionBlock(
                    store: viewModel.descriptionRenderStore,
                    showsTags: showsTags,
                    topSpacing: VideoDetailSummarySpacingPolicy.actionsToDescription,
                    onToast: { [weak viewModel] message in
                        viewModel?.transientFeedbackToast = VideoDetailTransientToast(message: message)
                    })
            }
            if showsNetworkDiagnosticsButton {
                VideoDetailNetworkDiagnosticsButton(action: onShowNetworkDiagnostics)
                    .padding(.top, VideoDetailSummarySpacingPolicy.noticeTopSpacing)
            }
            VideoDetailInteractionNotice(store: viewModel.interactionRenderStore)
            VideoDetailPlayURLNotice(
                placeholderStore: viewModel.playbackRenderStore.placeholderStore,
                retry: actionHandlers.onRetryPlayURL)
        }
        .frame(width: contentWidth, alignment: .leading)
        .environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext)
    }
}

struct VideoDetailLoadedDetailContentPage: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    let viewModel: VideoDetailViewModel
    let detail: VideoItem
    let layoutWidth: CGFloat
    let mountsSecondaryContent: Bool
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    let onShowNetworkDiagnostics: () -> Void
    let onShowFavoriteFolders: () -> Void
    let onShowCoinPicker: () -> Void
    var showsSummary = true
    var showsRecommendations = true
    var onOpenDanmakuComposer: (() -> Void)? = nil
    var body: some View {
        let inset = PlaybackDetailContentMetrics.horizontalPadding(for: standardHorizontalInset)
        let contentWidth = PlaybackDetailContentMetrics.contentWidth(for: layoutWidth, horizontalInset: inset)
        if showsSummary {
            if detail.isPGCEpisode {
                VideoDetailPgcEpisodeSection(
                    detail: detail, api: viewModel.api,
                    defaultExpandDescription: runtimeSettings.defaultExpandDescriptionEnabled,
                    tagsStore: viewModel.descriptionRenderStore,
                    showsTags: runtimeSettings.showsVideoDetailTags,
                    watchedProgressLookup: { [weak viewModel] bvid, duration in
                        viewModel?.api.libraryStore.localCompletionRatio(for: bvid, fallbackDuration: duration)
                    },
                    onResolvedSeason: { [weak viewModel] season in
                        viewModel?.scheduleTagsLoadIfNeeded(fromPgcSeason: season)
                    },
                    selectEpisode: { [weak viewModel] in viewModel?.selectPgcEpisode($0) }
                ) {
                    VideoDetailSummaryCard(
                        viewModel: viewModel, contentWidth: contentWidth,
                        showsNetworkDiagnosticsButton: runtimeSettings.showsNetworkDiagnosticsButton,
                        showsVideoInfo: false,
                        defaultExpandDescription: runtimeSettings.defaultExpandDescriptionEnabled,
                        showsTags: runtimeSettings.showsVideoDetailTags,
                        onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                        onShowFavoriteFolders: onShowFavoriteFolders, onShowCoinPicker: onShowCoinPicker,
                        onOpenDanmakuComposer: onOpenDanmakuComposer)
                }.padding(.horizontal, inset)
            } else {
                VideoDetailSummaryCard(
                    viewModel: viewModel, contentWidth: contentWidth,
                    showsNetworkDiagnosticsButton: runtimeSettings.showsNetworkDiagnosticsButton,
                    defaultExpandDescription: runtimeSettings.defaultExpandDescriptionEnabled,
                    showsTags: runtimeSettings.showsVideoDetailTags,
                    onShowNetworkDiagnostics: onShowNetworkDiagnostics, onShowFavoriteFolders: onShowFavoriteFolders,
                    onShowCoinPicker: onShowCoinPicker, onOpenDanmakuComposer: onOpenDanmakuComposer
                ).padding(.horizontal, inset)
                if detail.prefersPGCPlaceholder {
                    VideoDetailCompactEpisodePlaceholderCard().padding(.horizontal, inset)
                } else {
                    VideoDetailUgcSeasonSection(
                        season: detail.ugcSeason, detail: detail,
                        watchedProgressLookup: { [weak viewModel] bvid, duration in
                            viewModel?.api.libraryStore.localCompletionRatio(for: bvid, fallbackDuration: duration)
                        },
                        selectEpisode: { [weak viewModel] in viewModel?.selectUgcSeasonEpisode($0) }
                    ).padding(.horizontal, inset)
                    VideoDetailPageMenu(
                        store: viewModel.playbackRenderStore.pageSelectorStore,
                        selectPage: { [weak viewModel] in viewModel?.selectPage($0) }
                    ).padding(.horizontal, inset)
                }
            }
        }
        if showsRecommendations {
            if mountsSecondaryContent {
                if !detail.usesPGCPlaceholderPresentation {
                    VideoDetailRelatedSection(
                        store: viewModel.relatedRenderStore, layoutWidth: layoutWidth, runtimeSettings: runtimeSettings,
                        retryRelated: { [weak viewModel] in await viewModel?.retryRelated() })
                }
            } else if !detail.usesPGCPlaceholderPresentation {
                InitialRelatedSection(layoutWidth: layoutWidth)
            }
        }
    }
}

struct VideoDetailContentPage: View {
    let viewModel: VideoDetailViewModel
    let layoutWidth: CGFloat
    let tab: VideoDetailContentTab
    let mountsSecondaryContent: Bool
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    let onShowNetworkDiagnostics: () -> Void
    let onShowFavoriteFolders: () -> Void
    let onShowCoinPicker: () -> Void
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    var showsSummary = true
    var onComposeReply: ((Comment) -> Void)? = nil
    var onOpenCommentComposer: (() -> Void)? = nil
    var body: some View {
        let bvid = viewModel.detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        let referer = bvid.isEmpty ? "https://www.bilibili.com" : "https://www.bilibili.com/video/\(bvid)"
        PlaybackDetailContentPage(
            layoutWidth: layoutWidth, topPadding: PlaybackDetailContentMetrics.topPadding,
            spacing: PlaybackDetailContentMetrics.spacing, background: VideoDetailTheme.background
        ) { _ in
            switch tab {
            case .detail:
                VideoDetailLoadedDetailContentPage(
                    viewModel: viewModel, detail: viewModel.detail, layoutWidth: layoutWidth,
                    mountsSecondaryContent: mountsSecondaryContent, runtimeSettings: runtimeSettings,
                    onShowNetworkDiagnostics: onShowNetworkDiagnostics, onShowFavoriteFolders: onShowFavoriteFolders,
                    onShowCoinPicker: onShowCoinPicker, showsSummary: showsSummary)
            case .comments:
                if mountsSecondaryContent {
                    VideoDetailLoadedCommentsContentPage(
                        viewModel: viewModel, onReply: onReply, onReplyInThread: onReplyInThread,
                        onComposeReply: onComposeReply, onOpenCommentComposer: onOpenCommentComposer)
                } else {
                    Color.clear.frame(minHeight: 320).accessibilityHidden(true)
                }
            }
        }.commentLikeTarget(oid: viewModel.commentTarget?.oid, type: viewModel.commentTarget?.type, referer: referer)
            .environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext).environment(
                \.commentModerationContext, viewModel.makeCommentModerationContext()
            ).environment(\.commentActionCoordinator, viewModel.commentActionCoordinator)
    }
}

nonisolated enum VideoDetailCoinSheetState: Equatable {
    case available(remaining: Int)
    case alreadyFull
    static func resolve(currentCoinCount: Int, maxCoinCount: Int = 2) -> Self {
        let remaining = max(0, maxCoinCount - max(0, currentCoinCount))
        return remaining > 0 ? .available(remaining: remaining) : .alreadyFull
    }
}

struct VideoDetailCoinSheetHost: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var viewModel: VideoDetailViewModel
    @State private var selectedCoinCount = 2
    @State private var shouldLike = true
    @State private var isSubmitting = false
    private func closeSheet() { if let splitSheetDismiss { splitSheetDismiss() } else { dismiss() } }
    private var sheetState: VideoDetailCoinSheetState {
        VideoDetailCoinSheetState.resolve(currentCoinCount: viewModel.interactionState.coinCount)
    }
    private var remainingCoinCount: Int {
        switch sheetState {
        case .available(let remaining): remaining
        case .alreadyFull: 0
        }
    }
    private var availableCoinCounts: [Int] { remainingCoinCount > 0 ? Array(1...remainingCoinCount) : [] }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    switch sheetState {
                    case .alreadyFull:
                        VStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 38))
                                .foregroundStyle(appTintColor).accessibilityHidden(true)
                            Text("本视频已投满 2 枚硬币").font(.headline).foregroundStyle(.primary)
                            Text("感谢你的支持，已投硬币不可重复追加。").font(.subheadline).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("好") { closeSheet() }.buttonStyle(.borderedProminent).tint(appTintFillColor)
                                .controlSize(.large).padding(.top, 6)
                        }.frame(maxWidth: .infinity).padding(.vertical, 24)
                    case .available:
                        Text("本视频已投 \(viewModel.interactionState.coinCount) / 2 枚，还可投 \(remainingCoinCount) 枚")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(spacing: 10) {
                                    coinChoiceCard(count: 1, subtitle: "投 1 枚硬币", enabled: remainingCoinCount >= 1)
                                    coinChoiceCard(count: 2, subtitle: "强力支持 UP 主", enabled: remainingCoinCount >= 2)
                                }
                            } else {
                                HStack(spacing: 12) {
                                    coinChoiceCard(count: 1, subtitle: "投 1 枚硬币", enabled: remainingCoinCount >= 1)
                                    coinChoiceCard(count: 2, subtitle: "强力支持 UP 主", enabled: remainingCoinCount >= 2)
                                }
                            }
                        }
                        Toggle(isOn: $shouldLike) {
                            Label("投币时同时点赞", systemImage: shouldLike ? "hand.thumbsup.fill" : "hand.thumbsup")
                                .font(.subheadline.weight(.medium))
                        }.tint(appTintColor).padding(.horizontal, 14).padding(.vertical, 10).background(
                            Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        ).disabled(isSubmitting).accessibilityIdentifier("video.detail.coin.alsoLike")
                        if let message = viewModel.interactionMessage, !message.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(.caption)
                                    .accessibilityHidden(true)
                                Text(message).font(.footnote)
                            }
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        }
                        Button(action: submit) {
                            Group {
                                if isSubmitting {
                                    ProgressView().tint(.white)
                                } else {
                                    Label("确认投 \(selectedCoinCount) 枚硬币", systemImage: BiliCoinSymbol.outline)
                                }
                            }.frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).tint(appTintFillColor).controlSize(.large).disabled(
                            isSubmitting || availableCoinCounts.isEmpty)
                    }
                }.padding(.horizontal, 20).padding(.vertical, 14)
            }.appNativeSheetRootChrome(title: "投币支持") { closeSheet() }
        }.interactiveDismissDisabled(
            isSubmitting
        ).onAppear {
            viewModel.interactionMessage = nil
            normalizeSelection()
        }.onChange(of: remainingCoinCount) { _, _ in normalizeSelection() }
    }
    private func coinChoiceCard(count: Int, subtitle: String, enabled: Bool) -> some View {
        let isSelected = enabled && selectedCoinCount == count
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            guard enabled, !isSubmitting else { return }
            selectedCoinCount = count
            Haptics.light()
        } label: {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: isSelected ? BiliCoinSymbol.filled : BiliCoinSymbol.outline)
                        .font(.system(size: 16, weight: .semibold))
                    Text("\(count) 枚").font(.title3.weight(.bold)).monospacedDigit()
                }.foregroundStyle(isSelected ? softBadgeTextColor : .primary)
                Text(enabled ? subtitle : "已达上限").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, minHeight: 74).padding(.horizontal, 8).background(
                isSelected ? appTintColor.opacity(0.14) : Color(uiColor: .secondarySystemGroupedBackground), in: shape
            ).overlay {
                shape.strokeBorder(
                    isSelected ? appTintColor : Color(uiColor: .separator).opacity(0.24),
                    lineWidth: isSelected ? 1.5 : 0.7)
            }.contentShape(shape)
        }.buttonStyle(.plain).disabled(!enabled || isSubmitting).opacity(enabled ? 1 : 0.45)
            .accessibilityLabel("投 \(count) 枚硬币，\(enabled ? subtitle : "已达上限")")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    private func normalizeSelection() {
        guard remainingCoinCount > 0 else { return }
        if !availableCoinCounts.contains(selectedCoinCount) {
            selectedCoinCount = remainingCoinCount
        }
    }
    private func submit() {
        guard !isSubmitting, availableCoinCounts.contains(selectedCoinCount) else { return }
        let coinCount = selectedCoinCount
        isSubmitting = true
        Task { @MainActor in
            let succeeded = await viewModel.addCoin(count: coinCount, like: shouldLike)
            isSubmitting = false
            if succeeded {
                Haptics.success()
                closeSheet()
            }
        }
    }
}

@MainActor final class VideoDetailMoreControlsSheetPresentation: Identifiable {
    let id = UUID()
    let playerViewModel: PlayerStateViewModel
    private let onDismiss: () -> Void
    private var hasFinished = false
    init(playerViewModel: PlayerStateViewModel, onDismiss: @escaping () -> Void) {
        self.playerViewModel = playerViewModel
        self.onDismiss = onDismiss
    }
    func finish() {
        guard !hasFinished else { return }
        hasFinished = true
        onDismiss()
    }
}

struct VideoDetailCommentThreadSheetPresentation: Identifiable {
    let id = UUID()
    let rootComment: Comment
    let secondaryID: Int?
    var targetReply: Comment? = nil
    var opensDialogDirectly: Bool = true
}

@MainActor enum VideoDetailSheetRoute: Identifiable {
    case commentThread(VideoDetailCommentThreadSheetPresentation)
    case moreControls(VideoDetailMoreControlsSheetPresentation)
    var id: UUID {
        switch self {
        case .commentThread(let p): p.id
        case .moreControls(let p): p.id
        }
    }
}

private struct VideoDetailSheetHostModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    let viewModel: VideoDetailViewModel
    let libraryStore: LibraryStore
    @ObservedObject var splitColumnOverlay: VideoDetailSplitColumnOverlayController
    @State private var isShowingSubtitleSelection = false
    @State private var isShowingQualitySelection = false
    @State private var isShowingCastSelection = false
    @State private var repostComposerTarget: BiliRepostTarget?
    var route: Binding<VideoDetailSheetRoute?>
    var isShowingFavoriteFolders, isShowingCoinPicker, isShowingDanmakuSettings,
        isShowingNetworkDiagnostics: Binding<Bool>
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let submitReplyWithMetadata:
        (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )?
    func body(content: Content) -> some View {
        let sheetContext = splitColumnOverlay.videoSheetContext
        let maxHeight = sheetContext.belowVideoDetentHeight
        let usesInspector = sheetContext.wideMode == .inspector

        let base = content
            .environment(\.appVideoSheetContext, sheetContext)
            .environment(\.videoDetailBelowPlayerSheetMaxHeight, maxHeight)

        applySplitInspectorIfNeeded(base, usesInspector: usesInspector, sheetContext: sheetContext, maxHeight: maxHeight)
            .appFullWidthVideoSheet(
                item: commentThreadRouteBinding,
                context: sheetContext,
                kind: .mediumOrLarge,
                anchorsToSplitCommentsColumn: true,
                splitCommentsAnchorView: splitColumnOverlay.splitCommentsAnchorView
            ) { presentation in
                commentThreadSheetContent(presentation, maxHeight: maxHeight)
            }
            .appFullWidthVideoSheet(
                item: $splitColumnOverlay.commentDialogSheet,
                context: sheetContext,
                kind: .mediumOrLarge,
                anchorsToSplitCommentsColumn: true,
                splitCommentsAnchorView: splitColumnOverlay.splitCommentsAnchorView
            ) { dialog in
                CommentDialogSheet(
                    rootComment: dialog.rootComment,
                    focusReply: dialog.focusReply,
                    store: dialog.store,
                    loadDialog: dialog.loadDialog,
                    reloadDialog: dialog.reloadDialog,
                    loadMoreDialog: dialog.loadMoreDialog,
                    composerExtras: dialog.composerExtras ?? viewModel.makeRichCommentComposerExtras(),
                    submitReply: dialog.submitReply,
                    submitReplyWithMetadata: dialog.submitReplyWithMetadata
                )
                .environmentObject(dependencies)
                .environmentObject(libraryStore).environment(libraryStore)
                .environmentObject(dependencies.sessionStore)
                .environment(\.openVideoOwnerRouteAction, openVideoOwnerRoute)
                .environment(
                    \.videoDetailStandardHorizontalInset,
                    sheetContext.adaptiveMode == .twoColumnSplit
                        ? VideoDetailSplitCommentsChromePolicy.resolvedHorizontalPadding(
                            for: libraryStore.standardPageHorizontalInset)
                        : libraryStore.standardPageHorizontalInset
                )
                .environment(\.commentContentOwnerMID, viewModel.detail.owner?.mid)
                .commentLikeTarget(
                    oid: viewModel.commentTarget?.oid,
                    type: viewModel.commentTarget?.type,
                    referer: viewModel.detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "https://www.bilibili.com"
                        : "https://www.bilibili.com/video/\(viewModel.detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines))"
                )
                .environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext)
                .environment(\.commentModerationContext, viewModel.makeCommentModerationContext())
                .environment(\.commentActionCoordinator, viewModel.commentActionCoordinator)
            }
            .appFullWidthVideoSheet(
                item: $splitColumnOverlay.selectionSheet,
                context: sheetContext,
                kind: .mediumOrLarge,
                anchorsToSplitPlayerColumn: true,
                splitSelectionItemCount: { $0.items.count }
            ) { selection in
                VideoDetailCompactSelectionSheet(
                    sectionTitle: selection.sectionTitle,
                    items: selection.items,
                    sections: selection.sections,
                    selectItem: selection.selectItem
                )
            }
            .appFullWidthVideoSheet(
                item: moreControlsRouteBinding,
                context: sheetContext,
                kind: .mediumOrLarge,
                anchorsToSplitPlayerColumn: true
            ) { presentation in
                moreControlsSheetContent(presentation, maxHeight: maxHeight)
            }
            .appFullWidthVideoSheet(
                isPresented: isShowingFavoriteFolders,
                context: sheetContext,
                kind: .mediumOrLarge,
                anchorsToSplitPlayerColumn: true
            ) {
                favoriteFoldersSheetContent(maxHeight: maxHeight)
            }
            .appFullWidthVideoSheet(
                isPresented: isShowingCoinPicker,
                context: sheetContext,
                kind: .shortContent,
                anchorsToSplitPlayerColumn: true
            ) {
                VideoDetailCoinSheetHost(viewModel: viewModel).softTopScrollEdgeContainer()
            }
            .appFullWidthVideoSheet(
                isPresented: isShowingDanmakuSettings,
                context: sheetContext,
                kind: .mediumOrLarge,
                anchorsToSplitPlayerColumn: true
            ) {
                danmakuSettingsSheetContent(maxHeight: maxHeight)
            }
            .appFullWidthVideoSheet(
                isPresented: isShowingNetworkDiagnostics,
                context: sheetContext,
                kind: .mediumOrLarge,
                anchorsToSplitPlayerColumn: true
            ) {
                PlaybackNetworkDiagnosticsSheet(
                    diagnosticsStore: viewModel.networkDiagnosticsRenderStore,
                    relatedStore: viewModel.relatedRenderStore,
                    libraryStore: libraryStore
                ).softTopScrollEdgeContainer()
            }
            .onReceive(viewModel.$repostComposerTarget.removeDuplicates()) { target in
                if repostComposerTarget != target {
                    repostComposerTarget = target
                }
            }
            .background {
                DynamicRepostComposerPresenter(target: $repostComposerTarget) { result in
                    viewModel.recordVideoRepostSucceeded(result: result)
                }
                .allowsHitTesting(false)
            }
            .onChange(of: repostComposerTarget) { _, newValue in
                if newValue == nil, viewModel.repostComposerTarget != nil {
                    viewModel.repostComposerTarget = nil
                }
            }
            .onReceive(viewModel.$isShowingSubtitleSelection.removeDuplicates()) { isShowing in
                if isShowing { splitColumnOverlay.flushPendingVideoSheetContextIfNeeded() }
                if isShowingSubtitleSelection != isShowing {
                    isShowingSubtitleSelection = isShowing
                }
            }
            .appFullWidthVideoSheet(
                isPresented: $isShowingSubtitleSelection,
                context: sheetContext,
                kind: .shortContent,
                anchorsToSplitPlayerColumn: true
            ) {
                subtitleSheet(close: {
                    isShowingSubtitleSelection = false
                    viewModel.isShowingSubtitleSelection = false
                }).environment(\.videoDetailBelowPlayerSheetMaxHeight, maxHeight)
            }
            .onChange(of: $isShowingSubtitleSelection.wrappedValue) { _, newValue in
                if !newValue { viewModel.isShowingSubtitleSelection = false }
            }
            .onReceive(viewModel.$isShowingQualitySelection.removeDuplicates()) { isShowing in
                if isShowing { splitColumnOverlay.flushPendingVideoSheetContextIfNeeded() }
                if isShowingQualitySelection != isShowing {
                    isShowingQualitySelection = isShowing
                }
            }
            .appFullWidthVideoSheet(
                isPresented: $isShowingQualitySelection,
                context: sheetContext,
                kind: .shortContent,
                anchorsToSplitPlayerColumn: true
            ) {
                qualitySheet(close: {
                    isShowingQualitySelection = false
                    viewModel.isShowingQualitySelection = false
                }).environment(\.videoDetailBelowPlayerSheetMaxHeight, maxHeight)
            }
            .onChange(of: $isShowingQualitySelection.wrappedValue) { _, newValue in
                if !newValue { viewModel.isShowingQualitySelection = false }
            }
            .onReceive(viewModel.$isShowingCastSelection.removeDuplicates()) { isShowing in
                if isShowing { splitColumnOverlay.flushPendingVideoSheetContextIfNeeded() }
                if isShowingCastSelection != isShowing {
                    isShowingCastSelection = isShowing
                }
            }
            .appPlayerCastVideoSheet(
                isPresented: $isShowingCastSelection,
                context: sheetContext
            ) {
                if let player = viewModel.stablePlayerViewModel {
                    PlayerCastSheet(
                        request: .videoDetail(detailViewModel: viewModel, viewModel: player),
                        onClose: {
                            isShowingCastSelection = false
                            viewModel.isShowingCastSelection = false
                        }
                    )
                }
            }
            .onChange(of: $isShowingCastSelection.wrappedValue) { _, newValue in
                if !newValue { viewModel.isShowingCastSelection = false }
            }
    }

    private func applySplitInspectorIfNeeded<Base: View>(
        _ base: Base,
        usesInspector: Bool,
        sheetContext: AppVideoSheetContext,
        maxHeight: CGFloat?
    ) -> some View {
        let isPresented = usesInspector && inspectorPresentedBinding.wrappedValue
        let panelWidth = min(max(sheetContext.inspectorWidth, 340), 440)
        return base.overlay {
            if isPresented {
                ZStack(alignment: .trailing) {
                    Color.black.opacity(0.28)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            dismissAllInspectorSheets()
                        }
                        .accessibilityLabel("关闭面板")
                        .accessibilityAddTraits(.isButton)
                    inspectorActiveContent(maxHeight: maxHeight)
                        .environment(\.usesSplitCommentsTopBarChrome, true)
                        .frame(width: panelWidth)
                        .frame(maxHeight: .infinity)
                        .background(Color(.systemGroupedBackground))
                        .clipShape(
                            UnevenRoundedRectangle(
                                topLeadingRadius: 20,
                                bottomLeadingRadius: 20,
                                bottomTrailingRadius: 0,
                                topTrailingRadius: 0,
                                style: .continuous
                            )
                        )
                        .shadow(color: .black.opacity(0.24), radius: 16, x: -4, y: 0)
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                        .accessibilityAddTraits(.isModal)
                        .accessibilityAction(.escape) { dismissAllInspectorSheets() }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.26, extraBounce: 0), value: isPresented)
            }
        }
    }

    private var inspectorPresentedBinding: Binding<Bool> {
        Binding(
            get: {
                splitColumnOverlay.utilitySheet != nil
            },
            set: { isPresented in
                guard !isPresented else { return }
                dismissAllInspectorSheets()
            }
        )
    }

    private func dismissAllInspectorSheets() {
        if let utility = splitColumnOverlay.utilitySheet {
            splitColumnOverlay.utilitySheet = nil
            utility.onDismiss()
        }
    }

    @ViewBuilder
    private func inspectorActiveContent(maxHeight _: CGFloat?) -> some View {
        if let utility = splitColumnOverlay.utilitySheet {
            utility.content.environment(\.videoDetailSplitSheetDismiss, .init {
                let current = splitColumnOverlay.utilitySheet
                splitColumnOverlay.utilitySheet = nil
                current?.onDismiss()
            })
        }
    }

    private func commentThreadSheetContent(
        _ presentation: VideoDetailCommentThreadSheetPresentation, maxHeight: CGFloat?
    ) -> some View {
        let bvid = viewModel.detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        let referer = bvid.isEmpty ? "https://www.bilibili.com" : "https://www.bilibili.com/video/\(bvid)"
        let sheetHorizontalInset =
            splitColumnOverlay.videoSheetContext.adaptiveMode == .twoColumnSplit
            ? VideoDetailSplitCommentsChromePolicy.resolvedHorizontalPadding(
                for: libraryStore.standardPageHorizontalInset)
            : libraryStore.standardPageHorizontalInset
        return viewModel.makeCommentRepliesSheet(
            presentation: presentation, submitReply: submitReply,
            submitReplyWithMetadata: submitReplyWithMetadata
        ).environmentObject(dependencies).environmentObject(libraryStore).environment(libraryStore).environmentObject(dependencies.sessionStore)
            .environment(\.openVideoOwnerRouteAction, openVideoOwnerRoute)
            .environment(\.videoDetailStandardHorizontalInset, sheetHorizontalInset)
            .environment(\.videoDetailBelowPlayerSheetMaxHeight, maxHeight).environment(
                \.commentContentOwnerMID, viewModel.detail.owner?.mid
            ).commentLikeTarget(
                oid: viewModel.commentTarget?.oid, type: viewModel.commentTarget?.type, referer: referer
            ).environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext).environment(
                \.commentModerationContext, viewModel.makeCommentModerationContext()
            ).environment(\.commentActionCoordinator, viewModel.commentActionCoordinator)
    }

    private func moreControlsSheetContent(
        _ presentation: VideoDetailMoreControlsSheetPresentation, maxHeight: CGFloat?
    ) -> some View {
        SurfaceOnlyMoreControlsSheet(
            detailViewModel: viewModel, viewModel: presentation.playerViewModel,
            qualityStore: viewModel.playbackRenderStore.qualityControlStore,
            selectPlayVariant: { viewModel.selectPlayVariant($0) },
            onToggleDanmaku: { viewModel.toggleDanmaku() }, close: {
                presentation.finish()
                route.wrappedValue = nil
            }
        ).environment(\.videoDetailBelowPlayerSheetMaxHeight, maxHeight)
    }

    private func favoriteFoldersSheetContent(maxHeight: CGFloat?) -> some View {
        FavoriteFolderSelectionSheet(
            store: viewModel.favoriteFolderRenderStore,
            loadFavoriteFolders: { [weak viewModel] in
                await viewModel?.loadFavoriteFoldersForCurrentVideo(forceRefresh: $0)
            },
            saveFavoriteFolders: { [weak viewModel] in await viewModel?.setFavoriteFolders(selectedIDs: $0) ?? false }
        ).environment(\.videoDetailBelowPlayerSheetMaxHeight, maxHeight)
    }

    private func danmakuSettingsSheetContent(maxHeight: CGFloat?) -> some View {
        DanmakuSettingsSheet(
            store: viewModel.danmakuSettingsRenderStore,
            toggleDanmaku: { [weak viewModel] in viewModel?.toggleDanmaku() },
            updateDanmakuSettings: { [weak viewModel] in viewModel?.updateDanmakuSettings($0) }
        ).videoDetailBelowPlayerSheetDetents(fallback: [.medium]).environment(
            \.videoDetailBelowPlayerSheetMaxHeight, maxHeight)
    }
    private func subtitleSheet(close: @escaping () -> Void) -> some View {
        VideoDetailSubtitleSelectionSheet(
            store: viewModel.subtitleRenderStore,
            onSelect: { lan in Task { await viewModel.selectSubtitleTrack(lan: lan) } }, close: close,
            onRetry: {
                Task {
                    if viewModel.subtitleRenderStore.tracks.isEmpty {
                        await viewModel.loadSubtitleTracksForCurrentVideo()
                    } else if let selectedLan = viewModel.subtitleRenderStore.selectedLan {
                        await viewModel.selectSubtitleTrack(lan: selectedLan)
                    } else {
                        await viewModel.loadSubtitleTracksForCurrentVideo()
                    }
                }
            }
        ).commentSheetPresentation()
    }
    private func qualitySheet(close: @escaping () -> Void) -> some View {
        VideoDetailQuickQualitySelectionSheet(
            store: viewModel.playbackRenderStore.qualityControlStore,
            selectPlayVariant: { viewModel.selectPlayVariant($0) }, close: close)
    }
    private var commentThreadRouteBinding: Binding<VideoDetailCommentThreadSheetPresentation?> {
        Binding(
            get: {
                guard case .commentThread(let presentation) = route.wrappedValue else { return nil }
                return presentation
            },
            set: { nextPresentation in
                if nextPresentation != nil { splitColumnOverlay.flushPendingVideoSheetContextIfNeeded() }
                guard case .commentThread(let current) = route.wrappedValue else {
                    if let nextPresentation { route.wrappedValue = .commentThread(nextPresentation) }
                    return
                }
                if let nextPresentation {
                    guard current.id != nextPresentation.id else { return }
                    route.wrappedValue = .commentThread(nextPresentation)
                } else {
                    viewModel.clearDeepLinkCommentThreadAnchor()
                    route.wrappedValue = nil
                }
            })
    }
    private var moreControlsRouteBinding: Binding<VideoDetailMoreControlsSheetPresentation?> {
        Binding(
            get: {
                guard case .moreControls(let presentation) = route.wrappedValue else { return nil }
                return presentation
            },
            set: { nextPresentation in
                if nextPresentation != nil { splitColumnOverlay.flushPendingVideoSheetContextIfNeeded() }
                guard case .moreControls(let current) = route.wrappedValue else {
                    if let nextPresentation { route.wrappedValue = .moreControls(nextPresentation) }
                    return
                }
                if let nextPresentation {
                    guard current.id != nextPresentation.id else { return }
                    current.finish()
                    route.wrappedValue = .moreControls(nextPresentation)
                } else {
                    current.finish()
                    route.wrappedValue = nil
                }
            })
    }
}

struct VideoDetailViewPresentationState {
    var selectedContentTab: VideoDetailContentTab = .detail
    var sheetRoute: VideoDetailSheetRoute?
    var isShowingDanmakuSettings = false
    var isShowingFavoriteFolders = false
    var isShowingCoinPicker = false
    var isShowingNetworkDiagnostics = false
    var isClosingDetail = false
    static func resolveInitialContentTab(
        explicitTab: VideoDetailContentTab? = nil, initialCommentAnchor: VideoCommentAnchor? = nil,
        defaultTab: VideoDetailContentTab
    ) -> VideoDetailContentTab { initialCommentAnchor != nil ? .comments : (explicitTab ?? defaultTab) }
}

private struct PortraitCommentsModifier: ViewModifier {
    @ObservedObject var presentation: PortraitCommentPresentation
    let viewModel: VideoDetailViewModel

    func body(content: Content) -> some View {
        content.appFullWidthCommentSheet(item: $presentation.subject) { subject in
            DynamicCommentsSheet(subject: subject, api: viewModel.api, video: viewModel)
                .environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext)
        }
    }
}

private struct VideoDetailViewContentResolver: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let seedVideo: VideoItem
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    let viewModel: VideoDetailViewModel
    let isPortraitFeedActive: Bool
    let baseContentColorScheme: ColorScheme
    @Binding var selectedContentTab: VideoDetailContentTab
    @Binding var sheetRoute: VideoDetailSheetRoute?
    @Binding var pendingCommentAnchor: VideoCommentAnchor?
    @Binding var hidesSystemChrome: Bool
    @Binding var hidesBottomToolbarForInlineOverlay: Bool
    @Binding var usesAdaptiveStatusBarStyle: Bool
    @Binding var isPausedCollapsedToolbarVisible: Bool
    @Binding var isPortraitFeedDarkChromeActive: Bool
    @Binding var isSplitToolbarBackAllowed: Bool
    @Binding var isShowingDanmakuSettings: Bool
    @Binding var isShowingFavoriteFolders: Bool
    @Binding var isShowingCoinPicker: Bool
    @Binding var isShowingNetworkDiagnostics: Bool
    let collapsedHeaderBridge: VideoDetailCollapsedHeaderBridge
    let commentComposerRequestID: Int
    let danmakuComposerRequestID: Int
    let onNavigateBack: () -> Void
    @State private var commentComposerTarget: DynamicCommentComposerTarget?
    @State private var danmakuComposerTarget: VideoDetailDanmakuComposerTarget?
    @State private var danmakuBlockedAlertMessage: String?
    @State private var danmakuToastMessage: String?
    @State private var danmakuToastTask: Task<Void, Never>?
    @StateObject private var commentComposerDrafts = RichCommentDraftStore()
    @StateObject private var splitColumnOverlay = VideoDetailSplitColumnOverlayController()
    var body: some View {
        VideoDetailShellRepresentable(
            seedVideo: seedVideo, viewModel: viewModel, runtimeSettings: runtimeSettings,
            explicitPageColorScheme: baseContentColorScheme,
            selectedContentTab: $selectedContentTab, sheetRoute: flushingSheetContextBinding($sheetRoute),
            hidesSystemChrome: $hidesSystemChrome,
            hidesBottomToolbarForInlineOverlay: $hidesBottomToolbarForInlineOverlay,
            usesAdaptiveStatusBarStyle: $usesAdaptiveStatusBarStyle,
            isPausedCollapsedToolbarVisible: $isPausedCollapsedToolbarVisible,
            isPortraitFeedDarkChromeActive: $isPortraitFeedDarkChromeActive,
            isSplitToolbarBackAllowed: $isSplitToolbarBackAllowed,
            isShowingDanmakuSettings: flushingSheetContextBinding($isShowingDanmakuSettings),
            isShowingFavoriteFolders: flushingSheetContextBinding($isShowingFavoriteFolders),
            isShowingCoinPicker: flushingSheetContextBinding($isShowingCoinPicker),
            isShowingNetworkDiagnostics: flushingSheetContextBinding($isShowingNetworkDiagnostics),
            collapsedHeaderBridge: collapsedHeaderBridge, splitColumnOverlay: splitColumnOverlay,
            submitReply: {
                try await viewModel.submitCommentDraft(target: $0, message: $1, pictures: $2, metadata: .empty)
            }, onOpenCommentComposer: openCommentComposer(for:), onOpenDanmakuComposer: openDanmakuComposer,
            onNavigateBack: onNavigateBack
        ).ignoresSafeArea().onChange(of: commentComposerRequestID) { _, _ in openCommentComposer(for: nil) }.onChange(
            of: danmakuComposerRequestID
        ) { _, _ in openDanmakuComposer() }.onReceive(
            viewModel.$transientFeedbackToast.removeDuplicates()
        ) { toast in if let toast { showDanmakuToast(toast.message) } }.modifier(
            PortraitCommentsModifier(presentation: viewModel.portraitComments, viewModel: viewModel)
        ).overlay(alignment: .top) {
            if let danmakuToastMessage {
                Text(danmakuToastMessage)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .biliGlassEffect(interactive: false, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 20)
                    .padding(.top, max(UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets.top ?? 0, 8) + 8)
                    .transition(
                        reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
                    )
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("video.detail.danmaku.toast")
            }
        }.animation(reduceMotion ? nil : .snappy(duration: 0.22), value: danmakuToastMessage).alert(
            "无法发送弹幕",
            isPresented: Binding(
                get: { danmakuBlockedAlertMessage != nil }, set: { if !$0 { danmakuBlockedAlertMessage = nil } })
        ) {
            Button("好", role: .cancel) { danmakuBlockedAlertMessage = nil }
        } message: {
            Text(danmakuBlockedAlertMessage ?? "")
        }.modifier(
            VideoDetailSheetHostModifier(
                viewModel: viewModel, libraryStore: dependencies.libraryStore, splitColumnOverlay: splitColumnOverlay,
                route: $sheetRoute, isShowingFavoriteFolders: $isShowingFavoriteFolders,
                isShowingCoinPicker: $isShowingCoinPicker, isShowingDanmakuSettings: $isShowingDanmakuSettings,
                isShowingNetworkDiagnostics: $isShowingNetworkDiagnostics,
                submitReply: {
                    try await viewModel.submitCommentDraft(target: $0, message: $1, pictures: $2, metadata: .empty)
                },
                submitReplyWithMetadata: {
                    try await viewModel.submitCommentDraft(target: $0, message: $1, pictures: $2, metadata: $3)
                })
        ).commentActionModals(
            coordinator: viewModel.commentActionCoordinator, libraryStore: dependencies.libraryStore,
            forcedColorScheme: isPortraitFeedActive ? .dark : nil,
            onToast: showDanmakuToast
        ).background {
            ZStack {
                VideoDetailComposerPresentersBackground(
                    viewModel: viewModel, libraryStore: dependencies.libraryStore,
                    sessionStore: dependencies.sessionStore, dependencies: dependencies,
                    commentComposerTarget: $commentComposerTarget, danmakuComposerTarget: $danmakuComposerTarget,
                    commentComposerDrafts: commentComposerDrafts,
                    onDanmakuComposerDismiss: handleDanmakuComposerDismiss)
                VideoDetailFavoriteFoldersReloadObserver(
                    viewModel: viewModel, libraryStore: dependencies.libraryStore,
                    sessionStore: dependencies.sessionStore,
                    isDeferredForPortraitFeed: isPortraitFeedActive && !isShowingFavoriteFolders)
                if let anchor = pendingCommentAnchor {
                    VideoDetailPendingCommentAnchorObserver(
                        viewModel: viewModel, anchor: anchor,
                        onResolve: { await presentPendingCommentIfPossible() })
                }
            }.environment(\.videoDetailSplitColumnOverlay, splitColumnOverlay).allowsHitTesting(false)
        }.environment(
            \.appContentColorScheme,
            isPortraitFeedActive ? .dark : baseContentColorScheme
        ).onDisappear {
            danmakuToastTask?.cancel()
            danmakuToastTask = nil
        }
    }
    private func flushingSheetContextBinding(_ binding: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { binding.wrappedValue },
            set: { newValue in
                if newValue { splitColumnOverlay.flushPendingVideoSheetContextIfNeeded() }
                binding.wrappedValue = newValue
            }
        )
    }
    private func flushingSheetContextBinding<T>(_ binding: Binding<T?>) -> Binding<T?> {
        Binding(
            get: { binding.wrappedValue },
            set: { newValue in
                if newValue != nil { splitColumnOverlay.flushPendingVideoSheetContextIfNeeded() }
                binding.wrappedValue = newValue
            }
        )
    }
    private func openDanmakuComposer() {
        splitColumnOverlay.flushPendingVideoSheetContextIfNeeded()
        guard danmakuComposerTarget == nil, !viewModel.isVideoListenModeEnabled, let cid = viewModel.selectedCID,
            cid > 0, !viewModel.detail.bvid.isEmpty
        else { return }
        if viewModel.isDanmakuClosedByOwner {
            danmakuBlockedAlertMessage = "UP 主已关闭弹幕"
            return
        }
        let player = viewModel.stablePlayerViewModel
        let wasPlaying = player?.isPlaying == true
        let progressMS = max(0, Int(((player?.currentTime ?? 0) * 1_000).rounded()))
        if wasPlaying { player?.pause() }
        danmakuComposerTarget = VideoDetailDanmakuComposerTarget(
            cid: cid, bvid: viewModel.detail.bvid, progressMilliseconds: progressMS, wasPlayingBeforeOpen: wasPlaying)
    }
    private func handleDanmakuComposerDismiss(_ dismissedTarget: VideoDetailDanmakuComposerTarget, didSend: Bool) {
        if dismissedTarget.wasPlayingBeforeOpen { viewModel.stablePlayerViewModel?.play() }
        if didSend {
            let windowSize = UIApplication.shared.playbackDetailForegroundKeyWindow?.bounds.size
            let isLandscape = windowSize.map { $0.width > $0.height } ?? false
            let message = (!isLandscape && dependencies.libraryStore.danmakuSettings.hidesInPortrait)
                ? "弹幕已发送（竖屏已开启隐藏弹幕）" : "弹幕已发送"
            showDanmakuToast(message)
        }
    }
    private func showDanmakuToast(_ message: String) {
        danmakuToastTask?.cancel()
        danmakuToastMessage = message
        AccessibilityNotification.Announcement(message).post()
        danmakuToastTask = Task { @MainActor in
            let assistive = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
            let durationMs = assistive ? 5_000 : (message.count > 18 ? 4_000 : 2_200)
            try? await Task.sleep(for: .milliseconds(durationMs))
            guard !Task.isCancelled else { return }
            danmakuToastMessage = nil
            danmakuToastTask = nil
        }
    }
    private func openCommentComposer(for comment: Comment?) {
        splitColumnOverlay.flushPendingVideoSheetContextIfNeeded()
        guard viewModel.commentTarget != nil else { return }
        if let control = viewModel.commentListState.subjectControl, control.inputDisable {
            showDanmakuToast(control.rootText ?? "当前评论区暂不支持发表评论")
            return
        }
        commentComposerTarget = comment.map { .reply(root: $0, parent: $0) } ?? .dynamic
    }
    private func presentPendingCommentIfPossible() async {
        guard let anchor = pendingCommentAnchor, viewModel.commentTarget != nil else { return }
        let loadedThread = await viewModel.loadCommentRoot(for: anchor)
        guard !Task.isCancelled, pendingCommentAnchor == anchor else { return }
        pendingCommentAnchor = nil
        selectedContentTab = .comments
        guard let loadedThread else { return }
        splitColumnOverlay.flushPendingVideoSheetContextIfNeeded()
        sheetRoute = .commentThread(
            VideoDetailCommentThreadSheetPresentation(
                rootComment: loadedThread.rootComment, secondaryID: loadedThread.focusedReplyID))
    }
}

private struct VideoDetailComposerPresentersBackground: View {
    let viewModel: VideoDetailViewModel
    let libraryStore: LibraryStore
    @ObservedObject var sessionStore: SessionStore
    let dependencies: AppDependencies
    @Binding var commentComposerTarget: DynamicCommentComposerTarget?
    @Binding var danmakuComposerTarget: VideoDetailDanmakuComposerTarget?
    let commentComposerDrafts: RichCommentDraftStore
    let onDanmakuComposerDismiss: (VideoDetailDanmakuComposerTarget, Bool) -> Void
    var body: some View {
        ZStack {
            RichCommentComposerPresenter(
                target: $commentComposerTarget, draft: { commentComposerDrafts.binding(for: $0) },
                api: dependencies.api, horizontalPadding: libraryStore.standardPageHorizontalInset,
                contentTarget: CommentLikeTarget(
                    oid: viewModel.commentTarget?.oid, type: viewModel.commentTarget?.type, referer: ""),
                extras: viewModel.makeRichCommentComposerExtras(),
                submit: {
                    try await viewModel.submitCommentDraft(target: $0, message: $1, pictures: $2, metadata: .empty)
                },
                submitWithMetadata: {
                    try await viewModel.submitCommentDraft(target: $0, message: $1, pictures: $2, metadata: $3)
                })
            VideoDetailDanmakuComposerPresenter(
                target: $danmakuComposerTarget,
                style: Binding(
                    get: { libraryStore.danmakuSendStyle }, set: { libraryStore.setDanmakuSendStyle($0) }),
                initialDraft: viewModel.danmakuDraft(for: danmakuComposerTarget?.cid ?? viewModel.selectedCID),
                isVIPAccount: sessionStore.isInteractionAccountVIP, isLoggedIn: sessionStore.isLoggedIn,
                horizontalPadding: libraryStore.standardPageHorizontalInset,
                onDraftChange: {
                    viewModel.updateDanmakuDraft($0, for: danmakuComposerTarget?.cid ?? viewModel.selectedCID)
                },
                onSubmit: { message, style in
                    let progress =
                        danmakuComposerTarget?.progressMilliseconds
                        ?? max(0, Int(((viewModel.stablePlayerViewModel?.currentTime ?? 0) * 1_000).rounded()))
                    _ = try await viewModel.sendVideoDanmaku(
                        message: message, progressMilliseconds: progress, style: style)
                }, onDismiss: onDanmakuComposerDismiss)
        }
    }
}

private struct VideoDetailFavoriteFoldersReloadObserver: View {
    let viewModel: VideoDetailViewModel
    let libraryStore: LibraryStore
    @ObservedObject var sessionStore: SessionStore
    let isDeferredForPortraitFeed: Bool
    @State private var currentAID: Int
    init(
        viewModel: VideoDetailViewModel, libraryStore: LibraryStore, sessionStore: SessionStore,
        isDeferredForPortraitFeed: Bool
    ) {
        self.viewModel = viewModel
        self.libraryStore = libraryStore
        self.sessionStore = sessionStore
        self.isDeferredForPortraitFeed = isDeferredForPortraitFeed
        _currentAID = State(initialValue: viewModel.detail.aid ?? 0)
    }
    var body: some View {
        Color.clear
            .onReceive(viewModel.$detail.map(\.aid).removeDuplicates()) { aid in
                currentAID = aid ?? 0
            }
            .task(
                id:
                    "\(isDeferredForPortraitFeed ? 0 : currentAID)-\(libraryStore.accountFavoriteChangeRevision)-\(sessionStore.interactionAccountCredentialVersion)-\(sessionStore.accountConfigurationVersion)"
            ) {
                guard !isDeferredForPortraitFeed else { return }
                await viewModel.loadFavoriteFoldersForCurrentVideo(forceRefresh: true)
            }
    }
}

private struct VideoDetailPendingCommentAnchorObserver: View {
    @ObservedObject var viewModel: VideoDetailViewModel
    let anchor: VideoCommentAnchor
    let onResolve: () async -> Void
    private var taskID: String {
        "\(anchor.rootID)|\(anchor.secondaryID.map(String.init) ?? "-")|\(viewModel.commentTarget?.contextKey ?? "pending-detail")"
    }
    var body: some View {
        Color.clear.task(id: taskID) { await onResolve() }
    }
}

struct PortraitFeedDarkNavigationChromePreferenceKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

struct VideoDetailView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigationHistoryContext) private var navigationHistory
    @Environment(\.videoDetailUsesTransparentNavigationBar) private var usesTransparentNavigationBar
    let seedVideo: VideoItem
    private let playbackOptions: VideoDetailPlaybackOptions
    private let explicitInitialContentTab: VideoDetailContentTab?
    private let onRequestClose: (() -> Void)?
    private let onPopOne: (() -> Void)?
    /// Opens the page in the portrait player with swipe paging (Issue #78).
    private let portraitFeed: PortraitFeedSession?
    private let returnsToPortraitSwipeFeedOnPop: Bool
    private let initialPortraitDetailResumeTime: TimeInterval?
    @StateObject private var holder: VideoDetailViewModelHolder
    @StateObject private var runtimeSettings = VideoDetailRuntimeSettingsStore()
    @State private var presentationState: VideoDetailViewPresentationState
    @State private var hasAppliedInitialDefaultTab = false
    @State private var pendingCommentAnchor: VideoCommentAnchor?
    @State private var hidesSystemChrome = false
    @State private var isPortraitFeedTopToolbarActive = false
    @State private var isPortraitFeedDarkChromeActive = false
    @State private var isPortraitSwipeFeedBottomBarVisible = false
    @State private var hidesBottomToolbarForInlineOverlay = false
    @State private var usesAdaptiveStatusBarStyle = false
    @State private var isPausedCollapsedToolbarVisible = false
    @State private var isSplitToolbarBackVisible = false
    @State private var commentComposerRequestID = 0
    @State private var danmakuComposerRequestID = 0
    @State private var collapsedHeaderBridge = VideoDetailCollapsedHeaderBridge()
    init(
        seedVideo: VideoItem, playbackOptions: VideoDetailPlaybackOptions = VideoDetailPlaybackOptions(),
        initialCommentAnchor: VideoCommentAnchor? = nil, initialContentTab: VideoDetailContentTab? = nil,
        onRequestClose: (() -> Void)? = nil, onPopOne: (() -> Void)? = nil,
        portraitFeed: PortraitFeedSession? = nil,
        returnsToPortraitSwipeFeedOnPop: Bool = false,
        initialPortraitDetailResumeTime: TimeInterval? = nil
    ) {
        self.seedVideo = seedVideo
        self.portraitFeed = portraitFeed
        self.returnsToPortraitSwipeFeedOnPop = returnsToPortraitSwipeFeedOnPop
        self.initialPortraitDetailResumeTime = initialPortraitDetailResumeTime
        _hidesSystemChrome = State(initialValue: portraitFeed != nil)
        _isPortraitFeedTopToolbarActive = State(initialValue: portraitFeed != nil)
        _isPortraitFeedDarkChromeActive = State(initialValue: portraitFeed != nil)
        _isPortraitSwipeFeedBottomBarVisible = State(initialValue: portraitFeed != nil)
        self.playbackOptions = playbackOptions
        self.explicitInitialContentTab = initialContentTab
        self.onRequestClose = onRequestClose
        self.onPopOne = onPopOne
        let canClaimPreheated =
            playbackOptions == VideoDetailPlaybackOptions()
            && initialCommentAnchor == nil && !returnsToPortraitSwipeFeedOnPop
            && initialPortraitDetailResumeTime == nil
        _holder = StateObject(
            wrappedValue: VideoDetailViewModelHolder(
                preheatedViewModel: canClaimPreheated
                    ? VideoDetailLaunchPreheater.shared.claim(for: seedVideo) : nil))
        let resolvedInitialTab = VideoDetailViewPresentationState.resolveInitialContentTab(
            explicitTab: initialContentTab, initialCommentAnchor: initialCommentAnchor,
            defaultTab: LibraryStore.storedVideoDetailDefaultContentTab())
        _presentationState = State(
            initialValue: VideoDetailViewPresentationState(selectedContentTab: resolvedInitialTab))
        _pendingCommentAnchor = State(initialValue: initialCommentAnchor)
    }
    private var resolvedSeedVideo: VideoItem {
        dependencies.libraryStore.enrichedVideoWithLocalPGCIdentity(seedVideo)
    }
    var body: some View {
        let resolvedSeed = resolvedSeedVideo
        let portraitReturnAction: (() -> Void)? =
            PortraitFeedChromePolicy.showsPortraitSwipeFeedReturnButton(
                returnsToPortraitSwipeFeedOnPop: returnsToPortraitSwipeFeedOnPop)
            ? { popOneVideoLevel() } : nil
        let historyTitle: String =
            portraitFeed?.allowsVerticalPaging == true ? HomePageOption.portraitStream.title : resolvedSeed.title
        PlaybackDetailPageHost(
            hidesSystemChrome: $hidesSystemChrome,
            allowsDuoVerticalBarWhileChromeHidden: isPortraitSwipeFeedBottomBarVisible,
            forcesDarkToolbarAppearance: isPortraitFeedTopToolbarActive || isPortraitFeedDarkChromeActive,
            background: .black,
            navigationBarBackgroundVisibility: .hidden, hidesBackButton: true,
            statusBarStyle: (usesAdaptiveStatusBarStyle && !hidesSystemChrome) ? .default : .lightContent,
            performanceContext: .video(resolvedSeed),
            lifecycleActions: PlaybackDetailPageLifecycleActions(
                onAppear: {
                    configureInitial()
                    guard let viewModel = holder.viewModel else { return }
                    Task { await viewModel.resumePlaybackAfterCoveredNavigationIfNeeded() }
                },
                onDisappear: {
                    let mediaURLs = holder.viewModel?.performanceTestMediaURLs ?? []
                    holder.viewModel?.stopPlaybackForNavigation()
                    guard playbackOptions == .performanceTest else { return }
                    clearPerformanceTestCache(bvid: resolvedSeed.bvid, mediaURLs: mediaURLs)
                })
        ) {
            PlaybackDetailLoadedStatePage(holder.viewModel, performanceContext: .video(resolvedSeed)) { viewModel in
                VideoDetailViewContentResolver(
                    seedVideo: resolvedSeed, runtimeSettings: runtimeSettings, viewModel: viewModel,
                    isPortraitFeedActive: isPortraitFeedTopToolbarActive,
                    baseContentColorScheme: appContentColorScheme ?? inheritedColorScheme,
                    selectedContentTab: $presentationState.selectedContentTab,
                    sheetRoute: $presentationState.sheetRoute, pendingCommentAnchor: $pendingCommentAnchor,
                    hidesSystemChrome: $hidesSystemChrome,
                    hidesBottomToolbarForInlineOverlay: $hidesBottomToolbarForInlineOverlay,
                    usesAdaptiveStatusBarStyle: $usesAdaptiveStatusBarStyle,
                    isPausedCollapsedToolbarVisible: $isPausedCollapsedToolbarVisible,
                    isPortraitFeedDarkChromeActive: $isPortraitFeedDarkChromeActive,
                    isSplitToolbarBackAllowed: $isSplitToolbarBackVisible,
                    isShowingDanmakuSettings: $presentationState.isShowingDanmakuSettings,
                    isShowingFavoriteFolders: $presentationState.isShowingFavoriteFolders,
                    isShowingCoinPicker: $presentationState.isShowingCoinPicker,
                    isShowingNetworkDiagnostics: $presentationState.isShowingNetworkDiagnostics,
                    collapsedHeaderBridge: collapsedHeaderBridge, commentComposerRequestID: commentComposerRequestID,
                    danmakuComposerRequestID: danmakuComposerRequestID, onNavigateBack: popOneVideoLevel)
                    .modifier(
                        PortraitFeedTopToolbarModifier(
                            model: viewModel.portraitFeedTopToolbarModel,
                            interactionStore: viewModel.interactionRenderStore)
                    )
                    .onReceive(viewModel.portraitFeedTopToolbarModel.$isPortraitFeedActive.removeDuplicates()) { active in
                        if isPortraitFeedTopToolbarActive != active {
                            isPortraitFeedTopToolbarActive = active
                        }
                    }
                    .onReceive(
                        viewModel.portraitFeedTopToolbarModel.$isSwipeFeedMode
                            .combineLatest(viewModel.portraitFeedTopToolbarModel.$isVisible)
                            .map { $0 && $1 }
                            .removeDuplicates()
                    ) { visible in
                        if isPortraitSwipeFeedBottomBarVisible != visible {
                            isPortraitSwipeFeedBottomBarVisible = visible
                        }
                    }
            } initialContent: {
                if portraitFeed != nil {
                    PortraitFeedInitialContent(video: resolvedSeed).onAppear { configureInitial() }
                } else {
                    VideoDetailInitialContent(
                        seedVideo: resolvedSeed, selectedContentTab: $presentationState.selectedContentTab,
                        runtimeSettings: runtimeSettings.snapshot,
                        portraitVideoDefaultStandardAspectEnabled: runtimeSettings.isBound
                            ? runtimeSettings.portraitVideoDefaultStandardAspectEnabled
                            : dependencies.libraryStore.videoDetailPortraitDefaultStandardAspectEnabled
                    ).environment(
                        \.videoDetailStandardHorizontalInset, dependencies.libraryStore.standardPageHorizontalInset
                    ).environment(
                        \.videoCoverAspectRatio, dependencies.libraryStore.videoCoverAspectRatio
                    ).environment(
                        \.videoDetailActionButtonStyle, dependencies.libraryStore.videoDetailActionButtonStyle
                    )
                    .environment(
                        \.showsVideoDetailActionCounts,
                        VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
                            settingEnabled: runtimeSettings.showsActionCounts,
                            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
                    )
                    .ignoresSafeArea(.container, edges: .trailing)
                    .playbackUnderTransparentNavigationBar(usesTransparentNavigationBar).onAppear { configureInitial() }
                }
            }.environment(\.videoDetailHasOuterBottomBar, true).modifier(
                VideoDetailBottomToolbarModifier(
                    isHidden: hidesSystemChrome || hidesBottomToolbarForInlineOverlay,
                    preservesExternalBottomBar: isPortraitSwipeFeedBottomBarVisible,
                    isPausedCollapsedToolbarVisible: false, selection: $presentationState.selectedContentTab,
                    defaultContentTab: runtimeSettings.isBound
                        ? runtimeSettings.defaultContentTab
                        : dependencies.libraryStore.videoDetailDefaultContentTab,
                    onOpenCommentComposer: { commentComposerRequestID += 1 },
                    onOpenDanmakuComposer: { danmakuComposerRequestID += 1 },
                    hidesVerticalRailDanmakuButton: runtimeSettings.isBound
                        ? runtimeSettings.hidesDuoVerticalRailDanmakuButton
                        : dependencies.libraryStore.hidesDuoVerticalRailDanmakuButton,
                    collapsedToolbarTitleStore: holder.viewModel?.descriptionRenderStore,
                    collapsedToolbarFallbackTitle: seedVideo.title,
                    collapsedToolbarPlaybackClock: holder.viewModel?.stablePlayerViewModel?.playbackClock,
                    onResumeFromCollapsedToolbar: { collapsedHeaderBridge.onResumePlayback?() },
                    onExpandFromCollapsedToolbar: { collapsedHeaderBridge.onExpandPausedPlayer?() },
                    returnToPortraitSwipeFeedAction: portraitReturnAction,
                    allowsSplitToolbarBackWhenImmersive: isSplitToolbarBackVisible && !hidesBottomToolbarForInlineOverlay)
            ).environment(\.navigationHistoryBackAction, .init(popOneVideoLevel)).environment(\.markRelatedVideoNavigation) {
                video in
                #if DEBUG
                    if let cid = video.cid { PlayerMetricsLog.markRelatedCandidateClicked(bvid: video.bvid, cid: cid) }
                #endif
                holder.viewModel?.markRelatedVideoNavigation()
            }
        }.toolbarVisibility(
            (usesTransparentNavigationBar && !hidesSystemChrome) || isPortraitFeedTopToolbarActive
                ? .visible : .hidden,
            for: .navigationBar
        ).toolbarColorScheme(
            isPortraitFeedTopToolbarActive ? .dark : nil,
            for: .navigationBar
        ).toolbarColorScheme(
            isPortraitSwipeFeedBottomBarVisible ? .dark : nil,
            for: .bottomBar
        ).environment(
            \.colorScheme,
            isPortraitFeedTopToolbarActive ? .dark : (appContentColorScheme ?? inheritedColorScheme)
        ).preference(
            key: PortraitFeedDarkNavigationChromePreferenceKey.self,
            value: isPortraitFeedDarkChromeActive
        ).navigationHistoryTitle(historyTitle)
            .environment(\.navigationHistoryBackAction, .init(popOneVideoLevel))
    }
    private func configureInitial() {
        let libraryStore = dependencies.libraryStore
        let settingsStore = runtimeSettings
        DispatchQueue.main.async { settingsStore.bind(libraryStore) }
        if !hasAppliedInitialDefaultTab {
            hasAppliedInitialDefaultTab = true
            let resolvedTab = VideoDetailViewPresentationState.resolveInitialContentTab(
                explicitTab: explicitInitialContentTab, initialCommentAnchor: pendingCommentAnchor,
                defaultTab: dependencies.libraryStore.videoDetailDefaultContentTab)
            if presentationState.selectedContentTab != resolvedTab {
                presentationState.selectedContentTab = resolvedTab
            }
        }
        holder.configure(
            seedVideo: resolvedSeedVideo, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService,
            playbackOptions: playbackOptions, portraitFeed: portraitFeed,
            returnsToPortraitSwipeFeedOnPop: returnsToPortraitSwipeFeedOnPop,
            initialPortraitDetailResumeTime: initialPortraitDetailResumeTime)
        if let vm = holder.viewModel, vm.state == .idle {
            Task(priority: .userInitiated) { await vm.load() }
        }
    }
    private func clearPerformanceTestCache(bvid: String, mediaURLs: Set<String>) {
        let app = UIApplication.shared
        let taskID = app.beginBackgroundTask(withName: "cc.bili.playback-performance-test-cache")
        Task(priority: .utility) {
            await ResourceCacheCenter.clearPlaybackPerformanceTestCache(
                bvid: bvid, mediaURLs: mediaURLs, api: dependencies.api)
            await MainActor.run { if taskID != .invalid { app.endBackgroundTask(taskID) } }
        }
    }
    private func popOneVideoLevel() {
        guard !presentationState.isClosingDetail else { return }
        presentationState.isClosingDetail = true
        PlayerMetricsLog.diagnostic("detailClose performExit id=\(holder.viewModel?.detail.bvid ?? "-")")
        holder.viewModel?.markExitingVideoDetailRoute()
        holder.viewModel?.stopPlaybackForNavigation()
        if let onPopOne {
            onPopOne()
        } else if let navigationHistory {
            if !navigationHistory.path.wrappedValue.isEmpty { navigationHistory.popOne() } else { dismiss() }
        } else if let onRequestClose {
            onRequestClose()
        } else {
            dismiss()
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            presentationState.isClosingDetail = false
        }
    }
}

import Combine
import SwiftUI
import UIKit

struct VideoDetailShellContentView: View {
    @MainActor final class State: ObservableObject {
        @Published var topInset: CGFloat = 0
        @Published var bottomInset: CGFloat = 0
        @Published var scrollAdjustment: VideoDetailScrollAdjustment?
        @Published var suppressesInteractiveContentActions = false
        @Published var mountsSecondaryContent = false
        @Published var hidesBottomToolbar = false
        let tabSwipeDriver = VideoDetailTabSwipeDriver()
        let contentTapGuard = VideoDetailContentTapGuard()
        let sheetDriver = VideoDetailContentSheetDriver()
        private var scrollAdjustmentToken = 0
        init() { contentTapGuard.attach(tabSwipeDriver: tabSwipeDriver) }
        func requestScrollAdjustment(tab: VideoDetailContentTab, offset: CGFloat) {
            scrollAdjustmentToken += 1
            scrollAdjustment = VideoDetailScrollAdjustment(tab: tab, offset: offset, token: scrollAdjustmentToken)
        }
    }
    let viewModel: VideoDetailViewModel
    @ObservedObject var updateGate: VideoDetailContentUpdateGate
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    @ObservedObject var state: State
    let layoutWidth: CGFloat
    let placesTopInsetInScrollContent: Bool
    let standardHorizontalInset: CGFloat
    var commentsTrailingInset: CGFloat? = nil
    let interactiveMinimumPlayerHeight: CGFloat
    @Binding var selectedContentTab: VideoDetailContentTab
    let onShowNetworkDiagnostics: () -> Void
    let onShowFavoriteFolders: () -> Void
    let onShowCoinPicker: () -> Void
    let onOpenCommentComposer: (Comment?) -> Void
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    let onSelectedTabChange: (VideoDetailContentTab) -> Void
    let onSelectionWillChange: (VideoDetailContentTab) -> Void
    let onScrollOffsetChange: (VideoDetailContentTab, CGFloat) -> Void
    let onScrollPhaseChange: (VideoDetailContentTab, ScrollPhase) -> Void
    private var allowsContentTap: Bool {
        !state.suppressesInteractiveContentActions && state.contentTapGuard.shouldAllowContentTap()
    }
    var body: some View {
        let contentRevision = updateGate.revision
        let contentActionsSuppressed = state.suppressesInteractiveContentActions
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
        VideoDetailNativeContentTabView(
            selection: $selectedContentTab, layoutWidth: layoutWidth, topInset: state.topInset,
            standardHorizontalInset: standardHorizontalInset,
            commentsTrailingInset: commentsTrailingInset ?? standardHorizontalInset, bottomInset: state.bottomInset,
            scrollAdjustment: state.scrollAdjustment,
            mountsSecondaryContent: !runtimeSettings.defersVideoDetailSecondaryContent || state.mountsSecondaryContent,
            hidesBottomToolbar: state.hidesBottomToolbar, managesBottomToolbar: false,
            placesTopInsetInScrollContent: placesTopInsetInScrollContent,
            interactiveMinimumPlayerHeight: interactiveMinimumPlayerHeight, contentRevision: contentRevision,
            swipeTabSwitchEnabled: runtimeSettings.swipeTabSwitchEnabled,
            defaultContentTab: runtimeSettings.defaultContentTab,
            tabSwipeDriver: runtimeSettings.swipeTabSwitchEnabled ? state.tabSwipeDriver : nil,
            contentTapGuard: state.contentTapGuard, sheetDriver: state.sheetDriver,
            onOpenCommentComposer: { onOpenCommentComposer(nil) }, onSelectionWillChange: onSelectionWillChange,
            onScrollOffsetChange: onScrollOffsetChange, onScrollPhaseChange: onScrollPhaseChange,
            summary: nil,
            detailPage: { pageContext in
                let summaryBlocks = VideoDetailSummaryBlockBuilder.makeBlocks(
                    viewModel: viewModel, detail: viewModel.detail, layoutWidth: pageContext.layoutWidth,
                    standardHorizontalInset: pageContext.standardHorizontalInset,
                    runtimeSettings: runtimeSettings.snapshot,
                    onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                    onShowFavoriteFolders: onShowFavoriteFolders, onShowCoinPicker: onShowCoinPicker)
                return AnyView(
                    VideoDetailDetailUIKitPage(
                        viewModel: viewModel, runtimeSettings: runtimeSettings.snapshot,
                        summaryBlocks: summaryBlocks, context: pageContext,
                        retryRelated: { await viewModel.retryRelated() }))
            },
            commentsPage: { pageContext in
                let bvid = viewModel.detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
                return AnyView(
                    VideoDetailCommentsUIKitPage(
                        viewModel: viewModel, onReply: guardedReply, onReplyInThread: guardedReplyInThread,
                        onComposeReply: { onOpenCommentComposer($0) }, onOpenCommentComposer: guardedOpenRootComposer,
                        context: pageContext
                    ).commentLikeTarget(
                        oid: viewModel.commentTarget?.oid, type: viewModel.commentTarget?.type,
                        referer: bvid.isEmpty ? "https://www.bilibili.com" : "https://www.bilibili.com/video/\(bvid)"
                    ).environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext).environment(
                        \.commentModerationContext, viewModel.makeCommentModerationContext()
                    ).environment(\.commentActionCoordinator, viewModel.commentActionCoordinator))
            },
            content: { tab, mountsSecondaryContent in
                VideoDetailContentPage(
                    viewModel: viewModel, layoutWidth: layoutWidth, tab: tab,
                    mountsSecondaryContent: mountsSecondaryContent, runtimeSettings: runtimeSettings.snapshot,
                    onShowNetworkDiagnostics: onShowNetworkDiagnostics, onShowFavoriteFolders: onShowFavoriteFolders,
                    onShowCoinPicker: onShowCoinPicker, onReply: guardedReply, onReplyInThread: guardedReplyInThread,
                    showsSummary: false, onComposeReply: { onOpenCommentComposer($0) },
                    onOpenCommentComposer: guardedOpenRootComposer)
            }
        ).allowsHitTesting(!contentActionsSuppressed).environment(\.shouldAllowVideoRouteTap, .init { allowsContentTap })
            .environment(\.openVideoOwnerRouteAction, EnvironmentHandler.wrapping(openVideoOwnerRoute)).environment(
                \.commentContentOwnerMID, viewModel.detail.owner?.mid
            ).onChange(of: selectedContentTab) { _, tab in
                if tab == .comments { viewModel.beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: false) }
                onSelectedTabChange(tab)
            }.background(
                VideoDetailTheme.background)
    }
}

struct VideoDetailShellRepresentable: UIViewControllerRepresentable {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.navigationHistoryContext) private var navigationHistory
    @Environment(\.videoDetailUsesTransparentNavigationBar) private var usesTransparentNavigationBar
    let seedVideo: VideoItem
    let viewModel: VideoDetailViewModel
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    var explicitPageColorScheme: ColorScheme? = nil
    @Binding var selectedContentTab: VideoDetailContentTab
    @Binding var sheetRoute: VideoDetailSheetRoute?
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
    let splitColumnOverlay: VideoDetailSplitColumnOverlayController
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let onOpenCommentComposer: (Comment?) -> Void
    let onOpenDanmakuComposer: () -> Void
    let onNavigateBack: () -> Void
    func makeUIViewController(context: Context) -> VideoDetailRotationBridgeViewController {
        let libraryStore = dependencies.libraryStore
        let settingsStore = runtimeSettings
        DispatchQueue.main.async { settingsStore.bind(libraryStore) }
        let systemChromeVisibility = $hidesSystemChrome
        let inlineOverlayBottomToolbarHidden = $hidesBottomToolbarForInlineOverlay
        let adaptiveStatusBarStyle = $usesAdaptiveStatusBarStyle
        let pausedCollapsedToolbarVisible = $isPausedCollapsedToolbarVisible
        let portraitFeedDarkChromeActive = $isPortraitFeedDarkChromeActive
        let splitToolbarBackAllowed = $isSplitToolbarBackAllowed
        let favoriteFolders = $isShowingFavoriteFolders
        let coinPicker = $isShowingCoinPicker
        func syncAsync(_ binding: Binding<Bool>, _ value: Bool) {
            DispatchQueue.main.async { if binding.wrappedValue != value { binding.wrappedValue = value } }
        }
        let controller = VideoDetailRotationBridgeViewController(
            initialVideo: seedVideo, viewModel: viewModel, runtimeSettings: runtimeSettings, dependencies: dependencies,
            openVideoOwnerRoute: openVideoOwnerRoute?.closure, selectedContentTab: $selectedContentTab, sheetRoute: $sheetRoute,
            splitColumnOverlay: splitColumnOverlay, submitReply: submitReply,
            onShowNetworkDiagnostics: { isShowingNetworkDiagnostics = true },
            onShowFavoriteFolders: { favoriteFolders.wrappedValue = true },
            onShowCoinPicker: { coinPicker.wrappedValue = true }, onOpenCommentComposer: onOpenCommentComposer,
            onOpenDanmakuComposer: onOpenDanmakuComposer, onShowDanmakuSettings: { isShowingDanmakuSettings = true },
            onPresentPlayerMoreControls: { playerViewModel, onDismiss in
                guard sheetRoute == nil else {
                    onDismiss()
                    return
                }
                sheetRoute = .moreControls(
                    VideoDetailMoreControlsSheetPresentation(playerViewModel: playerViewModel, onDismiss: onDismiss))
            },
            onDismissPlayerMoreControls: {
                guard case .some(.moreControls(let presentation)) = sheetRoute else { return }
                presentation.finish()
                sheetRoute = nil
            },
            onReply: { comment in
                guard sheetRoute == nil else { return }
                sheetRoute = .commentThread(
                    VideoDetailCommentThreadSheetPresentation(rootComment: comment, secondaryID: nil))
            },
            onReplyInThread: { rootComment, targetReply in
                guard sheetRoute == nil else { return }
                sheetRoute = .commentThread(
                    VideoDetailCommentThreadSheetPresentation(
                        rootComment: rootComment, secondaryID: targetReply.id, targetReply: targetReply,
                        opensDialogDirectly: VideoDetailCommentReplyDialogEligibility.opensDialogDirectly(
                            for: targetReply, rootComment: rootComment,
                            viewMode: libraryStore.defaultCommentReplySheetViewMode)))
            }, onSystemChromeVisibilityChange: { syncAsync(systemChromeVisibility, $0) },
            onInlineOverlayBottomToolbarHiddenChange: { syncAsync(inlineOverlayBottomToolbarHidden, $0) },
            onStatusBarCoveredBySheetChange: { syncAsync(adaptiveStatusBarStyle, $0) },
            onPausedCollapsedToolbarVisibilityChange: { syncAsync(pausedCollapsedToolbarVisible, $0) },
            onPortraitFeedDarkChromeActiveChange: { syncAsync(portraitFeedDarkChromeActive, $0) },
            onSplitToolbarBackAllowedChange: { syncAsync(splitToolbarBackAllowed, $0) },
            collapsedHeaderBridge: collapsedHeaderBridge, usesTransparentNavigationBar: usesTransparentNavigationBar,
            onNavigateBack: onNavigateBack)
        controller.updatePageColorScheme(explicitPageColorScheme ?? appContentColorScheme ?? inheritedColorScheme)
        controller.scheduleNavigationHistoryUpdate(navigationHistory)
        return controller
    }
    func updateUIViewController(_ controller: VideoDetailRotationBridgeViewController, context _: Context) {
        controller.updatePageColorScheme(explicitPageColorScheme ?? appContentColorScheme ?? inheritedColorScheme)
        controller.updateNavigateBackAction(onNavigateBack)
        controller.updateSelectedContentTab($selectedContentTab)
        controller.updateSheetRoute($sheetRoute)
        controller.scheduleNavigationHistoryUpdate(navigationHistory)
    }
    static func dismantleUIViewController(
        _ uiViewController: VideoDetailRotationBridgeViewController, coordinator _: Void
    ) { uiViewController.prepareForDismantle() }
}

struct VideoDetailToolbarSegmentedPickerView: View {
    static let toolbarWidth: CGFloat = 180
    @Binding var selection: VideoDetailContentTab
    var tabs: [VideoDetailContentTab] = VideoDetailContentTab.allCases
    var body: some View {
        Picker("内容", selection: $selection) {
            ForEach(tabs) { tab in
                Text(tab.pickerTitle).tag(tab)
            }
        }.pickerStyle(.segmented).id(tabs.map(\.rawValue).joined(separator: "-"))
            .frame(width: Self.toolbarWidth).accessibilityIdentifier("video.detail.toolbar-picker")
    }
}

struct VideoDetailVerticalToolbarTabButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tab: VideoDetailContentTab
    let isSelected: Bool
    let action: () -> Void
    private var symbolName: String { tab == .detail ? "info.circle" : "text.bubble" }
    private var symbolFontSize: CGFloat { tab == .detail ? 18 : 16 }
    private var accessibilityID: String {
        tab == .detail ? "video.detail.toolbar-picker.detail" : "video.detail.toolbar-picker.comments"
    }
    var body: some View {
        Button {
            if reduceMotion { action() } else { withAnimation(.easeInOut(duration: 0.2)) { action() } }
        } label: {
            Image(systemName: symbolName).font(.system(size: symbolFontSize, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.72)).frame(width: 38, height: 38)
                .background { Circle().fill(Color.primary.opacity(isSelected ? 0.11 : 0)) }
        }.tint(.primary).accessibilityLabel(tab.title).accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier(accessibilityID)
    }
}


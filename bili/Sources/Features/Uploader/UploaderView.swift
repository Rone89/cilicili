import Combine
import SwiftUI
import UIKit

nonisolated struct UploaderScrollSample: Equatable, Sendable {
    let showsScrolledTitle: Bool
    let pullOffset: CGFloat
    static func quantized(offset: CGFloat, hasBanner: Bool) -> Self {
        let showsTitle = UploaderSpaceLayoutPolicy.showsScrolledNavigationTitle(
            scrollOffset: offset, hasBanner: hasBanner)
        let pull: CGFloat = (hasBanner && offset < 0) ? (offset * 2).rounded() / 2 : 0
        return Self(showsScrolledTitle: showsTitle, pullOffset: pull)
    }
}

@MainActor final class UploaderVideoDisplayModelCache {
    private struct Entry {
        let title: String
        let pic: String?
        let duration: Int?
        let pubdate: Int?
        let viewCount: Int?
        let ownerName: String?
        let model: VideoCardDisplayModel
    }
    private var entries: [String: Entry] = [:]

    func displayModel(for video: VideoItem) -> VideoCardDisplayModel {
        let viewCount = video.stat?.view
        let ownerName = video.owner?.name
        if let existing = entries[video.id],
            existing.title == video.title,
            existing.pic == video.pic,
            existing.duration == video.duration,
            existing.pubdate == video.pubdate,
            existing.viewCount == viewCount,
            existing.ownerName == ownerName
        {
            return existing.model
        }
        let model = VideoCardDisplayModel(video: video)
        if entries.count >= 512 {
            entries.removeAll(keepingCapacity: true)
        }
        entries[video.id] = Entry(
            title: video.title,
            pic: video.pic,
            duration: video.duration,
            pubdate: video.pubdate,
            viewCount: viewCount,
            ownerName: ownerName,
            model: model)
        return model
    }
}

extension UploaderViewModel {
    @MainActor private static let videoDisplayModelCaches =
        NSMapTable<UploaderViewModel, UploaderVideoDisplayModelCache>.weakToStrongObjects()

    func cachedVideoCardDisplayModel(for video: VideoItem) -> VideoCardDisplayModel {
        let cache: UploaderVideoDisplayModelCache
        if let existing = Self.videoDisplayModelCaches.object(forKey: self) {
            cache = existing
        } else {
            cache = UploaderVideoDisplayModelCache()
            Self.videoDisplayModelCaches.setObject(cache, forKey: self)
        }
        return cache.displayModel(for: video)
    }
}

struct UploaderView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var sessionStore: SessionStore
    let owner: VideoOwner
    let allowsPullToRefresh: Bool
    let horizontalInset: CGFloat?
    let isPresentedInSheet: Bool
    @StateObject private var holder = UploaderViewModelHolder()
    init(
        owner: VideoOwner, allowsPullToRefresh: Bool = true, horizontalInset: CGFloat? = nil,
        isPresentedInSheet: Bool = false
    ) {
        self.owner = owner
        self.allowsPullToRefresh = allowsPullToRefresh
        self.horizontalInset = horizontalInset
        self.isPresentedInSheet = isPresentedInSheet
    }
    var body: some View {
        Group {
            if let viewModel = holder.viewModel, viewModel.isCurrentViewerContext {
                UploaderSpaceContentView(
                    owner: owner, viewModel: viewModel, allowsPullToRefresh: allowsPullToRefresh,
                    horizontalInset: horizontalInset ?? LibraryStore.standardPageHorizontalInset,
                    isPresentedInSheet: isPresentedInSheet)
            } else {
                InitialContentLoadingView(title: "正在加载 UP 主主页").allowsHitTesting(false).accessibilityLabel(
                    "正在加载 UP 主主页"
                ).navigationTitle("")
            }
        }.id(configurationID).task(id: configurationID) { holder.configure(owner: owner, api: dependencies.api) }
            .navigationBarTitleDisplayMode(.inline).nativeBottomScrollEdgeBlurVisibility(
                isHidden: isPresentedInSheet)
    }
    private var configurationID: String {
        _ = sessionStore.accountConfigurationVersion
        let identity = UploaderSpaceRequestIdentity(dependencies.api.requestSnapshot())
        return [
            "space", "\(owner.mid)", "\(identity.accountMID ?? 0)", "\(identity.credentialVersion)",
            "\(identity.isLoggedIn)", "\(identity.isPurposeEnabled)", "\(identity.guestModeEnabled)",
        ].joined(separator: "-")
    }
}

nonisolated enum UploaderSpaceLayoutPolicy {
    static let minimumInteractiveHeight: CGFloat = 44
    static let collapsedBioLineLimit = 2
    static let bioExpansionCharacterThreshold = 48
    static let bannerAvatarOverlap: CGFloat = 30

    static func bannerAvatarOverlapOffset(hasBanner: Bool) -> CGFloat {
        hasBanner ? bannerAvatarOverlap : 0
    }

    static func bannerStretchHeight(baseHeight: CGFloat, safeTopInset: CGFloat, scrollOffset: CGFloat) -> CGFloat {
        let pullStretch = scrollOffset < 0 ? min(-scrollOffset, 180) : 0
        return max(baseHeight + safeTopInset + pullStretch, 0)
    }

    static func shouldOfferBioExpansion(for text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lineCount = trimmed.components(separatedBy: .newlines).count
        return lineCount > collapsedBioLineLimit || trimmed.count > bioExpansionCharacterThreshold
    }

    static func favoritePreviewSlotCount(
        containerWidth: CGFloat, isDuoUnfolded: Bool, isAccessibilitySize: Bool
    ) -> Int {
        if isAccessibilitySize { return containerWidth > 0 && containerWidth < 360 ? 1 : 2 }
        if isDuoUnfolded { return containerWidth >= 840 ? 4 : 3 }
        return containerWidth >= 840 ? 4 : 3
    }
    static func bangumiGridColumnCount(
        containerWidth: CGFloat, isDuoUnfolded: Bool, isAccessibilitySize: Bool
    ) -> Int {
        if isAccessibilitySize { return 2 }
        if isDuoUnfolded { return containerWidth >= 840 ? 4 : 3 }
        return containerWidth >= 840 ? 4 : 3
    }
    static func statGridColumnCount(isAccessibilitySize: Bool) -> Int {
        isAccessibilitySize ? 2 : 4
    }
    static func showsScrolledNavigationTitle(scrollOffset: CGFloat, hasBanner: Bool) -> Bool {
        scrollOffset > (hasBanner ? 175 : 85)
    }

    struct BottomToolbarSegmentedLayout: Equatable, Sendable {
        let pickerWidth: CGFloat
        let usesTrailingFlexibleSpacer: Bool
        let edgeInset: CGFloat
        let usableToolbarWidth: CGFloat
    }

    /// Measured iOS 26/27 Liquid Glass `UIToolbar` horizontal chrome metrics:
    /// edge insets (`28 pt` on Face ID displays >= 390 pt, `25 pt` on 375 pt compact displays),
    /// leading circular `BottomBarBackButton` (`44 pt`), minimum inter-item spacer (`16 pt`),
    /// and UIKit toolbar hosting/glass safety padding (`20 pt`).
    static let bottomToolbarReferenceWidth: CGFloat = 375
    static let bottomToolbarCompactEdgeInset: CGFloat = 25
    static let bottomToolbarFaceIDEdgeInset: CGFloat = 28
    static let bottomToolbarBackButtonWidth: CGFloat = 44
    static let bottomToolbarMinimumSpacerWidth: CGFloat = 16
    static let bottomToolbarHostingSafetyPadding: CGFloat = 20

    static func bottomToolbarSegmentedLayout(
        containerWidth: CGFloat, sectionCount: Int
    ) -> BottomToolbarSegmentedLayout {
        let safeWidth =
            (containerWidth.isFinite && containerWidth > 0) ? containerWidth : bottomToolbarReferenceWidth
        let normalizedSections = max(sectionCount, 1)
        let edgeInset: CGFloat =
            safeWidth >= 390 ? bottomToolbarFaceIDEdgeInset : bottomToolbarCompactEdgeInset
        let usableWidth = max(safeWidth - edgeInset * 2, 1)
        let maxWidthWithoutTrailing = max(
            floor(
                usableWidth - bottomToolbarBackButtonWidth - bottomToolbarMinimumSpacerWidth
                    - bottomToolbarHostingSafetyPadding),
            1)
        let maxWidthWithTrailing = max(
            floor(maxWidthWithoutTrailing - bottomToolbarMinimumSpacerWidth),
            1)

        let preferredWidth: CGFloat
        let centeredMinimumWidth: CGFloat
        if normalizedSections <= 3 {
            preferredWidth = safeWidth >= 500 ? 240 : 216
            centeredMinimumWidth = 196
        } else if normalizedSections == 4 {
            preferredWidth = safeWidth >= 500 ? 276 : 256
            centeredMinimumWidth = 236
        } else {
            preferredWidth = safeWidth >= 500 ? 300 : 284
            centeredMinimumWidth = 264
        }

        let usesTrailingFlexibleSpacer = maxWidthWithTrailing >= min(preferredWidth, centeredMinimumWidth)
        let widthBudget = usesTrailingFlexibleSpacer ? maxWidthWithTrailing : maxWidthWithoutTrailing
        let pickerWidth = min(preferredWidth, widthBudget)
        return BottomToolbarSegmentedLayout(
            pickerWidth: pickerWidth,
            usesTrailingFlexibleSpacer: usesTrailingFlexibleSpacer,
            edgeInset: edgeInset,
            usableToolbarWidth: usableWidth)
    }

    static func fitsInBottomToolbar(containerWidth: CGFloat, sectionCount: Int) -> Bool {
        let layout = bottomToolbarSegmentedLayout(containerWidth: containerWidth, sectionCount: sectionCount)
        let spacerCount: CGFloat = layout.usesTrailingFlexibleSpacer ? 2 : 1
        let requiredWidth =
            bottomToolbarBackButtonWidth + layout.pickerWidth + bottomToolbarHostingSafetyPadding
            + bottomToolbarMinimumSpacerWidth * spacerCount
        return requiredWidth <= layout.usableToolbarWidth
    }

    static func sheetSegmentedPickerWidth(containerWidth: CGFloat, sectionCount: Int) -> CGFloat {
        let safeWidth =
            (containerWidth.isFinite && containerWidth > 0) ? containerWidth : bottomToolbarReferenceWidth
        let preferred: CGFloat = sectionCount <= 3 ? 220 : 244
        return min(preferred, max(floor(safeWidth - 136), 140))
    }
}

struct UploaderSpaceBottomToolbarContent: ToolbarContent {
    let sections: [UploaderSpaceSection]
    @Binding var selectedSection: UploaderSpaceSection
    let containerWidth: CGFloat
    let usesDuoVerticalBar: Bool

    private var layout: UploaderSpaceLayoutPolicy.BottomToolbarSegmentedLayout {
        UploaderSpaceLayoutPolicy.bottomToolbarSegmentedLayout(
            containerWidth: containerWidth, sectionCount: sections.count)
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: .bottomBar) { BottomBarBackButton() }
        if !usesDuoVerticalBar {
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Picker("空间内容", selection: $selectedSection) {
                    ForEach(sections) { section in Text(section.title).tag(section) }
                }.pickerStyle(.segmented).frame(width: layout.pickerWidth)
                    .accessibilityIdentifier("uploader.space.sections")
            }.sharedBackgroundVisibility(.hidden)
            if layout.usesTrailingFlexibleSpacer {
                ToolbarSpacer(.flexible, placement: .bottomBar)
            }
        }
    }
}

nonisolated enum UploaderHeaderCopyPolicy {
    static func uidDisplayText(mid: Int, isCopied: Bool) -> String {
        isCopied ? "已复制 UID: \(mid)" : "UID: \(mid)"
    }

    static func uidAccessibilityLabel(mid: Int, isCopied: Bool) -> String {
        isCopied ? "已复制 UID \(mid)" : "UID \(mid)，轻点复制"
    }

    static func recommendBlockActionTitle(isBlocked: Bool) -> String {
        isBlocked ? "恢复该 UP 主首页推荐" : "不看该 UP 主推荐"
    }

    static func recommendBlockFeedbackMessage(isBlocked: Bool) -> String {
        isBlocked ? "已屏蔽该 UP 主的首页推荐" : "已恢复该 UP 主的首页推荐"
    }
}

struct UploaderSpaceContentView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.usesDuoVerticalBar) private var usesDuoVerticalBar
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    @Environment(\.padGridColumnDensity) private var padGridColumnDensity
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var dependencies: AppDependencies
    let owner: VideoOwner
    @ObservedObject var viewModel: UploaderViewModel
    let allowsPullToRefresh: Bool
    var horizontalInset: CGFloat = LibraryStore.regularPageHorizontalInset
    var isPresentedInSheet = false
    @State private var selectedSection: UploaderSpaceSection = .home
    @State private var containerSize: CGSize = .zero
    @State private var trailingChromeClearance: CGFloat = 0
    @State private var showsScrolledTitle = false
    @State private var bannerPullOffset: CGFloat = 0
    @State private var actionNotice: SearchActionFeedbackNotice?
    @State private var isBlockedFromRecommendationsOverride: Bool?
    private let visibleBannerHeight: CGFloat = 124
    private var contentWidth: CGFloat { containerSize.width }
    private var viewportHeight: CGFloat { containerSize.height > 0 ? containerSize.height : 900 }
    private var displayName: String { viewModel.profile?.card?.name ?? owner.name }
    private var isBlockedFromRecommendations: Bool {
        guard owner.mid > 0 else { return false }
        return isBlockedFromRecommendationsOverride
            ?? dependencies.libraryStore.blockedHomeRecommendationUPMIDs.contains(Int64(owner.mid))
    }
    private var effectiveHorizontalInset: CGFloat {
        contentWidth > 0
            ? AdaptiveLayoutPolicy.horizontalInset(
                for: contentWidth, horizontalSizeClass: horizontalSizeClass, containerHeight: viewportHeight,
                adaptiveEnabled: true) : horizontalInset
    }
    private var metrics: HomeFeedLayoutMetrics {
        HomeFeedLayoutMetrics(
            mode: .doubleColumn, containerWidth: contentWidth, viewportHeight: viewportHeight,
            horizontalSizeClass: horizontalSizeClass, coverAspectRatio: videoCoverAspectRatio,
            padGridColumnDensity: padGridColumnDensity, userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
            usesCompactMediaGridInset: false)
    }
    private var dynamicsContentWidth: CGFloat {
        AdaptiveLayoutPolicy.centeredContentWidth(
            containerWidth: contentWidth, maxContentWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth,
            horizontalInset: effectiveHorizontalInset)
    }
    private var backgroundURL: URL? {
        let overview = viewModel.spaceOverview
        let source =
            colorScheme == .dark ? overview?.nightBackgroundURL ?? overview?.backgroundURL : overview?.backgroundURL
        return source.flatMap { URL(string: $0.biliImageThumbnailURL(maxSide: 960)) }
    }
    var body: some View {
        GeometryReader { geometry in
            Group {
                if allowsPullToRefresh {
                    baseScrollContent.refreshable { await refreshSelectedSection() }.nativePullRefreshSensitivity()
                } else {
                    baseScrollContent
                }
            }.background(alignment: .top) {
                if let backgroundURL {
                    let bannerHeight = UploaderSpaceLayoutPolicy.bannerStretchHeight(
                        baseHeight: visibleBannerHeight,
                        safeTopInset: geometry.safeAreaInsets.top,
                        scrollOffset: bannerPullOffset)
                    CachedRemoteImage(url: backgroundURL, targetPixelSize: 960) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Rectangle().fill(.quaternary)
                    }.overlay(alignment: .top) {
                        LinearGradient(
                            colors: [Color.black.opacity(0.42), Color.black.opacity(0.14), .clear],
                            startPoint: .top, endPoint: .bottom
                        ).frame(height: geometry.safeAreaInsets.top + 56)
                    }.overlay(alignment: .bottom) {
                        LinearGradient(
                            colors: [.clear, Color(.systemBackground).opacity(0.72), Color(.systemBackground)],
                            startPoint: .top, endPoint: .bottom
                        ).frame(height: 46)
                    }.frame(width: geometry.size.width, height: bannerHeight)
                        .clipped().offset(y: -geometry.safeAreaInsets.top).allowsHitTesting(false).accessibilityHidden(
                            true)
                }
            }
        }.background(.background).navigationTitle(
            showsScrolledTitle ? displayName : ""
        ).nativeTopNavigationChrome().bottomBarBackButton(
            isEnabled: !isPresentedInSheet, showsToolbar: false
        ).task {
            await viewModel.loadInitial()
        }.task(id: selectedSection) {
            switch selectedSection {
            case .home: break
            case .videos: await viewModel.loadVideosIfNeeded()
            case .dynamics: await viewModel.loadDynamicsIfNeeded()
            case .favorites: await viewModel.loadOwnSpaceFavorites(requiresCompleteList: true)
            case .bangumi: await viewModel.loadOwnBangumiList()
            }
        }.onReceive(dependencies.libraryStore.$blockedHomeRecommendationUPMIDs.removeDuplicates()) { blockedMIDs in
            let blocked = owner.mid > 0 && blockedMIDs.contains(Int64(owner.mid))
            if isBlockedFromRecommendationsOverride != blocked {
                isBlockedFromRecommendationsOverride = blocked
            }
        }.toolbar {
            if isPresentedInSheet {
                ToolbarItem(placement: .principal) {
                    Picker("空间内容", selection: $selectedSection) {
                        ForEach(viewModel.spaceSections) { section in Text(section.title).tag(section) }
                    }.pickerStyle(.segmented).frame(
                        width: UploaderSpaceLayoutPolicy.sheetSegmentedPickerWidth(
                            containerWidth: contentWidth, sectionCount: viewModel.spaceSections.count)
                    ).accessibilityIdentifier("uploader.space.sections")
                }
            } else {
                ToolbarItem(placement: .principal) {
                    UploaderStickyAuthorPrincipalView(
                        owner: owner,
                        viewModel: viewModel,
                        isVisible: showsScrolledTitle)
                }
                UploaderSpaceBottomToolbarContent(
                    sections: viewModel.spaceSections,
                    selectedSection: $selectedSection,
                    containerWidth: contentWidth,
                    usesDuoVerticalBar: usesDuoVerticalBar)
            }
            ToolbarItem(placement: .topBarTrailing) {
                moreActionsMenu
            }
        }.toolbarBackground(.automatic, for: .bottomBar).toolbarVisibility(
            isPresentedInSheet ? .hidden : .visible, for: .bottomBar
        ).floatingGlassNoticeOverlay(
            notice: $actionNotice,
            minimumHeight: UploaderSpaceLayoutPolicy.minimumInteractiveHeight
        )
    }
    @ViewBuilder private var moreActionsMenu: some View {
        Menu {
            if owner.mid > 0 {
                Button {
                    copyUID()
                } label: {
                    Label(UploaderHeaderCopyPolicy.uidDisplayText(mid: owner.mid, isCopied: false), systemImage: "doc.on.doc")
                }
                if let spaceURL = URL(string: "https://space.bilibili.com/\(owner.mid)") {
                    ShareLink(item: spaceURL) {
                        Label("分享个人空间", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        Haptics.light()
                        openURL(spaceURL)
                    } label: {
                        Label("在浏览器中打开", systemImage: "safari")
                    }
                }
                if !viewModel.isOwnSpace {
                    Divider()
                    Button(role: isBlockedFromRecommendations ? nil : .destructive) {
                        toggleRecommendBlock()
                    } label: {
                        Label(
                            UploaderHeaderCopyPolicy.recommendBlockActionTitle(isBlocked: isBlockedFromRecommendations),
                            systemImage: isBlockedFromRecommendations ? "arrow.uturn.backward" : "hand.raised.slash")
                    }
                }
            }
        } label: {
            Label("更多操作", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .tint(.primary)
                .foregroundStyle(.primary)
        }
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier("uploader.space.moreMenu")
    }
    private func copyUID() {
        UIPasteboard.general.string = String(owner.mid)
        Haptics.success()
        let copiedText = UploaderHeaderCopyPolicy.uidDisplayText(mid: owner.mid, isCopied: true)
        AccessibilityNotification.Announcement(UploaderHeaderCopyPolicy.uidAccessibilityLabel(mid: owner.mid, isCopied: true)).post()
        presentActionFeedback(isSuccess: true, message: copiedText)
    }
    private func toggleRecommendBlock() {
        guard owner.mid > 0 else { return }
        let targetMID = Int64(owner.mid)
        let willBlock = !isBlockedFromRecommendations
        if willBlock {
            dependencies.libraryStore.blockHomeRecommendationUP(mid: targetMID, name: displayName)
        } else {
            dependencies.libraryStore.unblockHomeRecommendationUP(mid: targetMID)
        }
        Haptics.light()
        let feedback = UploaderHeaderCopyPolicy.recommendBlockFeedbackMessage(isBlocked: willBlock)
        AccessibilityNotification.Announcement(feedback).post()
        presentActionFeedback(isSuccess: true, message: feedback)
    }
    private func presentActionFeedback(isSuccess: Bool, message: String) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.26)) {
            actionNotice = SearchActionFeedbackNotice(isSuccess: isSuccess, message: message)
        }
    }
    private var baseScrollContent: some View {
        let hasBanner = backgroundURL != nil
        let overlap = UploaderSpaceLayoutPolicy.bannerAvatarOverlapOffset(hasBanner: hasBanner)
        return ScrollView {
            VStack(spacing: 0) {
                if hasBanner {
                    Color.clear.frame(height: max(visibleBannerHeight - overlap, 0)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 18) {
                    UploaderSpaceHeaderView(
                        owner: owner,
                        viewModel: viewModel,
                        horizontalInset: effectiveHorizontalInset,
                        hasBanner: hasBanner,
                        isBlockedFromRecommendations: isBlockedFromRecommendations,
                        onSelectVideosSection: {
                            guard viewModel.spaceSections.contains(.videos) else { return }
                            Haptics.light()
                            selectedSection = .videos
                        },
                        onUnblockRecommendations: {
                            if isBlockedFromRecommendations { toggleRecommendBlock() }
                        }
                    ).padding(.top, hasBanner ? 0 : 12).adaptiveReadableWidth(
                        maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
                    if usesDuoVerticalBar && !isPresentedInSheet {
                        Picker("空间内容", selection: $selectedSection) {
                            ForEach(viewModel.spaceSections) { section in Text(section.title).tag(section) }
                        }.pickerStyle(.segmented).padding(.horizontal, effectiveHorizontalInset)
                            .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
                            .accessibilityIdentifier("uploader.space.sections")
                    }
                    selectedContent
                }.padding(.trailing, trailingChromeClearance).padding(.bottom, 24)
                    .contentStateCanvasStyle(.standard)
                    .background(alignment: .top) {
                        Color(.systemBackground).padding(.top, overlap)
                    }
            }
        }.onScrollGeometryChange(for: UploaderScrollSample.self) { geometry in
            UploaderScrollSample.quantized(
                offset: geometry.contentOffset.y + geometry.contentInsets.top, hasBanner: backgroundURL != nil)
        } action: { _, sample in
            if sample.showsScrolledTitle != showsScrolledTitle {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    showsScrolledTitle = sample.showsScrolledTitle
                }
            }
            if abs(sample.pullOffset - bannerPullOffset) > 0.5 || (sample.pullOffset == 0 && bannerPullOffset != 0) {
                bannerPullOffset = sample.pullOffset
            }
        }.defersRemoteImageLoadsDuringFastScroll().duoCoverFullWidthContainer().nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false).onAdaptiveViewportChange(.grid) { geometry in
            let rounded = CGSize(width: geometry.safeSize.width, height: geometry.safeSize.height.rounded(.down))
            if abs(rounded.width - containerSize.width) > 0.5 || abs(rounded.height - containerSize.height) > 0.5 {
                containerSize = rounded
            }
            if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                trailingChromeClearance = geometry.trailingChromeClearance
            }
        }
    }
    @ViewBuilder private var selectedContent: some View {
        switch selectedSection {
        case .home:
            UploaderSpaceOverviewContent(
                viewModel: viewModel, metrics: metrics, containerWidth: contentWidth,
                onActionFeedback: { isSuccess, message in
                    presentActionFeedback(isSuccess: isSuccess, message: message)
                }
            ) {
                selectedSection = $0
            }.adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
        case .videos:
            UploaderVideosSection(
                viewModel: viewModel, metrics: metrics,
                onActionFeedback: { isSuccess, message in
                    presentActionFeedback(isSuccess: isSuccess, message: message)
                }
            ).adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
        case .dynamics:
            UploaderDynamicsSection(
                api: dependencies.api, viewModel: viewModel, contentWidth: dynamicsContentWidth,
                horizontalInset: effectiveHorizontalInset
            ).adaptiveReadableWidth()
        case .favorites:
            ownFavoritesContent.adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
        case .bangumi: ownBangumiContent.adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
        }
    }
    private func refreshSelectedSection() async {
        switch selectedSection {
        case .home:
            await viewModel.loadSpaceOverview(force: true)
            await viewModel.loadFavoriteFolderPreviews(
                folderIDs: Array((viewModel.favoritePreview?.items ?? []).prefix(2)).map(\.folder.id), force: true)
        case .videos: await viewModel.refreshActiveSubmissionCategory()
        case .dynamics: await viewModel.refreshDynamics()
        case .favorites:
            await viewModel.loadOwnSpaceFavorites(force: true, requiresCompleteList: true)
            await viewModel.loadFavoriteFolderPreviews(
                folderIDs: (viewModel.ownSpaceFavorites?.items ?? []).map(\.folder.id), force: true)
        case .bangumi: await viewModel.loadOwnBangumiList(force: true)
        }
    }
    private var ownFavoritesContent: some View {
        let items = viewModel.ownSpaceFavorites?.items ?? []
        return LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(items, id: \.folder.id) { item in
                UploaderFavoriteFolderPreviewCard(item: item, viewModel: viewModel, containerWidth: contentWidth)
            }
            ownLibraryStatus("收藏", state: viewModel.ownSpaceFavoritesState, isEmpty: items.isEmpty) {
                await viewModel.loadOwnSpaceFavorites(force: true, requiresCompleteList: true)
            }
        }.padding(.horizontal, effectiveHorizontalInset).task(id: items.map(\.folder.id)) {
            await viewModel.loadFavoriteFolderPreviews(folderIDs: items.map(\.folder.id))
        }
    }
    private var ownBangumiContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !viewModel.ownBangumiItems.isEmpty {
                UploaderSpaceBangumiGrid(items: viewModel.ownBangumiItems, containerWidth: contentWidth) { seasonID in
                    await viewModel.loadMoreOwnBangumiIfNeeded(seasonID: seasonID)
                }
            }
            ownLibraryStatus("追番", state: viewModel.ownBangumiListState, isEmpty: viewModel.ownBangumiItems.isEmpty) {
                await viewModel.loadOwnBangumiList(force: true)
            }
            if viewModel.ownBangumiLoadMoreState.isLoading {
                InlineLoadingStateView(title: "正在加载更多追番")
            } else if case .failed(let message) = viewModel.ownBangumiLoadMoreState {
                ErrorStateView(title: "更多追番加载失败", message: message) { Task { await viewModel.loadMoreOwnBangumi() } }
            } else if viewModel.ownBangumiHasMore {
                Button {
                    Task { await viewModel.loadMoreOwnBangumi() }
                } label: {
                    Text("加载更多追番").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(appTintColor)
            }
        }.padding(.horizontal, effectiveHorizontalInset)
    }
    @ViewBuilder private func ownLibraryStatus(
        _ title: String, state: LoadingState, isEmpty: Bool, retry: @escaping () async -> Void
    ) -> some View {
        if state == .idle || state.isLoading {
            InlineLoadingStateView(title: "正在加载\(title)")
        } else if case .failed(let message) = state {
            ErrorStateView(title: "\(title)加载失败", message: message) { Task { await retry() } }
        } else if isEmpty {
            EmptyStateView(
                title: "暂无\(title)", systemImage: title == "收藏" ? "folder" : "play.rectangle", message: "下拉刷新后再试。"
            ).frame(maxWidth: .infinity)
        }
    }
}

private struct UploaderSpaceOverviewContent: View {
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var viewModel: UploaderViewModel
    let metrics: HomeFeedLayoutMetrics
    var containerWidth: CGFloat = 390
    var onActionFeedback: ((Bool, String) -> Void)? = nil
    let showSection: (UploaderSpaceSection) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if case .failed(let message) = viewModel.spaceOverviewState {
                ErrorStateView(title: "主页概览加载失败", message: message) {
                    Task { await viewModel.loadSpaceOverview(force: true) }
                }.padding(.horizontal, metrics.feedHorizontalPadding)
            }
            if let overview = viewModel.spaceOverview {
                videoSection(
                    "投稿", group: overview.archive, defaultMID: viewModel.seedOwner.mid, limit: 4, showMore: true)
            }
            favoritesSection
            if let overview = viewModel.spaceOverview {
                videoSection(
                    "最近点赞的视频", group: overview.likes, defaultMID: 0, limit: 2, isPublic: overview.privacy?.likesVisible)
                videoSection(
                    "最近投币的视频", group: overview.coins, defaultMID: 0, limit: 2, isPublic: overview.privacy?.coinsVisible)
            }
            bangumiSection
            if let overview = viewModel.spaceOverview {
                if !overview.hasPreviewContent && !viewModel.isOwnSpace {
                    EmptyStateView(title: "暂无内容概览", systemImage: "person.crop.rectangle", message: "可切换到动态或投稿查看公开内容。")
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, metrics.feedHorizontalPadding)
                }
            } else if viewModel.spaceOverviewState.isLoading {
                HomeFeedSkeletonSection(metrics: metrics)
            }
        }
    }
    @ViewBuilder private func videoSection(
        _ title: String, group: UploaderSpaceVideoGroup?, defaultMID: Int, limit: Int, isPublic: Bool? = nil,
        showMore: Bool = false
    ) -> some View {
        let videos = group?.items.compactMap { $0.video(defaultMID: defaultMID) } ?? []
        if !videos.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                heading(title, count: group?.count, isPublic: isPublic, moreSection: showMore ? .videos : nil)
                LazyVGrid(columns: metrics.feedColumns, spacing: metrics.feedSpacing) {
                    ForEach(Array(videos.prefix(limit).enumerated()), id: \.offset) { _, video in
                        VideoRouteLink(video) {
                            HomeFeedVideoCardLabel(
                                metrics: metrics, display: viewModel.cachedVideoCardDisplayModel(for: video),
                                showsAuthorIdentity: false, usesGenericAuthorIcon: false)
                        }.searchVideoContextMenu(
                            video: video,
                            showsOwnerAction: video.owner?.mid != viewModel.seedOwner.mid,
                            showsWatchLaterAction: true,
                            onActionFeedback: onActionFeedback)
                    }
                }.id(metrics.feedColumns.count)
            }.padding(.horizontal, metrics.feedHorizontalPadding)
        }
    }
    private func heading(_ title: String, count: Int?, isPublic: Bool? = nil, moreSection: UploaderSpaceSection? = nil)
        -> some View
    {
        HStack {
            Text(title).font(.headline)
            if let count { Text(BiliFormatters.compactCount(count)).monospacedDigit().foregroundStyle(.secondary) }
            if viewModel.isOwnSpace, isPublic == false {
                Image(systemName: "eye.slash").foregroundStyle(.secondary).accessibilityLabel("仅自己可见")
            }
            Spacer(minLength: 0)
            if let section = moreSection {
                let moreLabel = HStack(spacing: 3) {
                    Text("查看更多")
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }.font(.subheadline).padding(.vertical, 8).padding(.leading, 8)
                    .frame(minHeight: UploaderSpaceLayoutPolicy.minimumInteractiveHeight)
                    .contentShape(Rectangle())
                if viewModel.spaceSections.contains(section) {
                    Button {
                        Haptics.light()
                        showSection(section)
                    } label: {
                        moreLabel
                    }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("查看全部\(title)")
                } else if section == .favorites || section == .bangumi {
                    NavigationLink(
                        value: UploaderSpaceLibraryRoute(
                            owner: viewModel.seedOwner, kind: section == .favorites ? .favorites : .bangumi)
                    ) {
                        moreLabel.foregroundStyle(.secondary)
                    }.buttonStyle(.plain).accessibilityLabel("查看全部\(title)")
                }
            }
        }
    }
    @ViewBuilder private var favoritesSection: some View {
        let favorites = viewModel.favoritePreview
        let hasItems = favorites?.items.contains(where: { $0.folder.id > 0 }) == true
        if let favorites, hasItems {
            let previewIDs = Array(favorites.items.prefix(2)).map(\.folder.id)
            VStack(alignment: .leading, spacing: 12) {
                heading(
                    "收藏", count: favorites.count, isPublic: viewModel.spaceOverview?.privacy?.favoritesVisible,
                    moreSection: .favorites)
                ForEach(Array(favorites.items.prefix(2).enumerated()), id: \.offset) { _, item in
                    if item.folder.id > 0 {
                        UploaderFavoriteFolderPreviewCard(
                            item: item, viewModel: viewModel, containerWidth: containerWidth)
                    }
                }
            }.padding(.horizontal, metrics.feedHorizontalPadding).task(id: previewIDs) {
                await viewModel.loadFavoriteFolderPreviews(folderIDs: previewIDs)
            }
        }
        moduleStatus(
            "收藏", hasItems: hasItems, state: viewModel.ownSpaceFavoritesState,
            decodingFailed: viewModel.spaceOverview?.favoritesDecodingFailed == true
        ) { await viewModel.loadOwnSpaceFavorites(force: true) }
    }
    @ViewBuilder private var bangumiSection: some View {
        let items = viewModel.bangumiPreview?.items.filter { $0.seasonID != nil } ?? []
        let previewCount = UploaderSpaceLayoutPolicy.bangumiGridColumnCount(
            containerWidth: containerWidth, isDuoUnfolded: isDuoUnfoldedInnerDisplay,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                heading(
                    "追番", count: viewModel.bangumiPreview?.count,
                    isPublic: viewModel.spaceOverview?.privacy?.bangumiVisible, moreSection: .bangumi)
                UploaderSpaceBangumiGrid(items: Array(items.prefix(previewCount)), containerWidth: containerWidth)
            }.padding(.horizontal, metrics.feedHorizontalPadding)
        }
        moduleStatus(
            "追番", hasItems: !items.isEmpty, state: viewModel.ownSpaceBangumiState,
            decodingFailed: viewModel.spaceOverview?.bangumiDecodingFailed == true
        ) { await viewModel.loadOwnSpaceBangumi(force: true) }
    }
    @ViewBuilder private func moduleStatus(
        _ title: String, hasItems: Bool, state: LoadingState, decodingFailed: Bool, retry: @escaping () async -> Void
    ) -> some View {
        if viewModel.isOwnSpace {
            if case .failed(let message) = state {
                ErrorStateView(title: "\(title)加载失败", message: message) { Task { await retry() } }.padding(
                    .horizontal, metrics.feedHorizontalPadding)
            } else if !hasItems, state == .loaded {
                VStack(alignment: .leading, spacing: 8) {
                    heading(title, count: 0)
                    Text("暂无\(title)").font(.subheadline).foregroundStyle(.secondary)
                }.padding(.horizontal, metrics.feedHorizontalPadding)
            } else if !hasItems, state.isLoading {
                ProgressView("正在加载\(title)").frame(maxWidth: .infinity)
            }
        } else if decodingFailed {
            Text("\(title)数据暂时无法解析，请刷新重试。").font(.subheadline).foregroundStyle(.secondary).padding(
                .horizontal, metrics.feedHorizontalPadding)
        }
    }
}

private struct UploaderStickyAuthorPrincipalView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    let owner: VideoOwner
    @ObservedObject var viewModel: UploaderViewModel
    let isVisible: Bool

    private var displayName: String { viewModel.profile?.card?.name ?? owner.name }
    private var showsCompactFollowButton: Bool {
        !viewModel.isOwnSpace && viewModel.canChangeRelation && viewModel.profile?.following != nil && owner.mid > 0
    }

    var body: some View {
        HStack(spacing: 8) {
            AvatarRemoteImage(urlString: viewModel.profile?.card?.face ?? owner.face, pixelSize: 84) {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
            }
            .frame(width: 26, height: 26)
            .clipShape(Circle())
            .overlay { Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
            .accessibilityHidden(true)

            Text(displayName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            if showsCompactFollowButton {
                compactFollowButton
            }
        }
        .opacity(isVisible ? 1 : 0)
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
        .accessibilityIdentifier("uploader.space.stickyPrincipal")
    }

    @ViewBuilder private var compactFollowButton: some View {
        let label = Group {
            if viewModel.isMutatingFollow {
                ProgressView().controlSize(.mini)
            } else {
                Text(viewModel.isFollowing ? "已关注" : "关注")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 4)

        if viewModel.isFollowing {
            Button(action: toggleFollow) { label }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .buttonBorderShape(.capsule)
                .tint(appTintColor)
                .disabled(viewModel.isMutatingFollow)
                .accessibilityLabel("取消关注 \(displayName)")
        } else {
            Button(action: toggleFollow) { label }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .buttonBorderShape(.capsule)
                .tint(appTintFillColor)
                .disabled(viewModel.isMutatingFollow)
                .accessibilityLabel("关注 \(displayName)")
        }
    }

    private func toggleFollow() {
        Task { if await viewModel.toggleFollow() { Haptics.success() } else { Haptics.light() } }
    }
}

struct UploaderSpaceHeaderView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let owner: VideoOwner
    @ObservedObject var viewModel: UploaderViewModel
    var horizontalInset: CGFloat = LibraryStore.regularPageHorizontalInset
    var hasBanner: Bool = false
    var isBlockedFromRecommendations: Bool = false
    var onSelectVideosSection: (() -> Void)? = nil
    var onUnblockRecommendations: (() -> Void)? = nil
    @State private var isBioExpanded = false
    private var card: UploaderCard? { viewModel.profile?.card }
    private var overview: UploaderSpaceOverview? { viewModel.spaceOverview }
    private var displayName: String { card?.name ?? owner.name }
    private var statColumnCount: Int {
        UploaderSpaceLayoutPolicy.statGridColumnCount(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom, spacing: 12) {
                    AvatarRemoteImage(urlString: card?.face ?? owner.face, pixelSize: 240) {
                        Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
                    }
                    .frame(width: 76, height: 76)
                    .clipShape(Circle())
                    .overlay {
                        if hasBanner {
                            Circle().strokeBorder(Color(.systemBackground), lineWidth: 3)
                        } else {
                            Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                        }
                    }
                    .accessibilityHidden(true)

                    Spacer(minLength: 8)

                    headerTrailingAction
                        .padding(.bottom, 2)
                }

                VStack(alignment: .leading, spacing: 5) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 6) {
                            Text(displayName)
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            inlineIdentityBadges
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(displayName)
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            if overview?.level != nil || (overview?.vipLabel?.isEmpty == false) {
                                PlaybackSettingsWrappingFlowLayout(spacing: 6, rowSpacing: 5) {
                                    inlineIdentityBadges
                                }
                            }
                        }
                    }

                    if hasSecondaryMetaLine {
                        secondaryMetaLine
                    }
                }

                if let sign = card?.sign?.trimmingCharacters(in: .whitespacesAndNewlines), !sign.isEmpty {
                    collapsibleBioSection(sign)
                }

                if isBlockedFromRecommendations, !viewModel.isOwnSpace {
                    HStack(spacing: 8) {
                        Label("已屏蔽该 UP 主的首页推荐", systemImage: "hand.raised.slash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        if let onUnblockRecommendations {
                            Button("恢复", action: onUnblockRecommendations)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(appTintColor)
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }.padding(.horizontal, horizontalInset)

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: statColumnCount),
                spacing: 10
            ) {
                statItem("粉丝", value: viewModel.followerCount ?? card?.fans)
                statItem("关注", value: viewModel.followingCount ?? card?.attention)
                statItem("获赞", value: viewModel.likeCount)
                interactiveVideosStatItem(
                    value: viewModel.archiveCount ?? (viewModel.videos.isEmpty ? nil : viewModel.videos.count))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, horizontalInset)

            if let message = viewModel.followMessage, !message.isEmpty {
                Label(message, systemImage: viewModel.isFollowing ? "checkmark.circle.fill" : "info.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(viewModel.isFollowing ? appTintColor : Color.secondary)
                    .padding(.horizontal, horizontalInset)
            }
            if case .failed(let message) = viewModel.profileState {
                HStack(spacing: 10) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button {
                        Haptics.light()
                        Task { await viewModel.loadInitial() }
                    } label: {
                        Text("重试").font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: UploaderSpaceLayoutPolicy.minimumInteractiveHeight)
                    }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(appTintColor)
                }.padding(.horizontal, horizontalInset)
            }
        }
        .onChange(of: viewModel.followMessage) { _, message in
            if let message, !message.isEmpty {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }

    @ViewBuilder private var headerTrailingAction: some View {
        if viewModel.isOwnSpace {
            Text("我的个人空间")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color(.secondarySystemFill), in: Capsule())
        } else if viewModel.profile?.following == nil, viewModel.canChangeRelation {
            Button {
                Haptics.light()
                Task { await viewModel.loadViewerRelation(force: true) }
            } label: {
                if viewModel.viewerRelationState.isLoading {
                    ProgressView().frame(minHeight: UploaderSpaceLayoutPolicy.minimumInteractiveHeight)
                } else {
                    Text("重新获取关注状态").font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: UploaderSpaceLayoutPolicy.minimumInteractiveHeight)
                        .contentShape(Rectangle())
                }
            }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(appTintColor)
                .disabled(viewModel.viewerRelationState.isLoading)
        } else {
            UploaderFollowButton(owner: owner, viewModel: viewModel).disabled(
                !viewModel.canChangeRelation || viewModel.profile?.following == nil
                    || viewModel.profileState.isLoading)
        }
    }

    @ViewBuilder private var inlineIdentityBadges: some View {
        if let level = overview?.level {
            Text("LV\(level)")
                .font(.caption2.weight(.semibold)).monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Color(.tertiarySystemFill), in: Capsule())
        }
        if let vip = overview?.vipLabel, !vip.isEmpty {
            Text(vip)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(softBadgeTextColor)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(appTintColor.opacity(0.12), in: Capsule())
        }
    }

    private var hasSecondaryMetaLine: Bool {
        (overview?.verification?.isEmpty == false) || (overview?.location?.isEmpty == false)
    }

    @ViewBuilder private var secondaryMetaLine: some View {
        let verification = overview?.verification?.trimmingCharacters(in: .whitespacesAndNewlines)
        let location = overview?.location?.trimmingCharacters(in: .whitespacesAndNewlines)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let verification, !verification.isEmpty {
                Image(systemName: "checkmark.seal.fill")
                    .font(.caption2)
                    .foregroundStyle(appTintColor)
                    .accessibilityHidden(true)
                Text(verification)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let location, !location.isEmpty {
                if let verification, !verification.isEmpty {
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Text(location)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func collapsibleBioSection(_ sign: String) -> some View {
        let canExpand = UploaderSpaceLayoutPolicy.shouldOfferBioExpansion(for: sign)
        VStack(alignment: .leading, spacing: 4) {
            Text(sign)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(canExpand && !isBioExpanded ? UploaderSpaceLayoutPolicy.collapsedBioLineLimit : nil)
                .fixedSize(horizontal: false, vertical: true)
            if canExpand {
                Button {
                    Haptics.light()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        isBioExpanded.toggle()
                    }
                } label: {
                    Text(isBioExpanded ? "收起简介" : "展开简介")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appTintColor)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("uploader.header.bioToggle")
            }
        }
    }

    private func statItem(_ title: String, value: Int?) -> some View {
        let countText = BiliFormatters.compactCount(value)
        return VStack(alignment: .center, spacing: 3) {
            Text(countText).font(.subheadline.weight(.bold)).monospacedDigit()
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .center).accessibilityElement(children: .combine).accessibilityLabel(
            value == nil ? "\(title) 暂无数据" : "\(title) \(countText)")
    }

    @ViewBuilder private func interactiveVideosStatItem(value: Int?) -> some View {
        let countText = BiliFormatters.compactCount(value)
        if let onSelectVideosSection {
            Button(action: onSelectVideosSection) {
                VStack(alignment: .center, spacing: 3) {
                    Text(countText).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(.primary)
                    HStack(spacing: 2) {
                        Text("投稿")
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).accessibilityHidden(true)
                    }
                    .font(.caption2)
                    .foregroundStyle(appTintColor)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(value == nil ? "投稿 暂无数据，轻点查看投稿" : "投稿 \(countText)，轻点查看投稿")
            .accessibilityIdentifier("uploader.header.stat.videos")
        } else {
            statItem("投稿", value: value)
        }
    }
}

struct UploaderFollowButton: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    let owner: VideoOwner
    @ObservedObject var viewModel: UploaderViewModel
    var body: some View {
        Group {
            if viewModel.isFollowing {
                Button(action: toggleFollow) { label }.buttonStyle(.bordered).tint(appTintColor)
            } else {
                Button(action: toggleFollow) { label }.buttonStyle(.borderedProminent).tint(appTintFillColor)
            }
        }.buttonBorderShape(.capsule)
            .frame(minHeight: UploaderSpaceLayoutPolicy.minimumInteractiveHeight, alignment: .leading)
            .contentShape(Rectangle())
            .disabled(viewModel.isMutatingFollow || owner.mid <= 0)
    }
    private var label: some View {
        HStack(spacing: 6) {
            if viewModel.isMutatingFollow {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: viewModel.isFollowing ? "checkmark" : "plus").font(.caption.weight(.bold))
            }
            Text(viewModel.isFollowing ? "已关注" : "关注").font(.subheadline.weight(.semibold))
        }.frame(minWidth: 68, minHeight: 22)
    }
    private func toggleFollow() {
        Task { if await viewModel.toggleFollow() { Haptics.success() } else { Haptics.light() } }
    }
}

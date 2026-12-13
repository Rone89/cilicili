import Combine
import SwiftUI
import UIKit

nonisolated enum PortraitFeedChromePolicy {
    /// Square and near-square sources keep the collapse button: rotating them would not enlarge the picture.
    static let landscapeAspectRatioThreshold: CGFloat = 1.05
    static let rotateSymbolName = "rectangle.portrait.rotate"
    /// The interaction column's center sits at 60% of the screen height, below the middle as in the official
    /// client.
    static let columnCenterFraction: CGFloat = 0.6
    /// Button size of the interaction column, scaled with the screen width: 44 pt on a 390 pt wide iPhone,
    /// 42 pt on the narrowest and at most 48 pt on Pro Max sizes. Symbols and gaps scale with it.
    nonisolated struct InteractionMetrics: Equatable, Sendable {
        let side, iconSize, spacing: CGFloat
        let countHeight: CGFloat
        var columnHeight: CGFloat { 4 * (side + countHeight) + 3 * spacing }
    }
    static func interactionMetrics(containerWidth: CGFloat, showsCounts: Bool = false) -> InteractionMetrics {
        let side = min(max((containerWidth * 0.113).rounded(), 40), 48)
        return InteractionMetrics(
            side: side, iconSize: (side * 0.44).rounded(),
            spacing: showsCounts ? 8 : (side * 0.36).rounded(), countHeight: showsCounts ? 17 : 0)
    }
    /// The uploader row and title stop short of the interaction column on the right.
    static let uploaderTrailingClearance: CGFloat = 60
    static func columnCenterOffset(containerHeight: CGFloat, sizing: InteractionMetrics) -> CGFloat {
        let usual = containerHeight * (columnCenterFraction - 0.5)
        guard sizing.countHeight > 0 else { return usual }
        // On short screens leave space for the bottom controls, including the seek bar.
        let availableOffset = (containerHeight - sizing.columnHeight) / 2 - 128
        return min(usual, max(0, availableOffset))
    }
    /// Official client: a landscape picture's center sits at about 41% of the screen height, not the middle.
    static let landscapePictureCenterFraction: CGFloat = 0.41
    /// How far a picture of `aspectRatio` moves up from the middle of the portrait player. Square and tall
    /// pictures stay centered; a picture never moves past the top of the container.
    static func videoLift(containerSize: CGSize, aspectRatio: CGFloat) -> CGFloat {
        guard aspectRatio.isFinite, aspectRatio > landscapeAspectRatioThreshold, containerSize.width > 1,
            containerSize.height > containerSize.width
        else { return 0 }
        let pictureHeight = containerSize.width / aspectRatio
        let lift = containerSize.height * (0.5 - landscapePictureCenterFraction)
        return max(0, min(lift, (containerSize.height - pictureHeight) / 2))
    }
    /// Room for the top controls below the status bar (14 pt padding, a 38 pt button, a 6 pt gap), kept free of
    /// danmaku.
    static let danmakuBandTopChromeHeight: CGFloat = 58
    static let danmakuBandPictureGap: CGFloat = 6
    static let danmakuBandMinimumHeight: CGFloat = 28
    /// The band between the top controls and a landscape picture, where the portrait player runs danmaku so it
    /// never covers the picture (as in the official client). Nil for square and tall pictures, or when the band
    /// is too thin for one lane; danmaku then stays over the picture.
    static func danmakuBand(containerSize: CGSize, aspectRatio: CGFloat, topSafeInset: CGFloat) -> CGRect? {
        let lift = videoLift(containerSize: containerSize, aspectRatio: aspectRatio)
        guard lift > 0 else { return nil }
        let pictureTop = (containerSize.height - containerSize.width / aspectRatio) / 2 - lift
        let top = max(topSafeInset, 0) + danmakuBandTopChromeHeight
        let bottom = pictureTop - danmakuBandPictureGap
        guard bottom - top >= danmakuBandMinimumHeight else { return nil }
        return CGRect(x: 0, y: top, width: containerSize.width, height: bottom - top)
    }
    static func aspectRatio(of image: UIImage?) -> CGFloat {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return 0 }
        return size.width / size.height
    }
    /// Leave room for the glass rim and expanded touch targets without moving other player controls.
    static let interactionTrailingInset: CGFloat = 10
}

/// Top-leading button of the portrait player for landscape sources: collapses to the regular detail page.
struct PortraitFeedCollapseButton: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    let action: () -> Void
    var body: some View {
        PlayerNativeGlassIconButton(
            systemName: "chevron.down", accessibilityLabel: "收起到视频详情",
            accessibilityIdentifier: "ui.player.portraitFeed.collapse", metrics: metrics, action: action)
    }
}

/// Uploader and title above the portrait player's progress bar, as in the official client: avatar with a follow
/// badge, name and follower count, then the title. The avatar opens the uploader's space and its badge follows;
/// a title longer than two lines expands on a tap. The rest lets swipes and taps reach the player underneath.
struct PortraitFeedUploaderRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: VideoDetailDescriptionRenderStore
    @ObservedObject var interactionStore: VideoDetailInteractionRenderStore
    let onFollow: () -> Void
    let onOpenSpace: (VideoOwner) -> Void
    /// Swipes that start on an expandable title still page between videos.
    var pagingGestures: PlayerSurfacePortraitFeedGestures?
    var maximumExpandedTitleHeight: CGFloat = PortraitFeedTitleExpansion.maximumExpandedHeight(containerHeight: 844)
    var onTitleExpansionChanged: (Bool) -> Void = { _ in }
    var body: some View {
        let content = PortraitFeedUploaderRowContent(
            owner: store.owner, fanCountText: store.fanCountText, title: store.titleText,
            notice: store.contentNoticeText)
        if content.isVisible {
            VStack(alignment: .leading, spacing: 8) {
                if let owner = content.uploader {
                    HStack(spacing: 10) {
                        avatar(owner)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(owner.name).font(.body.weight(.semibold)).lineLimit(1)
                            if let followerText = content.followerText {
                                Text(followerText).font(.footnote.monospacedDigit()).opacity(0.85).lineLimit(1)
                            }
                        }.allowsHitTesting(false)
                    }
                }
                if let title = content.title {
                    PortraitFeedExpandableTitle(
                        title: title, videoIdentity: store.videoIdentity,
                        maximumExpandedHeight: maximumExpandedTitleHeight, pagingGestures: pagingGestures,
                        onExpansionChanged: onTitleExpansionChanged)
                }
                if let notice = content.notice {
                    // As in the official client: an info mark and the notice, e.g. 含AI生成内容.
                    HStack(spacing: 4) {
                        Image(systemName: "info.circle").font(.footnote)
                        Text(notice).font(.footnote).lineLimit(1)
                    }.opacity(0.8).allowsHitTesting(false).accessibilityElement(children: .combine)
                        .accessibilityIdentifier("ui.player.portraitFeed.contentNotice")
                }
            }.padding(.trailing, PortraitFeedChromePolicy.uploaderTrailingClearance)
                .biliLiquidGlassForeground(shadowOpacity: 0.45)
                .animation(
                    reduceMotion ? nil : .smooth(duration: 0.2), value: interactionStore.interactionState.isFollowing)
                .accessibilityElement(children: .contain).accessibilityIdentifier("ui.player.portraitFeed.uploader")
        }
    }
    private func avatar(_ owner: VideoOwner) -> some View {
        let isFollowing = interactionStore.interactionState.isFollowing
        return Button {
            onOpenSpace(owner)
        } label: {
            PlaybackDetailOwnerAvatarImage(
                urlString: owner.face?.normalizedBiliURL(), side: PortraitFeedUploaderRowContent.avatarSide,
                pixelSize: 120, showsShadow: true, showsBorder: true
            ).frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(owner.name).accessibilityHint("打开 UP 主的个人空间")
            .accessibilityValue(isFollowing ? "已关注" : "未关注")
            .accessibilityIdentifier("ui.player.portraitFeed.uploaderSpace")
            .overlay(alignment: .bottomTrailing) {
                if !isFollowing {
                    Button(action: onFollow) {
                        ZStack {
                            Circle().fill(appTintColor)
                            Image(systemName: "plus").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                        }.frame(width: 17, height: 17)
                            .overlay { Circle().stroke(Color.black.opacity(0.35), lineWidth: 1) }
                            .frame(width: 30, height: 30).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(interactionStore.isMutatingFollow)
                        .offset(x: 9, y: 9).transition(.scale.combined(with: .opacity))
                        .accessibilityLabel("关注 \(owner.name)").accessibilityIdentifier("ui.player.portraitFeed.follow")
                }
            }
    }
}

/// Expansion of the portrait player's title. It shows two lines; a longer title expands on a tap and collapses on
/// another tap or when the player moves to another video. A title that fits stays plain text.
nonisolated struct PortraitFeedTitleExpansion: Equatable, Sendable {
    static let collapsedLineLimit = 2
    private(set) var videoIdentity: String?
    private(set) var isExpanded = false
    /// The whole title needs more than two lines at the current width.
    private(set) var isTruncated = false
    /// Only a long or expanded title takes touches; any other title leaves them to the player.
    var isInteractive: Bool { isTruncated || isExpanded }
    /// Another video always starts collapsed. Returns true when an expanded title collapsed.
    @discardableResult mutating func sync(videoIdentity: String) -> Bool {
        guard self.videoIdentity != videoIdentity else { return false }
        self.videoIdentity = videoIdentity
        let wasExpanded = isExpanded
        isExpanded = false
        isTruncated = false
        return wasExpanded
    }
    /// Heights of the whole title and of its two-line form at the same width.
    mutating func updateMeasurement(fullHeight: CGFloat, collapsedHeight: CGFloat) {
        isTruncated = Self.isTruncated(fullHeight: fullHeight, collapsedHeight: collapsedHeight)
    }
    static func isTruncated(fullHeight: CGFloat, collapsedHeight: CGFloat) -> Bool {
        fullHeight.isFinite && collapsedHeight > 0 && fullHeight - collapsedHeight > 1
    }
    /// Returns true when the state changed. A title that fits in two lines never expands.
    @discardableResult mutating func toggle() -> Bool {
        guard isInteractive else { return false }
        isExpanded.toggle()
        return true
    }
    /// Tallest an expanded title grows before it scrolls: a quarter of the screen, kept between 120 and 260 pt so
    /// it stays clear of the interaction column and leaves the progress bar where it is.
    static func maximumExpandedHeight(containerHeight: CGFloat) -> CGFloat {
        guard containerHeight.isFinite, containerHeight > 0 else { return 120 }
        return min(max((containerHeight * 0.25).rounded(), 120), 260)
    }
}

/// The portrait player's title. Taps on a long title expand or collapse it; a vertical swipe on it still pages,
/// unless the expanded title is tall enough to scroll.
struct PortraitFeedExpandableTitle: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let videoIdentity: String
    let maximumExpandedHeight: CGFloat
    let pagingGestures: PlayerSurfacePortraitFeedGestures?
    let onExpansionChanged: (Bool) -> Void
    @State private var expansion = PortraitFeedTitleExpansion()
    @State private var fullHeight: CGFloat = 0
    @State private var collapsedHeight: CGFloat = 0
    @State private var dragMode = DragMode.undecided
    @GestureState private var isDragging = false
    private enum DragMode { case undecided, paging, ignored }
    private var isScrollable: Bool { expansion.isExpanded && fullHeight > maximumExpandedHeight }
    var body: some View {
        let isScrollable = self.isScrollable
        titleContent(isScrollable: isScrollable)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topLeading) { measurement }
            .contentShape(Rectangle())
            .onTapGesture { toggle() }
            .simultaneousGesture(pagingDrag, including: isScrollable || pagingGestures == nil ? .subviews : .all)
            .allowsHitTesting(expansion.isInteractive)
            .onAppear { syncVideo() }
            .onChange(of: videoIdentity) { _, _ in syncVideo() }
            .onChange(of: isDragging) { _, dragging in
                guard !dragging else { return }
                // A drag that ends normally resets `dragMode` in `onEnded`; one cancelled by the system does not.
                Task { @MainActor in
                    await Task.yield()
                    guard !isDragging, dragMode != .undecided else { return }
                    if dragMode == .paging { pagingGestures?.onPagingEnded(0, 0, true) }
                    dragMode = .undecided
                }
            }
            .onDisappear {
                if expansion.isExpanded { onExpansionChanged(false) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(expansion.isInteractive ? .isButton : [])
            .accessibilityHint(expansion.isInteractive ? (expansion.isExpanded ? "收起标题" : "展开完整标题") : "")
            .accessibilityAction { toggle() }
            .accessibilityIdentifier("ui.player.portraitFeed.title")
    }
    @ViewBuilder private func titleContent(isScrollable: Bool) -> some View {
        if isScrollable {
            ScrollView(.vertical) {
                titleText(lineLimit: nil)
            }.frame(height: maximumExpandedHeight).scrollBounceBehavior(.basedOnSize)
                .accessibilityIdentifier("ui.player.portraitFeed.titleScroll")
        } else {
            titleText(lineLimit: expansion.isExpanded ? nil : PortraitFeedTitleExpansion.collapsedLineLimit)
        }
    }
    private func titleText(lineLimit: Int?) -> some View {
        Text(title).font(.body).lineLimit(lineLimit).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
    /// The whole title and its two-line form, measured at the row's width without being drawn.
    private var measurement: some View {
        ZStack(alignment: .topLeading) {
            titleText(lineLimit: nil).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                fullHeight = height
                expansion.updateMeasurement(fullHeight: fullHeight, collapsedHeight: collapsedHeight)
            }
            titleText(lineLimit: PortraitFeedTitleExpansion.collapsedLineLimit)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    collapsedHeight = height
                    expansion.updateMeasurement(fullHeight: fullHeight, collapsedHeight: collapsedHeight)
                }
        }.hidden().allowsHitTesting(false).accessibilityHidden(true)
    }
    private var pagingDrag: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                guard let pagingGestures else { return }
                if dragMode == .undecided {
                    let translation = value.translation
                    dragMode =
                        abs(translation.height) > abs(translation.width) && pagingGestures.onPagingBegan()
                        ? .paging : .ignored
                }
                if dragMode == .paging { pagingGestures.onPagingChanged(value.translation.height) }
            }
            .onEnded { value in
                if dragMode == .paging {
                    pagingGestures?.onPagingEnded(value.translation.height, value.velocity.height, false)
                }
                dragMode = .undecided
            }
    }
    private func syncVideo() {
        let wasExpanded = expansion.isExpanded
        expansion.sync(videoIdentity: videoIdentity)
        expansion.updateMeasurement(fullHeight: fullHeight, collapsedHeight: collapsedHeight)
        if wasExpanded, !expansion.isExpanded { onExpansionChanged(false) }
    }
    private func toggle() {
        var didChange = false
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) { didChange = expansion.toggle() }
        if didChange { onExpansionChanged(expansion.isExpanded) }
    }
}

/// What the uploader row shows. An unknown follower count ("粉丝 -", before the profile loads) is left out.
nonisolated struct PortraitFeedUploaderRowContent: Equatable {
    static let avatarSide: CGFloat = 40
    let uploader: VideoOwner?
    let followerText: String?
    let title: String?
    let notice: String?
    init(owner: VideoOwner?, fanCountText: String, title: String, notice: String? = nil) {
        let hasName = owner.map { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty } ?? false
        uploader = hasName ? owner : nil
        let isKnown = !fanCountText.isEmpty && !fanCountText.hasSuffix("-")
        followerText = isKnown && uploader != nil ? fanCountText : nil
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = trimmedTitle.isEmpty ? nil : trimmedTitle
        let trimmedNotice = notice?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.notice = trimmedNotice.isEmpty ? nil : trimmedNotice
    }
    var isVisible: Bool { uploader != nil || title != nil || notice != nil }
}

/// Use the video's aggregate statistics, not the signed-in user's interaction state.
nonisolated struct PortraitFeedInteractionCounts: Equatable {
    let likes, replies, coins, favorites: String

    init?(enabled: Bool, stat: VideoStat?) {
        guard enabled else { return nil }
        func display(_ total: Int?) -> String {
            guard let total, total >= 0 else { return "–" }
            return BiliFormatters.compactCount(total)
        }
        likes = display(stat?.like)
        replies = display(stat?.reply)
        coins = display(stat?.coin)
        favorites = display(stat?.favorite)
    }
}

/// Right-side column of the portrait player. Each button uses its detail-page action.
struct PortraitFeedInteractionColumn: View {
    @ObservedObject var store: VideoDetailInteractionRenderStore
    let counts: PortraitFeedInteractionCounts?
    let onLike: () -> Void
    let onComment: () -> Void
    let onCoin: () -> Void
    let onFavorite: () -> Void
    var body: some View {
        let state = store.interactionState
        GeometryReader { proxy in
            let sizing = PortraitFeedChromePolicy.interactionMetrics(
                containerWidth: proxy.size.width, showsCounts: counts != nil)
            VStack(spacing: sizing.spacing) {
                PortraitFeedInteractionButton(
                    sizing: sizing, count: counts?.likes,
                    systemName: state.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup", isActive: state.isLiked,
                    accessibilityLabel: state.isLiked ? "取消点赞" : "点赞",
                    accessibilityIdentifier: "ui.player.portraitFeed.like", isDisabled: store.isMutatingLike,
                    action: onLike)
                PortraitFeedInteractionButton(
                    sizing: sizing, count: counts?.replies, systemName: "ellipsis.bubble",
                    isActive: false, accessibilityLabel: "评论",
                    accessibilityIdentifier: "ui.player.portraitFeed.comments", isDisabled: false, action: onComment)
                PortraitFeedInteractionButton(
                    sizing: sizing, count: counts?.coins,
                    systemName: state.isCoined ? BiliCoinSymbol.filled : BiliCoinSymbol.outline,
                    isActive: state.isCoined, accessibilityLabel: state.isCoined ? "已投币" : "投币",
                    accessibilityIdentifier: "ui.player.portraitFeed.coin", isDisabled: store.isMutatingCoin,
                    action: onCoin)
                PortraitFeedInteractionButton(
                    sizing: sizing, count: counts?.favorites,
                    systemName: state.isFavorited ? "star.fill" : "star", isActive: state.isFavorited,
                    accessibilityLabel: state.isFavorited ? "已收藏" : "收藏",
                    accessibilityIdentifier: "ui.player.portraitFeed.favorite", isDisabled: store.isMutatingFavorite,
                    action: onFavorite)
            }
            .padding(.trailing, PortraitFeedChromePolicy.interactionTrailingInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .offset(y: PortraitFeedChromePolicy.columnCenterOffset(containerHeight: proxy.size.height, sizing: sizing))
        }
    }
}

struct PortraitFeedInteractionButton: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let sizing: PortraitFeedChromePolicy.InteractionMetrics
    let count: String?
    let systemName: String
    let isActive: Bool
    let accessibilityLabel, accessibilityIdentifier: String
    let isDisabled: Bool
    let action: () -> Void
    var body: some View {
        if let count {
            VStack(spacing: 0) {
                button.accessibilityValue(Text(count == "–" ? "数量暂不可用" : count))
                Text(verbatim: count)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: sizing.side, height: sizing.countHeight, alignment: .bottom)
                    .biliLiquidGlassForeground(shadowOpacity: 0.85)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        } else {
            button
        }
    }
    private var button: some View {
        let icon = Image(systemName: systemName)
            .font(.system(size: sizing.iconSize, weight: .semibold))
            .frame(width: sizing.side, height: sizing.side)
        return Button {
            Haptics.light()
            action()
        } label: {
            if isActive {
                if reduceMotion {
                    icon.foregroundStyle(appTintColor)
                } else {
                    icon.foregroundStyle(appTintColor).contentTransition(.symbolEffect(.replace))
                }
            } else if reduceMotion {
                icon.foregroundStyle(Color.white)
            } else {
                icon.foregroundStyle(Color.white).contentTransition(.symbolEffect(.replace))
            }
        }.disabled(isDisabled).biliPlayerCompactGlassCircle(metrics: metrics)
            .accessibilityLabel(accessibilityLabel).accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// Shown while the detail page is being built, so a portrait-player route never flashes the detail skeleton.
struct PortraitFeedInitialContent: View {
    let video: VideoItem
    var body: some View {
        ZStack {
            Color.black
            CachedRemoteImage(
                url: video.portraitFeedCoverURL, targetPixelSize: PortraitFeedCoverImage.targetPixelSize,
                animatesAppearance: false
            ) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Color.black
            }
            NativeLoadingIndicator().tint(.white)
        }.ignoresSafeArea().accessibilityElement(children: .ignore).accessibilityLabel("正在打开视频")
    }
}

/// Views the player surface host uses for the paging transition: the neighbor's cover that slides in, and the
/// same cover kept over the player until the switched video draws its first frame.
@MainActor final class PortraitFeedSurfacePagingViews {
    let neighborImageView = UIImageView()
    let placeholderImageView = UIImageView()
    private(set) var direction: PortraitFeedDirection?
    private var neighborBVID: String?
    private var placeholderBVID: String?
    private var images: [String: UIImage] = [:]
    private var imageOrder: [String] = []
    private var loadTasks: [String: Task<Void, Never>] = [:]
    private var firstFrameCancellable: AnyCancellable?
    private static let imageCapacity = 6
    init() {
        for view in [neighborImageView, placeholderImageView] {
            view.backgroundColor = .black
            view.contentMode = .scaleAspectFit
            view.clipsToBounds = true
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            view.isHidden = true
        }
    }
    func prepareImages(for videos: [VideoItem]) {
        videos.forEach(requestImage(for:))
    }
    func showNeighbor(_ video: VideoItem?, direction: PortraitFeedDirection?) {
        self.direction = direction
        guard let video, direction != nil else {
            hideNeighbor()
            return
        }
        neighborImageView.isHidden = false
        guard neighborBVID != video.bvid else { return }
        neighborBVID = video.bvid
        neighborImageView.image = images[video.bvid]
        requestImage(for: video)
    }
    func hideNeighbor() {
        neighborBVID = nil
        direction = nil
        neighborImageView.isHidden = true
        neighborImageView.image = nil
    }
    func showPlaceholder(for video: VideoItem) {
        firstFrameCancellable = nil
        placeholderBVID = video.bvid
        placeholderImageView.layer.removeAllAnimations()
        placeholderImageView.image = images[video.bvid]
        placeholderImageView.alpha = 1
        placeholderImageView.isHidden = false
        requestImage(for: video)
    }
    func hidePlaceholder(animated: Bool) {
        firstFrameCancellable = nil
        placeholderBVID = nil
        guard !placeholderImageView.isHidden else { return }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            placeholderImageView.isHidden = true
            placeholderImageView.image = nil
            return
        }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.placeholderImageView.alpha = 0
        } completion: { [weak self] _ in
            guard let self, self.placeholderBVID == nil else { return }
            self.placeholderImageView.isHidden = true
            self.placeholderImageView.image = nil
            self.placeholderImageView.alpha = 1
        }
    }
    /// Keeps the cover until the next player presents its first frame; a paused or failed start keeps it.
    func hidePlaceholderOnFirstFrame(of players: AnyPublisher<PlayerStateViewModel?, Never>) {
        firstFrameCancellable = players
            .compactMap { $0 }
            .map { player in player.$hasPresentedPlayback.filter { $0 }.map { _ in () }.eraseToAnyPublisher() }
            .switchToLatest()
            .first()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.hidePlaceholder(animated: true) }
    }
    func tearDown() {
        loadTasks.values.forEach { $0.cancel() }
        loadTasks.removeAll()
        firstFrameCancellable = nil
        images.removeAll()
        imageOrder.removeAll()
        hideNeighbor()
        placeholderImageView.isHidden = true
        placeholderImageView.image = nil
    }
    private func requestImage(for video: VideoItem) {
        let bvid = video.bvid
        guard images[bvid] == nil, loadTasks[bvid] == nil, let url = video.portraitFeedCoverURL else { return }
        loadTasks[bvid] = Task { [weak self] in
            let image = await RemoteImageCache.shared.load(
                url: url, scale: 1, targetPixelSize: PortraitFeedCoverImage.targetPixelSize)
            guard let self, !Task.isCancelled else { return }
            self.loadTasks[bvid] = nil
            guard let image else { return }
            self.store(image, for: bvid)
            if self.neighborBVID == bvid { self.neighborImageView.image = image }
            if self.placeholderBVID == bvid { self.placeholderImageView.image = image }
        }
    }
    private func store(_ image: UIImage, for bvid: String) {
        images[bvid] = image
        imageOrder.removeAll { $0 == bvid }
        imageOrder.append(bvid)
        while imageOrder.count > Self.imageCapacity {
            let evicted = imageOrder.removeFirst()
            if evicted != neighborBVID, evicted != placeholderBVID { images[evicted] = nil }
        }
    }
}

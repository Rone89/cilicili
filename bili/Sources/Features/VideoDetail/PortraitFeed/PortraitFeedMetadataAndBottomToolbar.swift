import CoreText
import SwiftUI
import UIKit

struct PortraitFeedUploaderRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playerBottomEdgeButtonRowInsets) private var bottomEdgeInsets
    @ObservedObject var store: VideoDetailDescriptionRenderStore
    @ObservedObject var interactionStore: VideoDetailInteractionRenderStore
    let onFollow: () -> Void
    var onFollowMID: ((Int) -> Void)? = nil
    let onOpenSpace: (VideoOwner) -> Void
    /// Swipes that start on an expandable title still page between videos.
    var pagingGestures: PlayerSurfacePortraitFeedGestures?
    var maximumExpandedTitleHeight: CGFloat = PortraitFeedTitleExpansion.maximumExpandedHeight(containerHeight: 844)
    var onTitleExpansionChanged: (Bool) -> Void = { _ in }
    var body: some View {
        let coAuthors = VideoDetailCoAuthorStripPolicy.resolvedMembers(
            staff: store.staffMembers, primaryOwner: store.owner)
        let content = PortraitFeedUploaderRowContent(
            owner: store.owner, fanCountText: store.fanCountText, title: store.titleText,
            notice: store.contentNoticeText)
        if content.isVisible || !coAuthors.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if coAuthors.count >= 2 {
                    let interaction = interactionStore.interactionState
                    let primaryOwnerMID = store.owner?.mid
                    VideoDetailCoAuthorStripView(
                        members: coAuthors,
                        primaryOwnerMID: primaryOwnerMID,
                        currentUserMID: store.currentUserMID,
                        style: .portrait,
                        leadingBleedInset: bottomEdgeInsets.leading,
                        trailingBleedInset: bottomEdgeInsets.trailing + PortraitFeedChromePolicy.uploaderTrailingClearance,
                        isFollowing: { mid in
                            interaction.isFollowing(mid: mid, primaryOwnerMID: primaryOwnerMID)
                        },
                        isMutatingFollow: { mid in
                            interactionStore.mutatingFollowMIDs.contains(mid)
                                || (mid == primaryOwnerMID && interactionStore.isMutatingFollow)
                        },
                        onFollowMID: { mid in
                            if let onFollowMID {
                                onFollowMID(mid)
                            } else if mid == primaryOwnerMID {
                                onFollow()
                            }
                        },
                        onOpenSpace: onOpenSpace
                    )
                } else if let owner = content.uploader {
                    let isFollowing = interactionStore.interactionState.isFollowing
                    HStack(spacing: 10) {
                        ownerAvatarMenu(owner: owner, isFollowing: isFollowing)

                        Button {
                            onOpenSpace(owner)
                        } label: {
                            Text(owner.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .lineLimit(1)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(owner.name)
                        .accessibilityHint("打开 UP 主的个人空间")
                        .accessibilityValue(isFollowing ? "已关注" : "未关注")
                        .accessibilityIdentifier("ui.player.portraitFeed.uploaderSpace")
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
                    }.foregroundStyle(Color.white.opacity(0.76)).allowsHitTesting(false)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("ui.player.portraitFeed.contentNotice")
                }
            }.padding(.trailing, PortraitFeedChromePolicy.uploaderTrailingClearance)
                .biliLiquidGlassForeground(shadowOpacity: 0.45)
                .animation(
                    reduceMotion ? nil : .smooth(duration: 0.2), value: interactionStore.interactionState.isFollowing)
                .accessibilityElement(children: .contain).accessibilityIdentifier("ui.player.portraitFeed.uploader")
        }
    }

    private func ownerAvatarMenu(owner: VideoOwner, isFollowing: Bool) -> some View {
        Menu {
            Button {
                onOpenSpace(owner)
            } label: {
                Label("个人空间", systemImage: "person.crop.rectangle")
            }
            .accessibilityIdentifier("ui.player.portraitFeed.ownerMenu.space")

            Button {
                onFollow()
            } label: {
                Label(
                    PortraitFeedUploaderRowContent.ownerMenuFollowTitle(isFollowing: isFollowing),
                    systemImage: PortraitFeedUploaderRowContent.ownerMenuFollowSymbol(isFollowing: isFollowing))
            }
            .disabled(interactionStore.isMutatingFollow)
            .accessibilityHint(isFollowing ? "取消关注这位 UP 主" : "关注这位 UP 主")
            .accessibilityIdentifier("ui.player.portraitFeed.ownerMenu.follow")
        } label: {
            PlaybackDetailOwnerAvatarImage(
                urlString: owner.face?.normalizedBiliURL(),
                side: PortraitFeedUploaderRowContent.avatarSide,
                pixelSize: 120, showsShadow: true, showsBorder: false
            )
            .overlay(alignment: .bottomTrailing) {
                ZStack {
                    Circle().fill(Color.black)
                    Circle().fill(isFollowing ? Color.white.opacity(0.24) : appTintColor)
                    Image(systemName: PortraitFeedUploaderRowContent.avatarFollowBadgeSymbol(isFollowing: isFollowing))
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(isFollowing ? Color.white.opacity(0.92) : Color.white)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
                .frame(
                    width: PortraitFeedUploaderRowContent.avatarFollowBadgeSide,
                    height: PortraitFeedUploaderRowContent.avatarFollowBadgeSide
                )
                .overlay { Circle().stroke(Color.black.opacity(0.85), lineWidth: 2) }
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: isFollowing)
                .accessibilityHidden(true)
                .offset(x: 2, y: 2)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .tint(.primary)
        .environment(\.colorScheme, .dark)
        .accessibilityLabel("\(owner.name)，UP 主菜单")
        .accessibilityValue(isFollowing ? "已关注" : "未关注")
        .accessibilityHint("查看个人空间或更改关注状态")
        .accessibilityIdentifier("ui.player.portraitFeed.ownerMenu")
    }
}

/// Expansion of the portrait player's title. It shows two lines; a longer title expands on a tap and collapses on
/// another tap or when the player moves to another video. A title that fits stays plain text.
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
        Text(title)
            .font(.system(size: 14.5, weight: .regular))
            .foregroundStyle(Color.white.opacity(0.95))
            .lineSpacing(2.5)
            .lineLimit(lineLimit)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    /// The whole title and its two-line form, measured at the row's width without being drawn.
    private var measurement: some View {
        ZStack(alignment: .topLeading) {
            titleText(lineLimit: nil).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                guard abs(fullHeight - height) > 0.5 else { return }
                fullHeight = height
                expansion.updateMeasurement(fullHeight: fullHeight, collapsedHeight: collapsedHeight)
            }
            titleText(lineLimit: PortraitFeedTitleExpansion.collapsedLineLimit)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    guard abs(collapsedHeight - height) > 0.5 else { return }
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

/// What the uploader row shows in portrait playback: uploader identity, title and optional content notice
/// (follower count is intentionally omitted to keep the bottom chrome clean).
struct PortraitFeedBottomToolbar: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var store: VideoDetailInteractionRenderStore
    let counts: PortraitFeedInteractionCounts?
    let onBack: () -> Void
    let onLike: () -> Void
    let onComment: () -> Void
    let onCoin: () -> Void
    let onFavorite: () -> Void
    var body: some View {
        let state = store.interactionState
        let height = PortraitFeedChromePolicy.bottomToolbarHeight(controlHeight: metrics.controlHeight)
        let iconSize = max(metrics.iconSize + 2, 18)
        GlassEffectContainer(spacing: PortraitFeedChromePolicy.bottomToolbarBackSpacing) {
            HStack(spacing: PortraitFeedChromePolicy.bottomToolbarBackSpacing) {
                Button {
                    Haptics.light()
                    onBack()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: max(metrics.iconSize + 2, 17), weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: height, height: height)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .biliPlayerClearGlass(interactive: true, in: Circle())
                .accessibilityLabel("返回")
                .accessibilityIdentifier("ui.player.portraitFeed.back")

                HStack(spacing: 0) {
                    PortraitFeedBottomToolbarButton(
                        height: height, iconSize: iconSize, count: counts?.likes,
                        accessibilityValue: counts?.likeAccessibilityValue ?? "",
                        systemName: state.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup", isActive: state.isLiked,
                        accessibilityLabel: state.isLiked ? "取消点赞" : "点赞",
                        accessibilityIdentifier: "ui.player.portraitFeed.like", isDisabled: store.isMutatingLike,
                        action: onLike)
                    divider(height: height)
                    PortraitFeedBottomToolbarButton(
                        height: height, iconSize: iconSize, count: counts?.replies,
                        accessibilityValue: counts?.replyAccessibilityValue ?? "",
                        systemName: "ellipsis.bubble",
                        isActive: false, accessibilityLabel: "评论",
                        accessibilityIdentifier: "ui.player.portraitFeed.comments", isDisabled: false,
                        action: onComment)
                    divider(height: height)
                    PortraitFeedBottomToolbarButton(
                        height: height, iconSize: iconSize, count: counts?.coins,
                        accessibilityValue: counts?.coinAccessibilityValue(userCoinCount: state.coinCount)
                            ?? (state.coinCount >= 2 ? "已投满 2 枚" : ""),
                        systemName: state.isCoined ? BiliCoinSymbol.filled : BiliCoinSymbol.outline,
                        isActive: state.isCoined, accessibilityLabel: state.isCoined ? "已投币" : "投币",
                        accessibilityIdentifier: "ui.player.portraitFeed.coin", isDisabled: store.isMutatingCoin,
                        action: onCoin)
                    divider(height: height)
                    PortraitFeedBottomToolbarButton(
                        height: height, iconSize: iconSize, count: counts?.favorites,
                        accessibilityValue: counts?.favoriteAccessibilityValue ?? "",
                        systemName: state.isFavorited ? "star.fill" : "star", isActive: state.isFavorited,
                        accessibilityLabel: state.isFavorited ? "已收藏" : "收藏",
                        accessibilityIdentifier: "ui.player.portraitFeed.favorite", isDisabled: store.isMutatingFavorite,
                        action: onFavorite)
                }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .biliPlayerClearGlass(interactive: true, in: Capsule())
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("ui.player.portraitFeed.interactionToolbar")
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }
    private func divider(height: CGFloat) -> some View {
        Color.white.opacity(0.28)
            .frame(width: 0.5, height: height * 0.42)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct PortraitFeedBottomToolbarButton: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var scaledCountFontSize: CGFloat = PortraitFeedSwipeBottomActionPillLayout.countFontBaseSize
    let height, iconSize: CGFloat
    let count: String?
    var accessibilityValue: String = ""
    let systemName: String
    let isActive: Bool
    let accessibilityLabel, accessibilityIdentifier: String
    let isDisabled: Bool
    let action: () -> Void
    var body: some View {
        let countFontSize = PortraitFeedSwipeBottomActionPillLayout.clampedCountFontSize(scaledSize: scaledCountFontSize)
        let inactiveOpacity = colorSchemeContrast == .increased
            ? PortraitFeedSwipeBottomActionPillLayout.increasedContrastCountOpacity
            : PortraitFeedSwipeBottomActionPillLayout.inactiveCountOpacity
        let countColor: Color = isActive ? appTintColor : Color.white.opacity(inactiveOpacity)
        let baseButton = Button {
            Haptics.light()
            action()
        } label: {
            VStack(spacing: count == nil ? 0 : PortraitFeedSwipeBottomActionPillLayout.stackedCountSpacing) {
                styledIcon(size: count == nil ? iconSize : PortraitFeedSwipeBottomActionPillLayout.stackedIconSize)
                if let count {
                    Text(verbatim: count)
                        .font(.system(size: countFontSize, weight: isActive ? .semibold : .medium, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(countColor)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PortraitFeedActionSlotButtonStyle(highlightWidth: nil, highlightHeight: height - 8))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.52 : 1)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(accessibilityIdentifier)

        if !accessibilityValue.isEmpty {
            baseButton.accessibilityValue(Text(accessibilityValue))
        } else if let count {
            baseButton.accessibilityValue(Text(count))
        } else {
            baseButton
        }
    }
    @ViewBuilder private func styledIcon(size: CGFloat) -> some View {
        let icon = Image(systemName: systemName)
            .font(.system(size: size, weight: .semibold))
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
    }
}

/// Shown while the detail page is being built, so a portrait-player route never flashes the detail skeleton.

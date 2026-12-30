import Combine
import Foundation
import SwiftUI
import UIKit

struct VideoDetailNoticeLabel: View {
    let message, systemImage: String
    var body: some View {
        Label(message, systemImage: systemImage).font(.caption).foregroundStyle(.secondary).frame(
            maxWidth: .infinity, alignment: .leading)
    }
}

nonisolated enum VideoDetailActionStripLayoutPolicy {
    static let wideOwnerCapsuleMinWidth: CGFloat = 560
    static let wideCircularActionSpacing: CGFloat = 22
    static let wideCompactCircularActionSpacing: CGFloat = 16
    static let wideOwnerAvatarSide: CGFloat = 42

    static func usesWideOwnerCapsuleStrip(
        contentWidth: CGFloat,
        userInterfaceIdiom: UIUserInterfaceIdiom,
        isDuoUnfoldedInnerDisplay: Bool = false
    ) -> Bool {
        (userInterfaceIdiom == .pad || isDuoUnfoldedInnerDisplay)
            && contentWidth >= wideOwnerCapsuleMinWidth
    }

    @MainActor static func usesWideOwnerCapsuleStrip(
        contentWidth: CGFloat,
        isDuoUnfoldedInnerDisplay: Bool
    ) -> Bool {
        let idiom = UIDevice.current.userInterfaceIdiom
        let windowDuoInner =
            UIApplication.shared.playbackDetailForegroundKeyWindow.map {
                AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                    containerSize: $0.bounds.size, userInterfaceIdiom: idiom)
            } ?? false
        return usesWideOwnerCapsuleStrip(
            contentWidth: contentWidth,
            userInterfaceIdiom: idiom,
            isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay || windowDuoInner)
    }

    static func wideCircularActionSpacing(for contentWidth: CGFloat) -> CGFloat {
        contentWidth >= 680 ? wideCircularActionSpacing : wideCompactCircularActionSpacing
    }

    static func effectiveShowsActionCounts(
        settingEnabled: Bool,
        userInterfaceIdiom: UIUserInterfaceIdiom
    ) -> Bool {
        _ = userInterfaceIdiom
        return settingEnabled
    }
}

struct VideoDetailActionStripLayout {
    let contentWidth: CGFloat
    private var evenSpacing: CGFloat { max(contentWidth - columnWidth * 5, 0) / 4 }
    var avatarActionSpacing: CGFloat { evenSpacing }
    var actionSpacing: CGFloat { evenSpacing }
    var contentGroupWidth: CGFloat { columnWidth * 5 + avatarActionSpacing + actionSpacing * 3 }
    var rowHeight: CGFloat { VideoDetailActionStrip.Metrics.rowHeight }
    var actionLabelSide: CGFloat { VideoDetailActionStrip.Metrics.actionLabelSide }
    var avatarImageSide: CGFloat { VideoDetailActionStrip.Metrics.avatarImageSide }
    var columnWidth: CGFloat { min(rowHeight, max(contentWidth / 5, 1)) }
    var avatarColumnWidth: CGFloat { columnWidth }
}

nonisolated enum VideoDetailActionCountFormatter {
    static func badgeText(for count: Int?, includesZero: Bool = false) -> String? {
        guard let count, count >= 0 else { return nil }
        if count == 0 { return includesZero ? "0" : nil }
        if count < 1_000 { return "\(count)" }
        if count < 10_000 {
            let tenths = count / 100
            return tenths % 10 == 0 ? "\(tenths / 10)k" : "\(tenths / 10).\(tenths % 10)k"
        }
        if count < 1_000_000 {
            return "\(count / 1_000)k"
        }
        if count < 10_000_000 {
            let tenths = count / 100_000
            return tenths % 10 == 0 ? "\(tenths / 10)m" : "\(tenths / 10).\(tenths % 10)m"
        }
        if count < 1_000_000_000 {
            return "\(count / 1_000_000)m"
        }
        let tenths = count / 100_000_000
        return tenths % 10 == 0 ? "\(tenths / 10)b" : "\(tenths / 10).\(tenths % 10)b"
    }
}

nonisolated enum VideoDetailActionCountBadgePolicy {
    static let usesCornerBadgeOnCircularButtons = true
    static let placesGlassBadgesOutsideGlassContainer = true
    static let usesBorderStroke = false
    static let fontSize: CGFloat = 11.0
    static let minimumHeight: CGFloat = 16.5
    static let minimumWidth: CGFloat = 18
    static let primaryShadowRadius: CGFloat = 2.5
    static let primaryShadowYOffset: CGFloat = 1.0
    static let ambientShadowRadius: CGFloat = 5.0
    static let ambientShadowYOffset: CGFloat = 2.0

    static func horizontalOffset(for badgeText: String, availableInterItemSpacing: CGFloat) -> CGFloat {
        let preferred: CGFloat = badgeText.count >= 4 ? 9 : 6.5
        let maxSafe = max(2, min(preferred, availableInterItemSpacing * 0.42))
        return maxSafe
    }

    static let verticalOffset: CGFloat = -2.5
}

struct VideoDetailActionCapsuleStripLayout: Equatable {
    static let preferredCapsuleWidth: CGFloat = 78
    static let capsuleVisualHeight: CGFloat = VideoDetailActionStrip.Metrics.rowHeight
    static let rowHeight: CGFloat = VideoDetailActionStrip.Metrics.rowHeight
    static let preferredAvatarSide: CGFloat = VideoDetailActionStrip.Metrics.avatarImageSide
    static let preferredMoreSide: CGFloat = VideoDetailActionStrip.Metrics.rowHeight
    static let minimumItemSpacing: CGFloat = 5

    let contentWidth: CGFloat
    let avatarWidth: CGFloat
    let capsuleWidth: CGFloat
    let moreWidth: CGFloat
    let itemSpacing: CGFloat

    init(contentWidth: CGFloat) {
        let safeWidth = max(contentWidth, 1)
        self.contentWidth = safeWidth
        let idealMinWidth =
            Self.preferredAvatarSide
            + Self.preferredCapsuleWidth * 3
            + Self.preferredMoreSide
            + Self.minimumItemSpacing * 4
        if safeWidth >= idealMinWidth {
            self.avatarWidth = Self.preferredAvatarSide
            self.capsuleWidth = Self.preferredCapsuleWidth
            self.moreWidth = Self.preferredMoreSide
            let occupied = avatarWidth + capsuleWidth * 3 + moreWidth
            self.itemSpacing = (safeWidth - occupied) / 4
        } else {
            let gap = min(Self.minimumItemSpacing, max((safeWidth * 0.02).rounded(.down), 0))
            let available = max(safeWidth - gap * 4, 5)
            let avatar = min(Self.preferredAvatarSide, max((available * 0.16).rounded(.down), 1))
            let more = min(Self.preferredMoreSide, max((available * 0.14).rounded(.down), 1))
            let eachCapsule = max((available - avatar - more) / 3, 1)
            self.avatarWidth = avatar
            self.capsuleWidth = eachCapsule
            self.moreWidth = more
            self.itemSpacing = max((safeWidth - avatar - more - eachCapsule * 3) / 4, 0)
        }
    }

    var contentGroupWidth: CGFloat {
        avatarWidth + capsuleWidth * 3 + moreWidth + itemSpacing * 4
    }
}

struct VideoDetailCompactFiveActionStripLayout {
    let contentWidth: CGFloat
    var rowHeight: CGFloat { VideoDetailActionStrip.Metrics.rowHeight }
    var columnWidth: CGFloat { min(rowHeight, max(contentWidth / 5, 1)) }
    var actionSpacing: CGFloat { max(contentWidth - columnWidth * 5, 0) / 4 }
    var contentGroupWidth: CGFloat { columnWidth * 5 + actionSpacing * 4 }
}

typealias VideoDetailCompactFourActionStripLayout = VideoDetailCompactFiveActionStripLayout

struct VideoDetailActionStripModel: Equatable {
    let owner: VideoOwner?
    var ownerFanCountText: String? = nil
    var staffMembers: [VideoStaffMember] = []
    var staffFollowingByMID: [Int: Bool] = [:]
    var mutatingFollowMIDs: Set<Int> = []
    var currentUserMID: Int? = nil
    var aid: Int? = nil
    var bvid: String? = nil
    let canFavorite: Bool
    let shareURL: URL?
    let shareSubject, shareMessage: String
    let contentWidth: CGFloat
    let isFollowing, isLiked, isCoined, isFavorited: Bool
    let coinCount: Int
    let isMutatingLike, isMutatingCoin, isMutatingFavorite, isMutatingFollow: Bool
    var likeCount: Int? = nil
    var totalCoinCount: Int? = nil
    var favoriteCount: Int? = nil
    var shareCount: Int? = nil

    var resolvedStaffMembers: [VideoStaffMember] {
        VideoDetailCoAuthorStripPolicy.resolvedMembers(staff: staffMembers, primaryOwner: owner)
    }

    var isCoAuthored: Bool { resolvedStaffMembers.count >= 2 }

    func isFollowing(mid: Int) -> Bool {
        if let explicit = staffFollowingByMID[mid] { return explicit }
        if owner?.mid == mid { return isFollowing }
        return false
    }

    func isMutatingFollow(mid: Int) -> Bool {
        if mutatingFollowMIDs.contains(mid) { return true }
        return owner?.mid == mid && isMutatingFollow
    }

    var displayOwnerFanSubtitle: String? {
        guard let raw = ownerFanCountText?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty, raw != "-", raw != "粉丝 -", raw != "粉丝-"
        else { return nil }
        return raw
    }

    var reservesOwnerFanSubtitleSpace: Bool {
        isCoAuthored || (owner?.mid ?? 0) > 0 || displayOwnerFanSubtitle != nil
    }
}

nonisolated enum VideoDetailCoinAccessibilityPolicy {
    static func coinAccessibilityValue(badgeText: String?, userCoinCount: Int) -> String {
        let maxedNote = userCoinCount >= 2 ? "已投满 2 枚" : nil
        return [badgeText, maxedNote].compactMap { ($0?.isEmpty == false) ? $0 : nil }.joined(separator: "，")
    }
}

nonisolated enum VideoDetailActionStripPalette {
    static func foregroundStyle(
        isSelected: Bool,
        usesPlain: Bool,
        appTintColor: Color
    ) -> AnyShapeStyle {
        if isSelected {
            return AnyShapeStyle(appTintColor)
        }
        return usesPlain ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)
    }

    static func buttonTintColor(
        isSelected: Bool,
        usesPlain: Bool,
        appTintColor: Color
    ) -> Color {
        if isSelected {
            return appTintColor
        }
        return usesPlain ? .secondary : .primary
    }

    static func plainBackgroundColor(
        isSelected: Bool,
        colorScheme: ColorScheme,
        appTintColor: Color
    ) -> Color {
        if isSelected {
            return appTintColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
        }
        return Color(uiColor: .tertiarySystemFill)
    }

    static func glassTintColor(
        isSelected: Bool,
        colorScheme: ColorScheme,
        appTintColor: Color
    ) -> Color {
        if isSelected {
            return appTintColor.opacity(colorScheme == .dark ? 0.26 : 0.18)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.white.opacity(0.24)
    }
}

nonisolated enum BiliCoinSymbol {
    static let outline = "c.circle"
    static let filled = "c.circle.fill"
}

extension View {
    @ViewBuilder fileprivate func actionStripCapsuleChrome(
        usesPlain: Bool,
        isSelected: Bool,
        colorScheme: ColorScheme,
        appTintColor: Color
    ) -> some View {
        let shape = Capsule(style: .continuous)
        if usesPlain {
            background {
                shape
                    .fill(
                        VideoDetailActionStripPalette.plainBackgroundColor(
                            isSelected: isSelected, colorScheme: colorScheme, appTintColor: appTintColor)
                    )
                    .overlay {
                        if isSelected {
                            shape.strokeBorder(appTintColor.opacity(0.34), lineWidth: 0.85)
                        }
                    }
            }
        } else {
            biliGlassEffect(
                tint: VideoDetailActionStripPalette.glassTintColor(
                    isSelected: isSelected, colorScheme: colorScheme, appTintColor: appTintColor),
                interactive: true,
                in: shape
            )
            .overlay {
                if isSelected {
                    shape.strokeBorder(appTintColor.opacity(0.40), lineWidth: 0.85)
                }
            }
        }
    }
}

private struct VideoDetailPlainGrayCircleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: VideoDetailActionStrip.Metrics.rowHeight, height: VideoDetailActionStrip.Metrics.rowHeight)
            .background(Color(uiColor: .tertiarySystemFill), in: Circle())
            .opacity(configuration.isPressed ? 0.65 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    @ViewBuilder fileprivate func actionStripButtonAppearance(
        usesPlainStyle: Bool, isSelected: Bool = false, tint: Color? = nil
    ) -> some View {
        if usesPlainStyle {
            if isSelected {
                buttonStyle(.bordered).buttonBorderShape(.circle).controlSize(.regular).tint(tint ?? .secondary)
            } else {
                buttonStyle(VideoDetailPlainGrayCircleButtonStyle()).tint(tint ?? .secondary)
            }
        } else {
            buttonBorderShape(.circle).controlSize(.regular).biliGlassButtonStyle().tint(tint ?? .primary)
        }
    }
}

private func actionStripIconLabel(systemImage: String, foregroundStyle: AnyShapeStyle) -> some View {
    Image(systemName: systemImage).font(.system(size: VideoDetailActionStrip.Metrics.iconSize, weight: .semibold))
        .symbolRenderingMode(.monochrome).frame(
            width: VideoDetailActionStrip.Metrics.actionLabelSide,
            height: VideoDetailActionStrip.Metrics.actionLabelSide
        ).foregroundStyle(foregroundStyle).contentShape(Circle())
}

@MainActor final class WatchLaterRevisionObserver: ObservableObject {
    @Published private(set) var revision: Int?
    private weak var libraryStore: LibraryStore?
    private var cancellable: AnyCancellable?
    func currentRevision(in libraryStore: LibraryStore) -> Int {
        revision ?? libraryStore.accountWatchLaterChangeRevision
    }
    func bind(_ libraryStore: LibraryStore) {
        guard self.libraryStore !== libraryStore else { return }
        self.libraryStore = libraryStore
        if revision != nil, revision != libraryStore.accountWatchLaterChangeRevision {
            revision = libraryStore.accountWatchLaterChangeRevision
        }
        cancellable = libraryStore.$accountWatchLaterChangeRevision.removeDuplicates().dropFirst().sink {
            [weak self] value in
            guard let self, self.revision != value else { return }
            self.revision = value
        }
    }
}

nonisolated enum VideoDetailMoreMenuWatchLaterPolicy {
    static let prefetchesOnAppear = false

    static func menuTitle(isLoggedIn: Bool, isBusy: Bool, isLoading: Bool, effectiveAdded: Bool?) -> String {
        if !isLoggedIn { return "登录后使用稍后再看" }
        if isBusy { return "正在更新稍后再看…" }
        if isLoading { return "稍后再看" }
        return effectiveAdded == true ? "从稍后再看移除" : "添加到稍后再看"
    }

    static func systemImage(effectiveAdded: Bool?) -> String {
        effectiveAdded == true ? "clock.badge.checkmark" : "clock"
    }
}

struct VideoDetailMoreMenu: View {
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appThemeTintColor) private var appTintColor
    let api: BiliAPIClient
    let aid: Int?
    var bvid: String? = nil
    let shareURL: URL?
    let shareSubject, shareMessage: String
    var usesPlainStyle = false
    var usesCapsuleChrome = false
    var capsuleCircleSide: CGFloat = VideoDetailActionStrip.Metrics.capsuleVisualHeight
    var onTripleAction: (() -> Void)? = nil
    var onErrorNotice: ((String) -> Void)? = nil
    @StateObject private var watchLaterRevisionObserver = WatchLaterRevisionObserver()
    @State private var isAdded: Bool?
    @State private var isBusy = false
    @State private var isLoading = false
    @State private var context: LibraryManagementContext?
    @State private var loadedIdentity: String?
    @State private var completedMessage: String?
    private var effectiveAdded: Bool? {
        if loadedIdentity == identity, let isAdded { return isAdded }
        guard sessionStore.isLoggedIn else { return nil }
        let snapshot = api.requestSnapshot(purpose: .historyRead)
        return api.libraryStore.cachedWatchLaterContains(
            aid: aid, bvid: bvid, accountMID: snapshot.currentUserMID,
            credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader)
    }
    var body: some View {
        let _ = watchLaterRevisionObserver.currentRevision(in: api.libraryStore)
        let currentAdded = effectiveAdded
        Menu {
            Section {
                Button(action: performWatchLaterAction) {
                    Label(
                        VideoDetailMoreMenuWatchLaterPolicy.menuTitle(
                            isLoggedIn: sessionStore.isLoggedIn, isBusy: isBusy, isLoading: isLoading,
                            effectiveAdded: currentAdded),
                        systemImage: VideoDetailMoreMenuWatchLaterPolicy.systemImage(effectiveAdded: currentAdded))
                }.disabled(isBusy || isLoading || aid == nil || !sessionStore.isLoggedIn).accessibilityIdentifier(
                    "video.detail.watchLater")
                if let onTripleAction {
                    Button(action: onTripleAction) {
                        Label(VideoDetailTripleActionPolicy.actionTitle, systemImage: "sparkles")
                    }.disabled(aid == nil).accessibilityIdentifier("video.detail.more.triple")
                }
            }
            Section {
                Button {
                    guard let shareURL else { return }
                    UIPasteboard.general.string = shareURL.absoluteString
                    completedMessage = "已复制链接"
                    Haptics.success()
                } label: {
                    Label("复制链接", systemImage: "link")
                }.disabled(shareURL == nil).accessibilityIdentifier("video.detail.more.copyLink")
                if let shareURL {
                    ShareLink(item: shareURL, subject: Text(shareSubject), message: Text(shareMessage)) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }.accessibilityIdentifier("video.detail.more.share")
                } else {
                    Button("分享", systemImage: "square.and.arrow.up") {}.disabled(true)
                }
            }
        } label: {
            let isCompleted = completedMessage != nil
            let fgStyle = VideoDetailActionStripPalette.foregroundStyle(
                isSelected: isCompleted, usesPlain: usesPlainStyle, appTintColor: appTintColor)
            if usesCapsuleChrome {
                Image(systemName: isCompleted ? "checkmark" : "ellipsis")
                    .font(.system(size: VideoDetailActionStrip.Metrics.iconSize, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(fgStyle)
                    .frame(
                        width: capsuleCircleSide,
                        height: min(capsuleCircleSide, VideoDetailActionStrip.Metrics.capsuleVisualHeight)
                    )
                    .actionStripCapsuleChrome(
                        usesPlain: usesPlainStyle, isSelected: isCompleted, colorScheme: colorScheme,
                        appTintColor: appTintColor
                    )
                    .frame(width: capsuleCircleSide, height: VideoDetailActionStrip.Metrics.rowHeight)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                    .padding(.horizontal, -4)
            } else {
                actionStripIconLabel(
                    systemImage: isCompleted ? "checkmark" : "ellipsis",
                    foregroundStyle: fgStyle)
            }
        }
        .modifier(VideoDetailMoreMenuChromeModifier(usesPlainStyle: usesPlainStyle, usesCapsuleChrome: usesCapsuleChrome))
        .menuIndicator(.hidden).accessibilityLabel("更多视频操作").accessibilityValue(completedMessage ?? "")
            .accessibilityIdentifier("video.detail.more").onAppear {
                watchLaterRevisionObserver.bind(api.libraryStore)
            }.onChange(of: identity) { _, _ in
                context = nil
                isAdded = nil
                loadedIdentity = nil
            }.onChange(of: watchLaterRevisionObserver.currentRevision(in: api.libraryStore)) { _, _ in
                isAdded = nil
                loadedIdentity = nil
            }.task(id: completedMessage) {
                guard let completedMessage else { return }
                AccessibilityNotification.Announcement(completedMessage).post()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self.completedMessage = nil
            }
    }
    private func reportWatchLaterError(_ message: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        let fullMessage = "稍后再看：\(message)"
        AccessibilityNotification.Announcement(fullMessage).post()
        onErrorNotice?(fullMessage)
    }
    private var identity: String {
        "\(aid ?? 0)-\(sessionStore.accountConfigurationVersion)-\(sessionStore.historyAccountCredentialVersion)-\(sessionStore.playbackCredentialVersion)"
    }
    private func performWatchLaterAction() {
        guard let aid, sessionStore.isLoggedIn, !isBusy, !isLoading else { return }
        let opIdentity = identity
        let cachedAdded = effectiveAdded
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let ctx: LibraryManagementContext
                if loadedIdentity == opIdentity, let existing = context {
                    ctx = existing
                } else {
                    ctx = try await api.libraryManagementContext(purpose: .historyRead)
                }
                let currentAdded: Bool
                if let cachedAdded {
                    currentAdded = cachedAdded
                } else {
                    isLoading = true
                    let entries = try await api.fetchAccountWatchLater()
                    isLoading = false
                    guard opIdentity == identity, await api.isCurrentLibraryContext(ctx) else { return }
                    let resolvedAdded = entries.contains { $0.aid == aid }
                    context = ctx
                    isAdded = resolvedAdded
                    loadedIdentity = opIdentity
                    if resolvedAdded {
                        completedMessage = "已在稍后再看中"
                        Haptics.light()
                        return
                    }
                    currentAdded = false
                }
                try await api.setWatchLater(aid: aid, added: !currentAdded, context: ctx)
                guard opIdentity == identity, await api.isCurrentLibraryContext(ctx) else { return }
                context = ctx
                isAdded = !currentAdded
                loadedIdentity = opIdentity
                completedMessage = currentAdded ? "已从稍后再看移除" : "已添加到稍后再看"
                Haptics.success()
            } catch {
                isLoading = false
                if opIdentity == identity { reportWatchLaterError(error.localizedDescription) }
            }
        }
    }
}

private struct VideoDetailMoreMenuChromeModifier: ViewModifier {
    let usesPlainStyle: Bool
    let usesCapsuleChrome: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if usesCapsuleChrome {
            content.buttonStyle(.plain)
        } else {
            content.actionStripButtonAppearance(
                usesPlainStyle: usesPlainStyle, isSelected: false, tint: usesPlainStyle ? .secondary : .primary)
        }
    }
}

struct VideoDetailActionStrip: View, Equatable {
    enum Metrics {
        static let rowHeight: CGFloat = 44
        static let actionLabelSide: CGFloat = 32
        static let avatarImageSide: CGFloat = 44
        static let capsuleAvatarSide: CGFloat = 44
        static let capsuleVisualHeight: CGFloat = 44
        static let capsuleIconSize: CGFloat = 16
        static let capsuleCountFontSize: CGFloat = 13
        static let iconSize: CGFloat = 17
        static let avatarPixelSize = 112
    }
    let model: VideoDetailActionStripModel
    let onFollow: () -> Void
    var onFollowMID: ((Int) -> Void)? = nil
    let onLike: () -> Void
    let onCoin: () -> Void
    let onFavorite: () -> Void
    var onRepost: (() -> Void)? = nil
    var onTripleAction: (() -> Void)? = nil
    var onOpenDanmakuComposer: (() -> Void)? = nil
    var onNoticeMessage: ((String) -> Void)? = nil
    @State private var suppressNextLikeTap = false
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.videoDetailActionButtonStyle) private var actionButtonStyle
    @Environment(\.showsVideoDetailActionCounts) private var showsActionCounts
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    static func == (lhs: VideoDetailActionStrip, rhs: VideoDetailActionStrip) -> Bool { lhs.model == rhs.model }
    var body: some View {
        let usesPlain = actionButtonStyle.usesPlainStyle
        let idiom = UIDevice.current.userInterfaceIdiom
        let effectiveShowsCounts = VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
            settingEnabled: showsActionCounts, userInterfaceIdiom: idiom)
        let usesWideOwnerStrip = VideoDetailActionStripLayoutPolicy.usesWideOwnerCapsuleStrip(
            contentWidth: model.contentWidth, isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay)
        let layout = VideoDetailCompactFourActionStripLayout(contentWidth: model.contentWidth)
        let hasOwner = (model.owner?.mid ?? 0) > 0 || model.isCoAuthored
        let stacksWideOwnerAndActions = dynamicTypeSize.isAccessibilitySize || model.isCoAuthored
        Group {
            if usesWideOwnerStrip {
                wideOwnerCapsuleStrip(usesPlain: usesPlain, showsCounts: effectiveShowsCounts)
            } else {
                VStack(alignment: .leading, spacing: VideoDetailSummarySpacingPolicy.compactOwnerToActions) {
                    if hasOwner {
                        compactCreatorIdentityRow
                    }
                    if usesPlain {
                        compactFourActionRow(layout: layout, usesPlain: true, showsCounts: effectiveShowsCounts)
                    } else {
                        GlassEffectContainer(spacing: min(layout.actionSpacing, 24)) {
                            compactFourActionRow(layout: layout, usesPlain: false, showsCounts: false)
                        }
                        .overlay {
                            if effectiveShowsCounts {
                                compactFourActionBadgesOverlay(layout: layout, usesPlain: false)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: model.contentWidth, alignment: .leading)
        .frame(
            minHeight: layout.rowHeight,
            maxHeight: (usesWideOwnerStrip && !stacksWideOwnerAndActions) ? layout.rowHeight : nil,
            alignment: .leading
        )
    }
    @ViewBuilder private var compactCreatorIdentityRow: some View {
        let coAuthors = model.resolvedStaffMembers
        if coAuthors.count >= 2 {
            let horizontalBleed = PlaybackDetailContentMetrics.horizontalPadding(
                for: standardHorizontalInset)
            VideoDetailCoAuthorStripView(
                members: coAuthors,
                primaryOwnerMID: model.owner?.mid,
                currentUserMID: model.currentUserMID,
                style: .detail,
                leadingBleedInset: horizontalBleed,
                trailingBleedInset: horizontalBleed,
                isFollowing: { model.isFollowing(mid: $0) },
                isMutatingFollow: { model.isMutatingFollow(mid: $0) },
                onFollowMID: { mid in
                    if let onFollowMID {
                        onFollowMID(mid)
                    } else if model.owner?.mid == mid {
                        onFollow()
                    }
                },
                onOpenSpace: { owner in openVideoOwnerRoute?(owner) }
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let owner = model.owner, owner.mid > 0 {
            let isFollowing = model.isFollowing
            let profileView = VideoOwnerRouteLink(owner: owner) {
                HStack(spacing: 10) {
                    PlaybackDetailOwnerAvatarImage(
                        urlString: owner.face?.normalizedBiliURL(),
                        side: 36,
                        pixelSize: Metrics.avatarPixelSize,
                        showsShadow: false,
                        showsBorder: false
                    )
                    .overlay {
                        Circle()
                            .strokeBorder(Color(uiColor: .separator).opacity(0.28), lineWidth: 0.6)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(owner.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let fanSubtitle = model.displayOwnerFanSubtitle {
                            Text(fanSubtitle)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        } else if model.reservesOwnerFanSubtitleSpace {
                            Text("粉丝 0")
                                .font(.caption)
                                .monospacedDigit()
                                .lineLimit(1)
                                .hidden()
                                .overlay(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(Color(.tertiarySystemFill))
                                        .frame(width: 54, height: 10)
                                }
                                .accessibilityHidden(true)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看 \(owner.name) 的个人空间")
            .accessibilityIdentifier("video.detail.ownerMenu")

            let followView = Button(action: onFollow) {
                HStack(spacing: 4) {
                    if model.isMutatingFollow {
                        ProgressView()
                            .controlSize(.small)
                            .tint(isFollowing ? .secondary : .white)
                    } else {
                        Image(systemName: isFollowing ? "checkmark" : "plus")
                            .font(.caption.weight(.bold))
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    }
                    Text(isFollowing ? "已关注" : "关注")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(isFollowing ? Color.primary : Color.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background(
                    isFollowing ? Color(uiColor: .secondarySystemFill) : appTintFillColor,
                    in: Capsule(style: .continuous)
                )
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isMutatingFollow)
            .accessibilityLabel(isFollowing ? "已关注 \(owner.name)" : "关注 \(owner.name)")
            .accessibilityHint(isFollowing ? "取消关注这位 UP 主" : "关注这位 UP 主")
            .accessibilityIdentifier("video.detail.ownerMenu.follow")
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: isFollowing)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    profileView
                    followView
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 12) {
                    profileView
                    Spacer(minLength: 8)
                    followView
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
            }
        }
    }
    private func compactFourActionRow(
        layout: VideoDetailCompactFourActionStripLayout, usesPlain: Bool, showsCounts: Bool
    ) -> some View {
        let likeBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.likeCount) : nil
        let coinBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.totalCoinCount) : nil
        let favBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.favoriteCount) : nil
        let shareBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.shareCount) : nil
        return HStack(spacing: layout.actionSpacing) {
            stripButton(
                title: model.isLiked ? "已点赞" : "点赞",
                icon: model.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                badgeText: likeBadge,
                isSelected: model.isLiked,
                foregroundStyle: iconForegroundStyle(model.isLiked, usesPlain: usesPlain),
                tint: iconTint(model.isLiked, usesPlain: usesPlain),
                disabled: model.isMutatingLike, usesPlain: usesPlain,
                accessibilityValue: likeBadge ?? "",
                interItemSpacing: layout.actionSpacing,
                width: layout.columnWidth,
                height: layout.rowHeight,
                action: handleLikeTap
            )
            .modifier(VideoDetailTripleLongPressModifier(onTripleAction: onTripleAction) {
                suppressNextLikeTap = true
            })
            .accessibilityIdentifier("video.detail.like")
            stripButton(
                title: model.isCoined ? "已投币" : "投币",
                icon: model.isCoined ? BiliCoinSymbol.filled : BiliCoinSymbol.outline,
                badgeText: coinBadge,
                isSelected: model.isCoined,
                foregroundStyle: iconForegroundStyle(model.isCoined, usesPlain: usesPlain),
                tint: iconTint(model.isCoined, usesPlain: usesPlain),
                disabled: model.isMutatingCoin,
                usesPlain: usesPlain, blocksTouches: false,
                accessibilityValue: VideoDetailCoinAccessibilityPolicy.coinAccessibilityValue(
                    badgeText: coinBadge, userCoinCount: model.coinCount),
                interItemSpacing: layout.actionSpacing,
                width: layout.columnWidth,
                height: layout.rowHeight, action: onCoin
            ).accessibilityIdentifier("video.detail.coin")
            stripButton(
                title: model.isFavorited ? "已收藏" : "收藏",
                icon: model.isFavorited ? "star.fill" : "star",
                badgeText: favBadge,
                isSelected: model.isFavorited,
                foregroundStyle: iconForegroundStyle(model.isFavorited, usesPlain: usesPlain),
                tint: iconTint(model.isFavorited, usesPlain: usesPlain),
                disabled: model.isMutatingFavorite || !model.canFavorite, usesPlain: usesPlain,
                accessibilityValue: favBadge ?? "",
                interItemSpacing: layout.actionSpacing,
                width: layout.columnWidth, height: layout.rowHeight, action: onFavorite
            ).accessibilityIdentifier("video.detail.favorite")
            stripButton(
                title: "转发",
                icon: "arrow.2.squarepath",
                badgeText: shareBadge,
                isSelected: false,
                foregroundStyle: iconForegroundStyle(false, usesPlain: usesPlain),
                tint: iconTint(false, usesPlain: usesPlain),
                disabled: (model.aid ?? 0) <= 0, usesPlain: usesPlain,
                accessibilityValue: shareBadge ?? "",
                interItemSpacing: layout.actionSpacing,
                width: layout.columnWidth, height: layout.rowHeight,
                action: { onRepost?() }
            ).accessibilityIdentifier("video.detail.repost")
            VideoDetailMoreMenu(
                api: dependencies.api, aid: model.aid, bvid: model.bvid, shareURL: model.shareURL,
                shareSubject: model.shareSubject, shareMessage: model.shareMessage, usesPlainStyle: usesPlain,
                onTripleAction: onTripleAction, onErrorNotice: onNoticeMessage
            ).frame(width: layout.columnWidth, height: layout.rowHeight)
        }.frame(width: layout.contentGroupWidth, height: layout.rowHeight, alignment: .leading)
    }
    private func compactFourActionBadgesOverlay(
        layout: VideoDetailCompactFourActionStripLayout, usesPlain: Bool
    ) -> some View {
        let likeBadge = VideoDetailActionCountFormatter.badgeText(for: model.likeCount)
        let coinBadge = VideoDetailActionCountFormatter.badgeText(for: model.totalCoinCount)
        let favBadge = VideoDetailActionCountFormatter.badgeText(for: model.favoriteCount)
        let shareBadge = VideoDetailActionCountFormatter.badgeText(for: model.shareCount)
        return HStack(spacing: layout.actionSpacing) {
            badgeOverlaySlot(
                badgeText: likeBadge, isSelected: model.isLiked, usesPlain: usesPlain,
                interItemSpacing: layout.actionSpacing, width: layout.columnWidth, height: layout.rowHeight)
            badgeOverlaySlot(
                badgeText: coinBadge, isSelected: model.isCoined, usesPlain: usesPlain,
                interItemSpacing: layout.actionSpacing, width: layout.columnWidth, height: layout.rowHeight)
            badgeOverlaySlot(
                badgeText: favBadge, isSelected: model.isFavorited, usesPlain: usesPlain,
                interItemSpacing: layout.actionSpacing, width: layout.columnWidth, height: layout.rowHeight)
            badgeOverlaySlot(
                badgeText: shareBadge, isSelected: false, usesPlain: usesPlain,
                interItemSpacing: layout.actionSpacing, width: layout.columnWidth, height: layout.rowHeight)
            Color.clear.frame(width: layout.columnWidth, height: layout.rowHeight)
        }
        .frame(width: layout.contentGroupWidth, height: layout.rowHeight, alignment: .leading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    @ViewBuilder private func wideOwnerCapsuleStrip(usesPlain: Bool, showsCounts: Bool) -> some View {
        let ownerSection = wideOwnerIdentityAndFollowControl
        let actionsGroup = wideCircularActionsGroup(usesPlain: usesPlain, showsCounts: showsCounts)
        if dynamicTypeSize.isAccessibilitySize || model.isCoAuthored {
            VStack(
                alignment: .leading,
                spacing: model.isCoAuthored ? VideoDetailSummarySpacingPolicy.compactOwnerToActions : 10
            ) {
                ownerSection
                ScrollView(.horizontal, showsIndicators: false) {
                    actionsGroup
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 16) {
                ownerSection
                Spacer(minLength: 12)
                actionsGroup
            }
            .frame(maxWidth: .infinity, minHeight: Metrics.capsuleVisualHeight, alignment: .center)
        }
    }
    @ViewBuilder private var wideOwnerIdentityAndFollowControl: some View {
        let coAuthors = model.resolvedStaffMembers
        if coAuthors.count >= 2 {
            let horizontalBleed = PlaybackDetailContentMetrics.horizontalPadding(
                for: standardHorizontalInset)
            VideoDetailCoAuthorStripView(
                members: coAuthors,
                primaryOwnerMID: model.owner?.mid,
                currentUserMID: model.currentUserMID,
                style: .detail,
                leadingBleedInset: horizontalBleed,
                trailingBleedInset: horizontalBleed,
                isFollowing: { model.isFollowing(mid: $0) },
                isMutatingFollow: { model.isMutatingFollow(mid: $0) },
                onFollowMID: { mid in
                    if let onFollowMID {
                        onFollowMID(mid)
                    } else if model.owner?.mid == mid {
                        onFollow()
                    }
                },
                onOpenSpace: { owner in openVideoOwnerRoute?(owner) }
            )
            .layoutPriority(0)
        } else if let owner = model.owner, owner.mid > 0 {
            let isFollowing = model.isFollowing
            HStack(spacing: 12) {
                VideoOwnerRouteLink(owner: owner) {
                    HStack(spacing: 10) {
                        PlaybackDetailOwnerAvatarImage(
                            urlString: owner.face?.normalizedBiliURL(),
                            side: VideoDetailActionStripLayoutPolicy.wideOwnerAvatarSide,
                            pixelSize: Metrics.avatarPixelSize,
                            showsShadow: false,
                            showsBorder: false
                        )
                        .overlay {
                            Circle()
                                .strokeBorder(Color(uiColor: .separator).opacity(0.28), lineWidth: 0.6)
                                .accessibilityHidden(true)
                        }
                        Text(owner.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看 \(owner.name) 的个人空间")
                .accessibilityIdentifier("video.detail.ownerMenu")

                Button(action: onFollow) {
                    HStack(spacing: 4) {
                        if model.isMutatingFollow {
                            ProgressView()
                                .controlSize(.small)
                                .tint(isFollowing ? .secondary : .white)
                        } else {
                            Image(systemName: isFollowing ? "checkmark" : "plus")
                                .font(.caption.weight(.bold))
                                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        }
                        Text(isFollowing ? "已关注" : "关注")
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isFollowing ? Color.primary : Color.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 34)
                    .background(
                        isFollowing ? Color(uiColor: .secondarySystemFill) : appTintFillColor,
                        in: Capsule(style: .continuous)
                    )
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isMutatingFollow)
                .accessibilityLabel(isFollowing ? "已关注 \(owner.name)" : "关注 \(owner.name)")
                .accessibilityHint(isFollowing ? "取消关注这位 UP 主" : "关注这位 UP 主")
                .accessibilityIdentifier("video.detail.ownerMenu.follow")
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: isFollowing)
            }
            .layoutPriority(0)
        } else {
            PlaybackDetailOwnerAvatarImage(
                urlString: nil, side: VideoDetailActionStripLayoutPolicy.wideOwnerAvatarSide,
                pixelSize: Metrics.avatarPixelSize, showsShadow: false, showsBorder: false
            )
            .accessibilityHidden(true)
        }
    }
    private func wideCircularActionsGroup(usesPlain: Bool, showsCounts: Bool) -> some View {
        let actionSpacing = VideoDetailActionStripLayoutPolicy.wideCircularActionSpacing(for: model.contentWidth)
        let buttonSide = Metrics.rowHeight
        let likeBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.likeCount) : nil
        let coinBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.totalCoinCount) : nil
        let favBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.favoriteCount) : nil
        let shareBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.shareCount) : nil
        let row = HStack(spacing: actionSpacing) {
            if let onOpenDanmakuComposer {
                Button(action: onOpenDanmakuComposer) {
                    Image("DanmakuCompose")
                        .font(.system(size: Metrics.iconSize, weight: .semibold))
                        .foregroundStyle(usesPlain ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .frame(width: Metrics.actionLabelSide, height: Metrics.actionLabelSide)
                }
                .actionStripButtonAppearance(
                    usesPlainStyle: usesPlain, isSelected: false, tint: usesPlain ? .secondary : .primary)
                .contentShape(Rectangle())
                .frame(width: buttonSide, height: buttonSide)
                .accessibilityLabel("发弹幕")
                .accessibilityIdentifier("video.detail.toolbar-danmaku")
            }
            stripButton(
                title: model.isLiked ? "已点赞" : "点赞",
                icon: model.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                badgeText: usesPlain ? likeBadge : nil,
                isSelected: model.isLiked,
                foregroundStyle: iconForegroundStyle(model.isLiked, usesPlain: usesPlain),
                tint: iconTint(model.isLiked, usesPlain: usesPlain),
                disabled: model.isMutatingLike,
                usesPlain: usesPlain,
                accessibilityValue: likeBadge ?? "",
                interItemSpacing: actionSpacing,
                width: buttonSide,
                height: buttonSide,
                action: handleLikeTap
            )
            .modifier(VideoDetailTripleLongPressModifier(onTripleAction: onTripleAction) {
                suppressNextLikeTap = true
            })
            .accessibilityIdentifier("video.detail.like")
            stripButton(
                title: model.isCoined ? "已投币" : "投币",
                icon: model.isCoined ? BiliCoinSymbol.filled : BiliCoinSymbol.outline,
                badgeText: usesPlain ? coinBadge : nil,
                isSelected: model.isCoined,
                foregroundStyle: iconForegroundStyle(model.isCoined, usesPlain: usesPlain),
                tint: iconTint(model.isCoined, usesPlain: usesPlain),
                disabled: model.isMutatingCoin,
                usesPlain: usesPlain,
                blocksTouches: false,
                accessibilityValue: VideoDetailCoinAccessibilityPolicy.coinAccessibilityValue(
                    badgeText: coinBadge, userCoinCount: model.coinCount),
                interItemSpacing: actionSpacing,
                width: buttonSide,
                height: buttonSide,
                action: onCoin
            )
            .accessibilityIdentifier("video.detail.coin")
            stripButton(
                title: model.isFavorited ? "已收藏" : "收藏",
                icon: model.isFavorited ? "star.fill" : "star",
                badgeText: usesPlain ? favBadge : nil,
                isSelected: model.isFavorited,
                foregroundStyle: iconForegroundStyle(model.isFavorited, usesPlain: usesPlain),
                tint: iconTint(model.isFavorited, usesPlain: usesPlain),
                disabled: model.isMutatingFavorite || !model.canFavorite,
                usesPlain: usesPlain,
                accessibilityValue: favBadge ?? "",
                interItemSpacing: actionSpacing,
                width: buttonSide,
                height: buttonSide,
                action: onFavorite
            )
            .accessibilityIdentifier("video.detail.favorite")
            stripButton(
                title: "转发",
                icon: "arrow.2.squarepath",
                badgeText: usesPlain ? shareBadge : nil,
                isSelected: false,
                foregroundStyle: iconForegroundStyle(false, usesPlain: usesPlain),
                tint: iconTint(false, usesPlain: usesPlain),
                disabled: (model.aid ?? 0) <= 0,
                usesPlain: usesPlain,
                accessibilityValue: shareBadge ?? "",
                interItemSpacing: actionSpacing,
                width: buttonSide,
                height: buttonSide,
                action: { onRepost?() }
            )
            .accessibilityIdentifier("video.detail.repost")
            VideoDetailMoreMenu(
                api: dependencies.api, aid: model.aid, bvid: model.bvid, shareURL: model.shareURL,
                shareSubject: model.shareSubject, shareMessage: model.shareMessage,
                usesPlainStyle: usesPlain, usesCapsuleChrome: false,
                onTripleAction: onTripleAction, onErrorNotice: onNoticeMessage
            )
            .frame(width: buttonSide, height: buttonSide)
        }
        return Group {
            if usesPlain {
                row
            } else {
                GlassEffectContainer(spacing: min(actionSpacing, 24)) {
                    row
                }
                .overlay {
                    if showsCounts {
                        HStack(spacing: actionSpacing) {
                            if onOpenDanmakuComposer != nil {
                                Color.clear.frame(width: buttonSide, height: buttonSide)
                            }
                            badgeOverlaySlot(
                                badgeText: likeBadge, isSelected: model.isLiked, usesPlain: false,
                                interItemSpacing: actionSpacing, width: buttonSide, height: buttonSide)
                            badgeOverlaySlot(
                                badgeText: coinBadge, isSelected: model.isCoined, usesPlain: false,
                                interItemSpacing: actionSpacing, width: buttonSide, height: buttonSide)
                            badgeOverlaySlot(
                                badgeText: favBadge, isSelected: model.isFavorited, usesPlain: false,
                                interItemSpacing: actionSpacing, width: buttonSide, height: buttonSide)
                            badgeOverlaySlot(
                                badgeText: shareBadge, isSelected: false, usesPlain: false,
                                interItemSpacing: actionSpacing, width: buttonSide, height: buttonSide)
                            Color.clear.frame(width: buttonSide, height: buttonSide)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
    private func iconForegroundStyle(_ selected: Bool, usesPlain: Bool) -> AnyShapeStyle {
        VideoDetailActionStripPalette.foregroundStyle(
            isSelected: selected, usesPlain: usesPlain, appTintColor: appTintColor)
    }
    private func iconTint(_ selected: Bool, usesPlain: Bool) -> Color {
        VideoDetailActionStripPalette.buttonTintColor(
            isSelected: selected, usesPlain: usesPlain, appTintColor: appTintColor)
    }
    @ViewBuilder private func avatarSlot(side: CGFloat) -> some View {
        if let owner = model.owner, owner.mid > 0 {
            ownerMenu(owner: owner, side: side)
        } else {
            PlaybackDetailOwnerAvatarImage(
                urlString: nil, side: side, pixelSize: Metrics.avatarPixelSize,
                showsShadow: false, showsBorder: false
            ).accessibilityHidden(true)
        }
    }
    private func stripRow(layout: VideoDetailActionStripLayout, usesPlain: Bool, showsCounts: Bool) -> some View {
        let likeBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.likeCount) : nil
        let coinBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.totalCoinCount) : nil
        let favBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.favoriteCount) : nil
        let shareBadge = showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.shareCount) : nil
        return HStack(spacing: layout.actionSpacing) {
            Group {
                avatarSlot(side: layout.avatarImageSide)
            }.frame(width: layout.avatarColumnWidth, height: layout.rowHeight).padding(
                .trailing, layout.avatarActionSpacing - layout.actionSpacing)
            stripButton(
                title: model.isLiked ? "已点赞" : "点赞",
                icon: model.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                badgeText: likeBadge,
                isSelected: model.isLiked,
                foregroundStyle: iconForegroundStyle(model.isLiked, usesPlain: usesPlain),
                tint: iconTint(model.isLiked, usesPlain: usesPlain),
                disabled: model.isMutatingLike, usesPlain: usesPlain,
                accessibilityValue: likeBadge ?? "",
                interItemSpacing: layout.actionSpacing,
                width: layout.columnWidth,
                height: layout.rowHeight,
                action: handleLikeTap
            )
            .modifier(VideoDetailTripleLongPressModifier(onTripleAction: onTripleAction) {
                suppressNextLikeTap = true
            })
            .accessibilityIdentifier("video.detail.like")
            stripButton(
                title: model.isCoined ? "已投币" : "投币",
                icon: model.isCoined ? BiliCoinSymbol.filled : BiliCoinSymbol.outline,
                badgeText: coinBadge,
                isSelected: model.isCoined,
                foregroundStyle: iconForegroundStyle(model.isCoined, usesPlain: usesPlain),
                tint: iconTint(model.isCoined, usesPlain: usesPlain),
                disabled: model.isMutatingCoin,
                usesPlain: usesPlain, blocksTouches: false,
                accessibilityValue: VideoDetailCoinAccessibilityPolicy.coinAccessibilityValue(
                    badgeText: coinBadge, userCoinCount: model.coinCount),
                interItemSpacing: layout.actionSpacing,
                width: layout.columnWidth,
                height: layout.rowHeight, action: onCoin
            ).accessibilityIdentifier("video.detail.coin")
            stripButton(
                title: model.isFavorited ? "已收藏" : "收藏",
                icon: model.isFavorited ? "star.fill" : "star",
                badgeText: favBadge,
                isSelected: model.isFavorited,
                foregroundStyle: iconForegroundStyle(model.isFavorited, usesPlain: usesPlain),
                tint: iconTint(model.isFavorited, usesPlain: usesPlain),
                disabled: model.isMutatingFavorite || !model.canFavorite, usesPlain: usesPlain,
                accessibilityValue: favBadge ?? "",
                interItemSpacing: layout.actionSpacing,
                width: layout.columnWidth, height: layout.rowHeight, action: onFavorite
            ).accessibilityIdentifier("video.detail.favorite")
            stripButton(
                title: "转发",
                icon: "arrow.2.squarepath",
                badgeText: shareBadge,
                isSelected: false,
                foregroundStyle: iconForegroundStyle(false, usesPlain: usesPlain),
                tint: iconTint(false, usesPlain: usesPlain),
                disabled: (model.aid ?? 0) <= 0, usesPlain: usesPlain,
                accessibilityValue: shareBadge ?? "",
                interItemSpacing: layout.actionSpacing,
                width: layout.columnWidth, height: layout.rowHeight,
                action: { onRepost?() }
            ).accessibilityIdentifier("video.detail.repost")
            VideoDetailMoreMenu(
                api: dependencies.api, aid: model.aid, bvid: model.bvid, shareURL: model.shareURL,
                shareSubject: model.shareSubject, shareMessage: model.shareMessage, usesPlainStyle: usesPlain,
                onTripleAction: onTripleAction, onErrorNotice: onNoticeMessage
            ).frame(width: layout.columnWidth, height: layout.rowHeight)
        }.frame(width: layout.contentGroupWidth, height: layout.rowHeight, alignment: .leading)
    }
    private func stripCountBadgesOverlay(layout: VideoDetailActionStripLayout, usesPlain: Bool) -> some View {
        let likeBadge = VideoDetailActionCountFormatter.badgeText(for: model.likeCount)
        let coinBadge = VideoDetailActionCountFormatter.badgeText(for: model.totalCoinCount)
        let favBadge = VideoDetailActionCountFormatter.badgeText(for: model.favoriteCount)
        return HStack(spacing: layout.actionSpacing) {
            Color.clear
                .frame(width: layout.avatarColumnWidth, height: layout.rowHeight)
                .padding(.trailing, layout.avatarActionSpacing - layout.actionSpacing)
            badgeOverlaySlot(
                badgeText: likeBadge, isSelected: model.isLiked, usesPlain: usesPlain,
                interItemSpacing: layout.actionSpacing, width: layout.columnWidth, height: layout.rowHeight)
            badgeOverlaySlot(
                badgeText: coinBadge, isSelected: model.isCoined, usesPlain: usesPlain,
                interItemSpacing: layout.actionSpacing, width: layout.columnWidth, height: layout.rowHeight)
            badgeOverlaySlot(
                badgeText: favBadge, isSelected: model.isFavorited, usesPlain: usesPlain,
                interItemSpacing: layout.actionSpacing, width: layout.columnWidth, height: layout.rowHeight)
            Color.clear.frame(width: layout.columnWidth, height: layout.rowHeight)
        }
        .frame(width: layout.contentGroupWidth, height: layout.rowHeight, alignment: .leading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    private func badgeOverlaySlot(
        badgeText: String?, isSelected: Bool, usesPlain: Bool, interItemSpacing: CGFloat,
        width: CGFloat, height: CGFloat
    ) -> some View {
        Color.clear
            .frame(width: width, height: height)
            .overlay(alignment: .topTrailing) {
                if let badgeText {
                    VideoDetailActionCountCornerBadge(
                        text: badgeText,
                        isSelected: isSelected,
                        usesPlain: usesPlain,
                        colorScheme: colorScheme,
                        increasedContrast: colorSchemeContrast == .increased,
                        tintFillColor: appTintFillColor,
                        reduceMotion: reduceMotion
                    )
                    .offset(
                        x: VideoDetailActionCountBadgePolicy.horizontalOffset(
                            for: badgeText, availableInterItemSpacing: interItemSpacing),
                        y: VideoDetailActionCountBadgePolicy.verticalOffset
                    )
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.72).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.20, extraBounce: 0), value: badgeText)
            .animation(reduceMotion ? nil : .snappy(duration: 0.20, extraBounce: 0), value: isSelected)
    }
    private func handleLikeTap() {
        if suppressNextLikeTap {
            suppressNextLikeTap = false
            return
        }
        onLike()
    }
    private func stripButton(
        title: String, icon: String, badgeText: String? = nil, isSelected: Bool, foregroundStyle: AnyShapeStyle,
        tint: Color?, disabled: Bool, usesPlain: Bool, blocksTouches: Bool = false, accessibilityValue: String = "",
        interItemSpacing: CGFloat = 24, width: CGFloat, height: CGFloat, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            actionStripIconLabel(systemImage: icon, foregroundStyle: foregroundStyle)
                .biliBounceSymbolEffect(value: isSelected, reduceMotion: reduceMotion)
        }
        .actionStripButtonAppearance(usesPlainStyle: usesPlain, isSelected: isSelected, tint: tint).contentShape(
            Rectangle()
        ).disabled(disabled).allowsHitTesting(!blocksTouches).opacity(disabled ? 0.52 : 1)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .frame(width: width, height: height)
        .overlay(alignment: .topTrailing) {
            if let badgeText {
                VideoDetailActionCountCornerBadge(
                    text: badgeText,
                    isSelected: isSelected,
                    usesPlain: usesPlain,
                    colorScheme: colorScheme,
                    increasedContrast: colorSchemeContrast == .increased,
                    tintFillColor: appTintFillColor,
                    reduceMotion: reduceMotion
                )
                .offset(
                    x: VideoDetailActionCountBadgePolicy.horizontalOffset(
                        for: badgeText, availableInterItemSpacing: interItemSpacing),
                    y: VideoDetailActionCountBadgePolicy.verticalOffset
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.72).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.20, extraBounce: 0), value: badgeText)
        .animation(reduceMotion ? nil : .snappy(duration: 0.20, extraBounce: 0), value: isSelected)
    }
    private func ownerMenu(owner: VideoOwner, side: CGFloat) -> some View {
        let isFollowing = model.isFollowing
        return Menu {
            VideoOwnerRouteLink(owner: owner) { Label("个人空间", systemImage: "person.crop.rectangle") }
                .accessibilityIdentifier("video.detail.ownerMenu.space")
            Button(action: onFollow) {
                Label(isFollowing ? "取消关注" : "关注", systemImage: isFollowing ? "person.badge.minus" : "person.badge.plus")
            }.disabled(model.isMutatingFollow).accessibilityHint(isFollowing ? "取消关注这位 UP 主" : "关注这位 UP 主")
                .accessibilityIdentifier("video.detail.ownerMenu.follow")
        } label: {
            PlaybackDetailOwnerAvatarImage(
                urlString: owner.face?.normalizedBiliURL(), side: side, pixelSize: Metrics.avatarPixelSize,
                showsShadow: false, showsBorder: false
            ).overlay(alignment: .bottomTrailing) {
                ZStack {
                    Circle().fill(VideoDetailTheme.background)
                    Circle().fill(isFollowing ? Color.primary.opacity(0.16) : appTintColor)
                    Image(systemName: isFollowing ? "checkmark" : "plus").font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(isFollowing ? Color.primary.opacity(0.82) : Color.white).contentTransition(
                            reduceMotion ? .identity : .symbolEffect(.replace))
                }.frame(width: 16, height: 16).overlay { Circle().stroke(VideoDetailTheme.background, lineWidth: 2) }
                    .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: isFollowing).accessibilityHidden(true)
                    .offset(x: 2, y: 2)
            }
        }.buttonStyle(.plain).menuIndicator(.hidden).contentShape(Circle()).accessibilityLabel("\(owner.name)，UP 主菜单")
            .accessibilityValue(isFollowing ? "已关注" : "未关注").accessibilityHint("查看个人空间或更改关注状态").accessibilityIdentifier(
                "video.detail.ownerMenu")
    }
}

extension View {
    @ViewBuilder fileprivate func biliBounceSymbolEffect<Value: Equatable>(value: Value, reduceMotion: Bool) -> some View {
        if reduceMotion { self } else { self.symbolEffect(.bounce, value: value) }
    }
}

private struct VideoDetailActionCountCornerBadge: View {
    let text: String
    let isSelected: Bool
    let usesPlain: Bool
    let colorScheme: ColorScheme
    let increasedContrast: Bool
    let tintFillColor: Color
    let reduceMotion: Bool

    private var fillColor: Color {
        if isSelected { return tintFillColor }
        if colorScheme == .dark {
            return Color(white: increasedContrast ? 0.30 : 0.24)
        }
        return Color(white: increasedContrast ? 0.96 : 0.99)
    }

    private var textColor: Color {
        if isSelected { return .white }
        if colorScheme == .dark {
            return Color(white: increasedContrast ? 0.98 : 0.93)
        }
        return usesPlain
            ? Color(white: increasedContrast ? 0.24 : 0.30)
            : Color(white: increasedContrast ? 0.08 : 0.14)
    }

    private var primaryShadowColor: Color {
        if isSelected {
            return colorScheme == .dark ? Color.black.opacity(0.46) : tintFillColor.opacity(0.32)
        }
        return colorScheme == .dark
            ? Color.black.opacity(increasedContrast ? 0.56 : 0.46)
            : Color.black.opacity(increasedContrast ? 0.20 : 0.14)
    }

    private var ambientShadowColor: Color {
        if isSelected {
            return colorScheme == .dark ? Color.black.opacity(0.24) : Color.black.opacity(0.12)
        }
        return colorScheme == .dark
            ? Color.black.opacity(0.24)
            : Color.black.opacity(increasedContrast ? 0.10 : 0.06)
    }

    var body: some View {
        let shape = Capsule(style: .continuous)
        Text(text)
            .font(.system(size: VideoDetailActionCountBadgePolicy.fontSize, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(textColor)
            .contentTransition(reduceMotion ? .identity : .numericText())
            .padding(.horizontal, 5)
            .frame(
                minWidth: VideoDetailActionCountBadgePolicy.minimumWidth,
                minHeight: VideoDetailActionCountBadgePolicy.minimumHeight
            )
            .background(fillColor, in: shape)
            .shadow(
                color: primaryShadowColor,
                radius: VideoDetailActionCountBadgePolicy.primaryShadowRadius,
                x: 0,
                y: VideoDetailActionCountBadgePolicy.primaryShadowYOffset
            )
            .shadow(
                color: ambientShadowColor,
                radius: VideoDetailActionCountBadgePolicy.ambientShadowRadius,
                x: 0,
                y: VideoDetailActionCountBadgePolicy.ambientShadowYOffset
            )
    }
}

private struct VideoDetailTripleLongPressModifier: ViewModifier {
    let onTripleAction: (() -> Void)?
    let onDidTriggerLongPress: () -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if let onTripleAction {
            content
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                        onDidTriggerLongPress()
                        onTripleAction()
                    }
                )
                .accessibilityHint("轻点点赞，长按一键三连")
                .accessibilityAction(named: Text(VideoDetailTripleActionPolicy.actionTitle)) {
                    onTripleAction()
                }
        } else {
            content
        }
    }
}

@MainActor struct VideoDetailActionStripHandlers {
    let onFollow: () -> Void
    let onFollowMID: (Int) -> Void
    let onLike: () -> Void
    let onCoin: () -> Void
    let onFavorite: () -> Void
    let onRepost: (() -> Void)?
    let onTripleAction: () -> Void
    let onOpenDanmakuComposer: (() -> Void)?
    let onRetryPlayURL: () -> Void
    let onNoticeMessage: (String) -> Void

    static func make(
        onToggleFollow: @escaping () async -> Bool,
        onToggleFollowMID: ((Int) async -> Bool)? = nil,
        onToggleLike: @escaping () async -> Bool,
        onPerformTriple: @escaping () async -> Bool,
        onRetryPlayURL: @escaping () async -> Void,
        onShowFavoriteFolders: @escaping () -> Void,
        onShowCoinPicker: @escaping () -> Void,
        onShowRepost: (() -> Void)? = nil,
        onOpenDanmakuComposer: (() -> Void)? = nil,
        onNoticeMessage: @escaping (String) -> Void,
        lightHaptic: @escaping @MainActor () -> Void = Haptics.light,
        mediumHaptic: @escaping @MainActor () -> Void = Haptics.medium,
        successHaptic: @escaping @MainActor () -> Void = Haptics.success
    ) -> Self {
        Self(
            onFollow: {
                lightHaptic()
                Task { if await onToggleFollow() { successHaptic() } }
            },
            onFollowMID: { mid in
                lightHaptic()
                Task {
                    let succeeded: Bool
                    if let onToggleFollowMID {
                        succeeded = await onToggleFollowMID(mid)
                    } else {
                        succeeded = await onToggleFollow()
                    }
                    if succeeded { successHaptic() }
                }
            },
            onLike: {
                lightHaptic()
                Task { if await onToggleLike() { successHaptic() } }
            },
            onCoin: {
                mediumHaptic()
                onShowCoinPicker()
            },
            onFavorite: {
                lightHaptic()
                onShowFavoriteFolders()
            },
            onRepost: onShowRepost.map { handler in
                {
                    lightHaptic()
                    handler()
                }
            },
            onTripleAction: {
                mediumHaptic()
                Task { if await onPerformTriple() { successHaptic() } }
            },
            onOpenDanmakuComposer: onOpenDanmakuComposer,
            onRetryPlayURL: {
                Task { await onRetryPlayURL() }
            },
            onNoticeMessage: onNoticeMessage
        )
    }

    static func make(
        viewModel: VideoDetailViewModel,
        onShowFavoriteFolders: @escaping () -> Void,
        onShowCoinPicker: @escaping () -> Void,
        onOpenDanmakuComposer: (() -> Void)? = nil
    ) -> Self {
        make(
            onToggleFollow: { [weak viewModel] in await viewModel?.toggleFollow() == true },
            onToggleFollowMID: { [weak viewModel] mid in await viewModel?.toggleFollow(mid: mid) == true },
            onToggleLike: { [weak viewModel] in await viewModel?.toggleLike() == true },
            onPerformTriple: { [weak viewModel] in await viewModel?.performTripleAction() == true },
            onRetryPlayURL: { [weak viewModel] in await viewModel?.retryPlayURL() },
            onShowFavoriteFolders: onShowFavoriteFolders,
            onShowCoinPicker: onShowCoinPicker,
            onShowRepost: { [weak viewModel] in viewModel?.presentRepostComposer() },
            onOpenDanmakuComposer: onOpenDanmakuComposer,
            onNoticeMessage: { [weak viewModel] message in viewModel?.interactionMessage = message }
        )
    }
}

struct VideoDetailActionStripContainer: View {
    @ObservedObject var descriptionStore: VideoDetailDescriptionRenderStore
    @ObservedObject var store: VideoDetailInteractionRenderStore
    let contentWidth: CGFloat
    var aid: Int? = nil
    let onFollow: () -> Void
    var onFollowMID: ((Int) -> Void)? = nil
    let onLike: () -> Void
    let onCoin: () -> Void
    let onFavorite: () -> Void
    var onRepost: (() -> Void)? = nil
    var onTripleAction: (() -> Void)? = nil
    var onOpenDanmakuComposer: (() -> Void)? = nil
    var onNoticeMessage: ((String) -> Void)? = nil
    var body: some View {
        let interaction = store.interactionState
        let owner = descriptionStore.owner.flatMap { $0.mid > 0 ? $0 : nil }
        let mutating = store.isMutatingInteraction
        let model = VideoDetailActionStripModel(
            owner: owner, ownerFanCountText: descriptionStore.fanCountText,
            staffMembers: descriptionStore.staffMembers,
            staffFollowingByMID: interaction.staffFollowingByMID,
            mutatingFollowMIDs: store.mutatingFollowMIDs,
            currentUserMID: descriptionStore.currentUserMID,
            aid: aid, bvid: descriptionStore.bvidText,
            canFavorite: descriptionStore.canFavorite,
            shareURL: descriptionStore.shareURL, shareSubject: descriptionStore.shareSubject,
            shareMessage: descriptionStore.shareMessage, contentWidth: contentWidth,
            isFollowing: interaction.isFollowing, isLiked: interaction.isLiked,
            isCoined: interaction.isCoined, isFavorited: interaction.isFavorited, coinCount: interaction.coinCount,
            isMutatingLike: mutating, isMutatingCoin: mutating, isMutatingFavorite: mutating,
            isMutatingFollow: mutating, likeCount: descriptionStore.likeCount,
            totalCoinCount: descriptionStore.coinCount, favoriteCount: descriptionStore.favoriteCount,
            shareCount: descriptionStore.shareCount
        )
        VideoDetailActionStrip(
            model: model, onFollow: onFollow, onFollowMID: onFollowMID, onLike: onLike, onCoin: onCoin,
            onFavorite: onFavorite, onRepost: onRepost, onTripleAction: onTripleAction,
            onOpenDanmakuComposer: onOpenDanmakuComposer, onNoticeMessage: onNoticeMessage
        )
            .equatable()
    }
}

struct VideoDetailDescriptionRenderSnapshot: Equatable {
    var videoIdentity = ""
    var bvidText = ""
    var titleText = ""
    var owner: VideoOwner?
    var staffMembers: [VideoStaffMember] = []
    var currentUserMID: Int?
    var viewCountText = "-"
    var danmakuCountText = "-"
    var likeCount: Int?
    var coinCount: Int?
    var favoriteCount: Int?
    var shareCount: Int?
    var fanCountText = "粉丝 -"
    var publishDateText = "-"
    var publishDateSubtitleText: String?
    var descriptionText = "这个视频暂时没有简介。"
    var hasResolvedDetailMetadata = false
    var canFavorite = false
    var isChargingExclusive = false
    var contentNoticeText: String?
    var tags: [VideoTag] = []
    var showsTags = LibraryStore.defaultShowsVideoDetailTags
    var shareURL: URL?
    var shareSubject = ""
    var shareMessage = "来自哔哩哔哩的视频"
    var isFollowing = false
    var isMutatingInteraction = false
    init() {}
    init(viewModel: VideoDetailViewModel) {
        let detail = viewModel.detail
        let trimmedTitle = detail.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let bvid = detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        videoIdentity = !bvid.isEmpty ? bvid : ((detail.aid ?? 0) > 0 ? "aid:\(detail.aid!)" : "")
        bvidText = VideoDetailOverviewMetadataPolicy.copyableBVIDText(from: bvid) ?? ""
        titleText = detail.title
        owner = detail.owner
        staffMembers = detail.effectiveStaffMembers
        currentUserMID = viewModel.sessionStore.user?.mid ?? viewModel.sessionStore.mainAccountMID
        viewCountText = BiliFormatters.compactCount(detail.stat?.view)
        danmakuCountText = BiliFormatters.compactCount(detail.stat?.danmaku)
        likeCount = detail.stat?.like
        coinCount = detail.stat?.coin
        favoriteCount = detail.stat?.favorite
        shareCount = detail.stat?.share
        fanCountText = viewModel.uploaderFanCountText
        publishDateText = viewModel.detailDisplayMetrics.publishDateText
        publishDateSubtitleText = viewModel.detailDisplayMetrics.publishDateSubtitleText
        let desc = (detail.desc ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        descriptionText = desc.isEmpty ? "这个视频暂时没有简介。" : desc
        hasResolvedDetailMetadata = viewModel.hasResolvedDetailMetadata
        canFavorite = viewModel.detailDisplayMetrics.canFavorite
        isChargingExclusive = detail.isChargingExclusive
        contentNoticeText = detail.contentNotice
        tags = viewModel.videoTags
        showsTags = viewModel.libraryStore.showsVideoDetailTags
        shareURL = bvid.isEmpty ? nil : URL(string: "https://www.bilibili.com/video/\(bvid)")
        shareSubject = trimmedTitle
        shareMessage = trimmedTitle.isEmpty ? "来自哔哩哔哩的视频" : trimmedTitle
        isFollowing = viewModel.interactionState.isFollowing
        isMutatingInteraction = viewModel.isMutatingFollow
    }
}

@MainActor final class VideoDetailDescriptionRenderStore: ObservableObject {
    @Published private(set) var snapshot = VideoDetailDescriptionRenderSnapshot()
    private var deferredSnapshot = VideoDetailDeferredValue<VideoDetailDescriptionRenderSnapshot>()
    var videoIdentity: String { snapshot.videoIdentity }
    var bvidText: String { snapshot.bvidText }
    var titleText: String { snapshot.titleText }
    var owner: VideoOwner? { snapshot.owner }
    var staffMembers: [VideoStaffMember] { snapshot.staffMembers }
    var currentUserMID: Int? { snapshot.currentUserMID }
    var viewCountText: String { snapshot.viewCountText }
    var danmakuCountText: String { snapshot.danmakuCountText }
    var likeCount: Int? { snapshot.likeCount }
    var coinCount: Int? { snapshot.coinCount }
    var favoriteCount: Int? { snapshot.favoriteCount }
    var shareCount: Int? { snapshot.shareCount }
    var fanCountText: String { snapshot.fanCountText }
    var publishDateText: String { snapshot.publishDateText }
    var publishDateSubtitleText: String? { snapshot.publishDateSubtitleText }
    var descriptionText: String { snapshot.descriptionText }
    var hasResolvedDetailMetadata: Bool { snapshot.hasResolvedDetailMetadata }
    var canFavorite: Bool { snapshot.canFavorite }
    var isChargingExclusive: Bool { snapshot.isChargingExclusive }
    var shareURL: URL? { snapshot.shareURL }
    var shareSubject: String { snapshot.shareSubject }
    var shareMessage: String { snapshot.shareMessage }
    var isFollowing: Bool { snapshot.isFollowing }
    var isMutatingInteraction: Bool { snapshot.isMutatingInteraction }
    var contentNoticeText: String? { snapshot.contentNoticeText }
    var tags: [VideoTag] { snapshot.tags }
    var showsTags: Bool { snapshot.showsTags }
    func update(_ next: VideoDetailDescriptionRenderSnapshot) {
        if let next = deferredSnapshot.submit(next, current: snapshot, isEquivalent: ==) { snapshot = next }
    }
    func setUpdatesDeferred(_ deferred: Bool) {
        if let pending = deferredSnapshot.setDeferred(deferred), pending != snapshot { snapshot = pending }
    }
}

nonisolated enum VideoDetailOverviewMetadataPolicy {
    static let collapsedTitleLineLimit = 2

    static func copyableBVIDText(from rawBVID: String) -> String? {
        let trimmed = rawBVID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.uppercased().hasPrefix("BV"), trimmed.count >= 10 else { return nil }
        return trimmed
    }
}

struct VideoDetailInfoPresentation {
    let titleText, descriptionText: String
    let copyableBVID: String?
    let hasDescriptionContent: Bool
    let ownerName: String?
    let isChargingExclusive: Bool
    let visibleTags: [VideoTag]
    let detailMetadataText, metadataText: String
    var hasExpandedContent: Bool {
        copyableBVID != nil || hasDescriptionContent || isChargingExclusive || !visibleTags.isEmpty
    }
    init(store: VideoDetailDescriptionRenderStore, isExpanded: Bool, showsTags: Bool? = nil) {
        _ = isExpanded
        titleText = store.titleText.isEmpty ? "视频详情" : store.titleText
        descriptionText = store.descriptionText
        copyableBVID = VideoDetailOverviewMetadataPolicy.copyableBVIDText(from: store.bvidText)
        let trimmed = descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
        let placeholders = CharacterSet(charactersIn: "-—–")
        hasDescriptionContent =
            !trimmed.isEmpty && trimmed != "这个视频暂时没有简介。"
            && !trimmed.unicodeScalars.allSatisfy { placeholders.contains($0) }
        let name = store.owner?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        ownerName = name.isEmpty ? nil : name
        isChargingExclusive = store.isChargingExclusive
        let effectiveShowsTags = showsTags ?? store.showsTags
        visibleTags = effectiveShowsTags ? store.tags : []
        var parts = [String]()
        if store.viewCountText != "-" { parts.append("\(store.viewCountText)观看") }
        if store.danmakuCountText != "-" && store.danmakuCountText != "0" {
            parts.append("\(store.danmakuCountText)弹幕")
        }
        if store.publishDateText != "-" { parts.append(store.publishDateText) }
        detailMetadataText = parts.joined(separator: " · ")
        let components = [ownerName, detailMetadataText].compactMap { ($0?.isEmpty == false) ? $0 : nil }
        metadataText = components.isEmpty ? "视频详情" : components.joined(separator: " · ")
    }
}

struct VideoDetailInfoTitleText: View {
    let text: String
    let isExpanded: Bool
    static func resolvedLineLimit(isExpanded: Bool) -> Int? {
        isExpanded ? nil : VideoDetailOverviewMetadataPolicy.collapsedTitleLineLimit
    }
    var body: some View {
        PlaybackDetailTitleText(text: text, lineLimit: Self.resolvedLineLimit(isExpanded: isExpanded), lineSpacing: 2)
            .transaction { $0.animation = nil }
    }
}

struct VideoDetailInfoLoadingPlaceholder: View {
    let titleText: String
    var isExpanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SkeletonBlock(height: 18, shape: .rounded(5)).accessibilityHidden(true)
            } else {
                VideoDetailInfoTitleText(text: titleText, isExpanded: isExpanded)
            }
            HStack(spacing: 8) {
                SkeletonBlock(width: 72, height: 11, shape: .capsule)
                SkeletonBlock(width: 84, height: 11, shape: .capsule)
                SkeletonBlock(width: 58, height: 11, shape: .capsule)
                Spacer(minLength: 0)
            }.frame(height: 24, alignment: .center).allowsHitTesting(false).accessibilityHidden(true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct VideoDetailNoHighlightButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

struct VideoDetailResolvedInfoContent: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var store: VideoDetailDescriptionRenderStore
    @Binding var isExpanded: Bool
    var allowsCollapse = true
    var hidesOwnerInMetadata = false
    var omitsExpandedContent = false
    var showsTags: Bool? = nil
    var contentWidth: CGFloat? = nil
    var onToast: ((String) -> Void)? = nil
    private var effectiveIsExpanded: Bool { !allowsCollapse || isExpanded }
    static func canToggleExpansion(
        allowsCollapse: Bool,
        presentation: VideoDetailInfoPresentation,
        titleExceedsCollapsedLimit: Bool
    ) -> Bool {
        allowsCollapse && (presentation.hasExpandedContent || titleExceedsCollapsedLimit)
    }
    @MainActor static func canToggleExpansion(
        allowsCollapse: Bool,
        presentation: VideoDetailInfoPresentation,
        contentWidth: CGFloat = 358,
        contentSizeCategory: UIContentSizeCategory = .large
    ) -> Bool {
        guard allowsCollapse else { return false }
        if presentation.hasExpandedContent { return true }
        let titleFont = AppTypography.Role.videoDetailTitle.uiFont(contentSizeCategory: contentSizeCategory)
        let exceeds = VideoDetailNativeInfoLayoutCalculator.titleExceedsCollapsedLineLimit(
            text: presentation.titleText, font: titleFont, width: contentWidth)
        return canToggleExpansion(
            allowsCollapse: allowsCollapse, presentation: presentation, titleExceedsCollapsedLimit: exceeds)
    }
    var body: some View {
        let presentation = VideoDetailInfoPresentation(
            store: store, isExpanded: effectiveIsExpanded, showsTags: showsTags)
        VStack(alignment: .leading, spacing: 6) {
            disclosureHeader(presentation: presentation)
                .commentCopyContextMenu(text: store.titleText, title: "复制标题")
                .zIndex(1)
            if !omitsExpandedContent && effectiveIsExpanded && presentation.hasExpandedContent {
                expandedDetailContent(presentation: presentation)
                    .transition(.opacity)
                    .padding(.top, VideoDetailSummarySpacingPolicy.metadataToInlineDescription - VideoDetailSummarySpacingPolicy.titleToMetadata)
                    .zIndex(0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(allowsCollapse && !reduceMotion ? .snappy(duration: 0.22) : nil, value: effectiveIsExpanded)
    }
    @ViewBuilder private func disclosureHeader(presentation: VideoDetailInfoPresentation) -> some View {
        let canToggle = Self.canToggleExpansion(
            allowsCollapse: allowsCollapse, presentation: presentation,
            contentWidth: contentWidth ?? 358,
            contentSizeCategory: dynamicTypeSize.uiContentSizeCategory)
        let headerBody = VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                VideoDetailInfoTitleText(text: presentation.titleText, isExpanded: effectiveIsExpanded)
                if canToggle {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(effectiveIsExpanded ? 180 : 0))
                        .foregroundStyle(CommentPalette.secondaryMeta)
                        .frame(width: 24, height: 22)
                        .accessibilityHidden(true)
                }
            }
            metadataText(presentation: presentation)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
                .transaction { $0.animation = nil }
        }
        .frame(maxWidth: .infinity, minHeight: canToggle ? 44 : nil, alignment: .leading)
        .contentShape(Rectangle())

        if canToggle {
            Button {
                Haptics.light()
                if reduceMotion {
                    isExpanded.toggle()
                } else {
                    withAnimation(.snappy(duration: 0.22)) { isExpanded.toggle() }
                }
            } label: {
                headerBody
            }
            .buttonStyle(VideoDetailNoHighlightButtonStyle())
            .accessibilityLabel("\(presentation.titleText)，\(presentation.metadataText)，\(effectiveIsExpanded ? "收起视频详情" : "展开视频详情")")
            .accessibilityIdentifier("ui.videoDetail.info.expandToggle")
        } else {
            headerBody
        }
    }
    @ViewBuilder private func expandedDetailContent(presentation: VideoDetailInfoPresentation) -> some View {
        VideoDetailExpandedDetailContent(presentation: presentation, onToast: onToast)
    }
    private func metadataText(presentation: VideoDetailInfoPresentation) -> Text {
        if !hidesOwnerInMetadata, let ownerName = presentation.ownerName, !ownerName.isEmpty {
            let prefix = Text(ownerName).font(.system(.footnote, weight: .semibold)).foregroundStyle(
                CommentPalette.authorName)
            guard !presentation.detailMetadataText.isEmpty else { return prefix }
            return prefix
                + Text(" · \(presentation.detailMetadataText)").font(.caption).foregroundStyle(
                    CommentPalette.secondaryMeta)
        }
        return Text(presentation.detailMetadataText.isEmpty ? "视频详情" : presentation.detailMetadataText).font(.caption)
            .foregroundStyle(CommentPalette.secondaryMeta)
    }
}

private struct VideoDetailBVIDCopyChip: View {
    let bvid: String
    var onToast: ((String) -> Void)? = nil

    private func copyBVID() {
        UIPasteboard.general.string = bvid
        Haptics.success()
        let message = "已复制 \(bvid)"
        if let onToast {
            onToast(message)
        } else {
            UIAccessibility.post(notification: .announcement, argument: message)
        }
    }

    var body: some View {
        Button(action: copyBVID) {
            HStack(spacing: VideoDetailTagsFlowLayoutCalculator.iconSpacing) {
                Image(systemName: "doc.on.doc")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(CommentPalette.secondaryMeta)
                    .accessibilityHidden(true)
                Text(bvid)
                    .appTypography(.commentMeta, fallback: .caption)
                    .monospacedDigit()
                    .foregroundStyle(CommentPalette.secondaryMeta)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, VideoDetailTagsFlowLayoutCalculator.horizontalPadding)
            .padding(.vertical, VideoDetailTagsFlowLayoutCalculator.verticalPadding)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(VideoDetailTagChipButtonStyle())
        .contextMenu {
            Button(action: copyBVID) {
                Label("复制 BV 号", systemImage: "doc.on.doc")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("video.detail.intro.copyBVID")
        .accessibilityLabel("复制 BV 号，\(bvid)")
        .accessibilityHint("轻点复制 BV 号")
    }
}

private struct VideoDetailExpandedDetailContent: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let presentation: VideoDetailInfoPresentation
    var onToast: ((String) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: VideoDetailExpandedContentLayoutCalculator.chipDescriptionSpacing) {
            if presentation.isChargingExclusive {
                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                    Text("充电专属")
                        .font(.caption)
                        .monospacedDigit()
                }
                .foregroundStyle(CommentPalette.secondaryMeta)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color(uiColor: .secondarySystemFill).opacity(0.65), in: Capsule(style: .continuous))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if presentation.hasDescriptionContent {
                BiliLinkedText(
                    presentation.descriptionText,
                    font: AppTypography.Role.videoDetailBody.uiFont(
                        contentSizeCategory: dynamicTypeSize.uiContentSizeCategory),
                    textColor: CommentPalette.authorName, lineSpacing: 3.5
                )
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .commentCopyContextMenu(text: presentation.descriptionText, title: "复制简介")
            }
            if presentation.copyableBVID != nil || !presentation.visibleTags.isEmpty {
                VideoDetailTagsFlowView(
                    tags: presentation.visibleTags,
                    onToast: onToast,
                    bvidText: presentation.copyableBVID)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct VideoDetailExpandedDescriptionBlock: View {
    @ObservedObject var store: VideoDetailDescriptionRenderStore
    var showsTags: Bool? = nil
    var topSpacing: CGFloat = 0
    var onToast: ((String) -> Void)? = nil
    var body: some View {
        if store.hasResolvedDetailMetadata {
            let presentation = VideoDetailInfoPresentation(store: store, isExpanded: true, showsTags: showsTags)
            if presentation.hasExpandedContent {
                VideoDetailExpandedDetailContent(presentation: presentation, onToast: onToast)
                    .padding(.top, topSpacing)
            }
        }
    }
}

struct VideoTagsFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width.map { max($0, 1) } ?? .greatestFiniteMagnitude
        var cursorX: CGFloat = 0
        var cursorY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        var hasItem = false

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            let clampedWidth = min(size.width, maxWidth)
            if hasItem, cursorX > 0, cursorX + clampedWidth > maxWidth {
                maxRowWidth = max(maxRowWidth, cursorX - horizontalSpacing)
                cursorX = 0
                cursorY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            hasItem = true
            cursorX += clampedWidth + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        guard hasItem else { return .zero }
        maxRowWidth = max(maxRowWidth, cursorX - horizontalSpacing)
        let resolvedWidth = proposal.width ?? maxRowWidth
        return CGSize(width: resolvedWidth, height: cursorY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = max(bounds.width, 1)
        var cursorX = bounds.minX
        var cursorY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            let clampedWidth = min(size.width, maxWidth)
            if cursorX > bounds.minX, cursorX + clampedWidth > bounds.maxX {
                cursorX = bounds.minX
                cursorY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: cursorX, y: cursorY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: clampedWidth, height: size.height))
            cursorX += clampedWidth + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct VideoDetailTagChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Color(uiColor: configuration.isPressed ? .secondarySystemFill : .tertiarySystemFill),
                in: Capsule(style: .continuous))
    }
}

struct VideoDetailTagsFlowView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.openSearchKeywordAction) private var openSearchKeyword
    @Environment(\.openAppURLAction) private var openAppURL
    let tags: [VideoTag]
    var onToast: ((String) -> Void)? = nil
    var bvidText: String? = nil

    var body: some View {
        let normalizedBVID = bvidText.flatMap { VideoDetailOverviewMetadataPolicy.copyableBVIDText(from: $0) }
        if normalizedBVID != nil || !tags.isEmpty {
            VideoTagsFlowLayout(
                horizontalSpacing: VideoDetailTagsFlowLayoutCalculator.horizontalSpacing,
                verticalSpacing: VideoDetailTagsFlowLayoutCalculator.verticalSpacing
            ) {
                if let normalizedBVID {
                    VideoDetailBVIDCopyChip(bvid: normalizedBVID, onToast: onToast)
                }
                ForEach(tags) { tag in
                    chipButton(for: tag)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("video.detail.tags")
        }
    }

    private func chipButton(for tag: VideoTag) -> some View {
        let iconName = VideoDetailTagsFlowLayoutCalculator.iconSystemName(for: tag)
        let primaryAction = VideoDetailTagsFlowLayoutCalculator.resolvedPrimaryAction(for: tag)
        return Button {
            Haptics.light()
            if let primaryAction {
                openAppURL?(primaryAction.url)
            } else {
                openSearchKeyword?(tag.copyableTitle)
            }
        } label: {
            HStack(spacing: VideoDetailTagsFlowLayoutCalculator.iconSpacing) {
                if let iconName {
                    Image(systemName: iconName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(appTintColor)
                        .accessibilityHidden(true)
                }
                Text(tag.displayTitle)
                    .appTypography(.commentMeta, fallback: .caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, VideoDetailTagsFlowLayoutCalculator.horizontalPadding)
            .padding(.vertical, VideoDetailTagsFlowLayoutCalculator.verticalPadding)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(VideoDetailTagChipButtonStyle())
        .contextMenu {
            Button {
                UIPasteboard.general.string = tag.copyableTitle
                Haptics.success()
                if let onToast {
                    onToast("已复制「\(tag.copyableTitle)」")
                } else {
                    UIAccessibility.post(notification: .announcement, argument: "已复制标签名")
                }
            } label: {
                Label("复制标签名", systemImage: "doc.on.doc")
            }
            Button {
                openSearchKeyword?(tag.copyableTitle)
            } label: {
                Label("搜索此标签", systemImage: "magnifyingglass")
            }
            if let primaryAction {
                Button {
                    openAppURL?(primaryAction.url)
                } label: {
                    Label(primaryAction.menuTitle, systemImage: primaryAction.menuSystemImage)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(VideoDetailTagsFlowLayoutCalculator.accessibilityLabel(for: tag))
        .accessibilityHint(VideoDetailTagsFlowLayoutCalculator.accessibilityHint(for: tag))
    }
}

struct VideoDetailInfoBlock: View {
    @ObservedObject var store: VideoDetailDescriptionRenderStore
    let defaultExpanded: Bool
    var hidesOwnerInMetadata = false
    var omitsExpandedContent = false
    var showsTags: Bool? = nil
    var contentWidth: CGFloat? = nil
    var onToast: ((String) -> Void)? = nil
    @State private var isExpanded: Bool
    init(
        store: VideoDetailDescriptionRenderStore,
        defaultExpanded: Bool = LibraryStore.defaultVideoDetailDefaultExpandDescriptionEnabled,
        hidesOwnerInMetadata: Bool = false,
        omitsExpandedContent: Bool = false,
        showsTags: Bool? = nil,
        contentWidth: CGFloat? = nil,
        onToast: ((String) -> Void)? = nil
    ) {
        self.store = store
        self.defaultExpanded = defaultExpanded
        self.hidesOwnerInMetadata = hidesOwnerInMetadata
        self.omitsExpandedContent = omitsExpandedContent
        self.showsTags = showsTags
        self.contentWidth = contentWidth
        self.onToast = onToast
        _isExpanded = State(initialValue: defaultExpanded)
    }
    var body: some View {
        Group {
            if store.hasResolvedDetailMetadata {
                VideoDetailResolvedInfoContent(
                    store: store, isExpanded: defaultExpanded ? .constant(true) : $isExpanded,
                    allowsCollapse: !defaultExpanded, hidesOwnerInMetadata: hidesOwnerInMetadata,
                    omitsExpandedContent: omitsExpandedContent, showsTags: showsTags, contentWidth: contentWidth,
                    onToast: onToast)
            } else {
                VideoDetailInfoLoadingPlaceholder(titleText: store.titleText, isExpanded: defaultExpanded)
            }
        }.onChange(of: store.videoIdentity) { oldValue, newValue in
            if !oldValue.isEmpty, oldValue != newValue { isExpanded = defaultExpanded }
        }.onChange(of: defaultExpanded) { _, newValue in isExpanded = newValue }
    }
}

struct VideoDetailHistoryBackMenu: View {
    let history: NavigationHistoryContext
    @ObservedObject private var controller: NavigationHistoryController
    @Environment(\.navigationHistoryBackAction) private var envOnBack
    private let explicitBackAction: (() -> Void)?
    private let circularControlSize: CGFloat?
    private let systemImage: String
    private let accessibilityLabelText: String
    private let accessibilityID: String
    init(
        history: NavigationHistoryContext, onBack: (() -> Void)? = nil, circularControlSize: CGFloat? = nil,
        systemImage: String = "chevron.backward",
        accessibilityLabel: String = "返回",
        accessibilityIdentifier: String = "video.detail.history-back"
    ) {
        self.history = history
        controller = history.controller
        explicitBackAction = onBack
        self.circularControlSize = circularControlSize
        self.systemImage = systemImage
        accessibilityLabelText = accessibilityLabel
        accessibilityID = accessibilityIdentifier
    }
    private func performBack() {
        if let explicitBackAction {
            explicitBackAction()
        } else if let envOnBack {
            envOnBack()
        } else {
            history.popOne()
        }
    }
    private var iconLabel: some View {
        let side = circularControlSize ?? 38
        let image = Image(systemName: systemImage)
        return Group { if circularControlSize != nil { image.font(.system(size: 17, weight: .medium)) } else { image } }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
    }
    @ViewBuilder private var menuOrButton: some View {
        if controller.entries.isEmpty {
            Button(action: performBack) { iconLabel }
        } else {
            Menu {
                ForEach(controller.entries) { entry in
                    Button(entry.title) { history.pop(to: entry) }.accessibilityIdentifier(
                        "video.detail.history.depth.\(entry.depth)")
                }
            } label: {
                iconLabel
            } primaryAction: {
                performBack()
            }
        }
    }
    var body: some View {
        Group { if circularControlSize != nil { menuOrButton.buttonStyle(.plain) } else { menuOrButton } }.tint(
            .primary
        ).foregroundStyle(.primary).accessibilityLabel(accessibilityLabelText).accessibilityHint("长按查看导航历史")
            .accessibilityIdentifier(accessibilityID).onAppear {
                history.refresh()
                history.scheduleRefresh()
            }
    }
}

struct VideoDetailPinnedStaticProgressTrack: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let progress: Double
    var isExpanded = false
    var body: some View {
        let clampedProgress = min(max(progress, 0), 1)
        let barHeight =
            isExpanded ? VideoDetailPinnedProgressBar.expandedVisibleHeight : VideoDetailPinnedProgressBar.visibleHeight
        ZStack(alignment: .bottomLeading) {
            Color.clear
            Capsule().fill(Color.white.opacity(isExpanded ? 0.34 : 0.24)).frame(height: barHeight)
            Capsule().fill(appTintColor).frame(maxWidth: .infinity).frame(
                height: barHeight
            ).scaleEffect(x: clampedProgress, y: 1, anchor: .leading)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: isExpanded)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .frame(height: VideoDetailPinnedProgressBar.height)
    }
}

struct VideoDetailPinnedProgressBar: View {
    static let height: CGFloat = 28
    static let visibleHeight: CGFloat = 3
    static let expandedVisibleHeight: CGFloat = 7
    let playerViewModel: PlayerStateViewModel
    @ObservedObject var playbackClock: PlayerPlaybackClock
    let onPrepareSeek: (Double) -> Void
    @State private var isPlayerSeekable: Bool
    @State var isScrubbing = false
    @State var scrubProgress = 0.0
    @State var lastPreparedProgress = -1.0
    init(playerViewModel: PlayerStateViewModel, onPrepareSeek: @escaping (Double) -> Void) {
        self.playerViewModel = playerViewModel
        _playbackClock = ObservedObject(wrappedValue: playerViewModel.playbackClock)
        _isPlayerSeekable = State(initialValue: playerViewModel.canSeek)
        self.onPrepareSeek = onPrepareSeek
    }
    static func clamped(_ progress: Double) -> Double { min(max(progress, 0), 1) }
    var displayedProgress: Double { isScrubbing ? Self.clamped(scrubProgress) : playbackProgress }
    var playbackProgress: Double { Self.clamped(playbackClock.displayProgress) }
    var resolvedDuration: TimeInterval? { playbackClock.duration ?? playerViewModel.displayDuration }
    var canSeek: Bool { (isPlayerSeekable || playerViewModel.canSeek) && (resolvedDuration ?? 0) > 0 }
    private var canInteract: Bool { canSeek && !playerViewModel.isTerminated }
    var displayedTime: TimeInterval {
        guard isScrubbing, let duration = resolvedDuration, duration > 0 else {
            return max(playbackClock.displayCurrentTime, 0)
        }
        return displayedProgress * duration
    }
    var accessibilityStep: Double {
        guard let duration = resolvedDuration, duration > 0 else { return 0.05 }
        return min(max(10 / duration, 0.01), 0.10)
    }
    var accessibilityValue: String {
        PlayerProgressAccessibilityFormatter.accessibilityValue(
            progress: displayedProgress,
            duration: resolvedDuration)
    }
    private var floatingScrubTimeText: String? {
        guard isScrubbing, let duration = resolvedDuration, duration.isFinite, duration > 0 else { return nil }
        let current = Int(min(max(displayedTime, 0), duration).rounded())
        let total = max(1, Int(duration.rounded()))
        return "\(PlayerProgressAccessibilityFormatter.formatTimestamp(current)) / \(PlayerProgressAccessibilityFormatter.formatTimestamp(total))"
    }
    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .bottom) {
                if let timeText = floatingScrubTimeText {
                    Text(timeText)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .biliPlayerLegibleClearGlass(interactive: false, in: Capsule())
                        .offset(y: -14)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                VideoDetailPinnedStaticProgressTrack(progress: displayedProgress, isExpanded: isScrubbing)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    guard canInteract else {
                        isScrubbing = false
                        lastPreparedProgress = -1
                        return
                    }
                    let p = width > 0 ? Self.clamped(Double(value.location.x / width)) : 0
                    if !isScrubbing {
                        Haptics.light()
                        prepareWarmup(p, force: true)
                        playerViewModel.beginUserScrubInteraction(source: .pinnedProgress)
                    }
                    isScrubbing = true
                    scrubProgress = p
                    prepareWarmup(p, force: false)
                }.onEnded { value in
                    guard canInteract else {
                        isScrubbing = false
                        lastPreparedProgress = -1
                        return
                    }
                    isScrubbing = false
                    Haptics.light()
                    seek(to: width > 0 ? Self.clamped(Double(value.location.x / width)) : 0, beginsInteraction: false)
                }
            ).accessibilityElement().accessibilityLabel("视频进度").accessibilityValue(accessibilityValue)
                .accessibilityAdjustableAction { direction in
                    guard canInteract else { return }
                    switch direction {
                    case .increment: seek(to: displayedProgress + accessibilityStep)
                    case .decrement: seek(to: displayedProgress - accessibilityStep)
                    default: break
                    }
                }.allowsHitTesting(canSeek).disabled(!canSeek)
        }.frame(height: Self.height)
        .onReceive(playerViewModel.$isSeekable.removeDuplicates()) { _ in
            let nextSeekable = playerViewModel.canSeek
            if isPlayerSeekable != nextSeekable { isPlayerSeekable = nextSeekable }
        }
    }
    private func seek(to progress: Double, beginsInteraction: Bool = true) {
        guard canInteract else { return }
        let p = Self.clamped(progress)
        scrubProgress = p
        prepareWarmup(p, force: true)
        if beginsInteraction { playerViewModel.beginUserScrubInteraction(source: .pinnedProgress) }
        playerViewModel.seekAfterSliderCommit(to: p)
        lastPreparedProgress = -1
    }
    private func prepareWarmup(_ progress: Double, force: Bool) {
        guard canInteract else { return }
        let p = Self.clamped(progress)
        guard force || abs(p - lastPreparedProgress) >= 0.008 else { return }
        lastPreparedProgress = p
        onPrepareSeek(p)
    }
}

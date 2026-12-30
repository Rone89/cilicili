import Combine
import SwiftUI
import UIKit

@MainActor struct VideoDetailNativeActionsSpec {
    let descriptionStore: VideoDetailDescriptionRenderStore
    let interactionStore: VideoDetailInteractionRenderStore
    let placeholderStore: VideoDetailPlayerPlaceholderRenderStore
    let aid: Int?
    let showsNetworkDiagnosticsButton: Bool
    let onFollow: () -> Void
    let onFollowMID: ((Int) -> Void)?
    let onLike: () -> Void
    let onCoin: () -> Void
    let onFavorite: () -> Void
    let onRepost: (() -> Void)?
    let onTripleAction: (() -> Void)?
    let onOpenDanmakuComposer: (() -> Void)?
    let onShowNetworkDiagnostics: () -> Void
    let onRetryPlayURL: () -> Void
    let onNoticeMessage: (String) -> Void

    init(
        descriptionStore: VideoDetailDescriptionRenderStore,
        interactionStore: VideoDetailInteractionRenderStore,
        placeholderStore: VideoDetailPlayerPlaceholderRenderStore,
        aid: Int?,
        showsNetworkDiagnosticsButton: Bool,
        onFollow: @escaping () -> Void,
        onFollowMID: ((Int) -> Void)? = nil,
        onLike: @escaping () -> Void,
        onCoin: @escaping () -> Void,
        onFavorite: @escaping () -> Void,
        onRepost: (() -> Void)? = nil,
        onTripleAction: (() -> Void)?,
        onOpenDanmakuComposer: (() -> Void)?,
        onShowNetworkDiagnostics: @escaping () -> Void,
        onRetryPlayURL: @escaping () -> Void,
        onNoticeMessage: @escaping (String) -> Void
    ) {
        self.descriptionStore = descriptionStore
        self.interactionStore = interactionStore
        self.placeholderStore = placeholderStore
        self.aid = aid
        self.showsNetworkDiagnosticsButton = showsNetworkDiagnosticsButton
        self.onFollow = onFollow
        self.onFollowMID = onFollowMID
        self.onLike = onLike
        self.onCoin = onCoin
        self.onFavorite = onFavorite
        self.onRepost = onRepost
        self.onTripleAction = onTripleAction
        self.onOpenDanmakuComposer = onOpenDanmakuComposer
        self.onShowNetworkDiagnostics = onShowNetworkDiagnostics
        self.onRetryPlayURL = onRetryPlayURL
        self.onNoticeMessage = onNoticeMessage
    }
}

nonisolated enum VideoDetailNativePlayURLNoticeKind: Equatable, Sendable {
    case none
    case failed(String)
    case idleRetry
    case unplayable

    static func resolve(
        selectedPlayVariant: PlayVariant?,
        playURLState: LoadingState,
        isDetailLoaded: Bool
    ) -> Self {
        if selectedPlayVariant == nil {
            switch playURLState {
            case .failed(let message):
                return .failed(message)
            case .idle where isDetailLoaded:
                return .idleRetry
            default:
                return .none
            }
        }
        if selectedPlayVariant?.isPlayable == false {
            return .unplayable
        }
        return .none
    }
}

struct VideoDetailNativeActionsLayout {
    let totalHeight: CGFloat
    let inset: CGFloat
    let contentWidth: CGFloat
    let usesWideOwnerStrip: Bool
    let stacksWideOwnerAndActions: Bool
    let isAccessibilityDynamicType: Bool
    let usesPlainStyle: Bool
    let showsCounts: Bool
    let stripHeight: CGFloat
    let wideOwnerRowHeight: CGFloat
    let wideOwnerActionSpacing: CGFloat
    let compactOwnerRowHeight: CGFloat
    let compactOwnerActionSpacing: CGFloat
    let diagnosticsFrame: CGRect?
    let fallbackNoticeFrame: CGRect?
    let interactionNoticeFrame: CGRect?
    let playURLNoticeFrame: CGRect?
    let playURLFailedHeaderHeight: CGFloat
    let playURLFailedMessageHeight: CGFloat
    let activeFallbackMessage: String?
    let activeInteractionMessage: String?
    let playURLNoticeKind: VideoDetailNativePlayURLNoticeKind
    let model: VideoDetailActionStripModel
    let hasDanmakuComposer: Bool
    let captionFont: UIFont
    let subheadlineSemiboldFont: UIFont
    let footnoteSemiboldFont: UIFont
}

@MainActor enum VideoDetailNativeActionsLayoutCalculator {
    static let diagnosticsButtonHeight: CGFloat = 38
    static let noticeSpacing: CGFloat = 8
    static let noticeCornerRadius: CGFloat = 12
    static let playURLFailedCardCornerRadius: CGFloat = 14
    static let playURLFailedCardPadding: CGFloat = 13
    static let playURLRetryButtonHeight: CGFloat = 44

    static func measure(
        spec: VideoDetailNativeActionsSpec,
        layoutWidth: CGFloat,
        standardHorizontalInset: CGFloat,
        isDuoUnfoldedInnerDisplay: Bool,
        actionButtonStyle: VideoDetailActionButtonStyle,
        showsActionCounts: Bool,
        contentSizeCategory: UIContentSizeCategory,
        isAccessibilityDynamicType: Bool,
        activeFallbackMessage: String?,
        activeInteractionMessage: String?
    ) -> VideoDetailNativeActionsLayout {
        let inset = PlaybackDetailContentMetrics.horizontalPadding(for: standardHorizontalInset)
        let contentWidth = max(PlaybackDetailContentMetrics.contentWidth(for: layoutWidth, horizontalInset: inset), 1)
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let subheadlineBase = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        let subheadlineSemiboldFont = UIFont.systemFont(ofSize: subheadlineBase.pointSize, weight: .semibold)
        let footnoteBase = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits)
        let footnoteSemiboldFont = UIFont.systemFont(ofSize: footnoteBase.pointSize, weight: .semibold)

        let interaction = spec.interactionStore.interactionState
        let owner = spec.descriptionStore.owner.flatMap { $0.mid > 0 ? $0 : nil }
        let mutating = spec.interactionStore.isMutatingInteraction
        let model = VideoDetailActionStripModel(
            owner: owner,
            ownerFanCountText: spec.descriptionStore.fanCountText,
            staffMembers: spec.descriptionStore.staffMembers,
            staffFollowingByMID: interaction.staffFollowingByMID,
            mutatingFollowMIDs: spec.interactionStore.mutatingFollowMIDs,
            currentUserMID: spec.descriptionStore.currentUserMID,
            aid: spec.aid,
            bvid: spec.descriptionStore.bvidText,
            canFavorite: spec.descriptionStore.canFavorite,
            shareURL: spec.descriptionStore.shareURL,
            shareSubject: spec.descriptionStore.shareSubject,
            shareMessage: spec.descriptionStore.shareMessage,
            contentWidth: contentWidth,
            isFollowing: interaction.isFollowing,
            isLiked: interaction.isLiked,
            isCoined: interaction.isCoined,
            isFavorited: interaction.isFavorited,
            coinCount: interaction.coinCount,
            isMutatingLike: mutating,
            isMutatingCoin: mutating,
            isMutatingFavorite: mutating,
            isMutatingFollow: mutating,
            likeCount: spec.descriptionStore.likeCount,
            totalCoinCount: spec.descriptionStore.coinCount,
            favoriteCount: spec.descriptionStore.favoriteCount,
            shareCount: spec.descriptionStore.shareCount
        )

        let usesPlain = actionButtonStyle.usesPlainStyle
        let effectiveShowsCounts = VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
            settingEnabled: showsActionCounts, userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
        let usesWideOwnerStrip = VideoDetailActionStripLayoutPolicy.usesWideOwnerCapsuleStrip(
            contentWidth: contentWidth, isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay)
        let rowHeight = VideoDetailActionStrip.Metrics.rowHeight
        let hasSubtitle = model.reservesOwnerFanSubtitleSpace
        let ownerTextBlockHeight =
            ceil(subheadlineSemiboldFont.lineHeight) + (hasSubtitle ? (2 + ceil(captionFont.lineHeight)) : 0)
        let wideOwnerRowHeight = max(rowHeight, ownerTextBlockHeight + 8)
        let compactOwnerActionSpacing = VideoDetailSummarySpacingPolicy.compactOwnerToActions
        let stacksWideOwnerAndActions = isAccessibilityDynamicType || model.isCoAuthored
        let wideOwnerActionSpacing: CGFloat = model.isCoAuthored ? compactOwnerActionSpacing : 10
        let hasOwner = owner != nil || model.isCoAuthored
        let compactOwnerRowHeight: CGFloat = {
            guard hasOwner else { return 0 }
            let profileHeight = max(rowHeight, ownerTextBlockHeight + 6)
            if model.isCoAuthored { return profileHeight }
            return isAccessibilityDynamicType ? (profileHeight + 8 + rowHeight) : profileHeight
        }()
        let stripHeight: CGFloat = {
            if usesWideOwnerStrip {
                return stacksWideOwnerAndActions
                    ? (wideOwnerRowHeight + wideOwnerActionSpacing + rowHeight)
                    : wideOwnerRowHeight
            }
            if hasOwner {
                return compactOwnerRowHeight + compactOwnerActionSpacing + rowHeight
            }
            return rowHeight
        }()

        var cursorY = stripHeight

        var diagnosticsFrame: CGRect?
        if spec.showsNetworkDiagnosticsButton {
            cursorY += VideoDetailSummarySpacingPolicy.noticeTopSpacing
            let height = max(diagnosticsButtonHeight, ceil(captionFont.lineHeight) + 20)
            diagnosticsFrame = CGRect(x: inset, y: cursorY, width: contentWidth, height: height)
            cursorY += height
        }

        let trimmedFallback = activeFallbackMessage.flatMap { $0.isEmpty ? nil : $0 }
        let trimmedInteraction = activeInteractionMessage.flatMap { $0.isEmpty ? nil : $0 }
        var fallbackNoticeFrame: CGRect?
        var interactionNoticeFrame: CGRect?
        if trimmedFallback != nil || trimmedInteraction != nil {
            cursorY += VideoDetailSummarySpacingPolicy.noticeTopSpacing
            let noticeTextWidth = max(contentWidth - 66, 1)
            if let message = trimmedFallback {
                let textHeight = measureMultilineHeight(text: message, font: captionFont, width: noticeTextWidth)
                let height = max(VideoDetailNoticePresentationPolicy.minimumNoticeHeight, ceil(textHeight) + 18)
                fallbackNoticeFrame = CGRect(x: inset, y: cursorY, width: contentWidth, height: height)
                cursorY += height
            }
            if let message = trimmedInteraction {
                if fallbackNoticeFrame != nil { cursorY += noticeSpacing }
                let textHeight = measureMultilineHeight(text: message, font: captionFont, width: noticeTextWidth)
                let height = max(VideoDetailNoticePresentationPolicy.minimumNoticeHeight, ceil(textHeight) + 18)
                interactionNoticeFrame = CGRect(x: inset, y: cursorY, width: contentWidth, height: height)
                cursorY += height
            }
        }

        let playURLNoticeKind = VideoDetailNativePlayURLNoticeKind.resolve(
            selectedPlayVariant: spec.placeholderStore.selectedPlayVariant,
            playURLState: spec.placeholderStore.playURLState,
            isDetailLoaded: spec.placeholderStore.isDetailLoaded)
        var playURLNoticeFrame: CGRect?
        var playURLFailedHeaderHeight: CGFloat = 0
        var playURLFailedMessageHeight: CGFloat = 0
        switch playURLNoticeKind {
        case .none:
            break
        case .failed(let message):
            cursorY += VideoDetailSummarySpacingPolicy.noticeTopSpacing
            let innerWidth = max(contentWidth - playURLFailedCardPadding * 2, 1)
            playURLFailedHeaderHeight = max(ceil(subheadlineSemiboldFont.lineHeight), 20)
            let naturalMessageHeight = measureMultilineHeight(text: message, font: captionFont, width: innerWidth)
            let maxThreeLines = ceil(captionFont.lineHeight * 3)
            playURLFailedMessageHeight = min(ceil(naturalMessageHeight), maxThreeLines)
            let cardHeight =
                playURLFailedCardPadding
                + playURLFailedHeaderHeight
                + 10
                + playURLFailedMessageHeight
                + 10
                + playURLRetryButtonHeight
                + playURLFailedCardPadding
            playURLNoticeFrame = CGRect(x: inset, y: cursorY, width: contentWidth, height: ceil(cardHeight))
            cursorY += ceil(cardHeight)
        case .idleRetry:
            cursorY += VideoDetailSummarySpacingPolicy.noticeTopSpacing
            playURLNoticeFrame = CGRect(x: inset, y: cursorY, width: contentWidth, height: playURLRetryButtonHeight)
            cursorY += playURLRetryButtonHeight
        case .unplayable:
            cursorY += VideoDetailSummarySpacingPolicy.noticeTopSpacing
            let captionSemibold = UIFont.systemFont(ofSize: captionFont.pointSize, weight: .semibold)
            let pillHeight = max(36, ceil(captionSemibold.lineHeight) + 18)
            playURLNoticeFrame = CGRect(x: inset, y: cursorY, width: contentWidth, height: pillHeight)
            cursorY += pillHeight
        }

        return VideoDetailNativeActionsLayout(
            totalHeight: ceil(cursorY),
            inset: inset,
            contentWidth: contentWidth,
            usesWideOwnerStrip: usesWideOwnerStrip,
            stacksWideOwnerAndActions: stacksWideOwnerAndActions,
            isAccessibilityDynamicType: isAccessibilityDynamicType,
            usesPlainStyle: usesPlain,
            showsCounts: effectiveShowsCounts,
            stripHeight: stripHeight,
            wideOwnerRowHeight: wideOwnerRowHeight,
            wideOwnerActionSpacing: wideOwnerActionSpacing,
            compactOwnerRowHeight: compactOwnerRowHeight,
            compactOwnerActionSpacing: compactOwnerActionSpacing,
            diagnosticsFrame: diagnosticsFrame,
            fallbackNoticeFrame: fallbackNoticeFrame,
            interactionNoticeFrame: interactionNoticeFrame,
            playURLNoticeFrame: playURLNoticeFrame,
            playURLFailedHeaderHeight: playURLFailedHeaderHeight,
            playURLFailedMessageHeight: playURLFailedMessageHeight,
            activeFallbackMessage: trimmedFallback,
            activeInteractionMessage: trimmedInteraction,
            playURLNoticeKind: playURLNoticeKind,
            model: model,
            hasDanmakuComposer: spec.onOpenDanmakuComposer != nil,
            captionFont: captionFont,
            subheadlineSemiboldFont: subheadlineSemiboldFont,
            footnoteSemiboldFont: footnoteSemiboldFont)
    }

    private static func measureMultilineHeight(text: String, font: UIFont, width: CGFloat) -> CGFloat {
        guard !text.isEmpty else { return font.lineHeight }
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil)
        return max(ceil(rect.height), ceil(font.lineHeight))
    }
}

@MainActor final class VideoDetailNativeActionsStateController {
    private(set) var visibleFallbackMessage: String?
    private(set) var dismissedInteractionMessage: String?
    private(set) var moreCompletedMessage: String?

    private var lastObservedFallbackMessage: String?
    private var lastObservedInteractionMessage: String?
    private var fallbackDismissTask: Task<Void, Never>?
    private var moreCompletedResetTask: Task<Void, Never>?

    private var watchLaterContext: LibraryManagementContext?
    private var watchLaterIsAdded: Bool?
    private var watchLaterLoadedIdentity: String?
    private(set) var watchLaterIsBusy = false
    private(set) var watchLaterIsLoading = false
    private var lastWatchLaterIdentity: String?

    var onStateChanged: ((_ animatedHeightChange: Bool) -> Void)?

    func resetForVideoChange() {
        fallbackDismissTask?.cancel()
        fallbackDismissTask = nil
        moreCompletedResetTask?.cancel()
        moreCompletedResetTask = nil
        visibleFallbackMessage = nil
        dismissedInteractionMessage = nil
        moreCompletedMessage = nil
        lastObservedFallbackMessage = nil
        lastObservedInteractionMessage = nil
        watchLaterContext = nil
        watchLaterIsAdded = nil
        watchLaterLoadedIdentity = nil
        watchLaterIsBusy = false
        watchLaterIsLoading = false
        lastWatchLaterIdentity = nil
    }

    func cancelTasks() {
        fallbackDismissTask?.cancel()
        fallbackDismissTask = nil
        moreCompletedResetTask?.cancel()
        moreCompletedResetTask = nil
    }

    func activeInteractionMessage(from store: VideoDetailInteractionRenderStore) -> String? {
        guard let message = store.interactionMessage, !message.isEmpty, dismissedInteractionMessage != message else {
            return nil
        }
        return message
    }

    func syncFromStores(interactionStore: VideoDetailInteractionRenderStore) {
        let incomingFallback = interactionStore.playbackFallbackMessage
        if incomingFallback != lastObservedFallbackMessage {
            lastObservedFallbackMessage = incomingFallback
            updateVisibleFallbackMessage(incomingFallback)
        }
        let incomingInteraction = interactionStore.interactionMessage
        if incomingInteraction != lastObservedInteractionMessage {
            lastObservedInteractionMessage = incomingInteraction
            dismissedInteractionMessage = nil
            if let incomingInteraction, !incomingInteraction.isEmpty {
                UIAccessibility.post(notification: .announcement, argument: incomingInteraction)
            }
        }
    }

    func dismissFallbackMessage() {
        guard visibleFallbackMessage != nil else { return }
        fallbackDismissTask?.cancel()
        fallbackDismissTask = nil
        visibleFallbackMessage = nil
        onStateChanged?(true)
    }

    func dismissInteractionMessage(_ message: String) {
        guard dismissedInteractionMessage != message else { return }
        dismissedInteractionMessage = message
        onStateChanged?(true)
    }

    func invalidateWatchLaterCache() {
        watchLaterIsAdded = nil
        watchLaterLoadedIdentity = nil
    }

    func watchLaterIdentity(aid: Int?, sessionStore: SessionStore) -> String {
        "\(aid ?? 0)-\(sessionStore.accountConfigurationVersion)-\(sessionStore.historyAccountCredentialVersion)-\(sessionStore.playbackCredentialVersion)"
    }

    func effectiveWatchLaterAdded(
        aid: Int?, bvid: String?, api: BiliAPIClient, sessionStore: SessionStore
    ) -> Bool? {
        let identity = watchLaterIdentity(aid: aid, sessionStore: sessionStore)
        if lastWatchLaterIdentity != identity {
            lastWatchLaterIdentity = identity
            watchLaterContext = nil
            watchLaterIsAdded = nil
            watchLaterLoadedIdentity = nil
        }
        if watchLaterLoadedIdentity == identity, let watchLaterIsAdded {
            return watchLaterIsAdded
        }
        guard sessionStore.isLoggedIn else { return nil }
        let snapshot = api.requestSnapshot(purpose: .historyRead)
        return api.libraryStore.cachedWatchLaterContains(
            aid: aid, bvid: bvid, accountMID: snapshot.currentUserMID,
            credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader)
    }

    func showMoreCompletedMessage(_ message: String) {
        moreCompletedResetTask?.cancel()
        moreCompletedMessage = message
        UIAccessibility.post(notification: .announcement, argument: message)
        onStateChanged?(false)
        moreCompletedResetTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, self.moreCompletedMessage == message else { return }
            self.moreCompletedMessage = nil
            self.onStateChanged?(false)
        }
    }

    func performWatchLaterAction(
        aid: Int?, bvid: String?, api: BiliAPIClient, sessionStore: SessionStore,
        onErrorNotice: @escaping (String) -> Void
    ) {
        guard let aid, sessionStore.isLoggedIn, !watchLaterIsBusy, !watchLaterIsLoading else { return }
        let opIdentity = watchLaterIdentity(aid: aid, sessionStore: sessionStore)
        let cachedAdded = effectiveWatchLaterAdded(aid: aid, bvid: bvid, api: api, sessionStore: sessionStore)
        watchLaterIsBusy = true
        onStateChanged?(false)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.watchLaterIsBusy = false
                self.onStateChanged?(false)
            }
            do {
                let ctx: LibraryManagementContext
                if self.watchLaterLoadedIdentity == opIdentity, let existing = self.watchLaterContext {
                    ctx = existing
                } else {
                    ctx = try await api.libraryManagementContext(purpose: .historyRead)
                }
                let currentAdded: Bool
                if let cachedAdded {
                    currentAdded = cachedAdded
                } else {
                    self.watchLaterIsLoading = true
                    self.onStateChanged?(false)
                    let entries = try await api.fetchAccountWatchLater()
                    self.watchLaterIsLoading = false
                    guard opIdentity == self.watchLaterIdentity(aid: aid, sessionStore: sessionStore),
                        await api.isCurrentLibraryContext(ctx)
                    else { return }
                    let resolvedAdded = entries.contains { $0.aid == aid }
                    self.watchLaterContext = ctx
                    self.watchLaterIsAdded = resolvedAdded
                    self.watchLaterLoadedIdentity = opIdentity
                    if resolvedAdded {
                        Haptics.light()
                        self.showMoreCompletedMessage("已在稍后再看中")
                        return
                    }
                    currentAdded = false
                }
                try await api.setWatchLater(aid: aid, added: !currentAdded, context: ctx)
                guard opIdentity == self.watchLaterIdentity(aid: aid, sessionStore: sessionStore),
                    await api.isCurrentLibraryContext(ctx)
                else { return }
                self.watchLaterContext = ctx
                self.watchLaterIsAdded = !currentAdded
                self.watchLaterLoadedIdentity = opIdentity
                Haptics.success()
                self.showMoreCompletedMessage(currentAdded ? "已从稍后再看移除" : "已添加到稍后再看")
            } catch {
                self.watchLaterIsLoading = false
                if opIdentity == self.watchLaterIdentity(aid: aid, sessionStore: sessionStore) {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    let fullMessage = "稍后再看：\(error.localizedDescription)"
                    UIAccessibility.post(notification: .announcement, argument: fullMessage)
                    onErrorNotice(fullMessage)
                }
            }
        }
    }

    private func updateVisibleFallbackMessage(_ message: String?) {
        fallbackDismissTask?.cancel()
        fallbackDismissTask = nil
        guard let message, !message.isEmpty else {
            visibleFallbackMessage = nil
            return
        }
        visibleFallbackMessage = message
        UIAccessibility.post(notification: .announcement, argument: message)
        let seconds = VideoDetailNoticePresentationPolicy.displayDurationSeconds(
            isVoiceOverRunning: UIAccessibility.isVoiceOverRunning,
            isSwitchControlRunning: UIAccessibility.isSwitchControlRunning)
        fallbackDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, self.visibleFallbackMessage == message else { return }
            self.dismissFallbackMessage()
        }
    }
}

private final class VideoDetailShareActivityItemSource: NSObject, UIActivityItemSource {
    let url: URL
    let subject: String
    init(url: URL, subject: String) {
        self.url = url
        self.subject = subject
    }
    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any { url }
    func activityViewController(
        _ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? { url }
    func activityViewController(
        _ activityViewController: UIActivityViewController,
        subjectForActivityType activityType: UIActivity.ActivityType?
    ) -> String { subject }
}

final class VideoDetailNativeOwnerAvatarView: UIView {
    private let imageView = UIImageView()
    private let placeholderImageView = UIImageView()
    private let borderLayer = CAShapeLayer()
    private let imageLoader = BiliNativeRemoteImageLoader()
    private var showsSubtleBorder = false

    var isShowingLoadedAvatarImage: Bool {
        !imageView.isHidden && imageView.image != nil
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false

        placeholderImageView.image = UIImage(systemName: "person.crop.circle.fill")
        placeholderImageView.tintColor = .secondaryLabel
        placeholderImageView.contentMode = .scaleAspectFit
        placeholderImageView.clipsToBounds = true
        addSubview(placeholderImageView)

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.isHidden = true
        addSubview(imageView)

        borderLayer.fillColor = UIColor.clear.cgColor
        borderLayer.lineWidth = 0.6
        borderLayer.isHidden = true
        layer.addSublayer(borderLayer)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (view: VideoDetailNativeOwnerAvatarView, _) in
            view.updateBorderColor()
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func cancelLoad() {
        imageLoader.cancel()
        imageView.image = nil
        imageView.isHidden = true
        placeholderImageView.isHidden = false
    }

    func configure(urlString: String?, showsSubtleBorder: Bool, displayScale: CGFloat) {
        self.showsSubtleBorder = showsSubtleBorder
        borderLayer.isHidden = !showsSubtleBorder
        let pixelSize = VideoDetailActionStrip.Metrics.avatarPixelSize
        let resolved = AvatarRemoteImageURLCache.resolve(urlString: urlString, pixelSize: pixelSize)
        let key = "\(resolved.thumbnailURL?.absoluteString ?? resolved.sourceURL?.absoluteString ?? "")|\(pixelSize)"

        let request = BiliNativeRemoteImageRequest(
            cacheKey: key,
            primaryURL: resolved.thumbnailURL,
            fallbackURL: resolved.sourceURL,
            scale: displayScale,
            targetPixelSize: pixelSize,
            priority: .visible)
        imageLoader.load(
            request,
            hasDisplayedImage: imageView.image != nil,
            taskPriority: .userInitiated,
            onClear: {
                imageView.image = nil
                imageView.isHidden = true
                placeholderImageView.isHidden = false
            },
            onImage: { [weak self] finalImage in
                guard let self else { return }
                self.imageView.image = finalImage
                self.imageView.isHidden = false
                self.placeholderImageView.isHidden = true
                self.setNeedsLayout()
            })
        updateBorderColor()
    }

    private func updateBorderColor() {
        guard showsSubtleBorder else { return }
        borderLayer.strokeColor =
            UIColor.separator.biliMultipliedAlpha(0.28, traits: traitCollection).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = min(bounds.width, bounds.height) * 0.5
        placeholderImageView.frame = bounds
        placeholderImageView.layer.cornerRadius = radius
        imageView.frame = bounds
        imageView.layer.cornerRadius = radius
        if showsSubtleBorder {
            let insetRect = bounds.insetBy(dx: 0.3, dy: 0.3)
            borderLayer.frame = bounds
            borderLayer.path = UIBezierPath(ovalIn: insetRect).cgPath
            updateBorderColor()
        }
    }
}

final class VideoDetailNativeFollowCornerBadgeView: UIView {
    private let backgroundRingView = UIView()
    private let fillView = UIView()
    private let symbolImageView = UIImageView()
    private var lastIsFollowing: Bool?
    private var currentTintColor: UIColor = .systemPink

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false

        backgroundRingView.backgroundColor = UIColor(VideoDetailTheme.background)
        addSubview(backgroundRingView)

        addSubview(fillView)

        symbolImageView.contentMode = .center
        addSubview(symbolImageView)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(isFollowing: Bool, appTintColor: UIColor, animated: Bool) {
        let changed = lastIsFollowing != nil && lastIsFollowing != isFollowing
        lastIsFollowing = isFollowing
        currentTintColor = appTintColor

        let config = UIImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
        let symbolName = isFollowing ? "checkmark" : "plus"
        let nextImage = UIImage(systemName: symbolName, withConfiguration: config)

        let applyColors = {
            let bgColor = UIColor(VideoDetailTheme.background)
            self.backgroundRingView.backgroundColor = bgColor
            self.fillView.backgroundColor =
                isFollowing ? UIColor.label.withAlphaComponent(0.16) : appTintColor
            self.symbolImageView.tintColor =
                isFollowing ? UIColor.label.withAlphaComponent(0.82) : .white
        }

        if changed, animated, !UIAccessibility.isReduceMotionEnabled {
            symbolImageView.setSymbolImage(nextImage ?? UIImage(), contentTransition: .replace)
            UIView.animate(withDuration: 0.20, delay: 0, options: [.beginFromCurrentState]) {
                applyColors()
            }
        } else {
            symbolImageView.image = nextImage
            applyColors()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Outer ring extends 2pt beyond the 16x16 badge matching `.overlay { Circle().stroke(background, lineWidth: 2) }`
        let ringFrame = bounds.insetBy(dx: -1, dy: -1)
        backgroundRingView.frame = ringFrame
        backgroundRingView.layer.cornerRadius = ringFrame.width * 0.5

        fillView.frame = bounds
        fillView.layer.cornerRadius = bounds.width * 0.5
        symbolImageView.frame = bounds
    }
}

private final class VideoDetailNativeCountCornerBadgeView: UIView {
    private let ambientShadowLayer = CALayer()
    private let pillView = UIView()
    private let textLabel = UILabel()
    private var currentText: String?
    private var currentIsSelected = false
    private var currentUsesPlain = false
    private var currentTintFillColor: UIColor = .systemPink

    private static let badgeFont: UIFont = {
        let base = UIFont.systemFont(ofSize: VideoDetailActionCountBadgePolicy.fontSize, weight: .bold)
        let rounded = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        let mono = rounded.addingAttributes([
            .featureSettings: [
                [
                    UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                ]
            ]
        ])
        return UIFont(descriptor: mono, size: VideoDetailActionCountBadgePolicy.fontSize)
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false

        ambientShadowLayer.backgroundColor = UIColor.clear.cgColor
        ambientShadowLayer.shadowOpacity = 1
        ambientShadowLayer.shadowRadius = VideoDetailActionCountBadgePolicy.ambientShadowRadius
        ambientShadowLayer.shadowOffset = CGSize(
            width: 0, height: VideoDetailActionCountBadgePolicy.ambientShadowYOffset)
        layer.addSublayer(ambientShadowLayer)

        pillView.layer.cornerCurve = .continuous
        pillView.layer.shadowOpacity = 1
        pillView.layer.shadowRadius = VideoDetailActionCountBadgePolicy.primaryShadowRadius
        pillView.layer.shadowOffset = CGSize(
            width: 0, height: VideoDetailActionCountBadgePolicy.primaryShadowYOffset)
        addSubview(pillView)

        textLabel.font = Self.badgeFont
        textLabel.textAlignment = .center
        textLabel.numberOfLines = 1
        pillView.addSubview(textLabel)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func measuredSize(for text: String) -> CGSize {
        let measured = (text as NSString).size(withAttributes: [.font: Self.badgeFont])
        let width = max(VideoDetailActionCountBadgePolicy.minimumWidth, ceil(measured.width) + 10)
        let height = max(VideoDetailActionCountBadgePolicy.minimumHeight, ceil(measured.height) + 2)
        return CGSize(width: width, height: height)
    }

    func configure(
        text: String?, isSelected: Bool, usesPlain: Bool, tintFillColor: UIColor, animated: Bool
    ) {
        let wasHidden = isHidden || currentText == nil
        let shouldHide = (text == nil)
        currentText = text
        currentIsSelected = isSelected
        currentUsesPlain = usesPlain
        currentTintFillColor = tintFillColor

        if let text {
            if textLabel.text != text { textLabel.text = text }
            isHidden = false
            applyColors()
            if wasHidden, animated, !UIAccessibility.isReduceMotionEnabled {
                alpha = 0
                transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
                UIView.animate(
                    withDuration: 0.20, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0,
                    options: [.beginFromCurrentState]
                ) {
                    self.alpha = 1
                    self.transform = .identity
                }
            } else {
                alpha = 1
                transform = .identity
            }
        } else if !shouldHide {
            isHidden = false
        } else {
            isHidden = true
            alpha = 1
            transform = .identity
        }
    }

    func applyColors() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let highContrast = traitCollection.accessibilityContrast == .high

        let fillColor: UIColor
        if currentIsSelected {
            fillColor = currentTintFillColor
        } else if isDark {
            fillColor = UIColor(white: highContrast ? 0.30 : 0.24, alpha: 1)
        } else {
            fillColor = UIColor(white: highContrast ? 0.96 : 0.99, alpha: 1)
        }

        let textColor: UIColor
        if currentIsSelected {
            textColor = .white
        } else if isDark {
            textColor = UIColor(white: highContrast ? 0.98 : 0.93, alpha: 1)
        } else {
            textColor = currentUsesPlain
                ? UIColor(white: highContrast ? 0.24 : 0.30, alpha: 1)
                : UIColor(white: highContrast ? 0.08 : 0.14, alpha: 1)
        }

        let primaryShadowColor: UIColor
        if currentIsSelected {
            primaryShadowColor =
                isDark ? UIColor.black.withAlphaComponent(0.46) : currentTintFillColor.withAlphaComponent(0.32)
        } else if isDark {
            primaryShadowColor = UIColor.black.withAlphaComponent(highContrast ? 0.56 : 0.46)
        } else {
            primaryShadowColor = UIColor.black.withAlphaComponent(highContrast ? 0.20 : 0.14)
        }

        let ambientShadowColor: UIColor
        if currentIsSelected {
            ambientShadowColor = UIColor.black.withAlphaComponent(isDark ? 0.24 : 0.12)
        } else if isDark {
            ambientShadowColor = UIColor.black.withAlphaComponent(0.24)
        } else {
            ambientShadowColor = UIColor.black.withAlphaComponent(highContrast ? 0.10 : 0.06)
        }

        pillView.backgroundColor = fillColor.resolvedColor(with: traitCollection)
        textLabel.textColor = textColor.resolvedColor(with: traitCollection)
        pillView.layer.shadowColor = primaryShadowColor.resolvedColor(with: traitCollection).cgColor
        ambientShadowLayer.shadowColor = ambientShadowColor.resolvedColor(with: traitCollection).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pillView.frame = bounds
        let radius = bounds.height * 0.5
        pillView.layer.cornerRadius = radius
        textLabel.frame = bounds
        let path = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
        pillView.layer.shadowPath = path
        ambientShadowLayer.frame = bounds
        ambientShadowLayer.shadowPath = path
    }
}

private final class VideoDetailNativeNoticeBannerControl: UIControl {
    private let iconView = UIImageView()
    private let messageLabel = UILabel()
    private let closeIconView = UIImageView()
    private var showsBorder = false
    private var currentAccentColor: UIColor = .systemPink

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = VideoDetailNativeActionsLayoutCalculator.noticeCornerRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.isAccessibilityElement = false
        addSubview(iconView)

        messageLabel.textColor = .label
        messageLabel.numberOfLines = 0
        messageLabel.isUserInteractionEnabled = false
        addSubview(messageLabel)

        let closeConfig = UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        closeIconView.image = UIImage(systemName: "xmark", withConfiguration: closeConfig)
        closeIconView.tintColor = .secondaryLabel
        closeIconView.contentMode = .center
        closeIconView.isUserInteractionEnabled = false
        closeIconView.isAccessibilityElement = false
        addSubview(closeIconView)

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = "轻点关闭提示"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.72 : 1 }
    }

    func configure(
        message: String, systemImage: String, accentColor: UIColor, showsBorder: Bool,
        captionFont: UIFont, onDismiss: @escaping () -> Void
    ) {
        self.showsBorder = showsBorder
        self.currentAccentColor = accentColor
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: captionFont.pointSize, weight: .semibold)
        iconView.image = UIImage(systemName: systemImage, withConfiguration: symbolConfig)
        iconView.tintColor = accentColor
        messageLabel.font = captionFont
        messageLabel.text = message
        accessibilityLabel = message
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "关闭提示") { _ in
                onDismiss()
                return true
            }
        ]
        applyColors()
        setNeedsLayout()
    }

    func applyColors() {
        let resolvedAccent = currentAccentColor.resolvedColor(with: traitCollection)
        backgroundColor = resolvedAccent.withAlphaComponent(0.11)
        layer.borderWidth = showsBorder ? 0.6 : 0
        layer.borderColor = showsBorder ? resolvedAccent.withAlphaComponent(0.24).cgColor : nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let hPad: CGFloat = 12
        let iconSide: CGFloat = 16
        let closeSide: CGFloat = 12
        let gap: CGFloat = 8
        let midY = bounds.height * 0.5
        iconView.frame = CGRect(x: hPad, y: midY - iconSide * 0.5, width: iconSide, height: iconSide)
        closeIconView.frame = CGRect(
            x: bounds.width - hPad - closeSide, y: midY - closeSide * 0.5, width: closeSide, height: closeSide)
        let textX = iconView.frame.maxX + gap
        let textW = max(closeIconView.frame.minX - gap - textX, 1)
        let textSize = messageLabel.sizeThatFits(CGSize(width: textW, height: .greatestFiniteMagnitude))
        let textH = ceil(textSize.height)
        messageLabel.frame = CGRect(x: textX, y: max(9, (bounds.height - textH) * 0.5), width: textW, height: textH)
    }
}

@MainActor final class VideoDetailActionsNativeCollectionViewCell: UICollectionViewCell {
    private struct ButtonAppearanceSignature: Equatable {
        let symbolName: String
        let isCustomAsset: Bool
        let isSelected: Bool
        let usesPlain: Bool
        let highContrast: Bool
        let reduceTransparency: Bool
        let userInterfaceStyle: UIUserInterfaceStyle
        let tintHexKey: String
    }

    private let stripHostView = UIView()
    private let compactGlassContainerView = UIVisualEffectView(effect: nil)
    private let compactOwnerAvatarButton = UIButton(type: .custom)
    private let compactOwnerAvatarView = VideoDetailNativeOwnerAvatarView()
    private let compactFollowBadgeView = VideoDetailNativeFollowCornerBadgeView()

    // Wide & compact creator identity row views
    private let wideOwnerContainerView = UIView()
    private let coAuthorStripView = VideoDetailNativeCoAuthorStripView()
    private let wideOwnerProfileControl = UIControl()
    private let wideOwnerAvatarView = VideoDetailNativeOwnerAvatarView()
    private let wideOwnerNameLabel = UILabel()
    private let wideOwnerSubtitleLabel = UILabel()
    private let wideOwnerSubtitlePlaceholderView = UIView()
    private let wideFollowButton = UIButton(type: .custom)
    private let wideFollowPillView = UIView()
    private let wideFollowSpinner = UIActivityIndicatorView(style: .medium)
    private let wideFollowIconView = UIImageView()
    private let wideFollowTitleLabel = UILabel()
    private let wideActionsScrollView = UIScrollView()
    private let wideActionsGlassContainerView = UIVisualEffectView(effect: nil)
    private let wideDanmakuButton = UIButton(type: .system)

    // Shared circular action buttons & corner badges (reparented between compact & wide containers)
    private let likeButton = UIButton(type: .system)
    private let coinButton = UIButton(type: .system)
    private let favoriteButton = UIButton(type: .system)
    private let repostButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    private let likeBadgeView = VideoDetailNativeCountCornerBadgeView()
    private let coinBadgeView = VideoDetailNativeCountCornerBadgeView()
    private let favoriteBadgeView = VideoDetailNativeCountCornerBadgeView()
    private let repostBadgeView = VideoDetailNativeCountCornerBadgeView()

    // Auxiliary below-strip views (hidden & zero-height when inactive)
    private let diagnosticsButton = UIButton(type: .system)
    private let fallbackNoticeBanner = VideoDetailNativeNoticeBannerControl()
    private let interactionNoticeBanner = VideoDetailNativeNoticeBannerControl()
    private let playURLFailedCard = UIView()
    private let playURLFailedIcon = UIImageView()
    private let playURLFailedTitleLabel = UILabel()
    private let playURLFailedMessageLabel = UILabel()
    private let playURLRetryButton = UIButton(type: .system)
    private let playURLUnplayablePill = UIView()
    private let playURLUnplayableIcon = UIImageView()
    private let playURLUnplayableLabel = UILabel()

    private var likeLongPressRecognizer: UILongPressGestureRecognizer?
    private var suppressNextLikeTap = false
    private var lastLikeSelected: Bool?
    private var lastCoinSelected: Bool?
    private var lastFavoriteSelected: Bool?
    private var buttonSignatures: [ObjectIdentifier: ButtonAppearanceSignature] = [:]

    private var currentLayout: VideoDetailNativeActionsLayout?
    private var currentSpec: VideoDetailNativeActionsSpec?
    private var currentEnvironment: VideoDetailDetailCellEnvironment?
    private weak var currentStateController: VideoDetailNativeActionsStateController?
    private var isButtonsInWideContainer = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = false

        stripHostView.backgroundColor = .clear
        stripHostView.clipsToBounds = false
        contentView.addSubview(stripHostView)

        compactGlassContainerView.clipsToBounds = false
        compactGlassContainerView.contentView.clipsToBounds = false
        stripHostView.addSubview(compactGlassContainerView)

        compactOwnerAvatarButton.clipsToBounds = false
        compactOwnerAvatarButton.showsMenuAsPrimaryAction = true
        compactOwnerAvatarButton.addSubview(compactOwnerAvatarView)
        compactOwnerAvatarButton.addSubview(compactFollowBadgeView)
        compactGlassContainerView.contentView.addSubview(compactOwnerAvatarButton)

        // Wide owner strip setup
        wideOwnerContainerView.backgroundColor = .clear
        wideOwnerContainerView.clipsToBounds = false
        wideOwnerContainerView.isHidden = true
        stripHostView.addSubview(wideOwnerContainerView)

        coAuthorStripView.isHidden = true
        contentView.addSubview(coAuthorStripView)

        wideOwnerProfileControl.backgroundColor = .clear
        wideOwnerProfileControl.addTarget(self, action: #selector(handleWideOwnerProfileTap), for: .touchUpInside)
        wideOwnerProfileControl.addTarget(
            self, action: #selector(handleWideOwnerTouchDown), for: [.touchDown, .touchDragEnter])
        wideOwnerProfileControl.addTarget(
            self, action: #selector(handleWideOwnerTouchUp),
            for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        wideOwnerContainerView.addSubview(wideOwnerProfileControl)

        wideOwnerProfileControl.addSubview(wideOwnerAvatarView)

        wideOwnerNameLabel.textColor = .label
        wideOwnerNameLabel.numberOfLines = 1
        wideOwnerNameLabel.lineBreakMode = .byTruncatingTail
        wideOwnerNameLabel.isUserInteractionEnabled = false
        wideOwnerProfileControl.addSubview(wideOwnerNameLabel)

        wideOwnerSubtitleLabel.textColor = .secondaryLabel
        wideOwnerSubtitleLabel.numberOfLines = 1
        wideOwnerSubtitleLabel.lineBreakMode = .byTruncatingTail
        wideOwnerSubtitleLabel.isUserInteractionEnabled = false
        wideOwnerSubtitleLabel.isHidden = true
        wideOwnerProfileControl.addSubview(wideOwnerSubtitleLabel)

        wideOwnerSubtitlePlaceholderView.backgroundColor = .tertiarySystemFill
        wideOwnerSubtitlePlaceholderView.layer.cornerRadius = 4
        wideOwnerSubtitlePlaceholderView.layer.cornerCurve = .continuous
        wideOwnerSubtitlePlaceholderView.isUserInteractionEnabled = false
        wideOwnerSubtitlePlaceholderView.isAccessibilityElement = false
        wideOwnerSubtitlePlaceholderView.isHidden = true
        wideOwnerProfileControl.addSubview(wideOwnerSubtitlePlaceholderView)

        wideFollowButton.backgroundColor = .clear
        wideFollowButton.addTarget(self, action: #selector(handleFollowTap), for: .touchUpInside)
        wideFollowButton.addTarget(
            self, action: #selector(handleFollowTouchDown), for: [.touchDown, .touchDragEnter])
        wideFollowButton.addTarget(
            self, action: #selector(handleFollowTouchUp),
            for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        wideOwnerContainerView.addSubview(wideFollowButton)

        wideFollowPillView.layer.cornerCurve = .continuous
        wideFollowPillView.isUserInteractionEnabled = false
        wideFollowButton.addSubview(wideFollowPillView)

        wideFollowSpinner.hidesWhenStopped = true
        wideFollowSpinner.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
        wideFollowSpinner.isUserInteractionEnabled = false
        wideFollowPillView.addSubview(wideFollowSpinner)

        wideFollowIconView.contentMode = .center
        wideFollowIconView.isUserInteractionEnabled = false
        wideFollowPillView.addSubview(wideFollowIconView)

        wideFollowTitleLabel.numberOfLines = 1
        wideFollowTitleLabel.isUserInteractionEnabled = false
        wideFollowPillView.addSubview(wideFollowTitleLabel)

        wideActionsScrollView.showsHorizontalScrollIndicator = false
        wideActionsScrollView.showsVerticalScrollIndicator = false
        wideActionsScrollView.clipsToBounds = false
        wideActionsScrollView.isHidden = true
        stripHostView.addSubview(wideActionsScrollView)

        wideActionsGlassContainerView.clipsToBounds = false
        wideActionsGlassContainerView.contentView.clipsToBounds = false
        wideActionsScrollView.addSubview(wideActionsGlassContainerView)

        wideDanmakuButton.addTarget(self, action: #selector(handleOpenDanmakuTap), for: .touchUpInside)
        wideDanmakuButton.accessibilityLabel = "发弹幕"
        wideDanmakuButton.accessibilityIdentifier = "video.detail.toolbar-danmaku"
        wideActionsGlassContainerView.contentView.addSubview(wideDanmakuButton)

        // Action buttons
        likeButton.addTarget(self, action: #selector(handleLikeTap), for: .touchUpInside)
        likeButton.accessibilityIdentifier = "video.detail.like"
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLikeLongPress(_:)))
        longPress.minimumPressDuration = 0.45
        longPress.cancelsTouchesInView = true
        likeButton.addGestureRecognizer(longPress)
        likeLongPressRecognizer = longPress

        coinButton.addTarget(self, action: #selector(handleCoinTap), for: .touchUpInside)
        coinButton.accessibilityIdentifier = "video.detail.coin"

        favoriteButton.addTarget(self, action: #selector(handleFavoriteTap), for: .touchUpInside)
        favoriteButton.accessibilityIdentifier = "video.detail.favorite"

        repostButton.addTarget(self, action: #selector(handleRepostTap), for: .touchUpInside)
        repostButton.accessibilityLabel = "转发"
        repostButton.accessibilityIdentifier = "video.detail.repost"

        moreButton.showsMenuAsPrimaryAction = true
        moreButton.addTarget(self, action: #selector(refreshMoreMenuOnTrigger), for: .menuActionTriggered)
        moreButton.accessibilityLabel = "更多视频操作"
        moreButton.accessibilityIdentifier = "video.detail.more"

        for button in [likeButton, coinButton, favoriteButton, repostButton, moreButton] {
            compactGlassContainerView.contentView.addSubview(button)
        }
        for badge in [likeBadgeView, coinBadgeView, favoriteBadgeView, repostBadgeView] {
            stripHostView.addSubview(badge)
        }

        // Auxiliary below-strip views
        diagnosticsButton.addTarget(self, action: #selector(handleShowDiagnosticsTap), for: .touchUpInside)
        diagnosticsButton.accessibilityLabel = "打开网络诊断"
        diagnosticsButton.isHidden = true
        contentView.addSubview(diagnosticsButton)

        fallbackNoticeBanner.addTarget(self, action: #selector(handleDismissFallbackTap), for: .touchUpInside)
        fallbackNoticeBanner.isHidden = true
        contentView.addSubview(fallbackNoticeBanner)

        interactionNoticeBanner.addTarget(self, action: #selector(handleDismissInteractionTap), for: .touchUpInside)
        interactionNoticeBanner.isHidden = true
        contentView.addSubview(interactionNoticeBanner)

        playURLFailedCard.backgroundColor = UIColor(VideoDetailTheme.secondarySurface)
        playURLFailedCard.layer.cornerRadius = VideoDetailNativeActionsLayoutCalculator.playURLFailedCardCornerRadius
        playURLFailedCard.layer.cornerCurve = .continuous
        playURLFailedCard.isHidden = true
        contentView.addSubview(playURLFailedCard)

        playURLFailedIcon.image = UIImage(systemName: "exclamationmark.triangle.fill")
        playURLFailedIcon.tintColor = .systemOrange
        playURLFailedIcon.contentMode = .scaleAspectFit
        playURLFailedCard.addSubview(playURLFailedIcon)

        playURLFailedTitleLabel.text = "视频加载失败"
        playURLFailedTitleLabel.textColor = .label
        playURLFailedTitleLabel.numberOfLines = 1
        playURLFailedCard.addSubview(playURLFailedTitleLabel)

        playURLFailedMessageLabel.textColor = .secondaryLabel
        playURLFailedMessageLabel.numberOfLines = 3
        playURLFailedCard.addSubview(playURLFailedMessageLabel)

        playURLRetryButton.addTarget(self, action: #selector(handleRetryPlayURLTap), for: .touchUpInside)
        playURLRetryButton.isHidden = true
        contentView.addSubview(playURLRetryButton)

        playURLUnplayablePill.backgroundColor = UIColor(VideoDetailTheme.secondarySurface)
        playURLUnplayablePill.layer.cornerRadius = 12
        playURLUnplayablePill.layer.cornerCurve = .continuous
        playURLUnplayablePill.isHidden = true
        contentView.addSubview(playURLUnplayablePill)

        playURLUnplayableIcon.image = UIImage(systemName: "lock.fill")
        playURLUnplayableIcon.tintColor = .secondaryLabel
        playURLUnplayableIcon.contentMode = .scaleAspectFit
        playURLUnplayablePill.addSubview(playURLUnplayableIcon)

        playURLUnplayableLabel.text = "当前清晰度档位暂不可播放"
        playURLUnplayableLabel.textColor = .secondaryLabel
        playURLUnplayableLabel.numberOfLines = 1
        playURLUnplayablePill.addSubview(playURLUnplayableLabel)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (self: VideoDetailActionsNativeCollectionViewCell, _) in
            self.refreshDynamicAppearance()
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        compactOwnerAvatarView.cancelLoad()
        wideOwnerAvatarView.cancelLoad()
        lastLikeSelected = nil
        lastCoinSelected = nil
        lastFavoriteSelected = nil
        suppressNextLikeTap = false
        buttonSignatures.removeAll()
    }

    var isShowingCompactOwnerAvatarImageForTesting: Bool {
        wideOwnerAvatarView.isShowingLoadedAvatarImage || compactOwnerAvatarView.isShowingLoadedAvatarImage
    }
    var coAuthorStripFrameForTesting: CGRect { coAuthorStripView.frame }
    var coAuthorStripViewForTesting: VideoDetailNativeCoAuthorStripView { coAuthorStripView }
    var wideActionsFrameInCellForTesting: CGRect {
        wideActionsScrollView.convert(wideActionsScrollView.bounds, to: contentView)
    }

    func configure(
        layout: VideoDetailNativeActionsLayout,
        spec: VideoDetailNativeActionsSpec,
        environment: VideoDetailDetailCellEnvironment,
        stateController: VideoDetailNativeActionsStateController,
        animatedTransitions: Bool
    ) {
        currentLayout = layout
        currentSpec = spec
        currentEnvironment = environment
        currentStateController = stateController

        let effectiveScheme = environment.appContentColorScheme ?? environment.colorScheme
        let targetStyle: UIUserInterfaceStyle = (effectiveScheme == .dark) ? .dark : .light
        if overrideUserInterfaceStyle != targetStyle {
            overrideUserInterfaceStyle = targetStyle
        }

        let model = layout.model
        let tintColor = UIColor(environment.appThemeTintColor)
        let tintFillColor = UIColor(environment.appThemeTintFillColor)
        let usesPlain = layout.usesPlainStyle
        let usesGlass = shouldUseLiquidGlass(usesPlain: usesPlain)
        let displayScale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 3

        reparentActionButtonsIfNeeded(usesWideOwnerStrip: layout.usesWideOwnerStrip)
        applyGlassContainerEffects(layout: layout, usesGlass: usesGlass)

        // Owner section: dedicated creator identity row shown in both compact portrait and wide modes
        let hasOwner = (model.owner?.mid ?? 0) > 0 || model.isCoAuthored
        compactGlassContainerView.isHidden = layout.usesWideOwnerStrip
        compactOwnerAvatarButton.isHidden = true
        wideOwnerContainerView.isHidden = !layout.usesWideOwnerStrip && !hasOwner
        wideActionsScrollView.isHidden = !layout.usesWideOwnerStrip

        configureWideOwnerSection(
            layout: layout, model: model, tintColor: tintColor, tintFillColor: tintFillColor,
            displayScale: displayScale, animated: animatedTransitions)

        if layout.usesWideOwnerStrip {
            wideDanmakuButton.isHidden = !layout.hasDanmakuComposer
            if layout.hasDanmakuComposer {
                configureCircleButton(
                    wideDanmakuButton, symbolName: "DanmakuCompose", isCustomAsset: true,
                    isSelected: false, usesPlain: usesPlain, appTintColor: tintColor, disabled: false)
            }
        }

        // Circular action buttons
        let likeBadge = layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.likeCount) : nil
        let coinBadge = layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.totalCoinCount) : nil
        let favBadge = layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.favoriteCount) : nil
        let shareBadge = layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: model.shareCount) : nil

        let likeChanged = lastLikeSelected != nil && lastLikeSelected != model.isLiked
        let coinChanged = lastCoinSelected != nil && lastCoinSelected != model.isCoined
        let favChanged = lastFavoriteSelected != nil && lastFavoriteSelected != model.isFavorited
        lastLikeSelected = model.isLiked
        lastCoinSelected = model.isCoined
        lastFavoriteSelected = model.isFavorited

        configureCircleButton(
            likeButton, symbolName: model.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
            isCustomAsset: false, isSelected: model.isLiked, usesPlain: usesPlain, appTintColor: tintColor,
            disabled: model.isMutatingLike)
        if likeChanged, animatedTransitions, !UIAccessibility.isReduceMotionEnabled {
            likeButton.imageView?.addSymbolEffect(.bounce)
        }
        likeButton.accessibilityLabel = model.isLiked ? "已点赞" : "点赞"
        likeButton.accessibilityValue = likeBadge ?? ""
        likeButton.accessibilityTraits = model.isLiked ? [.button, .selected] : .button
        if let onTriple = spec.onTripleAction {
            likeLongPressRecognizer?.isEnabled = true
            likeButton.accessibilityHint = "轻点点赞，长按一键三连"
            likeButton.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: VideoDetailTripleActionPolicy.actionTitle) { _ in
                    onTriple()
                    return true
                }
            ]
        } else {
            likeLongPressRecognizer?.isEnabled = false
            likeButton.accessibilityHint = nil
            likeButton.accessibilityCustomActions = nil
        }

        configureCircleButton(
            coinButton, symbolName: model.isCoined ? BiliCoinSymbol.filled : BiliCoinSymbol.outline,
            isCustomAsset: false, isSelected: model.isCoined, usesPlain: usesPlain, appTintColor: tintColor,
            disabled: model.isMutatingCoin)
        if coinChanged, animatedTransitions, !UIAccessibility.isReduceMotionEnabled {
            coinButton.imageView?.addSymbolEffect(.bounce)
        }
        coinButton.accessibilityLabel = model.isCoined ? "已投币" : "投币"
        coinButton.accessibilityValue = VideoDetailCoinAccessibilityPolicy.coinAccessibilityValue(
            badgeText: coinBadge, userCoinCount: model.coinCount)
        coinButton.accessibilityTraits = model.isCoined ? [.button, .selected] : .button

        configureCircleButton(
            favoriteButton, symbolName: model.isFavorited ? "star.fill" : "star",
            isCustomAsset: false, isSelected: model.isFavorited, usesPlain: usesPlain, appTintColor: tintColor,
            disabled: model.isMutatingFavorite || !model.canFavorite)
        if favChanged, animatedTransitions, !UIAccessibility.isReduceMotionEnabled {
            favoriteButton.imageView?.addSymbolEffect(.bounce)
        }
        favoriteButton.accessibilityLabel = model.isFavorited ? "已收藏" : "收藏"
        favoriteButton.accessibilityValue = favBadge ?? ""
        favoriteButton.accessibilityTraits = model.isFavorited ? [.button, .selected] : .button

        configureCircleButton(
            repostButton, symbolName: "arrow.2.squarepath",
            isCustomAsset: false, isSelected: false, usesPlain: usesPlain, appTintColor: tintColor,
            disabled: (model.aid ?? 0) <= 0)
        repostButton.accessibilityLabel = "转发"
        repostButton.accessibilityValue = shareBadge ?? ""
        repostButton.accessibilityTraits = .button

        let moreCompleted = stateController.moreCompletedMessage
        let isMoreCompleted = moreCompleted != nil
        configureCircleButton(
            moreButton, symbolName: isMoreCompleted ? "checkmark" : "ellipsis",
            isCustomAsset: false, isSelected: isMoreCompleted, usesPlain: usesPlain, appTintColor: tintColor,
            disabled: false)
        moreButton.accessibilityValue = moreCompleted ?? ""
        moreButton.menu = buildMoreMenu()

        // Corner count badges
        likeBadgeView.configure(
            text: likeBadge, isSelected: model.isLiked, usesPlain: usesPlain, tintFillColor: tintFillColor,
            animated: animatedTransitions)
        coinBadgeView.configure(
            text: coinBadge, isSelected: model.isCoined, usesPlain: usesPlain, tintFillColor: tintFillColor,
            animated: animatedTransitions)
        favoriteBadgeView.configure(
            text: favBadge, isSelected: model.isFavorited, usesPlain: usesPlain, tintFillColor: tintFillColor,
            animated: animatedTransitions)
        repostBadgeView.configure(
            text: shareBadge, isSelected: false, usesPlain: usesPlain, tintFillColor: tintFillColor,
            animated: animatedTransitions)

        // Auxiliary views
        configureAuxiliaryViews(layout: layout, tintColor: tintColor)

        setNeedsLayout()
    }

    private func reparentActionButtonsIfNeeded(usesWideOwnerStrip: Bool) {
        guard isButtonsInWideContainer != usesWideOwnerStrip else { return }
        isButtonsInWideContainer = usesWideOwnerStrip
        let targetSuperview =
            usesWideOwnerStrip ? wideActionsGlassContainerView.contentView : compactGlassContainerView.contentView
        for button in [likeButton, coinButton, favoriteButton, repostButton, moreButton] {
            if button.superview !== targetSuperview {
                targetSuperview.addSubview(button)
            }
        }
        let badgeHost: UIView = usesWideOwnerStrip ? wideActionsScrollView : stripHostView
        for badge in [likeBadgeView, coinBadgeView, favoriteBadgeView, repostBadgeView] {
            if badge.superview !== badgeHost {
                badgeHost.addSubview(badge)
            }
        }
    }

    private func shouldUseLiquidGlass(usesPlain: Bool) -> Bool {
        guard !usesPlain else { return false }
        let contrast: ColorSchemeContrast = traitCollection.accessibilityContrast == .high ? .increased : .standard
        return BiliAdaptiveGlassPolicy.resolve(
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled, colorSchemeContrast: contrast
        ) == .liquidGlass
    }

    private func applyGlassContainerEffects(layout: VideoDetailNativeActionsLayout, usesGlass: Bool) {
        if #available(iOS 26.0, *), usesGlass {
            if layout.usesWideOwnerStrip {
                let spacing = min(
                    VideoDetailActionStripLayoutPolicy.wideCircularActionSpacing(for: layout.contentWidth), 24)
                if let existing = wideActionsGlassContainerView.effect as? UIGlassContainerEffect {
                    if abs(existing.spacing - spacing) > 0.5 { existing.spacing = spacing }
                } else {
                    let effect = UIGlassContainerEffect()
                    effect.spacing = spacing
                    wideActionsGlassContainerView.effect = effect
                }
                compactGlassContainerView.effect = nil
            } else {
                let stripLayout = VideoDetailCompactFourActionStripLayout(contentWidth: layout.contentWidth)
                let spacing = min(stripLayout.actionSpacing, 24)
                if let existing = compactGlassContainerView.effect as? UIGlassContainerEffect {
                    if abs(existing.spacing - spacing) > 0.5 { existing.spacing = spacing }
                } else {
                    let effect = UIGlassContainerEffect()
                    effect.spacing = spacing
                    compactGlassContainerView.effect = effect
                }
                wideActionsGlassContainerView.effect = nil
            }
        } else {
            compactGlassContainerView.effect = nil
            wideActionsGlassContainerView.effect = nil
        }
    }

    private func configureCompactOwnerSection(
        model: VideoDetailActionStripModel, tintColor: UIColor, displayScale: CGFloat, animated: Bool
    ) {
        if let owner = model.owner, owner.mid > 0 {
            compactOwnerAvatarButton.isUserInteractionEnabled = true
            compactOwnerAvatarButton.isAccessibilityElement = true
            compactOwnerAvatarButton.accessibilityTraits = .button
            compactOwnerAvatarButton.accessibilityLabel = "\(owner.name)，UP 主菜单"
            compactOwnerAvatarButton.accessibilityValue = model.isFollowing ? "已关注" : "未关注"
            compactOwnerAvatarButton.accessibilityHint = "查看个人空间或更改关注状态"
            compactOwnerAvatarButton.accessibilityIdentifier = "video.detail.ownerMenu"
            compactOwnerAvatarView.configure(
                urlString: owner.face?.normalizedBiliURL(), showsSubtleBorder: false, displayScale: displayScale)
            compactFollowBadgeView.isHidden = false
            compactFollowBadgeView.configure(
                isFollowing: model.isFollowing, appTintColor: tintColor, animated: animated)
            compactOwnerAvatarButton.menu = buildOwnerMenu(owner: owner, model: model)
        } else {
            compactOwnerAvatarButton.isUserInteractionEnabled = false
            compactOwnerAvatarButton.isAccessibilityElement = false
            compactOwnerAvatarButton.menu = nil
            compactOwnerAvatarView.configure(urlString: nil, showsSubtleBorder: false, displayScale: displayScale)
            compactFollowBadgeView.isHidden = true
        }
    }

    private func configureWideOwnerSection(
        layout: VideoDetailNativeActionsLayout, model: VideoDetailActionStripModel,
        tintColor: UIColor, tintFillColor: UIColor, displayScale: CGFloat, animated: Bool
    ) {
        let coAuthors = model.resolvedStaffMembers
        if coAuthors.count >= 2 {
            coAuthorStripView.isHidden = false
            wideOwnerProfileControl.isHidden = true
            wideFollowButton.isHidden = true
            let avatarSide = layout.usesWideOwnerStrip
                ? VideoDetailCoAuthorStripPolicy.wideAvatarSide
                : VideoDetailCoAuthorStripPolicy.compactAvatarSide
            let horizontalInsets = UIEdgeInsets(top: 0, left: layout.inset, bottom: 0, right: layout.inset)
            coAuthorStripView.configure(
                members: coAuthors,
                primaryOwnerMID: model.owner?.mid,
                currentUserMID: model.currentUserMID,
                isFollowing: { model.isFollowing(mid: $0) },
                isMutatingFollow: { model.isMutatingFollow(mid: $0) },
                avatarSide: avatarSide,
                horizontalInsets: horizontalInsets,
                nameFont: layout.subheadlineSemiboldFont,
                roleFont: layout.captionFont,
                appTintColor: tintColor,
                displayScale: displayScale,
                animated: animated,
                onFollowMID: { [weak self] mid in
                    guard let self, let spec = self.currentSpec else { return }
                    if let onFollowMID = spec.onFollowMID {
                        onFollowMID(mid)
                    } else if self.currentLayout?.model.owner?.mid == mid {
                        spec.onFollow()
                    }
                },
                onOpenSpace: { [weak self] owner in
                    self?.currentEnvironment?.openVideoOwnerRoute?(owner)
                })
            return
        }
        coAuthorStripView.isHidden = true
        wideOwnerProfileControl.isHidden = false
        if let owner = model.owner, owner.mid > 0 {
            wideOwnerProfileControl.isUserInteractionEnabled = true
            wideOwnerProfileControl.isAccessibilityElement = true
            wideOwnerProfileControl.accessibilityTraits = .button
            wideOwnerProfileControl.accessibilityLabel = "查看 \(owner.name) 的个人空间"
            wideOwnerProfileControl.accessibilityIdentifier = "video.detail.ownerMenu"
            wideOwnerAvatarView.configure(
                urlString: owner.face?.normalizedBiliURL(), showsSubtleBorder: true, displayScale: displayScale)
            wideOwnerNameLabel.isHidden = false
            if wideOwnerNameLabel.font != layout.subheadlineSemiboldFont {
                wideOwnerNameLabel.font = layout.subheadlineSemiboldFont
            }
            if wideOwnerNameLabel.text != owner.name { wideOwnerNameLabel.text = owner.name }

            if let fanSubtitle = model.displayOwnerFanSubtitle {
                wideOwnerSubtitleLabel.isHidden = false
                wideOwnerSubtitlePlaceholderView.isHidden = true
                if wideOwnerSubtitleLabel.font != layout.captionFont {
                    wideOwnerSubtitleLabel.font = layout.captionFont
                }
                if wideOwnerSubtitleLabel.text != fanSubtitle { wideOwnerSubtitleLabel.text = fanSubtitle }
            } else {
                wideOwnerSubtitleLabel.isHidden = true
                wideOwnerSubtitleLabel.text = nil
                wideOwnerSubtitlePlaceholderView.isHidden = false
            }

            wideFollowButton.isHidden = false
            wideFollowButton.isEnabled = !model.isMutatingFollow
            wideFollowButton.accessibilityLabel = model.isFollowing ? "已关注 \(owner.name)" : "关注 \(owner.name)"
            wideFollowButton.accessibilityHint = model.isFollowing ? "取消关注这位 UP 主" : "关注这位 UP 主"
            wideFollowButton.accessibilityIdentifier = "video.detail.ownerMenu.follow"

            let isFollowing = model.isFollowing
            if model.isMutatingFollow {
                wideFollowIconView.isHidden = true
                wideFollowSpinner.color = isFollowing ? .secondaryLabel : .white
                if !wideFollowSpinner.isAnimating { wideFollowSpinner.startAnimating() }
            } else {
                if wideFollowSpinner.isAnimating { wideFollowSpinner.stopAnimating() }
                wideFollowIconView.isHidden = false
                let iconConfig = UIImage.SymbolConfiguration(
                    pointSize: layout.captionFont.pointSize, weight: .bold)
                wideFollowIconView.image = UIImage(
                    systemName: isFollowing ? "checkmark" : "plus", withConfiguration: iconConfig)
                wideFollowIconView.tintColor = isFollowing ? .label : .white
            }
            wideFollowTitleLabel.font = layout.footnoteSemiboldFont
            wideFollowTitleLabel.text = isFollowing ? "已关注" : "关注"
            wideFollowTitleLabel.textColor = isFollowing ? .label : .white
            let bgColor: UIColor = isFollowing ? .secondarySystemFill : tintFillColor
            if animated, !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.20, delay: 0, options: [.beginFromCurrentState]) {
                    self.wideFollowPillView.backgroundColor = bgColor
                }
            } else {
                wideFollowPillView.backgroundColor = bgColor
            }
        } else {
            wideOwnerProfileControl.isUserInteractionEnabled = false
            wideOwnerProfileControl.isAccessibilityElement = false
            wideOwnerAvatarView.configure(urlString: nil, showsSubtleBorder: false, displayScale: displayScale)
            wideOwnerNameLabel.isHidden = true
            wideOwnerSubtitleLabel.isHidden = true
            wideOwnerSubtitlePlaceholderView.isHidden = true
            wideFollowButton.isHidden = true
        }
    }

    private func configureCircleButton(
        _ button: UIButton, symbolName: String, isCustomAsset: Bool, isSelected: Bool,
        usesPlain: Bool, appTintColor: UIColor, disabled: Bool
    ) {
        button.isEnabled = !disabled
        button.alpha = disabled ? 0.52 : 1

        let highContrast = traitCollection.accessibilityContrast == .high
        let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        let tintHexKey = AppThemeTintColor.hexString(from: Color(uiColor: appTintColor)) ?? ""
        let sig = ButtonAppearanceSignature(
            symbolName: symbolName, isCustomAsset: isCustomAsset, isSelected: isSelected, usesPlain: usesPlain,
            highContrast: highContrast, reduceTransparency: reduceTransparency,
            userInterfaceStyle: traitCollection.userInterfaceStyle, tintHexKey: tintHexKey)
        let id = ObjectIdentifier(button)
        guard buttonSignatures[id] != sig else { return }
        buttonSignatures[id] = sig

        let symbolConfig = UIImage.SymbolConfiguration(
            pointSize: VideoDetailActionStrip.Metrics.iconSize, weight: .semibold)
        let image: UIImage? =
            isCustomAsset
            ? UIImage(named: symbolName, in: .main, with: symbolConfig)?.withRenderingMode(.alwaysTemplate)
            : UIImage(systemName: symbolName, withConfiguration: symbolConfig)

        let usesGlass = shouldUseLiquidGlass(usesPlain: usesPlain)
        if #available(iOS 26.0, *), usesGlass {
            button.configurationUpdateHandler = nil
            var config = UIButton.Configuration.glass()
            config.image = image
            config.baseForegroundColor = isSelected ? appTintColor : .label
            config.cornerStyle = .capsule
            config.contentInsets = .zero
            button.configuration = config
        } else if isSelected {
            button.configurationUpdateHandler = nil
            var config = UIButton.Configuration.tinted()
            config.image = image
            config.baseForegroundColor = appTintColor
            config.baseBackgroundColor = appTintColor
            config.cornerStyle = .capsule
            config.contentInsets = .zero
            button.configuration = config
        } else {
            var config = UIButton.Configuration.plain()
            config.image = image
            config.baseForegroundColor = usesPlain ? .secondaryLabel : .label
            config.cornerStyle = .capsule
            config.contentInsets = .zero
            config.background.backgroundColor = .tertiarySystemFill
            button.configuration = config
            button.configurationUpdateHandler = { btn in
                guard var updated = btn.configuration else { return }
                updated.background.backgroundColor =
                    btn.isHighlighted ? .secondarySystemFill : .tertiarySystemFill
                btn.configuration = updated
            }
        }
    }

    private func configureAuxiliaryViews(layout: VideoDetailNativeActionsLayout, tintColor: UIColor) {
        // Diagnostics button
        if layout.diagnosticsFrame != nil {
            diagnosticsButton.isHidden = false
            var config = UIButton.Configuration.bordered()
            config.image = UIImage(
                systemName: "waveform.path.ecg.rectangle",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: layout.captionFont.pointSize, weight: .semibold))
            config.imagePadding = 6
            var title = AttributedString("网络诊断")
            title.font = Font.caption.weight(.semibold)
            config.attributedTitle = title
            diagnosticsButton.configuration = config
        } else {
            diagnosticsButton.isHidden = true
        }

        // Fallback notice banner
        if let message = layout.activeFallbackMessage {
            fallbackNoticeBanner.isHidden = false
            fallbackNoticeBanner.configure(
                message: message, systemImage: "sparkles.tv", accentColor: tintColor, showsBorder: true,
                captionFont: layout.captionFont
            ) { [weak self] in
                self?.currentStateController?.dismissFallbackMessage()
            }
        } else {
            fallbackNoticeBanner.isHidden = true
        }

        // Interaction notice banner
        if let message = layout.activeInteractionMessage {
            let isPositive = VideoDetailNoticePresentationPolicy.isPositiveConfirmation(message)
            interactionNoticeBanner.isHidden = false
            interactionNoticeBanner.configure(
                message: message,
                systemImage: isPositive ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                accentColor: isPositive ? tintColor : .systemOrange,
                showsBorder: false,
                captionFont: layout.captionFont
            ) { [weak self] in
                self?.currentStateController?.dismissInteractionMessage(message)
            }
        } else {
            interactionNoticeBanner.isHidden = true
        }

        // PlayURL notice
        switch layout.playURLNoticeKind {
        case .none:
            playURLFailedCard.isHidden = true
            playURLRetryButton.isHidden = true
            playURLUnplayablePill.isHidden = true
        case .failed(let message):
            playURLFailedCard.isHidden = false
            playURLUnplayablePill.isHidden = true
            if playURLRetryButton.superview !== playURLFailedCard {
                playURLFailedCard.addSubview(playURLRetryButton)
            }
            playURLRetryButton.isHidden = false
            playURLFailedTitleLabel.font = layout.subheadlineSemiboldFont
            playURLFailedMessageLabel.font = layout.captionFont
            playURLFailedMessageLabel.text = message
            configurePlayURLRetryButton(
                title: "重新加载视频", systemImage: "arrow.clockwise",
                font: layout.subheadlineSemiboldFont, tintColor: tintColor)
        case .idleRetry:
            playURLFailedCard.isHidden = true
            playURLUnplayablePill.isHidden = true
            if playURLRetryButton.superview !== contentView {
                contentView.addSubview(playURLRetryButton)
            }
            playURLRetryButton.isHidden = false
            configurePlayURLRetryButton(
                title: "加载视频", systemImage: "play.rectangle",
                font: layout.subheadlineSemiboldFont, tintColor: tintColor)
        case .unplayable:
            playURLFailedCard.isHidden = true
            playURLRetryButton.isHidden = true
            playURLUnplayablePill.isHidden = false
            let captionSemibold = UIFont.systemFont(ofSize: layout.captionFont.pointSize, weight: .semibold)
            playURLUnplayableLabel.font = captionSemibold
            playURLUnplayableIcon.image = UIImage(
                systemName: "lock.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: layout.captionFont.pointSize, weight: .semibold))
        }
    }

    private func configurePlayURLRetryButton(
        title: String, systemImage: String, font: UIFont, tintColor: UIColor
    ) {
        var config = UIButton.Configuration.bordered()
        config.cornerStyle = .capsule
        config.baseForegroundColor = tintColor
        config.baseBackgroundColor = tintColor.withAlphaComponent(0.14)
        config.image = UIImage(
            systemName: systemImage,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: font.pointSize, weight: .semibold))
        config.imagePadding = 6
        var attributed = AttributedString(title)
        attributed.font = Font.subheadline.weight(.semibold)
        config.attributedTitle = attributed
        playURLRetryButton.configuration = config
    }

    private func buildOwnerMenu(owner: VideoOwner, model: VideoDetailActionStripModel) -> UIMenu {
        let spaceAction = UIAction(
            title: "个人空间", image: UIImage(systemName: "person.crop.rectangle")
        ) { [weak self] _ in
            self?.currentEnvironment?.openVideoOwnerRoute?(owner)
        }
        spaceAction.accessibilityIdentifier = "video.detail.ownerMenu.space"

        let followAction = UIAction(
            title: model.isFollowing ? "取消关注" : "关注",
            image: UIImage(systemName: model.isFollowing ? "person.badge.minus" : "person.badge.plus"),
            attributes: model.isMutatingFollow ? .disabled : []
        ) { [weak self] _ in
            self?.currentSpec?.onFollow()
        }
        followAction.accessibilityIdentifier = "video.detail.ownerMenu.follow"
        return UIMenu(title: "", children: [spaceAction, followAction])
    }

    private func buildMoreMenu() -> UIMenu {
        guard let layout = currentLayout, let spec = currentSpec, let env = currentEnvironment,
            let stateController = currentStateController
        else {
            return UIMenu(title: "", children: [])
        }
        let model = layout.model
        let isLoggedIn = env.sessionStore.isLoggedIn
        let currentAdded = stateController.effectiveWatchLaterAdded(
            aid: model.aid, bvid: model.bvid, api: env.dependencies.api, sessionStore: env.sessionStore)

        let watchLaterTitle = VideoDetailMoreMenuWatchLaterPolicy.menuTitle(
            isLoggedIn: isLoggedIn, isBusy: stateController.watchLaterIsBusy,
            isLoading: stateController.watchLaterIsLoading, effectiveAdded: currentAdded)
        let watchLaterImage = UIImage(
            systemName: VideoDetailMoreMenuWatchLaterPolicy.systemImage(effectiveAdded: currentAdded))
        let watchLaterDisabled =
            stateController.watchLaterIsBusy || stateController.watchLaterIsLoading || model.aid == nil || !isLoggedIn
        let watchLaterAction = UIAction(
            title: watchLaterTitle, image: watchLaterImage, attributes: watchLaterDisabled ? .disabled : []
        ) { [weak self] _ in
            guard let self, let layout = self.currentLayout, let spec = self.currentSpec,
                let env = self.currentEnvironment, let controller = self.currentStateController
            else { return }
            controller.performWatchLaterAction(
                aid: layout.model.aid, bvid: layout.model.bvid, api: env.dependencies.api,
                sessionStore: env.sessionStore, onErrorNotice: spec.onNoticeMessage)
        }
        watchLaterAction.accessibilityIdentifier = "video.detail.watchLater"

        var topActions: [UIAction] = [watchLaterAction]
        if let onTriple = spec.onTripleAction {
            let tripleAction = UIAction(
                title: VideoDetailTripleActionPolicy.actionTitle,
                image: UIImage(systemName: "sparkles"),
                attributes: model.aid == nil ? .disabled : []
            ) { _ in
                onTriple()
            }
            tripleAction.accessibilityIdentifier = "video.detail.more.triple"
            topActions.append(tripleAction)
        }

        var shareActions: [UIAction] = []
        let copyLinkAction = UIAction(
            title: "复制链接", image: UIImage(systemName: "link"),
            attributes: model.shareURL == nil ? .disabled : []
        ) { [weak self] _ in
            guard let self, let url = self.currentLayout?.model.shareURL else { return }
            UIPasteboard.general.string = url.absoluteString
            Haptics.success()
            self.currentStateController?.showMoreCompletedMessage("已复制链接")
        }
        copyLinkAction.accessibilityIdentifier = "video.detail.more.copyLink"
        shareActions.append(copyLinkAction)

        if let copyableBVID = VideoDetailOverviewMetadataPolicy.copyableBVIDText(from: model.bvid ?? "") {
            let copyBVIDAction = UIAction(
                title: "复制 BV 号", image: UIImage(systemName: "number")
            ) { [weak self] _ in
                UIPasteboard.general.string = copyableBVID
                Haptics.success()
                self?.currentStateController?.showMoreCompletedMessage("已复制 \(copyableBVID)")
            }
            copyBVIDAction.accessibilityIdentifier = "video.detail.more.copyBVID"
            shareActions.append(copyBVIDAction)
        }

        let shareAction = UIAction(
            title: "分享", image: UIImage(systemName: "square.and.arrow.up"),
            attributes: model.shareURL == nil ? .disabled : []
        ) { [weak self] _ in
            self?.presentShareSheet()
        }
        shareAction.accessibilityIdentifier = "video.detail.more.share"
        shareActions.append(shareAction)

        let section1 = UIMenu(title: "", options: .displayInline, children: topActions)
        let section2 = UIMenu(title: "", options: .displayInline, children: shareActions)
        return UIMenu(title: "", children: [section1, section2])
    }

    private func presentShareSheet() {
        guard let model = currentLayout?.model, let shareURL = model.shareURL,
            let rootVC = window?.rootViewController
        else { return }
        var topVC = rootVC
        while let presented = topVC.presentedViewController { topVC = presented }
        let itemSource = VideoDetailShareActivityItemSource(url: shareURL, subject: model.shareSubject)
        let sheet = UIActivityViewController(activityItems: [itemSource], applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = moreButton
            popover.sourceRect = moreButton.bounds
        }
        topVC.present(sheet, animated: true)
    }

    private func refreshDynamicAppearance() {
        buttonSignatures.removeAll()
        if let layout = currentLayout, let spec = currentSpec, let env = currentEnvironment,
            let controller = currentStateController
        {
            configure(
                layout: layout, spec: spec, environment: env, stateController: controller,
                animatedTransitions: false)
        }
        likeBadgeView.applyColors()
        coinBadgeView.applyColors()
        favoriteBadgeView.applyColors()
        repostBadgeView.applyColors()
        fallbackNoticeBanner.applyColors()
        interactionNoticeBanner.applyColors()
    }

    // MARK: - Actions

    @objc private func handleLikeTap() {
        if suppressNextLikeTap {
            suppressNextLikeTap = false
            return
        }
        currentSpec?.onLike()
    }

    @objc private func handleLikeLongPress(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            suppressNextLikeTap = true
            currentSpec?.onTripleAction?()
        case .ended, .cancelled, .failed:
            DispatchQueue.main.async { [weak self] in
                self?.suppressNextLikeTap = false
            }
        default:
            break
        }
    }

    @objc private func handleCoinTap() { currentSpec?.onCoin() }
    @objc private func handleFavoriteTap() { currentSpec?.onFavorite() }
    @objc private func handleRepostTap() { currentSpec?.onRepost?() }
    @objc private func handleFollowTap() { currentSpec?.onFollow() }
    @objc private func handleOpenDanmakuTap() { currentSpec?.onOpenDanmakuComposer?() }
    @objc private func handleShowDiagnosticsTap() { currentSpec?.onShowNetworkDiagnostics() }
    @objc private func handleRetryPlayURLTap() { currentSpec?.onRetryPlayURL() }
    @objc private func handleDismissFallbackTap() { currentStateController?.dismissFallbackMessage() }
    @objc private func handleDismissInteractionTap() {
        guard let message = currentLayout?.activeInteractionMessage else { return }
        currentStateController?.dismissInteractionMessage(message)
    }
    @objc private func refreshMoreMenuOnTrigger() {
        moreButton.menu = buildMoreMenu()
    }
    @objc private func handleWideOwnerProfileTap() {
        guard let owner = currentLayout?.model.owner, owner.mid > 0 else { return }
        currentEnvironment?.openVideoOwnerRoute?(owner)
    }
    @objc private func handleWideOwnerTouchDown() { wideOwnerProfileControl.alpha = 0.72 }
    @objc private func handleWideOwnerTouchUp() { wideOwnerProfileControl.alpha = 1 }
    @objc private func handleFollowTouchDown() { wideFollowButton.alpha = 0.78 }
    @objc private func handleFollowTouchUp() { wideFollowButton.alpha = 1 }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let layout = currentLayout else { return }

        stripHostView.frame = CGRect(x: layout.inset, y: 0, width: layout.contentWidth, height: layout.stripHeight)

        if layout.usesWideOwnerStrip {
            layoutWideStrip(layout: layout)
        } else {
            layoutCompactStrip(layout: layout)
        }

        if let frame = layout.diagnosticsFrame {
            diagnosticsButton.frame = frame
        }
        if let frame = layout.fallbackNoticeFrame {
            fallbackNoticeBanner.frame = frame
        }
        if let frame = layout.interactionNoticeFrame {
            interactionNoticeBanner.frame = frame
        }
        if let frame = layout.playURLNoticeFrame {
            switch layout.playURLNoticeKind {
            case .none:
                break
            case .failed:
                playURLFailedCard.frame = frame
                let pad = VideoDetailNativeActionsLayoutCalculator.playURLFailedCardPadding
                let innerWidth = max(frame.width - pad * 2, 1)
                let headerH = layout.playURLFailedHeaderHeight
                let iconSide: CGFloat = 18
                playURLFailedIcon.frame = CGRect(
                    x: pad, y: pad + (headerH - iconSide) * 0.5, width: iconSide, height: iconSide)
                playURLFailedTitleLabel.frame = CGRect(
                    x: playURLFailedIcon.frame.maxX + 8, y: pad,
                    width: max(innerWidth - iconSide - 8, 1), height: headerH)
                let msgY = pad + headerH + 10
                playURLFailedMessageLabel.frame = CGRect(
                    x: pad, y: msgY, width: innerWidth, height: layout.playURLFailedMessageHeight)
                let btnY = msgY + layout.playURLFailedMessageHeight + 10
                playURLRetryButton.frame = CGRect(
                    x: pad, y: btnY, width: innerWidth,
                    height: VideoDetailNativeActionsLayoutCalculator.playURLRetryButtonHeight)
            case .idleRetry:
                playURLRetryButton.frame = frame
            case .unplayable:
                playURLUnplayablePill.frame = frame
                let iconSide: CGFloat = 14
                playURLUnplayableIcon.frame = CGRect(
                    x: 12, y: (frame.height - iconSide) * 0.5, width: iconSide, height: iconSide)
                let labelX = playURLUnplayableIcon.frame.maxX + 6
                playURLUnplayableLabel.frame = CGRect(
                    x: labelX, y: 0, width: max(frame.width - labelX - 12, 1), height: frame.height)
            }
        }
    }

    private func layoutCompactStrip(layout: VideoDetailNativeActionsLayout) {
        let stripLayout = VideoDetailCompactFourActionStripLayout(contentWidth: layout.contentWidth)
        let groupWidth = stripLayout.contentGroupWidth
        let startX = max((layout.contentWidth - groupWidth) * 0.5, 0)
        let rowHeight = stripLayout.rowHeight
        let colW = stripLayout.columnWidth
        let gap = stripLayout.actionSpacing

        let hasOwner = (layout.model.owner?.mid ?? 0) > 0 || layout.model.isCoAuthored
        let actionsY: CGFloat
        if hasOwner {
            if layout.model.isCoAuthored {
                wideOwnerContainerView.frame = .zero
                let fullStripWidth = max(contentView.bounds.width, layout.contentWidth + layout.inset * 2)
                coAuthorStripView.frame = CGRect(
                    x: 0, y: 0, width: fullStripWidth, height: layout.compactOwnerRowHeight)
            } else {
                coAuthorStripView.frame = .zero
                wideOwnerContainerView.frame = CGRect(
                    x: 0, y: 0, width: layout.contentWidth, height: layout.compactOwnerRowHeight)
                layoutCreatorIdentityContent(
                    in: wideOwnerContainerView.bounds,
                    layout: layout,
                    avatarSide: 36,
                    stacksFollowForAccessibility: layout.isAccessibilityDynamicType,
                    pinsFollowToTrailingEdge: true)
            }
            actionsY = layout.compactOwnerRowHeight + layout.compactOwnerActionSpacing
        } else {
            wideOwnerContainerView.frame = .zero
            coAuthorStripView.frame = .zero
            actionsY = 0
        }

        compactGlassContainerView.frame = CGRect(x: startX, y: actionsY, width: groupWidth, height: rowHeight)

        let likeX: CGFloat = 0
        let coinX = likeX + colW + gap
        let favX = coinX + colW + gap
        let repostX = favX + colW + gap
        let moreX = repostX + colW + gap

        likeButton.frame = CGRect(x: likeX, y: 0, width: colW, height: rowHeight)
        coinButton.frame = CGRect(x: coinX, y: 0, width: colW, height: rowHeight)
        favoriteButton.frame = CGRect(x: favX, y: 0, width: colW, height: rowHeight)
        repostButton.frame = CGRect(x: repostX, y: 0, width: colW, height: rowHeight)
        moreButton.frame = CGRect(x: moreX, y: 0, width: colW, height: rowHeight)

        layoutCornerBadge(
            likeBadgeView, text: layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: layout.model.likeCount) : nil,
            anchoredTo: likeButton.frame.offsetBy(dx: startX, dy: actionsY), interItemSpacing: gap)
        layoutCornerBadge(
            coinBadgeView, text: layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: layout.model.totalCoinCount) : nil,
            anchoredTo: coinButton.frame.offsetBy(dx: startX, dy: actionsY), interItemSpacing: gap)
        layoutCornerBadge(
            favoriteBadgeView, text: layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: layout.model.favoriteCount) : nil,
            anchoredTo: favoriteButton.frame.offsetBy(dx: startX, dy: actionsY), interItemSpacing: gap)
        layoutCornerBadge(
            repostBadgeView, text: layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: layout.model.shareCount) : nil,
            anchoredTo: repostButton.frame.offsetBy(dx: startX, dy: actionsY), interItemSpacing: gap)
    }

    private func layoutCreatorIdentityContent(
        in bounds: CGRect,
        layout: VideoDetailNativeActionsLayout,
        avatarSide: CGFloat,
        stacksFollowForAccessibility: Bool,
        pinsFollowToTrailingEdge: Bool
    ) {
        let ownerAreaMaxWidth = bounds.width
        let ownerRowH = bounds.height
        if let owner = layout.model.owner, owner.mid > 0 {
            let followText = layout.model.isFollowing ? "已关注" : "关注"
            let followTitleWidth = ceil(
                (followText as NSString).size(withAttributes: [.font: layout.footnoteSemiboldFont]).width)
            let followIconW: CGFloat = 14
            let followPillW = 14 + followIconW + 4 + followTitleWidth + 14
            let followPillH: CGFloat = 34
            let nameNaturalW = ceil(
                (owner.name as NSString).size(withAttributes: [.font: layout.subheadlineSemiboldFont]).width)
            let subtitlePlaceholderWidth: CGFloat = 54
            let subtitlePlaceholderHeight: CGFloat = 10
            let hasReservedSubtitle = !wideOwnerSubtitleLabel.isHidden || !wideOwnerSubtitlePlaceholderView.isHidden
            let subtitleNaturalW: CGFloat = {
                if !wideOwnerSubtitleLabel.isHidden, let text = wideOwnerSubtitleLabel.text {
                    return ceil((text as NSString).size(withAttributes: [.font: layout.captionFont]).width)
                }
                return wideOwnerSubtitlePlaceholderView.isHidden ? 0 : subtitlePlaceholderWidth
            }()
            let textNaturalW = max(nameNaturalW, subtitleNaturalW)
            let nameH = ceil(layout.subheadlineSemiboldFont.lineHeight)
            let subH = hasReservedSubtitle ? ceil(layout.captionFont.lineHeight) : 0
            let textStackH = hasReservedSubtitle ? (nameH + 2 + subH) : nameH

            if stacksFollowForAccessibility {
                let profileH = max(VideoDetailActionStrip.Metrics.rowHeight, textStackH + 6)
                let profileW = min(avatarSide + 10 + textNaturalW, ownerAreaMaxWidth)
                wideOwnerProfileControl.frame = CGRect(x: 0, y: 0, width: profileW, height: profileH)
                wideOwnerAvatarView.frame = CGRect(
                    x: 0, y: (profileH - avatarSide) * 0.5, width: avatarSide, height: avatarSide)
                let textX = avatarSide + 10
                let textW = max(profileW - textX, 0)
                let textTop = (profileH - textStackH) * 0.5
                wideOwnerNameLabel.frame = CGRect(x: textX, y: textTop, width: textW, height: nameH)
                let subY = wideOwnerNameLabel.frame.maxY + 2
                if !wideOwnerSubtitleLabel.isHidden {
                    wideOwnerSubtitleLabel.frame = CGRect(x: textX, y: subY, width: textW, height: subH)
                } else if !wideOwnerSubtitlePlaceholderView.isHidden {
                    wideOwnerSubtitlePlaceholderView.frame = CGRect(
                        x: textX,
                        y: subY + floor((subH - subtitlePlaceholderHeight) * 0.5),
                        width: min(subtitlePlaceholderWidth, textW),
                        height: subtitlePlaceholderHeight)
                }

                let followTouchH = VideoDetailActionStrip.Metrics.rowHeight
                wideFollowButton.frame = CGRect(
                    x: 0, y: profileH + 8, width: followPillW, height: followTouchH)
                wideFollowPillView.frame = CGRect(
                    x: 0, y: (followTouchH - followPillH) * 0.5, width: followPillW, height: followPillH)
            } else {
                let maxProfileW = max(ownerAreaMaxWidth - 12 - followPillW, avatarSide)
                let profileW = min(avatarSide + 10 + textNaturalW, maxProfileW)

                wideOwnerProfileControl.frame = CGRect(x: 0, y: 0, width: profileW, height: ownerRowH)
                wideOwnerAvatarView.frame = CGRect(
                    x: 0, y: (ownerRowH - avatarSide) * 0.5, width: avatarSide, height: avatarSide)
                let textX = avatarSide + 10
                let textW = max(profileW - textX, 0)
                let textTop = (ownerRowH - textStackH) * 0.5
                wideOwnerNameLabel.frame = CGRect(x: textX, y: textTop, width: textW, height: nameH)
                let subY = wideOwnerNameLabel.frame.maxY + 2
                if !wideOwnerSubtitleLabel.isHidden {
                    wideOwnerSubtitleLabel.frame = CGRect(x: textX, y: subY, width: textW, height: subH)
                } else if !wideOwnerSubtitlePlaceholderView.isHidden {
                    wideOwnerSubtitlePlaceholderView.frame = CGRect(
                        x: textX,
                        y: subY + floor((subH - subtitlePlaceholderHeight) * 0.5),
                        width: min(subtitlePlaceholderWidth, textW),
                        height: subtitlePlaceholderHeight)
                }

                let followX = pinsFollowToTrailingEdge
                    ? max(ownerAreaMaxWidth - followPillW, profileW + 12)
                    : (profileW + 12)
                let followTouchH = max(ownerRowH, VideoDetailActionStrip.Metrics.rowHeight)
                wideFollowButton.frame = CGRect(
                    x: followX, y: (ownerRowH - followTouchH) * 0.5, width: followPillW, height: followTouchH)
                wideFollowPillView.frame = CGRect(
                    x: 0, y: (followTouchH - followPillH) * 0.5, width: followPillW, height: followPillH)
            }

            wideFollowPillView.layer.cornerRadius = followPillH * 0.5
            let contentStartX: CGFloat = 14
            wideFollowIconView.frame = CGRect(
                x: contentStartX, y: (followPillH - followIconW) * 0.5, width: followIconW, height: followIconW)
            wideFollowSpinner.center = wideFollowIconView.center
            let titleH = ceil(layout.footnoteSemiboldFont.lineHeight)
            wideFollowTitleLabel.frame = CGRect(
                x: contentStartX + followIconW + 4, y: (followPillH - titleH) * 0.5,
                width: followTitleWidth, height: titleH)
        } else {
            wideOwnerProfileControl.frame = CGRect(
                x: 0, y: (ownerRowH - avatarSide) * 0.5, width: avatarSide, height: avatarSide)
            wideOwnerAvatarView.frame = wideOwnerProfileControl.bounds
        }
    }

    private func layoutWideStrip(layout: VideoDetailNativeActionsLayout) {
        let actionSpacing = VideoDetailActionStripLayoutPolicy.wideCircularActionSpacing(for: layout.contentWidth)
        let buttonSide = VideoDetailActionStrip.Metrics.rowHeight
        let buttonCount = layout.hasDanmakuComposer ? 6 : 5
        let actionsWidth = CGFloat(buttonCount) * buttonSide + CGFloat(buttonCount - 1) * actionSpacing

        let ownerAreaMaxWidth: CGFloat
        if layout.stacksWideOwnerAndActions {
            ownerAreaMaxWidth = layout.contentWidth
            wideOwnerContainerView.frame =
                layout.model.isCoAuthored
                ? .zero
                : CGRect(x: 0, y: 0, width: layout.contentWidth, height: layout.wideOwnerRowHeight)
            wideActionsScrollView.frame = CGRect(
                x: 0, y: layout.wideOwnerRowHeight + layout.wideOwnerActionSpacing, width: layout.contentWidth,
                height: buttonSide)
            wideActionsScrollView.contentSize = CGSize(width: max(actionsWidth, layout.contentWidth), height: buttonSide)
            wideActionsGlassContainerView.frame = CGRect(x: 0, y: 0, width: actionsWidth, height: buttonSide)
        } else {
            ownerAreaMaxWidth = max(layout.contentWidth - actionsWidth - 16, 44)
            wideOwnerContainerView.frame = CGRect(
                x: 0, y: 0, width: ownerAreaMaxWidth, height: layout.wideOwnerRowHeight)
            let actionsX = max(layout.contentWidth - actionsWidth, ownerAreaMaxWidth + 12)
            let actionsY = max((layout.wideOwnerRowHeight - buttonSide) * 0.5, 0)
            wideActionsScrollView.frame = CGRect(x: actionsX, y: actionsY, width: actionsWidth, height: buttonSide)
            wideActionsScrollView.contentSize = CGSize(width: actionsWidth, height: buttonSide)
            wideActionsGlassContainerView.frame = CGRect(x: 0, y: 0, width: actionsWidth, height: buttonSide)
        }

        if layout.model.isCoAuthored {
            let fullStripWidth = max(contentView.bounds.width, layout.contentWidth + layout.inset * 2)
            coAuthorStripView.frame = CGRect(
                x: 0, y: 0, width: fullStripWidth, height: layout.wideOwnerRowHeight)
        } else {
            coAuthorStripView.frame = .zero
            layoutCreatorIdentityContent(
                in: wideOwnerContainerView.bounds,
                layout: layout,
                avatarSide: VideoDetailActionStripLayoutPolicy.wideOwnerAvatarSide,
                stacksFollowForAccessibility: false,
                pinsFollowToTrailingEdge: false)
        }

        // Action buttons inside wideActionsGlassContainerView
        var x: CGFloat = 0
        if layout.hasDanmakuComposer {
            wideDanmakuButton.frame = CGRect(x: x, y: 0, width: buttonSide, height: buttonSide)
            x += buttonSide + actionSpacing
        }
        likeButton.frame = CGRect(x: x, y: 0, width: buttonSide, height: buttonSide)
        x += buttonSide + actionSpacing
        coinButton.frame = CGRect(x: x, y: 0, width: buttonSide, height: buttonSide)
        x += buttonSide + actionSpacing
        favoriteButton.frame = CGRect(x: x, y: 0, width: buttonSide, height: buttonSide)
        x += buttonSide + actionSpacing
        repostButton.frame = CGRect(x: x, y: 0, width: buttonSide, height: buttonSide)
        x += buttonSide + actionSpacing
        moreButton.frame = CGRect(x: x, y: 0, width: buttonSide, height: buttonSide)

        layoutCornerBadge(
            likeBadgeView, text: layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: layout.model.likeCount) : nil,
            anchoredTo: likeButton.frame, interItemSpacing: actionSpacing)
        layoutCornerBadge(
            coinBadgeView, text: layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: layout.model.totalCoinCount) : nil,
            anchoredTo: coinButton.frame, interItemSpacing: actionSpacing)
        layoutCornerBadge(
            favoriteBadgeView, text: layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: layout.model.favoriteCount) : nil,
            anchoredTo: favoriteButton.frame, interItemSpacing: actionSpacing)
        layoutCornerBadge(
            repostBadgeView, text: layout.showsCounts ? VideoDetailActionCountFormatter.badgeText(for: layout.model.shareCount) : nil,
            anchoredTo: repostButton.frame, interItemSpacing: actionSpacing)
    }

    private func layoutCornerBadge(
        _ badgeView: VideoDetailNativeCountCornerBadgeView,
        text: String?,
        anchoredTo buttonFrame: CGRect,
        interItemSpacing: CGFloat
    ) {
        guard let text, !badgeView.isHidden else { return }
        let size = badgeView.measuredSize(for: text)
        let dx = VideoDetailActionCountBadgePolicy.horizontalOffset(
            for: text, availableInterItemSpacing: interItemSpacing)
        let dy = VideoDetailActionCountBadgePolicy.verticalOffset
        badgeView.bounds = CGRect(origin: .zero, size: size)
        badgeView.center = CGPoint(
            x: buttonFrame.maxX - size.width * 0.5 + dx,
            y: buttonFrame.minY + size.height * 0.5 + dy)
    }
}

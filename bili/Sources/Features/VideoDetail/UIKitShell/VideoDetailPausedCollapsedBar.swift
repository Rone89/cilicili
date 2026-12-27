import Combine
import SwiftUI
import UIKit

@MainActor final class VideoDetailPausedCollapsedBarView: UIView, VideoDetailPausedHeaderSyncing, UIGestureRecognizerDelegate {
    private let contentContainer = UIView()
    private let resumeButton = UIButton(type: .system)
    private let expandButton = UIButton(type: .system)
    private let titleButton = UIButton(type: .custom)
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let titleStack = UIStackView()
    private var downwardPanGesture: UIPanGestureRecognizer?

    weak var driver: VideoDetailContentSheetDriver?
    private weak var titleStore: VideoDetailDescriptionRenderStore?
    private weak var playbackClock: PlayerPlaybackClock?
    private var titleCancellable: AnyCancellable?
    private var clockCancellables = Set<AnyCancellable>()

    private var fallbackTitle = ""
    private var pageColorScheme: ColorScheme?
    private var topSafeArea: CGFloat = 0
    private var currentRatio: CGFloat = -1
    private var lastSubtitleText: String?

    var onResumePlayback: (() -> Void)?
    var onExpandPausedPlayer: (() -> Void)?

    var contentAlphaForTesting: CGFloat { alpha }
    var isBarInteractiveForTesting: Bool { isUserInteractionEnabled }
    var titleBackdropForTesting: UIColor? { contentContainer.backgroundColor }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false

        contentContainer.backgroundColor = .clear
        contentContainer.isOpaque = false
        addSubview(contentContainer)

        resumeButton.accessibilityLabel = "继续播放"
        resumeButton.accessibilityIdentifier = "video.detail.collapsedBar.resume"
        resumeButton.addTarget(self, action: #selector(handleResumeTap), for: .touchUpInside)
        contentContainer.addSubview(resumeButton)

        expandButton.accessibilityLabel = "展开视频"
        expandButton.accessibilityIdentifier = "video.detail.collapsedBar.expand"
        expandButton.addTarget(self, action: #selector(handleExpandTap), for: .touchUpInside)
        contentContainer.addSubview(expandButton)

        titleLabel.font = Self.makeDynamicTitleFont()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.numberOfLines = 1
        titleLabel.isUserInteractionEnabled = false

        subtitleLabel.font = Self.makeDynamicSubtitleFont()
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textAlignment = .center
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.numberOfLines = 1
        subtitleLabel.isHidden = true
        subtitleLabel.isUserInteractionEnabled = false

        titleStack.axis = .vertical
        titleStack.alignment = .center
        titleStack.spacing = 1.5
        titleStack.isUserInteractionEnabled = false
        titleStack.addArrangedSubview(titleLabel)
        titleStack.addArrangedSubview(subtitleLabel)

        titleButton.accessibilityIdentifier = "video.detail.collapsedBar.title"
        titleButton.accessibilityHint = "轻点展开视频画面"
        titleButton.addTarget(self, action: #selector(handleExpandTap), for: .touchUpInside)
        titleButton.addSubview(titleStack)
        contentContainer.addSubview(titleButton)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDownwardPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)
        downwardPanGesture = pan

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: VideoDetailPausedCollapsedBarView, _) in
            self.setNeedsLayout()
        }

        updateResolvedColors()
        applyRatioAppearance(0, isAnimatedStep: false)
    }

    private static func makeDynamicTitleFont() -> UIFont {
        let base = UIFont.systemFont(ofSize: 15, weight: .semibold)
        return UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: base)
    }

    private static func makeDynamicSubtitleFont() -> UIFont {
        let base = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        return UIFontMetrics(forTextStyle: .caption2).scaledFont(for: base)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        driver: VideoDetailContentSheetDriver,
        pageColorScheme: ColorScheme,
        topSafeArea: CGFloat,
        titleStore: VideoDetailDescriptionRenderStore?,
        fallbackTitle: String,
        playbackClock: PlayerPlaybackClock?,
        onResumePlayback: @escaping () -> Void,
        onExpandPausedPlayer: @escaping () -> Void
    ) {
        self.onResumePlayback = onResumePlayback
        self.onExpandPausedPlayer = onExpandPausedPlayer
        if self.fallbackTitle != fallbackTitle {
            self.fallbackTitle = fallbackTitle
            syncTitleText()
        }
        if abs(self.topSafeArea - topSafeArea) > 0.25 {
            self.topSafeArea = topSafeArea
            setNeedsLayout()
        }
        if self.pageColorScheme != pageColorScheme {
            self.pageColorScheme = pageColorScheme
            updateResolvedColors()
        }
        if self.titleStore !== titleStore {
            titleCancellable?.cancel()
            titleCancellable = nil
            self.titleStore = titleStore
            syncTitleText()
            if let titleStore {
                titleCancellable = titleStore.objectWillChange
                    .receive(on: RunLoop.main)
                    .sink { [weak self] _ in self?.syncTitleText() }
            }
        }
        if self.playbackClock !== playbackClock {
            clockCancellables.removeAll()
            self.playbackClock = playbackClock
            syncSubtitleText()
            if let playbackClock {
                playbackClock.$currentTime
                    .combineLatest(playbackClock.$duration)
                    .receive(on: RunLoop.main)
                    .sink { [weak self] _, _ in
                        guard let self, self.currentRatio > 0.5 else { return }
                        self.syncSubtitleText()
                    }
                    .store(in: &clockCancellables)
            }
        }
        attach(to: driver)
    }

    func attach(to driver: VideoDetailContentSheetDriver?) {
        guard self.driver !== driver else { return }
        self.driver?.unregisterHeaderObserver(self)
        self.driver?.unregisterTopEdgeContainerView(self)
        self.driver = driver
        driver?.registerHeaderObserver(self)
        driver?.registerTopEdgeContainerView(self)
    }

    func detach() {
        driver?.unregisterHeaderObserver(self)
        driver?.unregisterTopEdgeContainerView(self)
        driver = nil
        titleCancellable?.cancel()
        titleCancellable = nil
        clockCancellables.removeAll()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            driver?.refreshTopEdgeBindings(force: true)
        }
    }

    private func resolvedUserInterfaceStyle() -> UIUserInterfaceStyle {
        pageColorScheme.map { $0 == .dark ? .dark : .light } ?? traitCollection.userInterfaceStyle
    }

    private func resolvedTraits() -> UITraitCollection {
        UITraitCollection(userInterfaceStyle: resolvedUserInterfaceStyle())
    }

    private func updateResolvedColors() {
        let style = resolvedUserInterfaceStyle()
        if overrideUserInterfaceStyle != style {
            overrideUserInterfaceStyle = style
        }
        let traits = UITraitCollection(userInterfaceStyle: style)
        let labelColor = UIColor.label.resolvedColor(with: traits)
        let secondaryColor = UIColor.secondaryLabel.resolvedColor(with: traits)
        let buttonFill = UIColor.secondarySystemFill.resolvedColor(with: traits)

        titleLabel.textColor = labelColor
        subtitleLabel.textColor = secondaryColor

        applyButtonAppearance(resumeButton, symbolName: "play.fill", foreground: labelColor, fill: buttonFill)
        applyButtonAppearance(expandButton, symbolName: "chevron.down", foreground: labelColor, fill: buttonFill)
    }

    private func applyButtonAppearance(_ button: UIButton, symbolName: String, foreground: UIColor, fill: UIColor) {
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        let image = UIImage(systemName: symbolName, withConfiguration: symbolConfig)
        if #available(iOS 26.0, *) {
            var config = UIButton.Configuration.glass()
            config.image = image
            config.baseForegroundColor = foreground
            config.cornerStyle = .capsule
            config.contentInsets = .zero
            button.configuration = config
        } else {
            var config = UIButton.Configuration.filled()
            config.image = image
            config.baseForegroundColor = foreground
            config.baseBackgroundColor = fill
            config.cornerStyle = .capsule
            config.contentInsets = .zero
            button.configuration = config
        }
    }

    private func syncTitleText() {
        let raw = titleStore?.titleText ?? fallbackTitle
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = cleaned.isEmpty ? fallbackTitle : cleaned
        if titleLabel.text != resolved {
            titleLabel.text = resolved
            titleButton.accessibilityLabel = resolved
        }
    }

    private func syncSubtitleText() {
        let subtitle: String? = if let clock = playbackClock {
            VideoDetailCollapsedHeaderFormatter.progressSubtitle(
                currentTime: clock.displayCurrentTime, duration: clock.duration)
        } else {
            nil
        }
        guard subtitle != lastSubtitleText else { return }
        lastSubtitleText = subtitle
        if let subtitle {
            subtitleLabel.text = subtitle
            subtitleLabel.isHidden = false
            titleButton.accessibilityValue = subtitle
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
            titleButton.accessibilityValue = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let barTop = min(max(topSafeArea, 0), bounds.height)
        let barHeight = max(bounds.height - barTop, 0)
        let savedTransform = contentContainer.transform
        contentContainer.transform = .identity
        contentContainer.frame = CGRect(x: 0, y: barTop, width: bounds.width, height: barHeight)

        let sideMargin: CGFloat = 14
        let buttonDiameter: CGFloat = 44
        let buttonY = max((barHeight - buttonDiameter) / 2, 0)
        resumeButton.frame = CGRect(x: sideMargin, y: buttonY, width: buttonDiameter, height: buttonDiameter)
        expandButton.frame = CGRect(
            x: max(bounds.width - sideMargin - buttonDiameter, sideMargin + buttonDiameter + 12),
            y: buttonY, width: buttonDiameter, height: buttonDiameter)

        let titleMinX = resumeButton.frame.maxX + 12
        let titleMaxX = expandButton.frame.minX - 12
        let titleWidth = max(titleMaxX - titleMinX, 40)
        titleButton.frame = CGRect(x: titleMinX, y: 0, width: titleWidth, height: barHeight)
        let titleH = ceil(titleLabel.font.lineHeight)
        let subH = subtitleLabel.isHidden ? 0 : (titleStack.spacing + ceil(subtitleLabel.font.lineHeight))
        let desiredStackH = min(ceil(titleH + subH), barHeight)
        titleStack.frame = CGRect(
            x: 0, y: max((barHeight - desiredStackH) / 2, 0), width: titleWidth, height: desiredStackH)
        contentContainer.transform = savedTransform
    }

    func applyPausedHeaderState(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) {
        applyRatioAppearance(configuration.collapsedHeaderRatio(forOuterOffset: outerOffset), isAnimatedStep: false)
    }

    func animatePausedHeaderStep(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) {
        applyRatioAppearance(configuration.collapsedHeaderRatio(forOuterOffset: outerOffset), isAnimatedStep: true)
    }

    private func applyRatioAppearance(_ ratio: CGFloat, isAnimatedStep: Bool) {
        let clamped = min(max(ratio, 0), 1)
        let raw = min(max((clamped - 0.72) / 0.26, 0), 1)
        let targetAlpha = raw * raw * (3 - 2 * raw)
        let interactive = !isAnimatedStep && clamped >= 0.94
        let shouldHide = !isAnimatedStep && targetAlpha <= 0.002
        let boundaryChanged =
            shouldHide != isHidden || interactive != isUserInteractionEnabled
            || (clamped >= 1 && currentRatio < 1) || (clamped <= 0 && currentRatio > 0)
        guard isAnimatedStep || boundaryChanged || abs(clamped - currentRatio) > 0.002 else { return }
        let becameVisible = currentRatio <= 0.5 && clamped > 0.5
        let hiddenChanged = isHidden != shouldHide
        currentRatio = clamped
        if becameVisible { syncSubtitleText() }
        if hiddenChanged { isHidden = shouldHide }
        if abs(alpha - targetAlpha) > 0.002 || (targetAlpha == 0 && alpha != 0) || (targetAlpha >= 1 && alpha != 1) {
            alpha = targetAlpha
        }
        let targetTy = UIAccessibility.isReduceMotionEnabled ? 0 : (1 - targetAlpha) * -6
        let targetTransform = abs(targetTy) <= 0.05 ? CGAffineTransform.identity : CGAffineTransform(translationX: 0, y: targetTy)
        if abs(contentContainer.transform.ty - targetTy) > 0.05 {
            contentContainer.transform = targetTransform
        }
        if isUserInteractionEnabled != interactive { isUserInteractionEnabled = interactive }
        if accessibilityElementsHidden != !interactive { accessibilityElementsHidden = !interactive }
        if hiddenChanged, !shouldHide {
            driver?.refreshTopEdgeBindings(force: false)
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === downwardPanGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        let velocity = pan.velocity(in: self)
        return velocity.y > 0 && abs(velocity.y) > abs(velocity.x)
    }

    @objc private func handleDownwardPan(_ gesture: UIPanGestureRecognizer) {
        guard let driver else { return }
        let translationY = gesture.translation(in: self).y
        switch gesture.state {
        case .began:
            driver.beginHeaderDrag()
            driver.updateHeaderDrag(translationY: translationY)
        case .changed:
            driver.updateHeaderDrag(translationY: translationY)
        case .ended, .cancelled, .failed:
            let velocityY = gesture.state == .ended ? gesture.velocity(in: self).y : 0
            driver.endHeaderDrag(translationY: translationY, velocityY: velocityY)
        default:
            break
        }
    }

    @objc private func handleResumeTap() {
        Haptics.light()
        onResumePlayback?()
    }

    @objc private func handleExpandTap() {
        Haptics.light()
        onExpandPausedPlayer?()
    }
}

@MainActor struct VideoDetailPausedCollapsedBarRepresentable: UIViewRepresentable {
    let sheetDriver: VideoDetailContentSheetDriver
    let pageColorScheme: ColorScheme
    let topSafeArea: CGFloat
    let titleStore: VideoDetailDescriptionRenderStore?
    let fallbackTitle: String
    let playbackClock: PlayerPlaybackClock?
    let onResumePlayback: () -> Void
    let onExpandPausedPlayer: () -> Void

    func makeUIView(context _: Context) -> VideoDetailPausedCollapsedBarView {
        let view = VideoDetailPausedCollapsedBarView(frame: .zero)
        view.configure(
            driver: sheetDriver, pageColorScheme: pageColorScheme, topSafeArea: topSafeArea,
            titleStore: titleStore, fallbackTitle: fallbackTitle, playbackClock: playbackClock,
            onResumePlayback: onResumePlayback, onExpandPausedPlayer: onExpandPausedPlayer)
        return view
    }

    func updateUIView(_ uiView: VideoDetailPausedCollapsedBarView, context _: Context) {
        uiView.configure(
            driver: sheetDriver, pageColorScheme: pageColorScheme, topSafeArea: topSafeArea,
            titleStore: titleStore, fallbackTitle: fallbackTitle, playbackClock: playbackClock,
            onResumePlayback: onResumePlayback, onExpandPausedPlayer: onExpandPausedPlayer)
    }

    static func dismantleUIView(_ uiView: VideoDetailPausedCollapsedBarView, coordinator _: ()) { uiView.detach() }
}


import AVFoundation
import Combine
import CoreGraphics
import OSLog
import SwiftUI
import UIKit

enum DanmakuTimelineClockMode: Equatable { case avPlayer, standalone }

struct DanmakuOverlayConfiguration {
    let items: [DanmakuItem]
    let itemsRevision: Int
    var currentTime: TimeInterval
    let isPlaying: Bool
    let playbackRate: Double
    let isEnabled, hasPresentedPlayback, isLoadShedding: Bool
    let settings: DanmakuSettings
    let topInset, bottomInset: CGFloat
    var videoAspectRatio: CGFloat? = nil
    var itemsAreSortedUnique = false
    var danmakuMaskInfo: VideoPlayerDanmakuMaskInfo? = nil
    var allowsLocalVisionMaskFallback = false
}

struct DanmakuOverlayView: UIViewRepresentable {
    fileprivate struct ConfigurationSignature: Equatable {
        let itemsRevision: Int
        let clockMode: DanmakuTimelineClockMode
        let videoAspectRatioMilli: Int?
        let isPlaying: Bool
        let playbackRateTenths: Int
        let isEnabled, hasPresentedPlayback, isLoadShedding: Bool
        let settings: DanmakuSettings
        let topInsetTenths, bottomInsetTenths: Int
        let maskURLString: String?
        let allowsLocalVisionMaskFallback: Bool
        init(itemsRevision: Int, clockMode: DanmakuTimelineClockMode, videoAspectRatio: CGFloat?,
            isPlaying: Bool, playbackRate: Double, isEnabled: Bool,
            hasPresentedPlayback: Bool, isLoadShedding: Bool, settings: DanmakuSettings, topInset: CGFloat,
            bottomInset: CGFloat, maskURLString: String?, allowsLocalVisionMaskFallback: Bool) {
            self.itemsRevision = itemsRevision
            self.clockMode = clockMode
            videoAspectRatioMilli = videoAspectRatio.flatMap { $0.isFinite ? Int(($0 * 1_000).rounded()) : nil }
            self.isPlaying = isPlaying
            playbackRateTenths = Int((max(playbackRate, 0.1) * 10).rounded())
            self.isEnabled = isEnabled
            self.hasPresentedPlayback = hasPresentedPlayback
            self.isLoadShedding = isLoadShedding
            self.settings = settings.normalized
            topInsetTenths = Int((max(0, topInset) * 10).rounded())
            bottomInsetTenths = Int((max(0, bottomInset) * 10).rounded())
            self.maskURLString = maskURLString
            self.allowsLocalVisionMaskFallback = allowsLocalVisionMaskFallback
        }
    }
    let clockMode: DanmakuTimelineClockMode
    let syncPlayer: AVPlayer?
    let videoAspectRatio: CGFloat?
    let logicalCanvasSize: CGSize?
    let items: [DanmakuItem]
    let itemsRevision: Int
    let currentTime: TimeInterval
    let isPlaying: Bool
    let playbackRate: Double
    let isEnabled, hasPresentedPlayback, isLoadShedding: Bool
    let settings: DanmakuSettings
    let topInset, bottomInset: CGFloat
    let isLayoutTransitioning: Bool
    let playbackClock: PlayerPlaybackClock?
    let onPlaybackTime: ((TimeInterval, Bool) -> Void)?
    let itemsAreSortedUnique: Bool
    let danmakuMaskInfo: VideoPlayerDanmakuMaskInfo?
    let allowsLocalVisionMaskFallback: Bool
    init(items: [DanmakuItem], itemsRevision: Int, currentTime: TimeInterval = 0, isPlaying: Bool, playbackRate: Double,
        isEnabled: Bool, hasPresentedPlayback: Bool, isLoadShedding: Bool = false, settings: DanmakuSettings,
        topInset: CGFloat, bottomInset: CGFloat, isLayoutTransitioning: Bool = false,
        playbackClock: PlayerPlaybackClock? = nil, onPlaybackTime: ((TimeInterval, Bool) -> Void)? = nil,
        clockMode: DanmakuTimelineClockMode = .avPlayer, syncPlayer: AVPlayer? = nil, logicalCanvasSize: CGSize? = nil,
        videoAspectRatio: CGFloat? = nil, itemsAreSortedUnique: Bool = false,
        danmakuMaskInfo: VideoPlayerDanmakuMaskInfo? = nil, allowsLocalVisionMaskFallback: Bool = false) {
        self.clockMode = clockMode
        self.syncPlayer = syncPlayer
        self.videoAspectRatio = videoAspectRatio
        self.logicalCanvasSize = logicalCanvasSize
        self.items = items
        self.itemsRevision = itemsRevision
        self.currentTime = currentTime
        self.isPlaying = isPlaying
        self.playbackRate = playbackRate
        self.isEnabled = isEnabled
        self.hasPresentedPlayback = hasPresentedPlayback
        self.isLoadShedding = isLoadShedding
        self.settings = settings
        self.topInset = topInset
        self.bottomInset = bottomInset
        self.isLayoutTransitioning = isLayoutTransitioning
        self.playbackClock = playbackClock
        self.onPlaybackTime = onPlaybackTime
        self.itemsAreSortedUnique = itemsAreSortedUnique
        self.danmakuMaskInfo = danmakuMaskInfo
        self.allowsLocalVisionMaskFallback = allowsLocalVisionMaskFallback
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> DanmakuRendererHostView {
        let view = DanmakuRendererHostView(frame: .zero)
        view.setLogicalCanvasSize(logicalCanvasSize)
        view.setClockMode(clockMode)
        view.setPlaybackPlayer(syncPlayer)
        view.setLayoutTransitioning(isLayoutTransitioning)
        let resolvedCurrentTime = playbackClock?.currentTime ?? currentTime
        view.apply(configuration: makeConfiguration(resolvedCurrentTime: resolvedCurrentTime))
        context.coordinator.markApplied(
            configurationSignature(), standaloneTime: playbackClock == nil ? resolvedCurrentTime : nil)
        context.coordinator.bind(
            clock: playbackClock, clockMode: clockMode, uiView: view, isEnabled: isEnabled,
            onPlaybackTime: onPlaybackTime)
        return view
    }
    func updateUIView(_ uiView: DanmakuRendererHostView, context: Context) {
        uiView.setClockMode(clockMode)
        uiView.setPlaybackPlayer(syncPlayer)
        if isLayoutTransitioning { uiView.setLayoutTransitioning(true) }
        uiView.setLogicalCanvasSize(logicalCanvasSize)
        let resolvedCurrentTime = playbackClock?.currentTime ?? currentTime
        let signature = configurationSignature()
        if context.coordinator.shouldApply(signature) {
            uiView.apply(configuration: makeConfiguration(resolvedCurrentTime: resolvedCurrentTime))
            context.coordinator.markApplied(
                signature, standaloneTime: playbackClock == nil ? resolvedCurrentTime : nil)
        } else if playbackClock == nil, context.coordinator.shouldSyncStandaloneTime(resolvedCurrentTime) {
            uiView.synchronizePlaybackTime(resolvedCurrentTime)
            context.coordinator.recordStandaloneTime(resolvedCurrentTime)
        }
        if !isLayoutTransitioning { uiView.setLayoutTransitioning(false) }
        context.coordinator.bind(
            clock: playbackClock, clockMode: clockMode, uiView: uiView, isEnabled: isEnabled,
            onPlaybackTime: onPlaybackTime)
    }
    private func makeConfiguration(resolvedCurrentTime: TimeInterval) -> DanmakuOverlayConfiguration {
        DanmakuOverlayConfiguration(
            items: items, itemsRevision: itemsRevision, currentTime: resolvedCurrentTime, isPlaying: isPlaying,
            playbackRate: playbackRate, isEnabled: isEnabled, hasPresentedPlayback: hasPresentedPlayback,
            isLoadShedding: isLoadShedding, settings: settings, topInset: topInset, bottomInset: bottomInset,
            videoAspectRatio: videoAspectRatio, itemsAreSortedUnique: itemsAreSortedUnique,
            danmakuMaskInfo: danmakuMaskInfo, allowsLocalVisionMaskFallback: allowsLocalVisionMaskFallback)
    }
    private func configurationSignature() -> ConfigurationSignature {
        ConfigurationSignature(itemsRevision: itemsRevision, clockMode: clockMode, videoAspectRatio: videoAspectRatio,
            isPlaying: isPlaying, playbackRate: playbackRate, isEnabled: isEnabled,
            hasPresentedPlayback: hasPresentedPlayback, isLoadShedding: isLoadShedding, settings: settings,
            topInset: topInset, bottomInset: bottomInset, maskURLString: danmakuMaskInfo?.maskURL,
            allowsLocalVisionMaskFallback: allowsLocalVisionMaskFallback)
    }
    static func dismantleUIView(_ uiView: DanmakuRendererHostView, coordinator: Coordinator) {
        coordinator.unbind()
        uiView.stop()
    }
    @MainActor final class Coordinator {
        private weak var boundClock: PlayerPlaybackClock?
        private var clockCancellable: AnyCancellable?
        private var onPlaybackTime: ((TimeInterval, Bool) -> Void)?
        private var lastReportedPlaybackSecond: Int?
        private var isLoadShedding = false
        private var isClockBoundEnabled = false
        private var clockMode: DanmakuTimelineClockMode = .avPlayer
        private var lastSyncedClockTime: TimeInterval?
        private var lastAppliedSignature: ConfigurationSignature?
        private var lastStandaloneSyncTime: TimeInterval?
        fileprivate func shouldApply(_ signature: ConfigurationSignature) -> Bool { lastAppliedSignature != signature }
        fileprivate func markApplied(_ signature: ConfigurationSignature, standaloneTime: TimeInterval?) {
            lastAppliedSignature = signature
            lastStandaloneSyncTime = standaloneTime
        }
        fileprivate func shouldSyncStandaloneTime(_ time: TimeInterval) -> Bool {
            guard let lastStandaloneSyncTime else { return true }
            if lastStandaloneSyncTime > 0 && time == 0 { return true }
            return abs(time - lastStandaloneSyncTime) >= 0.35
        }
        fileprivate func recordStandaloneTime(_ time: TimeInterval) { lastStandaloneSyncTime = time }
        func bind(clock: PlayerPlaybackClock?, clockMode: DanmakuTimelineClockMode, uiView: DanmakuRendererHostView,
            isEnabled: Bool, onPlaybackTime: ((TimeInterval, Bool) -> Void)?) {
            self.onPlaybackTime = onPlaybackTime
            self.isLoadShedding = uiView.isLoadSheddingValue
            self.clockMode = clockMode
            guard isEnabled else {
                clockCancellable?.cancel()
                clockCancellable = nil
                isClockBoundEnabled = false
                lastSyncedClockTime = nil
                return }
            guard boundClock !== clock || clockCancellable == nil || !isClockBoundEnabled else { return }
            clockCancellable?.cancel()
            boundClock = clock
            isClockBoundEnabled = true
            guard let clock else {
                lastSyncedClockTime = nil
                return }
            lastSyncedClockTime = clock.currentTime
            uiView.synchronizePlaybackTime(clock.currentTime, force: true)
            reportPlaybackTime(clock.currentTime, force: true)
            clockCancellable = clock.$currentTime.removeDuplicates { abs($0 - $1) < 0.05 }.sink {
                [weak self, weak uiView] time in
                guard let self else { return }
                if self.clockMode == .standalone {
                    self.lastSyncedClockTime = time
                    uiView?.synchronizePlaybackTime(time)
                } else {
                    let shouldCheckDiscontinuity: Bool
                    if let previous = self.lastSyncedClockTime {
                        shouldCheckDiscontinuity =
                            (time + 0.35 < previous) || (time - previous > 1.25) || (previous > 0 && time == 0)
                    } else {
                        shouldCheckDiscontinuity = true
                    }
                    self.lastSyncedClockTime = time
                    if shouldCheckDiscontinuity { uiView?.synchronizePlaybackTime(time) }
                }
                self.reportPlaybackTime(time)
            }
        }
        func unbind() {
            clockCancellable?.cancel()
            clockCancellable = nil
            boundClock = nil
            isClockBoundEnabled = false
            lastSyncedClockTime = nil
            lastReportedPlaybackSecond = nil
            lastAppliedSignature = nil
            lastStandaloneSyncTime = nil
            onPlaybackTime = nil
        }
        private func reportPlaybackTime(_ playbackTime: TimeInterval, force: Bool = false) {
            guard let onPlaybackTime else { return }
            let sanitizedTime = max(0, playbackTime)
            let secondBucket = Int(sanitizedTime.rounded(.down))
            guard force || lastReportedPlaybackSecond != secondBucket else { return }
            lastReportedPlaybackSecond = secondBucket
            onPlaybackTime(sanitizedTime, isLoadShedding)
        }
    }
}

final class DanmakuRendererHostView: UIView {
    private var renderer: DanmakuSynchronizedLayerView?
    private var clockMode: DanmakuTimelineClockMode = .avPlayer
    private var playbackPlayer: AVPlayer?
    private var logicalCanvasSize: CGSize?
    private var isTransitioning = false
    private(set) var usesSynchronizedLayer = false
    var debugActiveRenderer: UIView? { renderer }
    var isLoadSheddingValue: Bool { renderer?.isLoadSheddingValue ?? false }
    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
    }
    required init?(coder: NSCoder) { nil }
    isolated deinit { renderer?.stop() }
    func setClockMode(_ mode: DanmakuTimelineClockMode) {
        let modeChanged = clockMode != mode
        clockMode = mode
        ensureRendererInstalled()
        if modeChanged { renderer?.setClockMode(mode) }
    }
    private func ensureRendererInstalled() {
        guard renderer == nil else { return }
        let view = DanmakuSynchronizedLayerView(frame: bounds)
        renderer = view
        usesSynchronizedLayer = true
        view.setClockMode(clockMode)
        view.attachPlaybackPlayer(playbackPlayer)
        addSubview(view)
        layoutRenderer()
        view.setLayoutTransitioning(isTransitioning)
        PlayerMetricsLog.logger.info(
            "danmakuSync host installed mode=\(String(describing: self.clockMode), privacy: .public) player=\(self.playbackPlayer != nil, privacy: .public)"
        )
    }
    func setPlaybackPlayer(_ player: AVPlayer?) {
        guard playbackPlayer !== player else { return }
        playbackPlayer = player
        renderer?.attachPlaybackPlayer(player)
    }
    func setLogicalCanvasSize(_ size: CGSize?) {
        let valid = size.flatMap { size -> CGSize? in
            size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0 ? size : nil
        }
        guard logicalCanvasSize != valid else { return }
        logicalCanvasSize = valid
        setNeedsLayout()
        layoutRenderer()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        layoutRenderer()
    }
    private func layoutRenderer() {
        guard let renderer else { return }
        let frame = CGRect(origin: .zero, size: logicalCanvasSize ?? bounds.size)
        guard renderer.transform != .identity || renderer.frame != frame else { return }
        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            renderer.transform = .identity
            renderer.frame = frame
            CATransaction.commit()
        }
    }
    func apply(configuration: DanmakuOverlayConfiguration) {
        ensureRendererInstalled()
        layoutRenderer()
        renderer?.apply(configuration: configuration)
    }
    func synchronizePlaybackTime(_ time: TimeInterval, force: Bool = false) {
        renderer?.synchronizePlaybackTime(time, force: force)
    }
    func setLayoutTransitioning(_ transitioning: Bool) {
        isTransitioning = transitioning
        renderer?.setLayoutTransitioning(transitioning)
    }
    func stop() {
        renderer?.stop()
        renderer?.removeFromSuperview()
        renderer = nil
        usesSynchronizedLayer = false
    }
}

enum DanmakuRenderPolicy {
    static func supports(_ item: DanmakuItem, settings: DanmakuSettings) -> Bool {
        guard item.isSupported, item.text.contains(where: { !$0.isWhitespace && !$0.isNewline }) else { return false }
        if settings.danmakuKit.blocksColorful && item.isColorful { return false }
        if item.isScrolling { return settings.danmakuKit.enablesFloating }
        return item.isTopAnchored ? settings.danmakuKit.enablesTop : settings.danmakuKit.enablesBottom
    }
    nonisolated static func duration(for item: DanmakuItem, viewportWidth: CGFloat) -> TimeInterval {
        item.isScrolling ? (viewportWidth > 640 ? 8.4 : 7.2) : 4.2
    }
    nonisolated static func scrollDuration(viewportWidth: CGFloat, bitmapWidth: CGFloat) -> TimeInterval {
        Double((max(viewportWidth, 1) + max(bitmapWidth, 1)) / 124)
    }
    nonisolated static func font(
        for item: DanmakuItem, viewportWidth: CGFloat, scale: Double, weight: DanmakuFontWeightOption) -> UIFont {
        let isWide = viewportWidth > 640
        let compact: CGFloat = isWide ? 0.86 : 0.70
        let maximum: CGFloat = isWide ? 24 : 18
        let minimum: CGFloat = isWide ? 15 : 13
        let pointSize = min(max(CGFloat(item.fontSize) * compact * CGFloat(scale), minimum * 0.9), maximum * 1.35)
        let uiWeight: UIFont.Weight = switch weight {
            case .light: .light
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            case .bold: .bold
            case .heavy: .heavy
            case .black: .black
            }
        return UIFont.systemFont(ofSize: pointSize, weight: uiWeight)
    }
    static func maximumActiveCount(width: CGFloat, settings: DanmakuSettings, rate: Double, loadShedding: Bool) -> Int {
        let kit = settings.danmakuKit
        let isUnlimited = kit.isUnlimitedVisibleCount
        let baseCap = Double(
            isUnlimited ? DanmakuKitRenderSettings.unlimitedProtectionCeiling : kit.normalizedMaxVisibleCount)
        let widthFactor = width > 640 ? 1.0 : 0.70
        let environment = PlaybackEnvironment.current
        let sheddingFactor = loadShedding ? 0.55 : 1.0
        let rateFactor = isUnlimited ? 1.0 : (rate >= 1.75 ? 0.72 : (rate > 1.15 ? 0.85 : 1.0))
        let thermalFactor: Double
        if environment.isThermallyConstrained || environment.isLowPowerModeEnabled {
            thermalFactor = min(settings.loadFactor, isUnlimited ? 0.70 : 0.55)
        } else if environment.isThermallyElevated {
            thermalFactor = min(settings.loadFactor, isUnlimited ? 0.85 : 0.72)
        } else if environment.shouldPreferConservativePlayback {
            thermalFactor = min(settings.loadFactor, isUnlimited ? 0.90 : 0.80)
        } else { thermalFactor = isUnlimited ? 1.0 : settings.loadFactor }
        return max(loadShedding ? 8 : 12,
            Int((baseCap * widthFactor * thermalFactor * sheddingFactor * rateFactor).rounded()))
    }
}

nonisolated struct DanmakuEmoteBitmap: Sendable {
    let cgImage: CGImage
    let scale: CGFloat
    var uiImage: UIImage { UIImage(cgImage: cgImage, scale: scale, orientation: .up) }
}

nonisolated enum DanmakuEmoteAttributedTextRenderer {
    static func render(
        _ text: String, emotes: [String: BiliInlineEmote], font: UIFont, color: UIColor, shadow: NSShadow,
        cachedImageForURL: (URL) -> UIImage?, placeholderImageForSize: ((CGFloat) -> UIImage)? = nil
    ) -> (attributedText: NSAttributedString, missingImageURLs: [URL]) {
        let baseAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .shadow: shadow]
        guard !text.isEmpty, !emotes.isEmpty else {
            return (NSAttributedString(string: text, attributes: baseAttributes), [])
        }
        let result = NSMutableAttributedString(string: "")
        var missingImageURLs = [URL]()
        var cursor = text.startIndex
        let tokens = emotes.keys.filter { !$0.isEmpty }
        let resolvePlaceholder = placeholderImageForSize ?? { Self.placeholderImage(size: $0) }
        while cursor < text.endIndex, let match = nextEmote(in: text, from: cursor, tokens: tokens, emotes: emotes) {
            if cursor < match.range.lowerBound {
                result.append(NSAttributedString(
                        string: String(text[cursor..<match.range.lowerBound]), attributes: baseAttributes))
            }
            result.append(attachment(
                    for: match.emote, token: String(text[match.range]), font: font, color: color, shadow: shadow,
                    cachedImageForURL: cachedImageForURL, placeholderImageForSize: resolvePlaceholder,
                    missingImageURLs: &missingImageURLs))
            cursor = match.range.upperBound
        }
        if cursor < text.endIndex {
            result.append(NSAttributedString(string: String(text[cursor...]), attributes: baseAttributes))
        }
        if result.length == 0 { result.append(NSAttributedString(string: text, attributes: baseAttributes)) }
        return (result, Array(Set(missingImageURLs)))
    }
    static func placeholderImage(size: CGFloat) -> UIImage {
        let clampedSize = max(size, 4)
        return UIGraphicsImageRenderer(size: CGSize(width: clampedSize, height: clampedSize)).image { _ in
            let oval = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: clampedSize - 2, height: clampedSize - 2))
            UIColor.systemPink.withAlphaComponent(0.12).setFill()
            oval.fill()
            UIColor.systemPink.withAlphaComponent(0.35).setStroke()
            oval.stroke()
        }
    }
    private static func nextEmote(
        in text: String, from start: String.Index, tokens: [String], emotes: [String: BiliInlineEmote]
    ) -> (range: Range<String.Index>, emote: BiliInlineEmote)? {
        let tokenMatch = tokens.compactMap { token -> (Range<String.Index>, BiliInlineEmote)? in
            guard let range = text.range(of: token, options: .literal, range: start..<text.endIndex),
                let emote = emotes[token] else { return nil }
            return (range, emote)
        }.min { lhs, rhs in
            if lhs.0.lowerBound != rhs.0.lowerBound { return lhs.0.lowerBound < rhs.0.lowerBound }
            return text.distance(from: lhs.0.lowerBound, to: lhs.0.upperBound)
                > text.distance(from: rhs.0.lowerBound, to: rhs.0.upperBound)
        }
        var bracketMatch: (Range<String.Index>, BiliInlineEmote)?
        if let open = text[start...].firstIndex(of: "["), let close = text[open...].firstIndex(of: "]") {
            let range = open..<text.index(after: close)
            if let emote = emotes[String(text[range])] { bracketMatch = (range, emote) }
        }
        switch (tokenMatch, bracketMatch) {
        case (let token?, let bracket?): if token.0.lowerBound == bracket.0.lowerBound {
                return text.distance(from: token.0.lowerBound, to: token.0.upperBound)
                    >= text.distance(from: bracket.0.lowerBound, to: bracket.0.upperBound) ? token : bracket
            }
            return token.0.lowerBound < bracket.0.lowerBound ? token : bracket
        case (let token?, nil): return token
        case (nil, let bracket?): return bracket
        case (nil, nil): return nil
        }
    }
    private static func attachment(
        for emote: BiliInlineEmote, token: String, font: UIFont, color: UIColor, shadow: NSShadow,
        cachedImageForURL: (URL) -> UIImage?, placeholderImageForSize: (CGFloat) -> UIImage,
        missingImageURLs: inout [URL]) -> NSAttributedString {
        guard let urlString = emote.displayURL, let url = URL(string: urlString) else {
            return NSAttributedString(
                string: token, attributes: [.font: font, .foregroundColor: color, .shadow: shadow])
        }
        let fontEnvelopeHeight = font.ascender - font.descender
        let emoteSize = min(font.lineHeight, fontEnvelopeHeight)
        let verticalInset = max((fontEnvelopeHeight - emoteSize) / 2, 0)
        let attachment = NSTextAttachment()
        if let image = cachedImageForURL(url) {
            attachment.image = image
        } else {
            attachment.image = placeholderImageForSize(emoteSize)
            missingImageURLs.append(url)
        }
        let aspectRatio = CGFloat(max(emote.width ?? Double(emoteSize), 1) / max(emote.height ?? Double(emoteSize), 1))
        let attachmentWidth = min(max(emoteSize * aspectRatio, emoteSize * 0.75), emoteSize * 4)
        attachment.bounds = CGRect(x: 0, y: font.descender + verticalInset, width: attachmentWidth, height: emoteSize)
        let result = NSMutableAttributedString(attachment: attachment)
        result.addAttributes(
            [.font: font, .foregroundColor: color, .shadow: shadow], range: NSRange(location: 0, length: result.length))
        return result
    }
}

enum DanmakuFrameRatePolicy {
    static func preferredFramesPerSecond(
        displayMaximum: Int, isLoadShedding: Bool, isLowPowerMode: Bool, isThermallyConstrained: Bool) -> Int {
        guard !isLoadShedding, !isLowPowerMode, !isThermallyConstrained else { return 30 }
        return min(max(displayMaximum > 0 ? displayMaximum : 60, 30), 120)
    }
    static func scrollingFrameRateRange(
        displayMaximum: Int, isLoadShedding: Bool, isLowPowerMode: Bool, isThermallyConstrained: Bool,
        isCompactInlineViewport: Bool = false
    ) -> CAFrameRateRange {
        _ = isCompactInlineViewport
        let basePreferred = preferredFramesPerSecond(
            displayMaximum: displayMaximum, isLoadShedding: isLoadShedding,
            isLowPowerMode: isLowPowerMode, isThermallyConstrained: isThermallyConstrained)
        if isLoadShedding || isLowPowerMode || isThermallyConstrained {
            let capped = Float(min(basePreferred, 30))
            return CAFrameRateRange(minimum: capped, maximum: capped, preferred: capped)
        }
        let preferred = Float(basePreferred)
        let minimum: Float = preferred >= 120 ? 120 : min(preferred, 60)
        return CAFrameRateRange(minimum: minimum, maximum: preferred, preferred: preferred)
    }
    static func staticFrameRateRange(
        displayMaximum: Int, isLoadShedding: Bool, isLowPowerMode: Bool, isThermallyConstrained: Bool
    ) -> CAFrameRateRange {
        let basePreferred = preferredFramesPerSecond(
            displayMaximum: displayMaximum, isLoadShedding: isLoadShedding,
            isLowPowerMode: isLowPowerMode, isThermallyConstrained: isThermallyConstrained)
        if isLoadShedding || isLowPowerMode || isThermallyConstrained {
            let capped = Float(min(basePreferred, 30))
            return CAFrameRateRange(minimum: capped, maximum: capped, preferred: capped)
        }
        let preferred = Float(basePreferred)
        return CAFrameRateRange(minimum: min(preferred, 60), maximum: preferred, preferred: preferred)
    }
}

enum DanmakuVideoViewport {
    static func scrollingCanvas(in bounds: CGRect, aspectRatio: CGFloat?) -> CGRect {
        let picture = aspectFit(in: bounds, aspectRatio: aspectRatio)
        return CGRect(x: bounds.minX, y: picture.minY, width: bounds.width, height: picture.height)
    }
    static func aspectFit(in bounds: CGRect, aspectRatio: CGFloat?) -> CGRect {
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0, let aspectRatio,
            aspectRatio.isFinite, aspectRatio > 0.1 else { return bounds }
        if aspectRatio > bounds.width / bounds.height {
            let height = bounds.width / aspectRatio
            return CGRect(x: bounds.minX, y: bounds.minY + (bounds.height - height) / 2, width: bounds.width,
                height: height)
        }
        let width = bounds.height * aspectRatio
        return CGRect(x: bounds.minX + (bounds.width - width) / 2, y: bounds.minY, width: width, height: bounds.height)
    }
    static func insetContentFrame(in bounds: CGRect, aspectRatio: CGFloat?, topInset: CGFloat, bottomInset: CGFloat,
        settings: DanmakuKitRenderSettings) -> CGRect {
        let canvas = scrollingCanvas(in: bounds, aspectRatio: aspectRatio)
        let clampedTop = min(max(topInset + CGFloat(settings.topPadding), 0), canvas.height)
        let clampedBottom = min(
            max(bottomInset + CGFloat(settings.bottomPadding), 0), max(0, canvas.height - clampedTop))
        return CGRect(x: canvas.minX, y: canvas.minY + clampedTop, width: canvas.width,
            height: max(0, canvas.height - clampedTop - clampedBottom))
    }
    static func fullscreenContentInsets(in size: CGSize, videoAspectRatio: CGFloat, isPortraitFullscreen: Bool
    ) -> (top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) {
        guard size.width.isFinite, size.height.isFinite, size.width > 1, size.height > 1, videoAspectRatio.isFinite,
            videoAspectRatio > 0.1 else { return (0, 0, 0, 0) }
        let fitted = aspectFit(in: CGRect(origin: .zero, size: size), aspectRatio: videoAspectRatio)
        var verticalInset = max(0, (size.height - fitted.height) / 2)
        let horizontalInset = max(0, (size.width - fitted.width) / 2)
        if isPortraitFullscreen {
            let nineSixteenHeight = min(size.height, size.width * 16.0 / 9.0)
            verticalInset = max(verticalInset, max(0, (size.height - nineSixteenHeight) / 2))
        }
        return (verticalInset, horizontalInset, verticalInset, horizontalInset)
    }
}

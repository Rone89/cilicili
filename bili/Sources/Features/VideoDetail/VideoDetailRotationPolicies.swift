import AVKit
import Combine
import CoreGraphics
import SwiftUI
import UIKit

nonisolated enum VideoDetailSurfaceChromePolicy {
    static func showsFullscreenStatusControls(usesFullscreenChrome: Bool, isPortraitFullscreen: Bool) -> Bool {
        usesFullscreenChrome && !isPortraitFullscreen
    }
}

/// Resolves whether the video detail route keeps system chrome (`hidesSystemChrome` / native `.bottomBar`) hidden,
/// including when exiting temporary fullscreen-stage overlays back into a two-column split layout (Duo landscape / iPad).
nonisolated enum VideoDetailImmersiveChromePolicy {
    static func shouldUseImmersiveChrome(
        isLandscapeFullscreen: Bool,
        isPortraitFullscreen: Bool,
        isInPlaceFullscreen: Bool,
        isPortraitFeedPresentationActive: Bool,
        ignoresTemporaryStageFullscreen: Bool = false,
        isTwoColumnSplit: Bool,
        usesDuoVerticalRailInTwoColumnSplit: Bool
    ) -> Bool {
        if isLandscapeFullscreen || isPortraitFeedPresentationActive {
            return true
        }
        if !ignoresTemporaryStageFullscreen && (isPortraitFullscreen || isInPlaceFullscreen) {
            return true
        }
        guard isTwoColumnSplit else { return false }
        return !usesDuoVerticalRailInTwoColumnSplit
    }
}

nonisolated struct VideoDetailRotationRequestCoalescer {
    private(set) var isTransitioning = false
    private(set) var pendingTarget: UIInterfaceOrientationMask?
    mutating func beginTransition() { isTransitioning = true }
    mutating func submit(_ target: UIInterfaceOrientationMask) -> UIInterfaceOrientationMask? {
        guard isTransitioning else { return target }
        pendingTarget = target
        return nil
    }
    mutating func completeTransition(currentOrientation: UIInterfaceOrientation) -> UIInterfaceOrientationMask? {
        isTransitioning = false
        defer { pendingTarget = nil }
        guard let pendingTarget, !pendingTarget.contains(Self.mask(for: currentOrientation)) else { return nil }
        return pendingTarget
    }
    mutating func reset() {
        isTransitioning = false
        pendingTarget = nil
    }
    private static func mask(for orientation: UIInterfaceOrientation) -> UIInterfaceOrientationMask {
        switch orientation {
        case .portrait: .portrait
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        default: []
        }
    }
}

nonisolated struct VideoDetailRotationPolicy: Equatable {
    func hidesContentHost(duringTransitionToLandscape _: Bool) -> Bool { false }
    var publishesContentLayoutDuringSystemTransition: Bool { false }
    var hidesPlaybackControlsDuringSystemTransition: Bool { true }
    func usesPrewarmedFastRecovery(hasPrewarmedRotationChrome: Bool) -> Bool { hasPrewarmedRotationChrome }
    func restoresPortraitAfterResolvingPortraitVideo(isCurrentlyLandscape: Bool) -> Bool { isCurrentlyLandscape }
    func preferredLandscapeInterfaceOrientation(
        currentInterfaceOrientation: UIInterfaceOrientation?, deviceOrientation: UIDeviceOrientation
    ) -> UIInterfaceOrientationMask {
        if currentInterfaceOrientation == .landscapeLeft { return .landscapeLeft }
        if currentInterfaceOrientation == .landscapeRight { return .landscapeRight }
        return deviceOrientation == .landscapeRight ? .landscapeLeft : .landscapeRight
    }
}

nonisolated struct VideoDetailRotationRecoveryPolicy: Equatable {
    func watchdogDelay(coordinatorDuration: TimeInterval) -> TimeInterval { max(1.25, coordinatorDuration + 0.75) }
    func resolvesLandscape(interfaceOrientation: UIInterfaceOrientation?, fallbackBounds: CGSize) -> Bool {
        switch interfaceOrientation {
        case .landscapeLeft, .landscapeRight: true
        case .portrait, .portraitUpsideDown: false
        default: fallbackBounds.width > fallbackBounds.height
        }
    }
}

@MainActor enum PlaybackRotationPhase: Equatable {
    case embedded, preparingLandscape, landscape, preparingPortrait, portraitFullscreen, recovering
}

@MainActor final class PlaybackRotationCoordinator: ObservableObject {
    @Published private(set) var phase: PlaybackRotationPhase = .embedded
    @Published private(set) var isSystemRotationTransitioning = false
    @Published private(set) var isLandscape = false
    @Published private(set) var isPortraitFullscreen = false
    @Published private(set) var isInPlaceFullscreen = false
    @Published private(set) var prewarmLandscape: Bool?
    private var requestCoalescer = VideoDetailRotationRequestCoalescer()
    private(set) var isViewActive = false
    var isAnyFullscreen: Bool { isLandscape || isPortraitFullscreen || isInPlaceFullscreen }
    var isTransitioning: Bool { isSystemRotationTransitioning || requestCoalescer.isTransitioning }
    var chromeLandscape: Bool {
        if let prewarmLandscape { return prewarmLandscape }
        if isInPlaceFullscreen { return true }
        switch phase {
        case .preparingLandscape, .landscape: return true
        case .preparingPortrait, .embedded, .portraitFullscreen, .recovering: return isLandscape
        }
    }
    var layoutLandscape: Bool {
        if isInPlaceFullscreen { return true }
        switch phase {
        case .preparingLandscape: return true
        case .preparingPortrait: return false
        case .embedded, .landscape, .portraitFullscreen, .recovering: return isLandscape
        }
    }
    var pendingTarget: UIInterfaceOrientationMask? { requestCoalescer.pendingTarget }
    func activate(isLandscape: Bool, isPortraitFullscreen: Bool = false) {
        isViewActive = true
        self.isLandscape = isLandscape
        self.isPortraitFullscreen = isPortraitFullscreen
        prewarmLandscape = nil
        isSystemRotationTransitioning = false
        requestCoalescer.reset()
        setStablePhase(isLandscape: isLandscape, isPortraitFullscreen: isPortraitFullscreen)
    }
    func beginSystemTransition(toLandscape: Bool) {
        requestCoalescer.beginTransition()
        isSystemRotationTransitioning = true
        phase = toLandscape ? .preparingLandscape : .preparingPortrait
    }
    @discardableResult func finishSystemTransition(toLandscape: Bool, currentOrientation: UIInterfaceOrientation)
        -> UIInterfaceOrientationMask?
    {
        isSystemRotationTransitioning = false
        isLandscape = toLandscape
        prewarmLandscape = nil
        setStablePhase(isLandscape: toLandscape, isPortraitFullscreen: isPortraitFullscreen)
        return requestCoalescer.completeTransition(currentOrientation: currentOrientation)
    }
    func recover(isLandscape: Bool, isPortraitFullscreen: Bool = false) {
        phase = .recovering
        isSystemRotationTransitioning = false
        self.isLandscape = isLandscape
        self.isPortraitFullscreen = isPortraitFullscreen
        prewarmLandscape = nil
        requestCoalescer.reset()
        setStablePhase(isLandscape: isLandscape, isPortraitFullscreen: isPortraitFullscreen)
    }
    func reconcileStableState(isLandscape: Bool, isPortraitFullscreen: Bool = false) {
        isSystemRotationTransitioning = false
        self.isLandscape = isLandscape
        self.isPortraitFullscreen = isPortraitFullscreen
        prewarmLandscape = nil
        setStablePhase(isLandscape: isLandscape, isPortraitFullscreen: isPortraitFullscreen)
    }
    func setPortraitFullscreen(_ active: Bool) {
        guard isPortraitFullscreen != active else { return }
        isLandscape = false
        isInPlaceFullscreen = false
        isPortraitFullscreen = active
        setStablePhase(isLandscape: false, isPortraitFullscreen: active)
    }
    func setInPlaceFullscreen(_ active: Bool) {
        guard isInPlaceFullscreen != active else { return }
        isPortraitFullscreen = false
        isInPlaceFullscreen = active
        if !active { isLandscape = false }
        setStablePhase(isLandscape: isLandscape, isPortraitFullscreen: false)
    }
    private var chromePrewarmID: UUID?
    func beginChromePrewarm(for landscape: Bool, id: UUID) {
        chromePrewarmID = id
        prewarmLandscape = landscape
    }
    func endChromePrewarm(id: UUID) {
        guard chromePrewarmID == id else { return }
        chromePrewarmID = nil
        if prewarmLandscape != nil { prewarmLandscape = nil }
    }
    @discardableResult func requestGeometryUpdate(
        to target: UIInterfaceOrientationMask, in scene: UIWindowScene?, onError: (@MainActor (Error) -> Void)? = nil
    ) -> Bool {
        guard let target = requestCoalescer.submit(target) else { return false }
        AppOrientationLock.requestGeometryUpdate(to: target, in: scene, onError: onError)
        return true
    }
    func updateOrientationLock(isPortraitVideo: Bool, isCurrentlyLandscape: Bool, in scene: UIWindowScene?) {
        if isPortraitVideo {
            AppOrientationLock.update(to: .portrait, in: scene)
            if isCurrentlyLandscape || scene?.effectiveGeometry.interfaceOrientation.isLandscape == true {
                requestGeometryUpdate(to: .portrait, in: scene)
            }
        } else {
            AppOrientationLock.update(to: .allButUpsideDown, in: scene)
        }
    }
    func allowLandscape(in scene: UIWindowScene?) { AppOrientationLock.update(to: .allButUpsideDown, in: scene) }
    func restorePortrait(in scene: UIWindowScene?) {
        isViewActive = false
        requestCoalescer.reset()
        isSystemRotationTransitioning = false
        isLandscape = false
        isPortraitFullscreen = false
        isInPlaceFullscreen = false
        prewarmLandscape = nil
        AppOrientationLock.restorePortrait(in: scene)
    }
    func deactivate(in scene: UIWindowScene?) {
        phase = .recovering
        restorePortrait(in: scene)
        phase = .embedded
    }
    private func setStablePhase(isLandscape: Bool, isPortraitFullscreen: Bool) {
        if isPortraitFullscreen {
            phase = .portraitFullscreen
        } else if isLandscape {
            phase = .landscape
        } else {
            phase = .embedded
        }
    }
}

@MainActor enum VideoDetailRotationWindowMask {
    private static weak var overlayView: UIView?
    private static weak var imageView: UIImageView?
    private static var removalTask: Task<Void, Never>?
    private static var generation = 0
    @discardableResult static func hold(snapshot: PlaybackTransitionSnapshot?, frame: CGRect? = nil) -> Bool {
        removalTask?.cancel()
        generation &+= 1
        guard
            let window = UIApplication.shared.videoDetailKeyWindow
                ?? UIApplication.shared.playbackDetailForegroundKeyWindow
        else { return false }
        let overlay = overlayView ?? makeOverlayView()
        let image = imageView ?? makeImageView()
        if overlay.superview !== window {
            overlay.removeFromSuperview()
            overlay.frame = window.bounds
            overlay.autoresizingMask = []
            window.addSubview(overlay)
        }
        if image.superview == nil { overlay.addSubview(image) }
        overlay.frame = window.bounds
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.backgroundColor = .black
        overlay.isOpaque = true
        image.layer.removeAllAnimations()
        if let frame, frame.isUsable {
            image.frame = frame
            image.autoresizingMask = []
        } else {
            image.frame = overlay.bounds
            image.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        image.image = snapshot?.image
        image.alpha = 1
        image.contentMode = .scaleAspectFit
        overlay.alpha = 1
        overlay.isHidden = false
        overlayView = overlay
        imageView = image
        PlayerMetricsLog.diagnostic(
            "rotationWindowMask hold hasImage=\(snapshot?.image != nil) snapshotVideo=\(snapshot?.isVideoFrame == true) frame=\(image.frame) window=\(window.bounds)"
        )
        return snapshot?.image != nil
    }
    static func release(after delay: UInt64, fadeDuration: UInt64) {
        guard overlayView != nil else { return }
        PlayerMetricsLog.diagnostic(
            "rotationWindowMask release delayMs=\(delay / 1_000_000) fadeMs=\(fadeDuration / 1_000_000)")
        removalTask?.cancel()
        generation &+= 1
        let releaseGeneration = generation
        removalTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, releaseGeneration == generation else { return }
            UIView.animate(
                withDuration: TimeInterval(fadeDuration) / 1_000_000_000, delay: 0,
                options: [.beginFromCurrentState, .curveLinear, .allowUserInteraction]
            ) {
                overlayView?.alpha = 0
            } completion: { _ in
                Task { @MainActor in
                    guard releaseGeneration == generation else { return }
                    remove()
                }
            }
        }
    }
    static func remove() {
        PlayerMetricsLog.diagnostic("rotationWindowMask remove hadOverlay=\(overlayView != nil)")
        removalTask?.cancel()
        removalTask = nil
        generation &+= 1
        overlayView?.removeFromSuperview()
        overlayView = nil
        imageView = nil
    }
    private static func makeOverlayView() -> UIView {
        let overlay = UIView()
        overlay.backgroundColor = .black
        overlay.isOpaque = true
        overlay.isUserInteractionEnabled = false
        overlay.clipsToBounds = true
        overlay.layer.zPosition = CGFloat.greatestFiniteMagnitude
        return overlay
    }
    private static func makeImageView() -> UIImageView {
        let imageView = UIImageView()
        imageView.backgroundColor = .black
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.isOpaque = true
        imageView.autoresizingMask = []
        imageView.layer.magnificationFilter = .linear
        imageView.layer.minificationFilter = .trilinear
        imageView.layer.allowsEdgeAntialiasing = true
        return imageView
    }
}

extension CGRect { fileprivate var isUsable: Bool { width > 1 && height > 1 && !isNull && !isInfinite } }

extension GeometryProxy {
    var fullscreenContainerGeometry: PlaybackDetailFullscreenGeometry {
        playbackDetailFullscreenGeometry(window: UIApplication.shared.playbackDetailForegroundKeyWindow) {
            window, rootView in
            Self.resolvedFullscreenSize(
                windowSize: window.bounds.size, rootSize: rootView.bounds.size,
                orientation: window.windowScene?.effectiveGeometry.interfaceOrientation)
        }
    }
    private static func resolvedFullscreenSize(
        windowSize: CGSize, rootSize: CGSize, orientation: UIInterfaceOrientation?
    ) -> CGSize {
        let candidates = [rootSize, windowSize].filter { $0.width > 1 && $0.height > 1 }
        guard let orientation else { return candidates.first ?? windowSize }
        if orientation.isLandscape {
            if let landscapeSize = candidates.first(where: { $0.width >= $0.height }) { return landscapeSize }
            let fallback = candidates.first ?? windowSize
            return CGSize(width: max(fallback.width, fallback.height), height: min(fallback.width, fallback.height))
        }
        if orientation.isPortrait {
            if let portraitSize = candidates.first(where: { $0.height >= $0.width }) { return portraitSize }
            let fallback = candidates.first ?? windowSize
            return CGSize(width: min(fallback.width, fallback.height), height: max(fallback.width, fallback.height))
        }
        return candidates.first ?? windowSize
    }
}

struct VideoRotationFrameReportFloatingWindow: View {
    @ObservedObject private var store = VideoRotationFrameReportStore.shared
    let metricsID: String
    let contentInsets: EdgeInsets
    @State private var dismissedReportID: UUID?
    @State private var didCopy = false
    var body: some View {
        if let report = store.latestReport, report.metricsID == metricsID, dismissedReportID != report.id {
            VStack {
                HStack {
                    Spacer(minLength: 16)
                    panel(for: report).padding(.top, max(contentInsets.top + 12, 18)).padding(
                        .trailing, max(contentInsets.trailing + 12, 14))
                }
                Spacer()
            }.transition(.opacity.combined(with: .scale(scale: 0.98))).animation(
                .easeInOut(duration: 0.18), value: report.id)
        }
    }
    private func panel(for report: VideoRotationFrameReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("旋转报告", systemImage: "rotate.right").font(.caption.weight(.semibold))
                Spacer(minLength: 8)
                Button {
                    UIPasteboard.general.string = report.copyText
                    didCopy = true
                } label: {
                    Image(systemName: didCopy ? "checkmark" : "doc.on.doc").font(.caption.weight(.semibold)).frame(
                        width: 28, height: 24)
                }.buttonStyle(.plain).accessibilityLabel(didCopy ? "已复制旋转报告" : "复制旋转报告")
                Button {
                    dismissedReportID = report.id
                } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold)).frame(width: 24, height: 24)
                }.buttonStyle(.plain).accessibilityLabel("关闭旋转报告")
            }
            HStack(spacing: 10) {
                metric("P95", value("p95", in: report.message))
                metric("MAX", value("max", in: report.message))
                metric("Hitch", value("hitch", in: report.message))
                metric("Drop", value("drop", in: report.message))
            }.font(.caption2.monospacedDigit())
            Text(didCopy ? "已复制完整日志" : "点复制可发送完整日志").font(.caption2).foregroundStyle(.secondary)
        }.foregroundStyle(.primary).padding(.horizontal, 12).padding(.vertical, 10).frame(
            width: 260, alignment: .leading
        ).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.16), lineWidth: 0.5)
        ).shadow(color: .black.opacity(0.18), radius: 12, x: 0, y: 4).onChange(of: report.id) { _, _ in didCopy = false
        }
    }
    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.72)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func value(_ key: String, in message: String) -> String {
        message.split(separator: " ").first(where: { $0.hasPrefix("\(key)=") }).map {
            String($0.dropFirst(key.count + 1))
        } ?? "-"
    }
}

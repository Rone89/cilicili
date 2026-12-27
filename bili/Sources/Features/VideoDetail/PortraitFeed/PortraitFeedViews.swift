import AVFoundation
import Combine
import SwiftUI
import UIKit

struct PortraitFeedInitialContent: View {
    let video: VideoItem
    var body: some View {
        ZStack {
            Color.black
            NativeLoadingIndicator().tint(.white)
        }.ignoresSafeArea().accessibilityElement(children: .ignore).accessibilityLabel("正在打开视频")
    }
}

/// Shown from Frame 0 of cold launch when the default Home page is 「刷视频」, covering the underlying Home feed
/// placeholder and TabBar until `PortraitFeedRoute` mounts so the ordinary Home skeleton never flashes.
struct PortraitFeedColdLaunchCurtain: View {
    var body: some View {
        ZStack {
            Color.black
            NativeLoadingIndicator().tint(.white)
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在进入视频流")
    }
}

/// Full-bounds black container whose inner cover image and optional live `AVPlayerLayer` preview match the
/// video's true presentation frame & landscape `videoLift`.
@MainActor final class PortraitFeedAlignedCoverView: UIView {
    private let imageView = UIImageView()
    private let previewPlayerLayer = AVPlayerLayer()
    var video: VideoItem? {
        didSet {
            if oldValue?.bvid != video?.bvid || oldValue?.dimension?.aspectRatio != video?.dimension?.aspectRatio {
                setNeedsLayout()
            }
        }
    }
    var image: UIImage? {
        get { imageView.image }
        set {
            guard imageView.image !== newValue else { return }
            imageView.image = newValue
            setNeedsLayout()
        }
    }
    var previewPlayer: AVPlayer? {
        didSet {
            guard previewPlayerLayer.player !== previewPlayer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewPlayerLayer.player = previewPlayer
            previewPlayerLayer.isHidden = (previewPlayer == nil)
            CATransaction.commit()
            setNeedsLayout()
        }
    }
    var isPreviewReadyForDisplay: Bool {
        previewPlayerLayer.player != nil && previewPlayerLayer.isReadyForDisplay
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addSubview(imageView)
        previewPlayerLayer.videoGravity = .resizeAspect
        previewPlayerLayer.isHidden = true
        layer.addSublayer(previewPlayerLayer)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let ratio = PortraitFeedChromePolicy.resolvedCoverAspectRatio(for: video, image: image)
        imageView.frame = PortraitFeedChromePolicy.coverFrame(in: bounds.size, aspectRatio: ratio)
        let lift = PortraitFeedChromePolicy.videoLift(containerSize: bounds.size, aspectRatio: ratio)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewPlayerLayer.frame = bounds.offsetBy(dx: 0, dy: -lift)
        CATransaction.commit()
    }
}

/// Views the player surface host uses for the paging transition: the neighbor's cover (or live standby `AVPlayerLayer`
/// Frame-0 preview) that slides in, and the handoff layer kept over the player until the switched video renders.
@MainActor final class PortraitFeedSurfacePagingViews {
    let neighborImageView = PortraitFeedAlignedCoverView()
    let placeholderImageView = PortraitFeedAlignedCoverView()
    private(set) var direction: PortraitFeedDirection?
    private var neighborBVID: String?
    private var placeholderBVID: String?
    private(set) var standbyBVID: String?
    private var standbyVideo: VideoItem?
    private weak var standbyPlayer: AVPlayer?
    private(set) var isLiveStandbyHandoffActive = false
    var onRestoreNeighborContainer: (() -> Void)?
    var hasStandbyPreview: Bool { standbyBVID != nil && standbyPlayer != nil }
    private var images: [String: UIImage] = [:]
    private var imageOrder: [String] = []
    private var loadTasks: [String: Task<Void, Never>] = [:]
    private var firstFrameCancellable: AnyCancellable?
    private var pendingHideTask: Task<Void, Never>?
    private var placeholderGeneration: UInt64 = 0
    private static let imageCapacity = 6
    init() {
        for view in [neighborImageView, placeholderImageView] {
            view.isHidden = true
        }
    }
    func prepareImages(for videos: [VideoItem]) {
        guard PortraitFeedChromePolicy.showsCoverPlaceholderDuringPaging else { return }
        videos.forEach(requestImage(for:))
    }
    func bindStandbyPreview(for video: VideoItem?, player: AVPlayer?) {
        if let video, let player {
            standbyBVID = video.bvid
            standbyVideo = video
            standbyPlayer = player
            guard !isLiveStandbyHandoffActive else { return }
            if direction == nil || direction == .next {
                neighborImageView.video = video
                neighborImageView.previewPlayer = player
                neighborImageView.isHidden = false
                neighborImageView.setNeedsLayout()
                neighborImageView.layoutIfNeeded()
            }
        } else {
            standbyBVID = nil
            standbyVideo = nil
            standbyPlayer = nil
            guard !isLiveStandbyHandoffActive else { return }
            neighborImageView.previewPlayer = nil
            if direction == nil {
                neighborImageView.isHidden = true
                neighborImageView.video = nil
            }
        }
    }
    func clearStandbyPreview() {
        let wasLiveHandoff = isLiveStandbyHandoffActive
        isLiveStandbyHandoffActive = false
        standbyBVID = nil
        standbyVideo = nil
        standbyPlayer = nil
        neighborImageView.previewPlayer = nil
        placeholderImageView.previewPlayer = nil
        if wasLiveHandoff {
            firstFrameCancellable = nil
            pendingHideTask?.cancel()
            pendingHideTask = nil
            placeholderGeneration &+= 1
            placeholderBVID = nil
            neighborImageView.isHidden = true
            neighborImageView.video = nil
            neighborImageView.image = nil
            onRestoreNeighborContainer?()
        } else if direction == nil {
            neighborImageView.isHidden = true
            neighborImageView.video = nil
        }
    }
    /// Returns true only when `neighborImageView` already displays the decoded standby `AVPlayer` for `video`.
    func canBeginLiveStandbyHandoff(for video: VideoItem) -> Bool {
        video.bvid == standbyBVID && standbyPlayer != nil
            && neighborImageView.previewPlayer === standbyPlayer
            && neighborImageView.isPreviewReadyForDisplay
    }
    /// Transfers commit-time live playback handoff to the *existing* `neighborImageView` `AVPlayerLayer` without
    /// ever reassigning `AVPlayer` to a new layer (which would drop `isReadyForDisplay` to black for 2–3 frames).
    func beginLiveStandbyHandoff(for video: VideoItem) {
        firstFrameCancellable = nil
        pendingHideTask?.cancel()
        pendingHideTask = nil
        placeholderGeneration &+= 1
        placeholderBVID = video.bvid
        isLiveStandbyHandoffActive = true
        standbyBVID = nil
        standbyVideo = nil
        standbyPlayer = nil
        neighborBVID = nil
        direction = nil
        neighborImageView.video = video
        neighborImageView.image = nil
        neighborImageView.alpha = 1
        neighborImageView.isHidden = false
        placeholderImageView.layer.removeAllAnimations()
        placeholderImageView.isHidden = true
        placeholderImageView.previewPlayer = nil
        placeholderImageView.video = nil
        placeholderImageView.image = nil
        placeholderImageView.alpha = 1
    }
    func showNeighbor(_ video: VideoItem?, direction: PortraitFeedDirection?) {
        self.direction = direction
        guard let video, direction != nil else {
            hideNeighbor()
            return
        }
        neighborImageView.isHidden = false
        if direction == .next, video.bvid == standbyBVID, let player = standbyPlayer {
            neighborBVID = video.bvid
            neighborImageView.video = video
            neighborImageView.previewPlayer = player
            neighborImageView.image = nil
            return
        }
        neighborImageView.previewPlayer = nil
        guard neighborBVID != video.bvid else { return }
        neighborBVID = video.bvid
        guard PortraitFeedChromePolicy.showsCoverPlaceholderDuringPaging else {
            neighborImageView.video = nil
            neighborImageView.image = nil
            return
        }
        neighborImageView.video = video
        neighborImageView.image = images[video.bvid]
        requestImage(for: video)
    }
    func hideNeighbor(keepsStandbyPreview: Bool = false) {
        neighborBVID = nil
        direction = nil
        if keepsStandbyPreview, let video = standbyVideo, let player = standbyPlayer {
            neighborImageView.isHidden = false
            neighborImageView.video = video
            neighborImageView.previewPlayer = player
            neighborImageView.image = nil
            return
        }
        neighborImageView.previewPlayer = nil
        neighborImageView.isHidden = true
        neighborImageView.video = nil
        neighborImageView.image = nil
    }
    func showPlaceholder(for video: VideoItem) {
        firstFrameCancellable = nil
        pendingHideTask?.cancel()
        pendingHideTask = nil
        placeholderGeneration &+= 1
        placeholderBVID = video.bvid
        if isLiveStandbyHandoffActive {
            isLiveStandbyHandoffActive = false
            neighborImageView.previewPlayer = nil
            neighborImageView.video = nil
            neighborImageView.image = nil
            neighborImageView.isHidden = true
            onRestoreNeighborContainer?()
        }
        placeholderImageView.layer.removeAllAnimations()
        placeholderImageView.previewPlayer = nil
        if PortraitFeedChromePolicy.showsCoverPlaceholderDuringPaging {
            placeholderImageView.video = video
            placeholderImageView.image = images[video.bvid]
        } else {
            placeholderImageView.video = nil
            placeholderImageView.image = nil
        }
        placeholderImageView.alpha = 1
        placeholderImageView.isHidden = false
        placeholderImageView.setNeedsLayout()
        placeholderImageView.layoutIfNeeded()
        if PortraitFeedChromePolicy.showsCoverPlaceholderDuringPaging {
            requestImage(for: video)
        }
    }
    func hidePlaceholder(animated: Bool) {
        firstFrameCancellable = nil
        pendingHideTask?.cancel()
        pendingHideTask = nil
        placeholderGeneration &+= 1
        placeholderBVID = nil
        let wasLiveHandoff = isLiveStandbyHandoffActive
        isLiveStandbyHandoffActive = false
        if wasLiveHandoff {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            UIView.performWithoutAnimation {
                if let nextVideo = standbyVideo, let nextPlayer = standbyPlayer {
                    neighborImageView.video = nextVideo
                    neighborImageView.previewPlayer = nextPlayer
                    neighborImageView.image = nil
                    neighborImageView.isHidden = false
                } else {
                    neighborImageView.previewPlayer = nil
                    neighborImageView.video = nil
                    neighborImageView.image = nil
                    neighborImageView.isHidden = true
                }
                placeholderImageView.isHidden = true
                placeholderImageView.previewPlayer = nil
                placeholderImageView.video = nil
                placeholderImageView.image = nil
                placeholderImageView.alpha = 1
                onRestoreNeighborContainer?()
            }
            CATransaction.commit()
            return
        }
        guard !placeholderImageView.isHidden else {
            placeholderImageView.previewPlayer = nil
            return
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            placeholderImageView.isHidden = true
            placeholderImageView.previewPlayer = nil
            placeholderImageView.video = nil
            placeholderImageView.image = nil
            placeholderImageView.alpha = 1
            return
        }
        UIView.animate(
            withDuration: 0.12, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
        ) {
            self.placeholderImageView.alpha = 0
        } completion: { [weak self] _ in
            guard let self, self.placeholderBVID == nil else { return }
            self.placeholderImageView.isHidden = true
            self.placeholderImageView.previewPlayer = nil
            self.placeholderImageView.video = nil
            self.placeholderImageView.image = nil
            self.placeholderImageView.alpha = 1
        }
    }
    /// Keeps the cover until the next player presents its first frame; a paused or failed start keeps it.
    func hidePlaceholderOnFirstFrame(
        of players: AnyPublisher<PlayerStateViewModel?, Never>,
        expectedBVID: String? = nil,
        onBeforeReveal: (@MainActor (PlayerStateViewModel) -> Void)? = nil
    ) {
        let readyPlayers = players
            .compactMap { $0 }
            .filter { expectedBVID == nil || $0.metricsID == expectedBVID }
            .map { player in player.$hasPresentedPlayback.filter { $0 }.map { _ in player }.eraseToAnyPublisher() }
            .switchToLatest()
            .eraseToAnyPublisher()
        hidePlaceholderOnFirstFrameSignal(readyPlayers, expectedBVID: expectedBVID, onBeforeReveal: onBeforeReveal)
    }
    func hidePlaceholderOnFirstFrameSignal(
        _ readyPlayers: AnyPublisher<PlayerStateViewModel, Never>,
        expectedBVID: String? = nil,
        onBeforeReveal: (@MainActor (PlayerStateViewModel) -> Void)? = nil
    ) {
        let generation = placeholderGeneration
        firstFrameCancellable = readyPlayers
            .filter { expectedBVID == nil || $0.metricsID == expectedBVID }
            .first()
            .receive(on: RunLoop.main)
            .sink { [weak self] player in
                guard let self, self.placeholderBVID != nil, self.placeholderGeneration == generation else { return }
                onBeforeReveal?(player)
                let settleDelay = self.isLiveStandbyHandoffActive
                    ? PortraitFeedChromePolicy.liveStandbyHandoffSettleDelay
                    : PortraitFeedChromePolicy.blackMaskRevealSettleDelay
                let delayMs = max(0, Int((settleDelay * 1000).rounded()))
                self.pendingHideTask?.cancel()
                self.pendingHideTask = Task { @MainActor [weak self] in
                    if delayMs > 0 { try? await Task.sleep(for: .milliseconds(delayMs)) }
                    guard !Task.isCancelled, let self, self.placeholderBVID != nil,
                        self.placeholderGeneration == generation
                    else { return }
                    self.pendingHideTask = nil
                    self.hidePlaceholder(animated: true)
                }
            }
    }
    func tearDown() {
        loadTasks.values.forEach { $0.cancel() }
        loadTasks.removeAll()
        firstFrameCancellable = nil
        pendingHideTask?.cancel()
        pendingHideTask = nil
        placeholderGeneration &+= 1
        images.removeAll()
        imageOrder.removeAll()
        clearStandbyPreview()
        hideNeighbor()
        onRestoreNeighborContainer = nil
        placeholderImageView.isHidden = true
        placeholderImageView.previewPlayer = nil
        placeholderImageView.video = nil
        placeholderImageView.image = nil
    }
    private func requestImage(for video: VideoItem) {
        guard PortraitFeedChromePolicy.showsCoverPlaceholderDuringPaging else { return }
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

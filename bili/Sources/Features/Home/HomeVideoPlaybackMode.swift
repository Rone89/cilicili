import CoreGraphics
import Foundation
import UIKit

/// How a video tapped in the home "推荐" feed is opened (Issue #78).
nonisolated enum HomeVideoPlaybackMode: String, CaseIterable, Identifiable, Sendable {
    /// Keep the existing video detail flow.
    case classic
    /// Portrait videos open in the portrait player; landscape and square videos keep the detail flow.
    case automatic
    /// Every regular recommended video opens in the portrait player.
    case portrait
    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: "经典"
        case .automatic: "自动"
        case .portrait: "竖屏"
        }
    }
    static let settingsInfo =
        "全局生效，对首页推荐、热门、每日必看、动态、搜索、UP 主空间、观看记录、收藏与相关推荐等所有视频入口有效（iPhone 竖持与 iPhone Duo 内屏生效）。经典：进入视频详情页。自动：竖版视频以竖屏单条播放，横版视频进入详情页。竖屏：均以竖屏单条播放（连续上下滑请从首页顶部菜单进入「视频流」）。"
}

/// Preferred recommendation source for the 「视频流」 swipe feed when signed in.
/// Logged-out and guest-mode sessions always default to the regular recommendation feed.
nonisolated enum PortraitFeedStreamSourcePreference: String, CaseIterable, Identifiable, Sendable {
    case story
    case recommend

    var id: String { rawValue }

    var title: String {
        switch self {
        case .story: "Story 流"
        case .recommend: "普通推荐"
        }
    }

    static func usesStoryStream(
        preference: PortraitFeedStreamSourcePreference,
        isLoggedIn: Bool,
        guestModeEnabled: Bool
    ) -> Bool {
        guard isLoggedIn, !guestModeEnabled else { return false }
        return preference == .story
    }
}

/// Pure decisions for opening a home recommendation in the portrait player.
nonisolated enum HomePortraitPlaybackPolicy {
    /// Same threshold the player uses for `isPortraitVideo`.
    static let portraitAspectRatioThreshold = 0.9
    /// The aspect ratio from metadata, preferring the current part (分 P) over the whole video.
    /// `VideoDimension.aspectRatio` already swaps width and height for rotated sources.
    static func metadataAspectRatio(for video: VideoItem) -> Double? {
        let pages = video.pages ?? []
        let currentPage = video.cid.flatMap { cid in pages.first(where: { $0.cid == cid }) } ?? pages.first
        for candidate in [currentPage?.dimension?.aspectRatio, video.dimension?.aspectRatio] {
            if let candidate, candidate.isFinite, candidate > 0.1 { return candidate }
        }
        return nil
    }
    static func streamAspectRatio(width: Int?, height: Int?) -> Double? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        let ratio = Double(width) / Double(height)
        return ratio.isFinite && ratio > 0.1 ? ratio : nil
    }
    static func streamAspectRatio(of data: PlayURLData?) -> Double? {
        guard let streams = data?.dash?.video else { return nil }
        for stream in streams {
            if let ratio = streamAspectRatio(width: stream.width, height: stream.height) { return ratio }
        }
        return nil
    }
    /// Only regular UGC videos join the portrait feed; bangumi episodes keep their own player.
    static func isEligible(_ video: VideoItem) -> Bool {
        !video.bvid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !video.isPGCEpisode
    }
    static func shouldUsePortraitPlayerRouting(
        mode: HomeVideoPlaybackMode,
        isEligibleVideo: Bool,
        isEligibleEnvironment: Bool,
        hasRetainedMiniPlayer: Bool = false
    ) -> Bool {
        mode != .classic && isEligibleVideo && isEligibleEnvironment && !hasRetainedMiniPlayer
    }
    /// The decision is made once, when the card is tapped. An unknown ratio in automatic mode keeps the
    /// classic flow so the detail page never flashes before a late switch to fullscreen.
    static func opensPortraitFeed(mode: HomeVideoPlaybackMode, aspectRatio: Double?) -> Bool {
        switch mode {
        case .classic: false
        case .portrait: true
        case .automatic: aspectRatio.map { $0 < portraitAspectRatioThreshold } ?? false
        }
    }
    /// Upright phones — plus iPhone Duo unfolded inner displays in either portrait or landscape — support the
    /// portrait player and 「视频流」; iPad and standard-phone / Duo-cover landscape orientations keep the classic flow.
    static func isEligibleEnvironment(
        userInterfaceIdiom: UIUserInterfaceIdiom, windowSize: CGSize, isDeviceLandscape: Bool,
        allowsUnrestrictedRootOrientation: Bool
    ) -> Bool {
        guard userInterfaceIdiom == .phone, windowSize.width > 0, windowSize.height > 0 else { return false }
        if AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(containerSize: windowSize, userInterfaceIdiom: userInterfaceIdiom) {
            return true
        }
        guard !isDeviceLandscape, windowSize.height > windowSize.width else { return false }
        if allowsUnrestrictedRootOrientation {
            return AdaptiveLayoutPolicy.isDuoDisplay(containerSize: windowSize, userInterfaceIdiom: userInterfaceIdiom)
        }
        return true
    }
    @MainActor static func isEligibleEnvironment(window: UIWindow?) -> Bool {
        guard let window else { return false }
        return isEligibleEnvironment(
            userInterfaceIdiom: window.traitCollection.userInterfaceIdiom, windowSize: window.bounds.size,
            isDeviceLandscape: UIDevice.current.orientation.isLandscape,
            allowsUnrestrictedRootOrientation: AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: window))
    }
    /// Dedicated 「视频流」 (`openPortraitSwipeFeed`) supports iPad in all orientations and window sizes
    /// (portrait, landscape, Split View, Stage Manager) in addition to upright iPhones and iPhone Duo inner displays.
    static func isPortraitSwipeFeedEligibleEnvironment(
        userInterfaceIdiom: UIUserInterfaceIdiom, windowSize: CGSize, isDeviceLandscape: Bool,
        allowsUnrestrictedRootOrientation: Bool
    ) -> Bool {
        guard windowSize.width > 0, windowSize.height > 0 else { return false }
        if userInterfaceIdiom == .pad { return true }
        return isEligibleEnvironment(
            userInterfaceIdiom: userInterfaceIdiom, windowSize: windowSize, isDeviceLandscape: isDeviceLandscape,
            allowsUnrestrictedRootOrientation: allowsUnrestrictedRootOrientation)
    }
    @MainActor static func isPortraitSwipeFeedEligibleEnvironment(window: UIWindow?) -> Bool {
        guard let window else { return UIDevice.current.userInterfaceIdiom == .pad }
        return isPortraitSwipeFeedEligibleEnvironment(
            userInterfaceIdiom: window.traitCollection.userInterfaceIdiom, windowSize: window.bounds.size,
            isDeviceLandscape: UIDevice.current.orientation.isLandscape,
            allowsUnrestrictedRootOrientation: AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: window))
    }
    /// Longest wait for the playinfo request that pressing the card started, when automatic mode has no
    /// dimension metadata. Only spent while that request is still in flight.
    static let automaticModeStreamWaitNanoseconds: UInt64 = 350_000_000
    /// Resolves the aspect ratio for automatic mode: metadata first, then a cached detail, then the playinfo
    /// preloaded for visible cards or started by the card press. The cover image is never used.
    /// Preloads are cached under the user's preferred quality, so the lookup must use the same quality.
    static func resolvedAspectRatio(for video: VideoItem, preferredQuality: Int?) async -> Double? {
        if let ratio = metadataAspectRatio(for: video) { return ratio }
        let center = VideoPreloadCenter.shared
        if let cached = await center.cachedDetail(for: video.bvid),
            let ratio = metadataAspectRatio(for: video.mergingFilledValues(from: cached))
        {
            return ratio
        }
        guard let cid = video.cid ?? video.pages?.first?.cid else { return nil }
        // Any cached playable stream reports the frame size, whatever its quality.
        if let ratio = streamAspectRatio(
            of: await center.cachedPlayablePlayURL(
                for: video.bvid, cid: cid, page: nil, preferredQuality: preferredQuality))
        {
            return ratio
        }
        let pending = await center.cachedOrPendingPlayURL(
            for: video.bvid, cid: cid, page: nil, waitsForPending: true, preferredQuality: preferredQuality,
            maximumPendingWait: automaticModeStreamWaitNanoseconds)
        if let ratio = streamAspectRatio(of: pending) { return ratio }
        return streamAspectRatio(
            of: await center.cachedPlayablePlayURL(
                for: video.bvid, cid: cid, page: nil, preferredQuality: preferredQuality))
    }
}

/// Only the latest tap can finish routing. The same card can be tapped again after returning to Home.
@MainActor final class HomePortraitFeedOpenGate {
    private var pending: (bvid: String, token: UUID)?
    func begin(_ bvid: String) -> UUID? {
        guard pending?.bvid != bvid else { return nil }
        let token = UUID()
        pending = (bvid, token)
        return token
    }
    func consume(_ token: UUID) -> Bool {
        guard pending?.token == token else { return false }
        pending = nil
        return true
    }
    func cancel() { pending = nil }
}

/// The portrait player reads the loaded recommendations and never pages the home feed: its own stream continues
/// after them (`PortraitFeedRecommendProvider`).
extension HomeViewModel: PortraitFeedSource {
    var portraitFeedVideos: [VideoItem] { mode == .recommend ? videos : [] }
}

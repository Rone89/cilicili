import Combine
import Foundation
import SwiftUI

enum VideoDetailRelatedStyle {
    static let sectionSpacing: CGFloat = 2
    static let sectionTopPadding: CGFloat = 20
    static let sectionBottomPadding: CGFloat = 7
    static let horizontalPadding: CGFloat = 12
    static let headerTopPadding: CGFloat = 14
    static let headerSpacing: CGFloat = 8
    static let retryVerticalPadding: CGFloat = 16
    static let retrySpacing: CGFloat = 10
    static let rowVerticalPadding: CGFloat = 10
    static let gridColumnSpacing: CGFloat = 16
    static let gridRowSpacing: CGFloat = 4
    static let placeholderCount = 6
    static let coverWidthRatio: CGFloat = 0.40
    static let minimumCoverWidth: CGFloat = 132
    static let minimumGridCoverWidth: CGFloat = 124
    static let maximumCoverWidth: CGFloat = 160
    static let maximumGridCoverWidth: CGFloat = 156
    static let coverAspectRatio: CGFloat = 9 / 16
    static let dividerSpacingAfterCover: CGFloat = 12
    static let coverCornerRadius: CGFloat = 10
    static let rowTitleMinHeight: CGFloat = 36
    static let standardCoverMaximumPixelLength = 480
    static let conservativeCoverMaximumPixelLength = 360
    static let initialSyncPrepareRowLimit = 6
    static let standardPrefetchArtworkLimit = 6
    static let compactPrefetchArtworkLimit = 3
}

struct VideoDetailRelatedListLayout {
    let layoutWidth, horizontalPadding: CGFloat
    let columnCount: Int
    let coverAspectRatio: VideoCoverAspectRatio
    init(
        layoutWidth: CGFloat, horizontalPadding: CGFloat = VideoDetailRelatedStyle.horizontalPadding,
        isAccessibilityDynamicType: Bool = false, coverAspectRatio: VideoCoverAspectRatio = .defaultValue
    ) {
        self.layoutWidth = layoutWidth
        self.horizontalPadding = horizontalPadding
        self.columnCount = AdaptiveLayoutPolicy.videoDetailRelatedColumnCount(
            for: layoutWidth, isAccessibilityDynamicType: isAccessibilityDynamicType)
        self.coverAspectRatio = coverAspectRatio
    }
    var contentWidth: CGFloat { max(layoutWidth - horizontalPadding * 2, 1) }
    var itemWidth: CGFloat {
        guard columnCount > 1 else { return contentWidth }
        let totalSpacing = VideoDetailRelatedStyle.gridColumnSpacing * CGFloat(columnCount - 1)
        return max((contentWidth - totalSpacing) / CGFloat(columnCount), 1)
    }
    var coverWidth: CGFloat {
        if columnCount > 1 {
            return min(
                max(itemWidth * VideoDetailRelatedStyle.coverWidthRatio, VideoDetailRelatedStyle.minimumGridCoverWidth),
                VideoDetailRelatedStyle.maximumGridCoverWidth)
        }
        return min(
            max(contentWidth * VideoDetailRelatedStyle.coverWidthRatio, VideoDetailRelatedStyle.minimumCoverWidth),
            VideoDetailRelatedStyle.maximumCoverWidth)
    }
    var coverSize: CGSize { coverAspectRatio.size(forWidth: coverWidth) }
    var dividerLeadingPadding: CGFloat { coverWidth + VideoDetailRelatedStyle.dividerSpacingAfterCover }
}

nonisolated struct VideoDetailRelatedDisplayItem: Identifiable, Equatable {
    let id: String
    let video: VideoItem
    let display: VideoCardDisplayModel
    init(video: VideoItem) {
        id = video.id
        self.video = video
        display = VideoCardDisplayModel(video: video)
    }
}

nonisolated struct VideoDetailRelatedItemSignature: Equatable {
    let id, title: String
    let coverURL: String?
    let duration, ownerID: Int?
    let ownerName: String?
    let viewCount, pubdate: Int?
    init(_ video: VideoItem) {
        id = video.id
        title = video.title
        coverURL = video.pic
        duration = video.duration
        ownerID = video.owner?.mid
        ownerName = video.owner?.name
        viewCount = video.stat?.view
        pubdate = video.pubdate
    }
}

nonisolated struct VideoDetailRelatedListSignature: Equatable {
    let items: [VideoDetailRelatedItemSignature]
    init(_ videos: [VideoItem]) { items = videos.map(VideoDetailRelatedItemSignature.init) }
}

nonisolated struct VideoDetailRelatedRenderChangeSignature: Equatable {
    let relatedSignature: VideoDetailRelatedListSignature
    let state: LoadingState
    let lastLoadTimedOut: Bool
}

struct VideoDetailRelatedRenderSnapshot: Equatable {
    var related: [VideoItem] = [] {
        didSet {
            relatedItems = related.map(VideoDetailRelatedDisplayItem.init(video:))
            relatedSignature = VideoDetailRelatedListSignature(related)
        }
    }
    var relatedItems: [VideoDetailRelatedDisplayItem] = []
    private var relatedSignature = VideoDetailRelatedListSignature([])
    var state: LoadingState = .idle
    var lastLoadTimedOut = false
    init() {}
    init(related: [VideoItem], state: LoadingState, lastLoadTimedOut: Bool) {
        self.related = related
        relatedItems = related.map(VideoDetailRelatedDisplayItem.init(video:))
        relatedSignature = VideoDetailRelatedListSignature(related)
        self.state = state
        self.lastLoadTimedOut = lastLoadTimedOut
    }
    var changeSignature: VideoDetailRelatedRenderChangeSignature {
        VideoDetailRelatedRenderChangeSignature(
            relatedSignature: relatedSignature, state: state, lastLoadTimedOut: lastLoadTimedOut)
    }
}

@MainActor final class VideoDetailRelatedRenderStore: ObservableObject {
    @Published private(set) var snapshot = VideoDetailRelatedRenderSnapshot()
    private var deferredSnapshot = VideoDetailDeferredValue<VideoDetailRelatedRenderSnapshot>()
    var related: [VideoItem] { snapshot.related }
    var relatedItems: [VideoDetailRelatedDisplayItem] { snapshot.relatedItems }
    var state: LoadingState { snapshot.state }
    var lastLoadTimedOut: Bool { snapshot.lastLoadTimedOut }
    func update(related: [VideoItem], state: LoadingState, lastLoadTimedOut: Bool) {
        setSnapshot(
            VideoDetailRelatedRenderSnapshot(related: related, state: state, lastLoadTimedOut: lastLoadTimedOut))
    }
    func updateRelated(_ related: [VideoItem]) { updateSnapshot { $0.related = related } }
    func updateState(_ state: LoadingState) { updateSnapshot { $0.state = state } }
    func updateTimedOut(_ lastLoadTimedOut: Bool) { updateSnapshot { $0.lastLoadTimedOut = lastLoadTimedOut } }
    private func updateSnapshot(_ transform: (inout VideoDetailRelatedRenderSnapshot) -> Void) {
        var next = deferredSnapshot.pendingOrNil ?? snapshot
        transform(&next)
        setSnapshot(next)
    }
    private func setSnapshot(_ next: VideoDetailRelatedRenderSnapshot) {
        guard
            let next = deferredSnapshot.submit(
                next, current: snapshot, isEquivalent: { $0.changeSignature == $1.changeSignature })
        else { return }
        snapshot = next
    }
    func setUpdatesDeferred(_ deferred: Bool) {
        guard let pending = deferredSnapshot.setDeferred(deferred), pending.changeSignature != snapshot.changeSignature
        else { return }
        snapshot = pending
    }
}

nonisolated enum VideoDetailRelatedEmptyStatePolicy {
    enum PresentationKind: Equatable, Sendable {
        case items
        case loading
        case empty
        case failed(String)
    }
    static func resolvedLoadedState(filteredCount: Int) -> LoadingState {
        _ = filteredCount
        return .loaded
    }
    static func presentationKind(itemCount: Int, state: LoadingState) -> PresentationKind {
        if itemCount > 0 { return .items }
        switch state {
        case .idle, .loading: return .loading
        case .loaded: return .empty
        case .failed(let message): return .failed(message)
        }
    }
}

nonisolated enum VideoDetailRelatedSelectionPolicy {
    static func selectRecommendations(
        from videos: [VideoItem], currentBVID: String, watchedBVIDs: Set<String>,
        filterConfiguration: VideoRecommendationFilterConfiguration, limit: Int
    ) -> [VideoItem] {
        guard limit > 0 else { return [] }
        let normalizedCurrent = currentBVID.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        let deduplicated = videos.filter { video in
            let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bvid.isEmpty, bvid != normalizedCurrent else { return false }
            return seen.insert(bvid).inserted
        }
        let ruleFiltered = VideoRecommendationFilter.filtered(
            deduplicated, configuration: filterConfiguration, context: .related)
        guard !watchedBVIDs.isEmpty else { return Array(ruleFiltered.prefix(limit)) }
        var unwatched: [VideoItem] = []
        var watched: [VideoItem] = []
        unwatched.reserveCapacity(min(ruleFiltered.count, limit))
        for video in ruleFiltered {
            let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
            if watchedBVIDs.contains(bvid) { watched.append(video) } else { unwatched.append(video) }
        }
        if !unwatched.isEmpty { return Array(unwatched.prefix(limit)) }
        return Array(watched.prefix(limit))
    }
}

struct VideoDetailRelatedHeader: View {
    let isLoading: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: VideoDetailRelatedStyle.headerTopPadding) {
            Divider()
            HStack(spacing: VideoDetailRelatedStyle.headerSpacing) {
                Text("相关推荐").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Spacer()
                if isLoading { NativeLoadingIndicator().controlSize(.small).tint(.secondary) }
            }
        }
    }
}

struct VideoDetailRelatedPlaceholderList: View {
    let layout: VideoDetailRelatedListLayout
    var body: some View {
        if layout.columnCount > 1 {
            let columns = Array(
                repeating: GridItem(.flexible(), spacing: VideoDetailRelatedStyle.gridColumnSpacing, alignment: .top),
                count: layout.columnCount)
            LazyVGrid(columns: columns, alignment: .leading, spacing: VideoDetailRelatedStyle.gridRowSpacing) {
                ForEach(0..<VideoDetailRelatedStyle.placeholderCount, id: \.self) { _ in
                    VideoCompactListPlaceholderRow(
                        coverSize: layout.coverSize, fill: Color(.tertiarySystemFill).opacity(0.64),
                        cornerRadius: VideoDetailRelatedStyle.coverCornerRadius,
                        titleMinHeight: VideoDetailRelatedStyle.rowTitleMinHeight, authorStyle: .plain,
                        metadataStyle: .related
                    ).padding(.vertical, VideoDetailRelatedStyle.rowVerticalPadding)
                }
            }
        } else {
            VStack(spacing: 0) {
                ForEach(0..<VideoDetailRelatedStyle.placeholderCount, id: \.self) { _ in
                    VideoCompactListPlaceholderRow(
                        coverSize: layout.coverSize, fill: Color(.tertiarySystemFill).opacity(0.64),
                        cornerRadius: VideoDetailRelatedStyle.coverCornerRadius,
                        titleMinHeight: VideoDetailRelatedStyle.rowTitleMinHeight, authorStyle: .plain,
                        metadataStyle: .related
                    ).padding(.vertical, VideoDetailRelatedStyle.rowVerticalPadding)
                    Divider().padding(.leading, layout.dividerLeadingPadding)
                }
            }
        }
    }
}

private struct MarkRelatedVideoNavigationActionKey: EnvironmentKey {
    static let defaultValue: ((VideoItem) -> Void)? = nil
}

extension EnvironmentValues {
    var markRelatedVideoNavigation: ((VideoItem) -> Void)? {
        get { self[MarkRelatedVideoNavigationActionKey.self] }
        set { self[MarkRelatedVideoNavigationActionKey.self] = newValue }
    }
}

struct VideoDetailRelatedRow: View, Equatable {
    let item: VideoDetailRelatedDisplayItem
    let coverSize: CGSize
    static func == (lhs: VideoDetailRelatedRow, rhs: VideoDetailRelatedRow) -> Bool {
        lhs.item == rhs.item && lhs.coverSize == rhs.coverSize
    }
    var body: some View {
        let maxPixels =
            PlaybackEnvironment.current.shouldPreferConservativePlayback
            ? VideoDetailRelatedStyle.conservativeCoverMaximumPixelLength
            : VideoDetailRelatedStyle.standardCoverMaximumPixelLength
        VideoCompactListRow(
            display: item.display, coverSize: coverSize, coverMaximumPixelLength: maxPixels,
            coverCornerRadius: VideoDetailRelatedStyle.coverCornerRadius,
            titleMinHeight: VideoDetailRelatedStyle.rowTitleMinHeight, authorStyle: .plain, metadataStyle: .related
        ).padding(.vertical, VideoDetailRelatedStyle.rowVerticalPadding)
    }
}

@MainActor struct VideoDetailRelatedPreloadActions {
    @Binding var preloadedVideoIDs: Set<String>
    let api: BiliAPIClient
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    func beginPreloadIfNeeded(_ video: VideoItem) async {
        #if DEBUG
            let codecPolicy = VideoCodecPreference.stored().rawValue
            let traceID: String
            if let cid = video.cid {
                traceID = PlayerMetricsLog.ensureRelatedCandidateTrace(
                    bvid: video.bvid, cid: cid, source: "relatedRow",
                    requestedQuality: runtimeSettings.preferredVideoQuality, requestedCodec: codecPolicy, visible: true)
            } else {
                traceID = String(UUID().uuidString.prefix(8)).lowercased()
            }
        #else
            let traceID = ""
        #endif
        let preferredQuality = runtimeSettings.preferredVideoQuality
        func log(_ state: String, reason: String? = nil) {
            #if DEBUG
                let event =
                    switch state {
                    case "scheduled": "prefetchScheduled"
                    case "started", "startedWebpageOnly": "prefetchStarted"
                    case "completed": "prefetchCompleted"
                    case "failed": "prefetchFailed"
                    case "cancelled": "prefetchCancelled"
                    default: "prefetchNotScheduled"
                    }
                if video.cid != nil {
                    PlayerMetricsLog.updateRelatedCandidateTrace(
                        traceID: traceID, event: event, state: event == "prefetchNotScheduled" ? "notScheduled" : state,
                        fields: [
                            "q": String(preferredQuality ?? 0), "codec": codecPolicy, "preloadSource": "relatedRow",
                            "reason": reason ?? "-",
                        ])
                } else {
                    PlayerMetricsLog.diagnostic(
                        "[StartupTrace] traceID=\(traceID) candidate=\(video.bvid):0 source=relatedRow event=\(event) reason=\(reason ?? "-")"
                    )
                }
            #endif
        }
        guard !video.bvid.isEmpty else {
            log("skipped", reason: "missingBVID")
            return
        }
        guard !preloadedVideoIDs.contains(video.bvid) else {
            log("skipped", reason: "alreadySelected")
            return
        }
        guard preloadedVideoIDs.count < 1 else {
            log("skipped", reason: "oneTargetLimit")
            return
        }
        guard !PlaybackEnvironment.current.shouldPreferConservativePlayback else {
            log("skipped", reason: "conservativeNetwork")
            return
        }
        #if DEBUG
            if video.cid != nil {
                PlayerMetricsLog.markRelatedCandidateSelected(
                    traceID: traceID,
                    fields: [
                        "q": String(preferredQuality ?? 0), "codec": codecPolicy, "selection": "relatedPreloadBudget",
                    ])
            }
        #endif
        log("scheduled", reason: "delayMs=120")
        preloadedVideoIDs.insert(video.bvid)
        do { try await Task.sleep(nanoseconds: 120_000_000) } catch {
            preloadedVideoIDs.remove(video.bvid)
            log("cancelled", reason: "visibilityDelayCancelled")
            return
        }
        guard !Task.isCancelled else {
            preloadedVideoIDs.remove(video.bvid)
            log("cancelled", reason: "taskCancelled")
            return
        }
        if video.cid == nil { log("startedWebpageOnly") }
        #if DEBUG
            let relatedPrefetchID: String? = traceID
        #else
            let relatedPrefetchID: String? = nil
        #endif
        await VideoPreloadCenter.shared.preloadPlayInfo(
            video, api: api, preferredQuality: preferredQuality,
            cdnPreference: runtimeSettings.effectivePlaybackCDNPreference, priority: .utility, warmsMedia: false,
            mediaWarmupMode: .routePlanOnly, mediaWarmupDelay: 0, relatedPrefetchID: relatedPrefetchID,
            preloadSource: "relatedRow")
    }
}

struct VideoDetailRelatedRowContextMenu: ViewModifier {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    let video: VideoItem
    func body(content: Content) -> some View {
        let trimmedBVID = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        let shareURL = trimmedBVID.isEmpty ? nil : URL(string: "https://www.bilibili.com/video/\(trimmedBVID)")
        content.contextMenu {
            Section {
                if let aid = video.aid, aid > 0, dependencies.sessionStore.isLoggedIn {
                    Button {
                        Task { @MainActor in
                            do {
                                let ctx = try await dependencies.api.libraryManagementContext(purpose: .historyRead)
                                try await dependencies.api.setWatchLater(aid: aid, added: true, context: ctx)
                                Haptics.success()
                                AccessibilityNotification.Announcement("已添加到稍后再看").post()
                            } catch {
                                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                AccessibilityNotification.Announcement("添加到稍后再看失败").post()
                            }
                        }
                    } label: {
                        Label("添加到稍后再看", systemImage: "clock.badge.plus")
                    }
                }
                if let owner = video.owner, owner.mid > 0, let openVideoOwnerRoute {
                    Button {
                        openVideoOwnerRoute(owner)
                    } label: {
                        Label("查看 UP 主空间", systemImage: "person.crop.rectangle")
                    }
                }
            }
            if let shareURL {
                Section {
                    Button {
                        UIPasteboard.general.string = shareURL.absoluteString
                        Haptics.success()
                        AccessibilityNotification.Announcement("已复制视频链接").post()
                    } label: {
                        Label("复制视频链接", systemImage: "link")
                    }
                    ShareLink(item: shareURL, subject: Text(video.title)) {
                        Label("分享视频", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }
}

struct VideoDetailRelatedSection: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    @Environment(\.markRelatedVideoNavigation) private var markRelatedVideoNavigation
    @ObservedObject var store: VideoDetailRelatedRenderStore
    let layoutWidth: CGFloat
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    let retryRelated: () async -> Void
    @State private var preloadedRelatedVideos = Set<String>()
    var body: some View {
        let layout = VideoDetailRelatedListLayout(
            layoutWidth: layoutWidth, horizontalPadding: standardHorizontalInset,
            isAccessibilityDynamicType: dynamicTypeSize.isAccessibilitySize,
            coverAspectRatio: videoCoverAspectRatio)
        let items = store.relatedItems
        let showsLoading = items.isEmpty && (store.state == .idle || store.state.isLoading)
        VStack(alignment: .leading, spacing: VideoDetailRelatedStyle.sectionSpacing) {
            VideoDetailRelatedHeader(isLoading: showsLoading).padding(.horizontal, layout.horizontalPadding)
            if !items.isEmpty {
                if layout.columnCount > 1 {
                    let columns = Array(
                        repeating: GridItem(
                            .flexible(), spacing: VideoDetailRelatedStyle.gridColumnSpacing, alignment: .top),
                        count: layout.columnCount)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: VideoDetailRelatedStyle.gridRowSpacing) {
                        ForEach(items) { item in
                            VideoRouteLink(item.video, onOpen: { markRelatedVideoNavigation?(item.video) }) {
                                VideoDetailRelatedRow(item: item, coverSize: layout.coverSize).equatable()
                            }
                            .buttonStyle(.plain)
                            .modifier(VideoDetailRelatedRowContextMenu(video: item.video))
                            .task(id: item.id) {
                                await VideoDetailRelatedPreloadActions(
                                    preloadedVideoIDs: $preloadedRelatedVideos, api: dependencies.api,
                                    runtimeSettings: runtimeSettings
                                ).beginPreloadIfNeeded(item.video)
                            }
                        }
                    }.padding(.horizontal, layout.horizontalPadding).transition(.opacity)
                } else {
                    let lastID = items.last?.id
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { item in
                            VStack(spacing: 0) {
                                VideoRouteLink(item.video, onOpen: { markRelatedVideoNavigation?(item.video) }) {
                                    VideoDetailRelatedRow(item: item, coverSize: layout.coverSize).equatable()
                                }
                                .buttonStyle(.plain)
                                .modifier(VideoDetailRelatedRowContextMenu(video: item.video))
                                .task(id: item.id) {
                                    await VideoDetailRelatedPreloadActions(
                                        preloadedVideoIDs: $preloadedRelatedVideos, api: dependencies.api,
                                        runtimeSettings: runtimeSettings
                                    ).beginPreloadIfNeeded(item.video)
                                }
                                if item.id != lastID { Divider().padding(.leading, layout.dividerLeadingPadding) }
                            }
                        }
                    }.padding(.horizontal, layout.horizontalPadding).transition(.opacity)
                }
            } else if case .failed(let message) = store.state {
                VStack(spacing: VideoDetailRelatedStyle.retrySpacing) {
                    Label("相关推荐加载失败", systemImage: "rectangle.stack.badge.exclamationmark").font(
                        .subheadline.weight(.semibold)
                    ).foregroundStyle(.secondary)
                    Text(store.lastLoadTimedOut ? "相关推荐加载超时，可以稍后重试。" : message).font(.caption).foregroundStyle(
                        .secondary
                    ).lineLimit(2).multilineTextAlignment(.center)
                    Button {
                        Task { await retryRelated() }
                    } label: {
                        Label("重新加载", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(appTintColor)
                    .frame(minHeight: 44)
                }.frame(maxWidth: .infinity).padding(.horizontal, layout.horizontalPadding).padding(
                    .vertical, VideoDetailRelatedStyle.retryVerticalPadding)
            } else if store.state == .loaded {
                VStack(spacing: VideoDetailRelatedStyle.retrySpacing) {
                    Label("暂无相关推荐", systemImage: "rectangle.stack").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("当前暂无可展示的相关视频").font(.caption).foregroundStyle(.secondary)
                    Button {
                        Task { await retryRelated() }
                    } label: {
                        Label("重新加载", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(appTintColor)
                    .frame(minHeight: 44)
                }.frame(maxWidth: .infinity).padding(.horizontal, layout.horizontalPadding).padding(
                    .vertical, VideoDetailRelatedStyle.retryVerticalPadding)
            } else {
                VideoDetailRelatedPlaceholderList(layout: layout).padding(.horizontal, layout.horizontalPadding)
                    .allowsHitTesting(false)
            }
        }.frame(width: layoutWidth, alignment: .leading).padding(.top, VideoDetailRelatedStyle.sectionTopPadding)
            .padding(.bottom, VideoDetailRelatedStyle.sectionBottomPadding)
    }
}

extension VideoDetailViewModel {
    func filteredRelatedRecommendations(from videos: [VideoItem]) -> [VideoItem] {
        let watchedBVIDs: Set<String> =
            detail.isPGCEpisode ? [] : libraryStore.watchedVideoBVIDs().union(autoPlayRelatedVisitedKeys)
        return VideoDetailRelatedSelectionPolicy.selectRecommendations(
            from: videos, currentBVID: detail.bvid, watchedBVIDs: watchedBVIDs,
            filterConfiguration: libraryStore.videoRecommendationFilterConfiguration,
            limit: Self.relatedRecommendationsLimit)
    }
    func applyLoadedRelatedVideos(_ videos: [VideoItem]) {
        let filtered = filteredRelatedRecommendations(from: videos)
        guard !filtered.isEmpty || related.isEmpty else { return }
        related = filtered
        lastRelatedLoadTimedOut = false
        relatedState = VideoDetailRelatedEmptyStatePolicy.resolvedLoadedState(filteredCount: filtered.count)
        if !filtered.isEmpty {
            prefetchRelatedArtwork(filtered)
            scheduleRelatedPlaybackPreloadIfAppropriate(for: filtered)
        }
    }
    @discardableResult func applyRelatedFallbackIfAvailable(reason: String, bvid: String) async -> Bool {
        let fallback = await VideoPreloadCenter.shared.fallbackRelatedVideos(excluding: bvid, limit: nil)
        guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation, detail.bvid == bvid else { return false }
        let filteredFallback = filteredRelatedRecommendations(from: fallback)
        guard !filteredFallback.isEmpty else { return false }
        related = filteredFallback
        lastRelatedLoadTimedOut = reason.localizedCaseInsensitiveContains("超时")
        relatedState = .loaded
        prefetchRelatedArtwork(filteredFallback)
        scheduleRelatedPlaybackPreloadIfAppropriate(for: filteredFallback)
        return true
    }
    static func relatedArtworkPrefetchSpec(
        layoutWidth: CGFloat, displayScale: CGFloat, prefersConservativePlayback: Bool,
        coverAspectRatio: VideoCoverAspectRatio = .defaultValue
    ) -> (coverSize: CGSize, maximumPixelLength: Int, targetPixelSize: Int) {
        let coverSize = VideoDetailRelatedListLayout(
            layoutWidth: layoutWidth, coverAspectRatio: coverAspectRatio
        ).coverSize
        let maximumPixelLength =
            prefersConservativePlayback
            ? VideoDetailRelatedStyle.conservativeCoverMaximumPixelLength
            : VideoDetailRelatedStyle.standardCoverMaximumPixelLength
        let targetPixelSize = String.biliThumbnailMaxPixelSide(
            fitting: coverSize, scale: displayScale, maximumPixelLength: maximumPixelLength)
        return (coverSize, maximumPixelLength, targetPixelSize)
    }
    func prefetchRelatedArtwork(_ videos: [VideoItem]) {
        let bvid = detail.bvid
        let usesCompactArtwork = shouldUseCompactRelatedArtwork
        let prefetchLimit =
            usesCompactArtwork
            ? VideoDetailRelatedStyle.compactPrefetchArtworkLimit
            : VideoDetailRelatedStyle.standardPrefetchArtworkLimit
        let activeScene =
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first {
                $0.activationState == .foregroundActive
            } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let screenWidth = activeScene?.screen.bounds.width ?? 390
        let displayScale = activeScene?.screen.scale ?? 3
        let spec = Self.relatedArtworkPrefetchSpec(
            layoutWidth: screenWidth, displayScale: displayScale,
            prefersConservativePlayback: PlaybackEnvironment.current.shouldPreferConservativePlayback,
            coverAspectRatio: libraryStore.videoCoverAspectRatio)
        let sources = videos.prefix(prefetchLimit).compactMap { video -> RemoteImageSource? in
            let display = VideoCardDisplayModel(video: video)
            guard
                let url = display.coverThumbnailURL(
                    fitting: spec.coverSize, scale: displayScale, maximumPixelLength: spec.maximumPixelLength)
            else { return nil }
            return RemoteImageSource(url: url, fallbackURL: display.sourceCoverURL)
        }
        guard !sources.isEmpty else { return }
        cancelRelatedArtworkPrefetchTask(advancesGeneration: false)
        let prefetchGeneration = advanceRelatedArtworkPrefetchGeneration()
        relatedArtworkPrefetchTask = Task(priority: .background) { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.clearRelatedArtworkPrefetchTaskIfCurrent(generation: prefetchGeneration)
                }
            }
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self, !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == bvid,
                self.relatedArtworkPrefetchGeneration == prefetchGeneration
            else { return }
            await RemoteImageCache.shared.prefetch(
                sources, targetPixelSize: spec.targetPixelSize, maximumConcurrentLoads: usesCompactArtwork ? 2 : 4)
        }
    }
    func refreshRelatedInBackgroundIfNeeded() async {
        guard relatedRefreshTask == nil, !isPlaybackInvalidatedForNavigation,
            !PlaybackEnvironment.current.shouldPreferConservativePlayback
        else { return }
        let bvid = detail.bvid
        let refreshGeneration = advanceRelatedRefreshGeneration()
        relatedRefreshTask = Task(priority: .background) { [weak self] in
            guard let self else { return }
            defer { self.clearRelatedRefreshTaskIfCurrent(generation: refreshGeneration) }
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                self.relatedRefreshGeneration == refreshGeneration
            else { return }
            do {
                let videos = try await VideoPreloadCenter.shared.refreshRelatedVideos(
                    for: bvid, api: self.api, priority: .background, limit: nil)
                guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == bvid,
                    self.relatedRefreshGeneration == refreshGeneration
                else { return }
                if !videos.isEmpty { self.applyLoadedRelatedVideos(videos) }
            } catch {
                guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == bvid,
                    self.relatedRefreshGeneration == refreshGeneration
                else { return }
                if self.related.isEmpty {
                    _ = await self.applyRelatedFallbackIfAvailable(reason: error.localizedDescription, bvid: bvid)
                }
            }
        }
    }
    @discardableResult func applyCachedRelatedVideosIfAvailable(bvid: String) async -> Bool {
        guard let cached = await VideoPreloadCenter.shared.cachedRelatedVideos(for: bvid, limit: nil) else {
            return false
        }
        guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation, detail.bvid == bvid else { return false }
        let filtered = filteredRelatedRecommendations(from: cached)
        guard !filtered.isEmpty else { return false }
        related = filtered
        relatedState = .loaded
        relatedElapsedMilliseconds = 0
        lastRelatedLoadTimedOut = false
        prefetchRelatedArtwork(filtered)
        scheduleRelatedPlaybackPreloadIfAppropriate(for: filtered)
        guard filtered.count < Self.minimumExpandedRelatedCount else {
            await refreshRelatedInBackgroundIfNeeded()
            return true
        }
        relatedState = .loading
        return false
    }
    func handleRelatedLoadTimeout(bvid: String) async {
        guard !Task.isCancelled, detail.bvid == bvid else { return }
        if !related.isEmpty {
            relatedState = .loaded
            relatedElapsedMilliseconds = elapsedMilliseconds(since: relatedLoadStartTime)
            return
        }
        if await applyRelatedFallbackIfAvailable(reason: "相关推荐加载超时", bvid: bvid) {
            guard detail.bvid == bvid else { return }
            relatedElapsedMilliseconds = elapsedMilliseconds(since: relatedLoadStartTime)
            return
        }
        guard detail.bvid == bvid else { return }
        lastRelatedLoadTimedOut = true
        relatedElapsedMilliseconds = elapsedMilliseconds(since: relatedLoadStartTime)
        relatedState = .failed("相关推荐加载超时")
    }
    func handleRelatedLoadFailure(_ error: Error, bvid: String) async {
        guard !Task.isCancelled, detail.bvid == bvid else { return }
        if !related.isEmpty {
            relatedState = .loaded
            relatedElapsedMilliseconds = elapsedMilliseconds(since: relatedLoadStartTime)
            return
        }
        if await applyRelatedFallbackIfAvailable(reason: error.localizedDescription, bvid: bvid) {
            guard detail.bvid == bvid else { return }
            relatedElapsedMilliseconds = elapsedMilliseconds(since: relatedLoadStartTime)
            return
        }
        guard detail.bvid == bvid else { return }
        relatedElapsedMilliseconds = elapsedMilliseconds(since: relatedLoadStartTime)
        relatedState = .failed(error.localizedDescription)
    }
    func fetchRelatedWithTimeout(bvid: String, timeout: UInt64, forceRefresh: Bool = false) async throws -> [VideoItem]
    {
        try await withThrowingTaskGroup(of: [VideoItem].self) { group -> [VideoItem] in
            group.addTask(priority: forceRefresh ? .utility : .background) { [api] in
                if forceRefresh {
                    return try await VideoPreloadCenter.shared.refreshRelatedVideos(
                        for: bvid, api: api, priority: .utility, limit: nil)
                }
                return try await VideoPreloadCenter.shared.relatedVideos(
                    for: bvid, api: api, priority: .background, limit: nil)
            }
            group.addTask(priority: .background) { () -> [VideoItem] in
                try await Task.sleep(nanoseconds: timeout)
                throw VideoDetailLoadTimeoutError.related
            }
            guard let result = try await group.next() else { return [] }
            group.cancelAll()
            return result
        }
    }
    var adaptiveRelatedLoadTimeoutNanoseconds: UInt64 {
        let environment = PlaybackEnvironment.current
        if environment.isLowPowerModeEnabled || environment.isThermallyConstrained { return 2_200_000_000 }
        switch environment.networkClass {
        case .wifi, .unknown: return min(relatedLoadTimeoutNanoseconds, 3_200_000_000)
        case .cellular, .constrained: return 2_400_000_000
        }
    }
    nonisolated static func postFirstFrameRelatedDelayNanoseconds(shouldPreferConservativePlayback: Bool) -> UInt64 {
        shouldPreferConservativePlayback ? 450_000_000 : 180_000_000
    }
    func scheduleRelatedLoadIfNeeded() { scheduleRelatedLoadAfterPlaybackStartIfNeeded() }
    func scheduleRelatedLoadAfterPlaybackStartIfNeeded() {
        scheduleDanmakuLoadIfNeeded()
        guard !detail.usesPGCPlaceholderPresentation else { return }
        guard related.isEmpty, !relatedState.isLoading, relatedLoadingTask == nil else { return }
        let loadGeneration = advanceRelatedLoadingGeneration()
        let taskPriority: TaskPriority =
            PlaybackEnvironment.current.shouldPreferConservativePlayback ? .utility : .userInitiated
        relatedLoadingTask = Task(priority: taskPriority) { [weak self] in
            guard let self else { return }
            defer { self.clearRelatedLoadingTaskIfCurrent(generation: loadGeneration) }
            if self.libraryStore.videoDetailAutoplayEnabled {
                guard let release = await self.waitForPlaybackStartupRelease(acceptsFailure: true), !Task.isCancelled,
                    !self.isPlaybackInvalidatedForNavigation, self.relatedLoadingGeneration == loadGeneration
                else { return }
                if case .firstFrame = release {
                    let delayNanoseconds = Self.postFirstFrameRelatedDelayNanoseconds(
                        shouldPreferConservativePlayback: PlaybackEnvironment.current.shouldPreferConservativePlayback)
                    if delayNanoseconds > 0 {
                        try? await Task.sleep(nanoseconds: delayNanoseconds)
                        guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                            self.relatedLoadingGeneration == loadGeneration
                        else { return }
                    }
                }
            }
            guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                self.relatedLoadingGeneration == loadGeneration
            else { return }
            await self.loadRelated()
            guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                self.relatedLoadingGeneration == loadGeneration
            else { return }
            if self.danmakuItems.isEmpty, self.danmakuStartupLoadTask == nil, self.danmakuSegmentTasks.isEmpty {
                self.scheduleDanmakuLoadIfNeeded()
            }
        }
    }
    func retryRelated() async {
        cancelRelatedLoadingTask()
        cancelRelatedRefreshTask()
        related = []
        relatedState = .idle
        lastRelatedLoadTimedOut = false
        await loadRelated(forceRefresh: true)
    }
    func loadRelated(forceRefresh: Bool = false) async {
        guard !relatedState.isLoading else { return }
        if detail.usesPGCPlaceholderPresentation {
            related = []
            relatedState = .idle
            lastRelatedLoadTimedOut = false
            return
        }
        guard related.isEmpty || forceRefresh else {
            await refreshRelatedInBackgroundIfNeeded()
            return
        }
        let bvid = detail.bvid
        let timeout = adaptiveRelatedLoadTimeoutNanoseconds
        if !forceRefresh, await applyCachedRelatedVideosIfAvailable(bvid: bvid) { return }
        prepareRelatedNetworkLoad()
        defer { if related.isEmpty, relatedState.isLoading { relatedState = .idle } }
        do {
            let videos = try await fetchRelatedWithTimeout(bvid: bvid, timeout: timeout, forceRefresh: true)
            guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation, detail.bvid == bvid else { return }
            applyRelatedNetworkLoadResult(videos)
        } catch VideoDetailLoadTimeoutError.related { await handleRelatedLoadTimeout(bvid: bvid) } catch {
            await handleRelatedLoadFailure(error, bvid: bvid)
        }
    }
    func prepareRelatedNetworkLoad() {
        relatedState = .loading
        lastRelatedLoadTimedOut = false
        relatedLoadStartTime = CACurrentMediaTime()
        relatedElapsedMilliseconds = nil
    }
    func applyRelatedNetworkLoadResult(_ videos: [VideoItem]) {
        applyLoadedRelatedVideos(videos)
        if !related.isEmpty, relatedState.isLoading { relatedState = .loaded }
        relatedElapsedMilliseconds = elapsedMilliseconds(since: relatedLoadStartTime)
    }
    nonisolated enum VideoNextPlaybackPreloadPolicy {
        static func shouldPreloadAfterFirstFrame(
            isInvalidated: Bool, usesStartupCaches: Bool, environment: PlaybackEnvironment = .current
        ) -> Bool {
            !isInvalidated && usesStartupCaches && !environment.shouldPreferConservativePlayback
        }
        static func shouldPreloadMetadataAfterFirstFrame(
            isInvalidated: Bool, usesStartupCaches: Bool, environment: PlaybackEnvironment = .current
        ) -> Bool {
            !isInvalidated && usesStartupCaches
                && (!environment.shouldPreferConservativePlayback
                    || LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment))
        }
        static func shouldWarmRelatedRoutePlan(
            at index: Int, environment: PlaybackEnvironment = .current
        ) -> Bool {
            guard index >= 0 && index < 2 else { return false }
            return !environment.shouldPreferConservativePlayback
                || LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment)
        }
        static func relatedPreloadCandidates(from videos: [VideoItem], currentBVID: String, limit: Int = 2) -> [VideoItem]
        {
            var seen = Set<String>()
            let filtered = videos.filter { video in
                !video.bvid.isEmpty && !video.bvid.hasPrefix("av") && video.bvid != currentBVID
                    && seen.insert(video.bvid).inserted
            }
            let withCID = filtered.filter { $0.cid != nil }
            let withoutCID = filtered.filter { $0.cid == nil }
            return Array((withCID + withoutCID).prefix(limit))
        }
    }
    func scheduleRelatedPlaybackPreloadIfAppropriate(for videos: [VideoItem]) {
        cancelRelatedPreloadTask()
        guard VideoNextPlaybackPreloadPolicy.shouldPreloadMetadataAfterFirstFrame(
            isInvalidated: isPlaybackInvalidatedForNavigation, usesStartupCaches: playbackOptions.usesStartupCaches)
        else { return }
        let candidates = VideoNextPlaybackPreloadPolicy.relatedPreloadCandidates(
            from: videos, currentBVID: detail.bvid, limit: 3)
        guard !candidates.isEmpty else { return }
        let generation = relatedPreloadGeneration
        let currentBVID = detail.bvid
        let preferredQuality = adaptiveStartupPreferredQuality
        let targetQuality = targetPlaybackPreferredQuality
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        let api = self.api
        relatedPreloadTask = Task(priority: .utility) { [weak self] in
            guard let self, await self.waitForHealthyBufferAfterFirstFrame() else { return }
            await VideoPreloadCenter.shared.releasePlaybackPriority(for: currentBVID)
            for (index, candidate) in candidates.enumerated() {
                if index > 0 { try? await Task.sleep(nanoseconds: 180_000_000) }
                let env = PlaybackEnvironment.current
                guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.detail.bvid == currentBVID,
                    self.relatedPreloadGeneration == generation,
                    VideoNextPlaybackPreloadPolicy.shouldPreloadMetadataAfterFirstFrame(
                        isInvalidated: self.isPlaybackInvalidatedForNavigation,
                        usesStartupCaches: self.playbackOptions.usesStartupCaches, environment: env)
                else { return }
                let warmsRoutePlan = VideoNextPlaybackPreloadPolicy.shouldWarmRelatedRoutePlan(
                    at: index, environment: env)
                await VideoPreloadCenter.shared.preloadPlayInfo(
                    candidate, api: api, preferredQuality: preferredQuality, targetPreferredQuality: targetQuality,
                    cdnPreference: cdnPreference, priority: .utility, warmsMedia: warmsRoutePlan,
                    mediaWarmupMode: .routePlanOnly, mediaWarmupDelay: warmsRoutePlan ? 0.12 : 0,
                    preloadSource: "relatedStartup")
            }
        }
    }
    func cancelRelatedLoadingTask(advancesGeneration: Bool = true) {
        relatedLoadingTask?.cancel()
        relatedLoadingTask = nil
        if advancesGeneration { advanceRelatedLoadingGeneration() }
    }
    func cancelRelatedRefreshTask(advancesGeneration: Bool = true) {
        relatedRefreshTask?.cancel()
        relatedRefreshTask = nil
        if advancesGeneration { advanceRelatedRefreshGeneration() }
    }
    func cancelRelatedPreloadTask(advancesGeneration: Bool = true) {
        relatedPreloadTask?.cancel()
        relatedPreloadTask = nil
        if advancesGeneration { advanceRelatedPreloadGeneration() }
    }
    func cancelRelatedArtworkPrefetchTask(advancesGeneration: Bool = true) {
        relatedArtworkPrefetchTask?.cancel()
        relatedArtworkPrefetchTask = nil
        if advancesGeneration { advanceRelatedArtworkPrefetchGeneration() }
    }
    @discardableResult func advanceRelatedLoadingGeneration() -> Int {
        relatedLoadingGeneration += 1
        return relatedLoadingGeneration
    }
    @discardableResult func advanceRelatedRefreshGeneration() -> Int {
        relatedRefreshGeneration += 1
        return relatedRefreshGeneration
    }
    @discardableResult func advanceRelatedPreloadGeneration() -> Int {
        relatedPreloadGeneration += 1
        return relatedPreloadGeneration
    }
    @discardableResult func advanceRelatedArtworkPrefetchGeneration() -> Int {
        relatedArtworkPrefetchGeneration += 1
        return relatedArtworkPrefetchGeneration
    }
    func clearRelatedLoadingTaskIfCurrent(generation: Int) {
        guard relatedLoadingGeneration == generation else { return }
        relatedLoadingTask = nil
    }
    func clearRelatedRefreshTaskIfCurrent(generation: Int) {
        guard relatedRefreshGeneration == generation else { return }
        relatedRefreshTask = nil
    }
    func clearRelatedArtworkPrefetchTaskIfCurrent(generation: Int) {
        guard relatedArtworkPrefetchGeneration == generation else { return }
        relatedArtworkPrefetchTask = nil
    }
}

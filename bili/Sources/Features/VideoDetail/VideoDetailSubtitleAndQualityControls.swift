import Combine
import Foundation
import MediaAccessibility
import SwiftUI
import UIKit
import os

enum VideoSubtitlePreference: String, CaseIterable, Identifiable, Sendable {
    case off, preferNonAI, withoutAI, autoWhenMuted
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: "关闭"
        case .preferNonAI: "优先非AI字幕"
        case .withoutAI: "跳过AI字幕"
        case .autoWhenMuted: "静音时自动"
        }
    }
    var subtitle: String {
        switch self {
        case .off: "默认不显示字幕，可在播放器字幕按钮中手动开启"
        case .preferNonAI: "优先选择非自动生成（AI）字幕"
        case .withoutAI: "跳过自动生成（AI）字幕；首选轨是 AI 时不显示字幕"
        case .autoWhenMuted: "静音时等同「优先非AI」，非静音时等同「跳过AI」"
        }
    }
    var systemImage: String {
        switch self {
        case .off, .withoutAI: "captions.bubble"
        case .preferNonAI: "captions.bubble.fill"
        case .autoWhenMuted: "speaker.slash.fill"
        }
    }
    func preferredTrack(in tracks: [VideoSubtitleTrack], isMuted: Bool) -> VideoSubtitleTrack? {
        guard let first = tracks.first else { return nil }
        return switch self {
        case .off: nil
        case .preferNonAI: first
        case .withoutAI: first.isAI ? nil : first
        case .autoWhenMuted: (!first.isAI || isMuted) ? first : nil
        }
    }
    static func sortedTracks(_ tracks: [VideoSubtitleTrack]) -> [VideoSubtitleTrack] {
        tracks.enumerated().sorted { lhs, rhs in
            let leftIsChinese = lhs.element.lan.contains("zh")
            let rightIsChinese = rhs.element.lan.contains("zh")
            if leftIsChinese != rightIsChinese { return leftIsChinese }
            if lhs.element.isAI != rhs.element.isAI { return !lhs.element.isAI }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}

@MainActor final class VideoDetailSubtitleStore: ObservableObject {
    @MainActor final class CueState: ObservableObject { @Published fileprivate(set) var currentCue: VideoSubtitleCue? }
    @Published private(set) var tracks: [VideoSubtitleTrack] = []
    @Published private(set) var selectableTracksCID: Int?
    @Published private(set) var selectedLan: String?
    @Published private(set) var isLoadingTracks = false
    private(set) var loadingTracksCID: Int?
    @Published private(set) var loadErrorMessage: String?
    let cueState = CueState()
    var currentCue: VideoSubtitleCue? { cueState.currentCue }
    private var cuesByLan: [String: [VideoSubtitleCue]] = [:]
    private var activeCues: [VideoSubtitleCue] = []
    private var lastCueIndex = 0
    var hasTracks: Bool { !tracks.isEmpty }
    func setTracks(_ tracks: [VideoSubtitleTrack], forCID cid: Int? = nil) {
        let sortedTracks = VideoSubtitlePreference.sortedTracks(tracks)
        if self.tracks != sortedTracks { self.tracks = sortedTracks }
        let nextSelectableCID = sortedTracks.isEmpty ? nil : cid
        if selectableTracksCID != nextSelectableCID { selectableTracksCID = nextSelectableCID }
        if sortedTracks.isEmpty { setSelectedLan(nil) }
    }
    func setIsLoadingTracks(_ loading: Bool, forCID cid: Int? = nil) {
        loadingTracksCID = loading ? cid : nil
        if isLoadingTracks != loading { isLoadingTracks = loading }
    }
    func setLoadErrorMessage(_ message: String?) { if loadErrorMessage != message { loadErrorMessage = message } }
    func cues(for lan: String) -> [VideoSubtitleCue]? { cuesByLan[lan] }
    var primaryLoadedCuesForSponsorBlock: [VideoSubtitleCue]? {
        if !activeCues.isEmpty { return activeCues }
        return cuesByLan.values.first { !$0.isEmpty }
    }
    func storeCues(_ cues: [VideoSubtitleCue], for lan: String) {
        let normalizedCues = cues.map { cue in
            guard cue.content.contains("\n") else { return cue }
            return VideoSubtitleCue(
                from: cue.from, to: cue.to, content: cue.content.replacingOccurrences(of: "\n", with: " "))
        }
        cuesByLan[lan] = normalizedCues
        if selectedLan == lan {
            activeCues = normalizedCues
            lastCueIndex = 0
            if cueState.currentCue != nil { cueState.currentCue = nil }
        }
    }
    func setSelectedLan(_ lan: String?) {
        if selectedLan != lan { selectedLan = lan }
        activeCues = lan.flatMap { cuesByLan[$0] } ?? []
        lastCueIndex = 0
        if cueState.currentCue != nil { cueState.currentCue = nil }
    }
    func updateCurrentCue(at time: TimeInterval) {
        let cues = activeCues
        guard !cues.isEmpty else {
            if cueState.currentCue != nil { cueState.currentCue = nil }
            return
        }
        let count = cues.count
        let idx = lastCueIndex < count ? lastCueIndex : 0
        let current = cues[idx]
        let match: VideoSubtitleCue?
        if time >= current.from && time < current.to {
            match = current
        } else if time >= current.to {
            let nextIndex = idx + 1
            if nextIndex < count {
                let next = cues[nextIndex]
                if time < next.from {
                    match = nil
                } else if time < next.to {
                    lastCueIndex = nextIndex
                    match = next
                } else {
                    match = binarySearchCue(at: time, in: cues, low: nextIndex + 1, high: count - 1)
                }
            } else {
                match = nil
            }
        } else if idx == 0 {
            match = nil
        } else {
            match = binarySearchCue(at: time, in: cues, low: 0, high: idx - 1)
        }
        if match != cueState.currentCue { cueState.currentCue = match }
    }
    private func binarySearchCue(
        at time: TimeInterval, in cues: [VideoSubtitleCue], low startLow: Int, high startHigh: Int
    ) -> VideoSubtitleCue? {
        var low = startLow
        var high = startHigh
        while low <= high {
            let mid = (low + high) >> 1
            let cue = cues[mid]
            if time < cue.from {
                high = mid - 1
            } else if time >= cue.to {
                low = mid + 1
            } else {
                lastCueIndex = mid
                return cue
            }
        }
        if high >= 0 && high < cues.count { lastCueIndex = high }
        return nil
    }
}

private let subtitleLogger = Logger(subsystem: "cc.bili", category: "Subtitle")

extension VideoDetailViewModel {
    func loadSubtitleTracksForCurrentVideo() async {
        #if DEBUG
            if await loadSubtitleFixtureIfRequested() { return }
        #endif
        guard await waitForPlaybackStartupRelease(acceptsFailure: true) != nil, !Task.isCancelled else { return }
        guard let cid = selectedCID, (detail.aid != nil || !detail.bvid.isEmpty) else {
            subtitleLogger.info(
                "subtitle load skipped: aid=\(self.detail.aid.map(String.init) ?? "nil") cid=\(self.selectedCID.map(String.init) ?? "nil")"
            )
            return
        }
        await loadSubtitleTracks(aid: detail.aid, cid: cid, bvid: detail.bvid)
    }
    func loadSubtitleTracks(aid: Int?, cid: Int, bvid: String?) async {
        let store = subtitleRenderStore
        guard !(store.isLoadingTracks && store.loadingTracksCID == cid) else { return }
        store.setIsLoadingTracks(true, forCID: cid)
        store.setLoadErrorMessage(nil)
        defer {
            if store.loadingTracksCID == cid {
                store.setIsLoadingTracks(false, forCID: nil)
            }
        }
        do {
            let supplemental = try await api.fetchVideoPlayerSupplementalInfo(aid: aid, cid: cid, bvid: bvid)
            guard !Task.isCancelled, selectedCID == cid else { return }
            let tracks = supplemental.subtitles
            store.setTracks(tracks, forCID: cid)
            updateDanmakuMaskInfo(supplemental.dmMask, forCID: cid)
            updateSponsorBlockViewPoints(supplemental.viewPoints, forCID: cid)
            if libraryStore.sponsorBlockEnabled && libraryStore.sponsorBlockDataSourceMode != .remoteOnly
                && libraryStore.sponsorBlockLocalSubtitlesEnabled && sponsorBlockRemoteSegments.isEmpty
            {
                scheduleLocalSponsorSubtitleFetchIfNeeded(cid: cid)
            }
            subtitleLogger.info(
                "tracks loaded: count=\(tracks.count) lans=\(tracks.map(\.lan), privacy: .public) dmMask=\(supplemental.dmMask?.normalizedURL != nil, privacy: .public)"
            )
            await applySubtitlePreference()
        } catch is CancellationError { return } catch {
            markDanmakuMaskUnavailable(forCID: cid)
            store.setLoadErrorMessage("字幕轨加载失败")
            subtitleLogger.error("track fetch failed: \(String(describing: error), privacy: .public)")
        }
    }
    func applySubtitlePreference() async {
        let isMuted = stablePlayerViewModel.map { $0.isMuted || $0.volume <= 0 } ?? false
        let lan = libraryStore.videoSubtitlePreference.preferredTrack(in: subtitleRenderStore.tracks, isMuted: isMuted)?
            .lan
        await selectSubtitleTrack(lan: lan)
    }
    func selectSubtitleTrack(lan: String?) async {
        let store = subtitleRenderStore
        guard let lan else {
            store.setSelectedLan(nil)
            return
        }
        store.setSelectedLan(lan)
        store.setLoadErrorMessage(nil)
        if store.cues(for: lan) == nil {
            guard let track = store.tracks.first(where: { $0.lan == lan }) else {
                subtitleLogger.info("select lan=\(lan, privacy: .public) track missing")
                return
            }
            let candidates = [track.subtitleURLV2, track.subtitleURL].compactMap { $0 }.filter { !$0.isEmpty }
            guard !candidates.isEmpty else {
                subtitleLogger.info("select lan=\(lan, privacy: .public) has no subtitle url")
                store.setLoadErrorMessage("该字幕轨没有可用的字幕地址")
                return
            }
            var loaded: [VideoSubtitleCue] = []
            var lastError: Error?
            for rawURL in candidates {
                do {
                    let cues = try await api.fetchVideoSubtitleCues(subtitleURL: rawURL)
                    subtitleLogger.info(
                        "cues loaded: lan=\(lan, privacy: .public) count=\(cues.count) host=\(URL(string: BiliAPIClient.normalizedSubtitleURL(rawURL))?.host ?? "?", privacy: .public)"
                    )
                    if !cues.isEmpty {
                        loaded = cues
                        break
                    }
                } catch is CancellationError { return } catch {
                    lastError = error
                    subtitleLogger.error(
                        "cue fetch failed lan=\(lan, privacy: .public) host=\(URL(string: BiliAPIClient.normalizedSubtitleURL(rawURL))?.host ?? "?", privacy: .public): \(String(describing: error), privacy: .public)"
                    )
                }
            }
            if loaded.isEmpty, let lastError {
                store.setLoadErrorMessage("字幕内容加载失败")
                subtitleLogger.error(
                    "all cue urls failed lan=\(lan, privacy: .public): \(String(describing: lastError), privacy: .public)"
                )
                return
            }
            store.storeCues(loaded, for: lan)
            refreshLocalSponsorBlockSegmentsIfNeeded()
            if loaded.isEmpty { store.setLoadErrorMessage("该字幕轨内容为空") }
        } else {
            subtitleLogger.info("select lan=\(lan, privacy: .public) cached=true")
        }
        if let player = stablePlayerViewModel { store.updateCurrentCue(at: player.playbackClock.currentTime) }
    }
    #if DEBUG
        private func loadSubtitleFixtureIfRequested() async -> Bool {
            guard ProcessInfo.processInfo.arguments.contains("--subtitle-fixture") else { return false }
            let store = subtitleRenderStore
            store.setTracks(
                [
                    VideoSubtitleTrack(lan: "zh", lanDoc: "中文", isAI: false),
                    VideoSubtitleTrack(lan: "ai-zh", lanDoc: "中文", isAI: true),
                ], forCID: selectedCID)
            store.storeCues(
                [
                    VideoSubtitleCue(from: 0, to: 300, content: "字幕夹具第一句"),
                    VideoSubtitleCue(from: 300, to: 600, content: "字幕夹具第二句"),
                ], for: "zh")
            store.storeCues([VideoSubtitleCue(from: 0, to: 600, content: "AI 夹具句")], for: "ai-zh")
            store.setLoadErrorMessage(nil)
            subtitleLogger.info("subtitle fixture injected")
            if ProcessInfo.processInfo.arguments.contains("--subtitle-fixture-auto-sheet") {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard let self else { return }
                    self.isShowingSubtitleSelection = true
                    subtitleLogger.info("fixture auto sheet requested")
                }
            }
            await selectSubtitleTrack(
                lan: libraryStore.videoSubtitlePreference.preferredTrack(in: store.tracks, isMuted: false)?.lan)
            return true
        }
    #endif
}

struct VideoDetailPlayerSurfaceSubtitleLayer: View {
    @ObservedObject var store: VideoDetailSubtitleStore
    let controlsVisibility: PlayerPlaybackControlsVisibilityModel
    let clock: PlayerPlaybackClock
    let cid: Int?
    let isFullscreen: Bool
    var contentInsets: EdgeInsets = EdgeInsets()
    let loadTracks: () async -> Void
    init(
        store: VideoDetailSubtitleStore, controlsVisibility: PlayerPlaybackControlsVisibilityModel,
        clock: PlayerPlaybackClock, cid: Int?, isFullscreen: Bool, contentInsets: EdgeInsets = EdgeInsets(),
        loadTracks: @escaping () async -> Void
    ) {
        self.store = store
        self.controlsVisibility = controlsVisibility
        self.clock = clock
        self.cid = cid
        self.isFullscreen = isFullscreen
        self.contentInsets = contentInsets
        self.loadTracks = loadTracks
    }
    fileprivate enum Layout {
        static let horizontalPadding: CGFloat = 24
        static let bottomPadding: CGFloat = 24
        static let portraitBottomPaddingWithControls: CGFloat = 48
        static let fullscreenBottomPaddingWithControls: CGFloat = 70
        static let portraitFontSize: CGFloat = 16
        static let fullscreenFontScale: CGFloat = 1.5
        static let backgroundOpacity: Double = 0.67
    }
    nonisolated static func shouldObservePlaybackClock(selectedLan: String?) -> Bool {
        selectedLan?.isEmpty == false
    }
    static func resolvedBottomPadding(controlsVisible: Bool, isFullscreen: Bool, contentBottomInset: CGFloat) -> CGFloat
    {
        let controlsClearance =
            isFullscreen ? Layout.fullscreenBottomPaddingWithControls : Layout.portraitBottomPaddingWithControls
        let base = controlsVisible ? max(Layout.bottomPadding, controlsClearance) : Layout.bottomPadding
        return base + max(0, contentBottomInset)
    }
    static func resolvedCaptionScale(for relativeCharacterSize: CGFloat) -> CGFloat {
        guard relativeCharacterSize.isFinite, relativeCharacterSize > 0 else { return 1.0 }
        return min(max(relativeCharacterSize, 0.75), 1.75)
    }
    static func resolvedFontSize(isFullscreen: Bool, relativeCharacterSize: CGFloat) -> CGFloat {
        let base = Layout.portraitFontSize * (isFullscreen ? Layout.fullscreenFontScale : 1)
        return (base * resolvedCaptionScale(for: relativeCharacterSize)).rounded()
    }
    var body: some View {
        Group {
            if Self.shouldObservePlaybackClock(selectedLan: store.selectedLan) {
                VideoDetailActiveSubtitleCueOverlay(
                    store: store, cueState: store.cueState, controlsVisibility: controlsVisibility, clock: clock,
                    isFullscreen: isFullscreen, contentInsets: contentInsets)
            } else if let message = store.loadErrorMessage {
                VideoDetailSubtitleLoadErrorOverlay(
                    message: message, controlsVisibility: controlsVisibility, isFullscreen: isFullscreen,
                    contentInsets: contentInsets)
            } else {
                Color.clear
            }
        }.allowsHitTesting(false).task(id: cid) { await loadTracks() }
    }
}

private struct VideoDetailActiveSubtitleCueOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let store: VideoDetailSubtitleStore
    @ObservedObject var cueState: VideoDetailSubtitleStore.CueState
    @ObservedObject var controlsVisibility: PlayerPlaybackControlsVisibilityModel
    let clock: PlayerPlaybackClock
    let isFullscreen: Bool
    let contentInsets: EdgeInsets
    private var fontSize: CGFloat {
        VideoDetailPlayerSurfaceSubtitleLayer.resolvedFontSize(
            isFullscreen: isFullscreen, relativeCharacterSize: MACaptionAppearanceGetRelativeCharacterSize(.user, nil))
    }
    private var controlsVisibilityAreVisible: Bool { controlsVisibility.isVisible && controlsVisibility.opacity > 0.5 }
    private var bottomPadding: CGFloat {
        VideoDetailPlayerSurfaceSubtitleLayer.resolvedBottomPadding(
            controlsVisible: controlsVisibilityAreVisible, isFullscreen: isFullscreen,
            contentBottomInset: contentInsets.bottom)
    }
    private var horizontalPadding: CGFloat {
        VideoDetailPlayerSurfaceSubtitleLayer.Layout.horizontalPadding
            + max(0, max(contentInsets.leading, contentInsets.trailing))
    }
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if let cue = cueState.currentCue {
                Text(cue.content).font(.system(size: fontSize, weight: .semibold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).lineLimit(3).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(
                        Color.black.opacity(VideoDetailPlayerSurfaceSubtitleLayer.Layout.backgroundOpacity),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    ).padding(.horizontal, horizontalPadding).shadow(color: .black.opacity(0.55), radius: 3, x: 0, y: 1)
                    .padding(.bottom, bottomPadding).animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: bottomPadding)
            }
        }.onReceive(clock.$currentTime) { time in store.updateCurrentCue(at: time) }
    }
}

private struct VideoDetailSubtitleLoadErrorOverlay: View {
    let message: String
    @ObservedObject var controlsVisibility: PlayerPlaybackControlsVisibilityModel
    let isFullscreen: Bool
    let contentInsets: EdgeInsets
    private var controlsVisibilityAreVisible: Bool { controlsVisibility.isVisible && controlsVisibility.opacity > 0.5 }
    private var bottomPadding: CGFloat {
        VideoDetailPlayerSurfaceSubtitleLayer.resolvedBottomPadding(
            controlsVisible: controlsVisibilityAreVisible, isFullscreen: isFullscreen,
            contentBottomInset: contentInsets.bottom)
    }
    private var horizontalPadding: CGFloat {
        VideoDetailPlayerSurfaceSubtitleLayer.Layout.horizontalPadding
            + max(0, max(contentInsets.leading, contentInsets.trailing))
    }
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Text(message).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.9)).padding(
                .horizontal, 10
            ).padding(.vertical, 5).background(
                Color.black.opacity(VideoDetailPlayerSurfaceSubtitleLayer.Layout.backgroundOpacity),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            ).padding(.horizontal, horizontalPadding).padding(.bottom, bottomPadding)
        }
    }
}

private struct VideoDetailSplitOrModalSheetContainer<Content: View>: View {
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    let title: String
    let titleAccessibilityIdentifier: String
    let close: () -> Void
    @ViewBuilder let content: (@escaping () -> Void) -> Content
    private func closeSheet() { if let splitSheetDismiss { splitSheetDismiss() } else { close() } }
    var body: some View {
        NavigationStack {
            content(closeSheet)
                .appNativeSheetRootChrome(title: title, onClose: closeSheet)
        }
    }
}

struct VideoDetailSubtitleControlButton: UIViewRepresentable {
    @ObservedObject var store: VideoDetailSubtitleStore
    let metrics: PlayerNativeControlMetrics
    let onSelect: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect) }
    func makeUIView(context: Context) -> UIButton {
        let button = Self.makeBaseButton(primaryAction: context.coordinator.primaryAction)
        button.imageView?.contentMode = .center
        return button
    }
    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.onSelect = onSelect
        Self.applySymbolIfNeeded(
            to: button, store: store, metrics: metrics, lastSymbol: &context.coordinator.lastSymbolName,
            lastIconSize: &context.coordinator.lastIconSize)
    }
    static func makeBaseButton(primaryAction: UIAction?) -> UIButton {
        let button = UIButton(primaryAction: primaryAction)
        button.accessibilityLabel = "字幕"
        button.accessibilityIdentifier = "ui.player.subtitle.toggle"
        button.tintColor = .white
        return button
    }
    static func applySymbolIfNeeded(
        to button: UIButton, store: VideoDetailSubtitleStore, metrics: PlayerNativeControlMetrics,
        lastSymbol: inout String?, lastIconSize: inout CGFloat?
    ) {
        let symbolName = store.selectedLan == nil ? "captions.bubble" : "captions.bubble.fill"
        guard lastSymbol != symbolName || lastIconSize != metrics.iconSize else { return }
        lastSymbol = symbolName
        lastIconSize = metrics.iconSize
        var configuration = UIButton.Configuration.plain()
        configuration.baseForegroundColor = .white
        configuration.contentInsets = .zero
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
            pointSize: metrics.iconSize, weight: .semibold)
        configuration.image = UIImage(systemName: symbolName)
        button.configuration = configuration
    }
    @MainActor final class Coordinator {
        var onSelect: () -> Void
        var lastSymbolName: String?
        var lastIconSize: CGFloat?
        lazy var primaryAction = UIAction { [weak self] _ in self?.onSelect() }
        init(onSelect: @escaping () -> Void) { self.onSelect = onSelect }
    }
}

extension VideoDetailSubtitleStore {
    func makeSubtitleMenuActions(onSelect: @escaping (String?) -> Void) -> [UIAction] {
        tracks.map { track in
            UIAction(
                title: track.isAI ? "\(track.lanDoc)（AI）" : track.lanDoc, state: selectedLan == track.lan ? .on : .off
            ) { _ in onSelect(track.lan) }
        } + [UIAction(title: "关闭字幕", state: selectedLan == nil ? .on : .off) { _ in onSelect(nil) }]
    }
}

struct VideoDetailSubtitleMenuButton: UIViewRepresentable {
    @ObservedObject var store: VideoDetailSubtitleStore
    let metrics: PlayerNativeControlMetrics
    let onMenuWillOpen: () -> Void
    let onSelect: (String?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onMenuWillOpen: onMenuWillOpen, onSelect: onSelect) }
    func makeUIView(context: Context) -> UIButton {
        let button = VideoDetailSubtitleControlButton.makeBaseButton(primaryAction: nil)
        button.showsMenuAsPrimaryAction = true
        button.addAction(context.coordinator.menuWillOpenAction, for: .menuActionTriggered)
        return button
    }
    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.onMenuWillOpen = onMenuWillOpen
        context.coordinator.onSelect = onSelect
        VideoDetailSubtitleControlButton.applySymbolIfNeeded(
            to: button, store: store, metrics: metrics, lastSymbol: &context.coordinator.lastSymbolName,
            lastIconSize: &context.coordinator.lastIconSize)
        if context.coordinator.lastTracks != store.tracks || context.coordinator.lastSelectedLan != store.selectedLan
            || button.menu == nil
        {
            context.coordinator.lastTracks = store.tracks
            context.coordinator.lastSelectedLan = store.selectedLan
            button.menu = context.coordinator.makeMenu(store: store)
        }
    }
    @MainActor final class Coordinator {
        var onMenuWillOpen: () -> Void
        var onSelect: (String?) -> Void
        var lastSymbolName: String?
        var lastIconSize: CGFloat?
        var lastTracks: [VideoSubtitleTrack]?
        var lastSelectedLan: String?
        lazy var menuWillOpenAction = UIAction { [weak self] _ in self?.onMenuWillOpen() }
        init(onMenuWillOpen: @escaping () -> Void, onSelect: @escaping (String?) -> Void) {
            self.onMenuWillOpen = onMenuWillOpen
            self.onSelect = onSelect
        }
        func makeMenu(store: VideoDetailSubtitleStore) -> UIMenu {
            UIMenu(title: "字幕", children: store.makeSubtitleMenuActions { [weak self] lan in self?.onSelect(lan) })
        }
    }
}

nonisolated enum VideoDetailSubtitlePresentationPolicy {
    static func rowAccessibilityLabel(title: String, isAI: Bool) -> String {
        isAI ? "\(title)（AI 字幕）" : title
    }
    static func showsTracksSection(trackCount: Int) -> Bool { trackCount > 0 }
    static func showsEmptyTracksHint(trackCount: Int, isLoading: Bool, errorMessage: String?) -> Bool {
        trackCount == 0 && !isLoading && errorMessage == nil
    }
}

nonisolated enum VideoDetailQualityMenuPresentationPolicy {
    static func isSelected(_ item: VideoDetailPlaybackQualityMenuItem) -> Bool {
        item.systemImage == "largecircle.fill.circle"
    }
    static func statusSystemImage(for item: VideoDetailPlaybackQualityMenuItem) -> String? {
        (item.systemImage == "lock.fill" || item.systemImage == "arrow.triangle.2.circlepath") ? item.systemImage : nil
    }
    static func menuActionState(for item: VideoDetailPlaybackQualityMenuItem) -> UIMenuElement.State {
        isSelected(item) ? .on : .off
    }
}

struct VideoDetailSubtitleSelectionSheet: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var store: VideoDetailSubtitleStore
    let onSelect: (String?) -> Void
    let close: () -> Void
    var onRetry: (() -> Void)? = nil
    var body: some View {
        VideoDetailSplitOrModalSheetContainer(
            title: "字幕", titleAccessibilityIdentifier: "ui.player.subtitle.title", close: close
        ) { closeSheet in
            List {
                if store.isLoadingTracks && store.tracks.isEmpty {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在加载字幕…").font(.subheadline).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    }
                } else if VideoDetailSubtitlePresentationPolicy.showsTracksSection(trackCount: store.tracks.count) {
                    Section {
                        ForEach(store.tracks) { track in
                            subtitleRow(
                                title: track.lanDoc, isAI: track.isAI, isSelected: store.selectedLan == track.lan,
                                id: "ui.player.subtitle.track.\(track.lan)"
                            ) {
                                onSelect(track.lan)
                                closeSheet()
                            }
                        }
                    }
                } else if VideoDetailSubtitlePresentationPolicy.showsEmptyTracksHint(
                    trackCount: store.tracks.count, isLoading: store.isLoadingTracks,
                    errorMessage: store.loadErrorMessage)
                {
                    Section {
                        Text("当前视频暂无可用字幕").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Section {
                    subtitleRow(
                        title: "关闭字幕", isAI: false, isSelected: store.selectedLan == nil,
                        id: "ui.player.subtitle.track.off"
                    ) {
                        onSelect(nil)
                        closeSheet()
                    }
                }
                if let message = store.loadErrorMessage {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                .accessibilityHidden(true)
                            Text(message).font(.footnote).foregroundStyle(.secondary)
                        }
                        if let onRetry {
                            Button {
                                onRetry()
                            } label: {
                                Label(
                                    store.isLoadingTracks ? "正在重新加载…" : "重新加载字幕",
                                    systemImage: "arrow.clockwise")
                            }.tint(appTintColor).disabled(store.isLoadingTracks)
                                .accessibilityIdentifier("ui.player.subtitle.retry")
                        }
                    }
                }
            }
        }
    }
    private func subtitleRow(title: String, isAI: Bool, isSelected: Bool, id: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).foregroundStyle(.primary)
                if isAI {
                    Text("AI").font(.caption2.weight(.bold)).padding(.horizontal, 5).padding(.vertical, 2).background(
                        appTintColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    ).foregroundStyle(appTintColor).accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(
                        appTintColor
                    ).accessibilityHidden(true)
                }
            }.padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(id)
            .accessibilityLabel(VideoDetailSubtitlePresentationPolicy.rowAccessibilityLabel(title: title, isAI: isAI))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct VideoDetailInlineQualityMenuControl: View {
    @ObservedObject var store: VideoDetailQualityControlRenderStore
    let metrics: PlayerNativeControlMetrics
    let isLandscape: Bool
    var usesStandaloneGlass = true
    let onPress: () -> Void
    let onMenuWillOpen: () -> Void
    let onMenuDidClose: () -> Void
    let selectPlayVariant: (PlayVariant) -> Void
    var body: some View {
        if store.hasQualityMenu {
            let button = VideoDetailInlineQualityMenuButton(
                store: store, title: store.qualityInlineButtonTitle, metrics: metrics, isLandscape: isLandscape,
                onPress: onPress, onMenuWillOpen: onMenuWillOpen, onMenuDidClose: onMenuDidClose,
                selectPlayVariant: selectPlayVariant
            ).fixedSize(horizontal: true, vertical: false).frame(height: metrics.controlHeight)
            if usesStandaloneGlass {
                button.biliPlayerClearGlass(interactive: true, in: Capsule()).biliPlayerExpandedHitTarget(
                    metrics: metrics)
            } else {
                button
            }
        }
    }
}

private struct VideoDetailInlineQualityMenuButton: UIViewRepresentable {
    @ObservedObject var store: VideoDetailQualityControlRenderStore
    let title: String
    let metrics: PlayerNativeControlMetrics
    let isLandscape: Bool
    let onPress: () -> Void
    let onMenuWillOpen: () -> Void
    let onMenuDidClose: () -> Void
    let selectPlayVariant: (PlayVariant) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(store: store) }
    func makeUIView(context: Context) -> VideoDetailQualityMenuUIButton {
        let button = VideoDetailQualityMenuUIButton(type: .system)
        let coordinator = context.coordinator
        button.addAction(coordinator.primaryAction, for: .touchUpInside)
        button.onMenuWillDisplay = { [weak coordinator] in coordinator?.onMenuWillOpen() }
        button.onMenuDidEnd = { [weak coordinator] in coordinator?.onMenuDidClose() }
        button.accessibilityLabel = "清晰度"
        button.accessibilityIdentifier = "ui.player.quality.quick"
        button.overrideUserInterfaceStyle = .dark
        button.tintColor = .white
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: VideoDetailQualityMenuUIButton, context: Context) -> CGSize?
    {
        let measured = uiView.sizeThatFits(CGSize(width: .greatestFiniteMagnitude, height: metrics.controlHeight))
        return CGSize(width: max(ceil(measured.width) + 2, metrics.controlHeight), height: metrics.controlHeight)
    }
    func updateUIView(_ button: VideoDetailQualityMenuUIButton, context: Context) {
        let coordinator = context.coordinator
        coordinator.store = store
        coordinator.onPress = onPress
        coordinator.onMenuWillOpen = onMenuWillOpen
        coordinator.onMenuDidClose = onMenuDidClose
        coordinator.selectPlayVariant = selectPlayVariant
        let fontSize = max(metrics.iconSize - 2, 12)
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.titleLineBreakMode = .byClipping
        config.contentInsets = NSDirectionalEdgeInsets(
            top: 0, leading: metrics.qualityHorizontalPadding, bottom: 0, trailing: metrics.qualityHorizontalPadding)
        config.title = title
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { [fontSize] attrs in
            var updated = attrs
            updated.font = .systemFont(ofSize: fontSize, weight: .semibold)
            return updated
        }
        button.configuration = config
        button.invalidateIntrinsicContentSize()
        button.accessibilityValue = title
        button.showsMenuAsPrimaryAction = isLandscape && store.hasQualityMenu
        if isLandscape && store.hasQualityMenu {
            if coordinator.cachedMenuItems != store.qualityMenuItems {
                button.menu = coordinator.makeMenu()
                coordinator.cachedMenuItems = store.qualityMenuItems
            }
        } else {
            button.menu = nil
            coordinator.cachedMenuItems = nil
        }
    }
    @MainActor final class Coordinator {
        var store: VideoDetailQualityControlRenderStore
        var onPress: () -> Void = {}
        var onMenuWillOpen: () -> Void = {}
        var onMenuDidClose: () -> Void = {}
        var selectPlayVariant: (PlayVariant) -> Void = { _ in }
        var cachedMenuItems: [VideoDetailPlaybackQualityMenuItem]?
        lazy var primaryAction = UIAction { [weak self] _ in self?.onPress() }
        init(store: VideoDetailQualityControlRenderStore) { self.store = store }
        func makeMenu() -> UIMenu {
            let actions = store.qualityMenuItems.map { item in
                let statusImage = VideoDetailQualityMenuPresentationPolicy.statusSystemImage(for: item).flatMap {
                    UIImage(systemName: $0)
                }
                return UIAction(
                    title: item.title, subtitle: item.subtitle, image: statusImage,
                    identifier: UIAction.Identifier("quality-\(item.variant.quality)"),
                    attributes: item.isDisabled ? [.disabled] : [],
                    state: VideoDetailQualityMenuPresentationPolicy.menuActionState(for: item)
                ) { [weak self] _ in
                    guard let self, let found = self.store.qualityMenuItems.first(where: { $0.id == item.id }),
                        !found.isDisabled
                    else { return }
                    self.selectPlayVariant(found.variant)
                }
            }
            return UIMenu(title: "清晰度", children: actions)
        }
    }
}

@MainActor private final class VideoDetailQualityMenuUIButton: UIButton {
    var onMenuWillDisplay: (() -> Void)?
    var onMenuDidEnd: (() -> Void)?
    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        onMenuWillDisplay?()
    }
    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        let notifyClosed: () -> Void = { [weak self] in self?.onMenuDidEnd?() }
        if let animator { animator.addCompletion(notifyClosed) } else { notifyClosed() }
    }
}

struct VideoDetailQuickQualitySelectionSheet: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var store: VideoDetailQualityControlRenderStore
    let selectPlayVariant: (PlayVariant) -> Void
    let close: () -> Void
    var body: some View {
        VideoDetailSplitOrModalSheetContainer(
            title: "清晰度", titleAccessibilityIdentifier: "ui.player.quality.quick.title", close: close
        ) { closeSheet in
            List {
                if store.isSwitchingPlayQuality {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("切换中").font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }.padding(.vertical, 6).listRowBackground(Color.clear)
                }
                ForEach(store.qualityMenuItems) { item in
                    let isSelected = VideoDetailQualityMenuPresentationPolicy.isSelected(item)
                    let statusLeadingIcon = VideoDetailQualityMenuPresentationPolicy.statusSystemImage(for: item)
                    Button {
                        guard let found = store.qualityMenuItems.first(where: { $0.id == item.id }), !found.isDisabled
                        else { return }
                        selectPlayVariant(found.variant)
                        closeSheet()
                    } label: {
                        HStack(spacing: 12) {
                            if let statusLeadingIcon {
                                Image(systemName: statusLeadingIcon).font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.secondary).frame(width: 20)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).foregroundStyle(.primary)
                                if let subtitle = item.subtitle, !subtitle.isEmpty {
                                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            if isSelected {
                                Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(appTintColor)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(item.isDisabled).opacity(item.isDisabled ? 0.45 : 1)
                        .accessibilityLabel(item.subtitle.map { "\(item.title), \($0)" } ?? item.title)
                        .accessibilityIdentifier("ui.player.quality.quick.option.\(item.variant.quality)")
                        .accessibilityAddTraits(isSelected ? .isSelected : []).listRowBackground(Color.clear)
                }
            }.scrollContentBackground(.hidden).listStyle(.plain)
        }.commentSheetPresentation()
    }
}

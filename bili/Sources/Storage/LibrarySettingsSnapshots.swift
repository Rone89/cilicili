import Combine
import SwiftUI

struct RootRuntimeSettingsSnapshot: Equatable {
    var appearanceMode: AppAppearanceMode = .system
    var minimizesTabBarOnScroll = true
    var visibleRootTabs: [AppTab] = AppTab.defaultVisibleTabs
    var appTintColorHex: String = LibraryStore.defaultAppTintColorHex
    var appIconPreference: AppIconPreference = .system
    var videoDetailActionButtonStyle: VideoDetailActionButtonStyle = .plain
    var showsVideoCoverDurationBadges: Bool = VideoCoverDurationBadgeSettings.defaultIsEnabled
    var visibleDynamicFeedKinds: [DynamicFeedKind] = DynamicFeedKind.defaultOrder

    @MainActor
    init(libraryStore: LibraryStore) {
        self.appearanceMode = libraryStore.appearanceMode
        self.minimizesTabBarOnScroll = libraryStore.minimizesTabBarOnScroll
        self.visibleRootTabs = libraryStore.visibleRootTabs
        self.appTintColorHex = libraryStore.appTintColorHex
        self.appIconPreference = libraryStore.appIconPreference
        self.videoDetailActionButtonStyle = libraryStore.videoDetailActionButtonStyle
        self.showsVideoCoverDurationBadges = libraryStore.showsVideoCoverDurationBadges
        self.visibleDynamicFeedKinds = libraryStore.visibleDynamicFeedKinds
    }

    init(
        appearanceMode: AppAppearanceMode = .system,
        minimizesTabBarOnScroll: Bool = true,
        visibleRootTabs: [AppTab] = AppTab.defaultVisibleTabs,
        appTintColorHex: String = LibraryStore.defaultAppTintColorHex,
        appIconPreference: AppIconPreference = .system,
        videoDetailActionButtonStyle: VideoDetailActionButtonStyle = .plain,
        showsVideoCoverDurationBadges: Bool = VideoCoverDurationBadgeSettings.defaultIsEnabled,
        visibleDynamicFeedKinds: [DynamicFeedKind] = DynamicFeedKind.defaultOrder
    ) {
        self.appearanceMode = appearanceMode
        self.minimizesTabBarOnScroll = minimizesTabBarOnScroll
        self.visibleRootTabs = visibleRootTabs
        self.appTintColorHex = appTintColorHex
        self.appIconPreference = appIconPreference
        self.videoDetailActionButtonStyle = videoDetailActionButtonStyle
        self.showsVideoCoverDurationBadges = showsVideoCoverDurationBadges
        self.visibleDynamicFeedKinds = visibleDynamicFeedKinds
    }

    var appTintColor: Color {
        AppThemeTintColor.color(for: appTintColorHex)
    }
}

@MainActor
final class RootRuntimeSettingsStore: ObservableObject {
    @Published private(set) var snapshot = RootRuntimeSettingsSnapshot()
    private weak var libraryStore: LibraryStore?
    private var cancellable: AnyCancellable?

    var isBound: Bool { libraryStore != nil }
    var appearanceMode: AppAppearanceMode { snapshot.appearanceMode }
    var minimizesTabBarOnScroll: Bool { snapshot.minimizesTabBarOnScroll }
    var visibleRootTabs: [AppTab] { snapshot.visibleRootTabs }
    var appTintColor: Color { snapshot.appTintColor }
    var appIconPreference: AppIconPreference { snapshot.appIconPreference }
    var videoDetailActionButtonStyle: VideoDetailActionButtonStyle { snapshot.videoDetailActionButtonStyle }
    var showsVideoCoverDurationBadges: Bool { snapshot.showsVideoCoverDurationBadges }
    var visibleDynamicFeedKinds: [DynamicFeedKind] { snapshot.visibleDynamicFeedKinds }

    func currentSnapshot(fallback libraryStore: LibraryStore) -> RootRuntimeSettingsSnapshot {
        self.libraryStore != nil ? snapshot : RootRuntimeSettingsSnapshot(libraryStore: libraryStore)
    }

    func bind(_ libraryStore: LibraryStore) {
        guard self.libraryStore !== libraryStore else {
            refresh()
            return
        }
        self.libraryStore = libraryStore
        refresh()
        cancellable = libraryStore.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.refresh()
            }
        }
    }

    private func refresh() {
        guard let libraryStore else { return }
        let next = RootRuntimeSettingsSnapshot(libraryStore: libraryStore)
        guard next != snapshot else { return }
        snapshot = next
    }
}

struct DynamicRuntimeSettingsSnapshot: Equatable {
    var dynamicFeedLayoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var visibleDynamicFeedKinds: [DynamicFeedKind] = DynamicFeedKind.defaultOrder

    @MainActor
    init(libraryStore: LibraryStore) {
        self.dynamicFeedLayoutMode = libraryStore.dynamicFeedLayoutMode
        self.visibleDynamicFeedKinds = libraryStore.visibleDynamicFeedKinds
    }

    init(
        dynamicFeedLayoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode,
        visibleDynamicFeedKinds: [DynamicFeedKind] = DynamicFeedKind.defaultOrder
    ) {
        self.dynamicFeedLayoutMode = dynamicFeedLayoutMode
        self.visibleDynamicFeedKinds = visibleDynamicFeedKinds
    }
}

@MainActor
final class DynamicRuntimeSettingsStore: ObservableObject {
    @Published private(set) var snapshot: DynamicRuntimeSettingsSnapshot
    private weak var libraryStore: LibraryStore?
    private var cancellable: AnyCancellable?

    var dynamicFeedLayoutMode: DynamicFeedLayoutMode { snapshot.dynamicFeedLayoutMode }
    var visibleDynamicFeedKinds: [DynamicFeedKind] { snapshot.visibleDynamicFeedKinds }

    init(libraryStore: LibraryStore? = nil) {
        if let libraryStore {
            self.snapshot = DynamicRuntimeSettingsSnapshot(libraryStore: libraryStore)
            bind(libraryStore)
        } else {
            self.snapshot = DynamicRuntimeSettingsSnapshot()
        }
    }

    func bind(_ libraryStore: LibraryStore) {
        guard self.libraryStore !== libraryStore else {
            refresh()
            return
        }
        self.libraryStore = libraryStore
        refresh()
        cancellable = libraryStore.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.refresh()
            }
        }
    }

    private func refresh() {
        guard let libraryStore else { return }
        let next = DynamicRuntimeSettingsSnapshot(libraryStore: libraryStore)
        guard next != snapshot else { return }
        snapshot = next
    }
}

private struct VisibleRootTabsEnvironmentKey: EnvironmentKey {
    static let defaultValue: [AppTab] = AppTab.defaultVisibleTabs
}

extension EnvironmentValues {
    var visibleRootTabs: [AppTab] {
        get { self[VisibleRootTabsEnvironmentKey.self] }
        set { self[VisibleRootTabsEnvironmentKey.self] = newValue }
    }
}

struct HomeRuntimeSettingsSnapshot: Equatable {
    var homeFeedLayout: HomeFeedLayout = LibraryStore.defaultHomeFeedLayout
}

@MainActor
final class HomeRuntimeSettingsStore: ObservableObject {
    @Published private(set) var snapshot = HomeRuntimeSettingsSnapshot()
    private weak var libraryStore: LibraryStore?
    private var cancellable: AnyCancellable?

    var homeFeedLayout: HomeFeedLayout { snapshot.homeFeedLayout }

    func bind(_ libraryStore: LibraryStore) {
        guard self.libraryStore !== libraryStore else {
            refresh()
            return
        }
        self.libraryStore = libraryStore
        refresh()
        cancellable = libraryStore.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.refresh()
            }
        }
    }

    private func refresh() {
        guard let libraryStore else { return }
        let next = HomeRuntimeSettingsSnapshot(
            homeFeedLayout: libraryStore.homeFeedLayout
        )
        guard next != snapshot else { return }
        snapshot = next
    }
}

struct VideoDetailRuntimeSettingsSnapshot: Equatable {
    var playerPerformanceOverlayEnabled = false
    var videoRotationFrameReportOverlayEnabled = false
    var pictureInPictureEnabled = false
    var autoPictureInPictureOnExitEnabled = false
    var appTintColorHex = LibraryStore.defaultAppTintColorHex
    var defaultPlaybackRate = 1.0
    var showsNetworkDiagnosticsButton = false
    var showsPinnedProgressBar = false
    var preferredVideoQuality: Int? = LibraryStore.defaultPreferredVideoQuality
    var effectivePlaybackCDNPreference: PlaybackCDNPreference = .automatic
    var playbackAutoOptimizationEnabled = true
    var minimizesTabBarOnScroll = true
    var defersVideoDetailSecondaryContent = true
}

@MainActor
final class VideoDetailRuntimeSettingsStore: ObservableObject {
    @Published private(set) var snapshot = VideoDetailRuntimeSettingsSnapshot()
    private weak var libraryStore: LibraryStore?
    private var cancellable: AnyCancellable?

    var playerPerformanceOverlayEnabled: Bool { snapshot.playerPerformanceOverlayEnabled }
    var videoRotationFrameReportOverlayEnabled: Bool { snapshot.videoRotationFrameReportOverlayEnabled }
    var pictureInPictureEnabled: Bool { snapshot.pictureInPictureEnabled }
    var autoPictureInPictureOnExitEnabled: Bool { snapshot.autoPictureInPictureOnExitEnabled }
    var allowsPictureInPictureController: Bool {
        snapshot.pictureInPictureEnabled || snapshot.autoPictureInPictureOnExitEnabled
    }
    var appTintColor: Color { AppThemeTintColor.color(for: snapshot.appTintColorHex) }
    var defaultPlaybackRate: Double { snapshot.defaultPlaybackRate }
    var showsNetworkDiagnosticsButton: Bool { snapshot.showsNetworkDiagnosticsButton }
    var showsPinnedProgressBar: Bool { snapshot.showsPinnedProgressBar }
    var preferredVideoQuality: Int? { snapshot.preferredVideoQuality }
    var effectivePlaybackCDNPreference: PlaybackCDNPreference { snapshot.effectivePlaybackCDNPreference }
    var playbackAutoOptimizationEnabled: Bool { snapshot.playbackAutoOptimizationEnabled }
    var minimizesTabBarOnScroll: Bool { snapshot.minimizesTabBarOnScroll }
    var defersVideoDetailSecondaryContent: Bool { snapshot.defersVideoDetailSecondaryContent }

    func bind(_ libraryStore: LibraryStore) {
        guard self.libraryStore !== libraryStore else {
            refresh()
            return
        }
        self.libraryStore = libraryStore
        refresh()
        cancellable = libraryStore.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.refresh()
            }
        }
    }

    private func refresh() {
        guard let libraryStore else { return }
        let next = VideoDetailRuntimeSettingsSnapshot(
            playerPerformanceOverlayEnabled: libraryStore.playerPerformanceOverlayEnabled,
            videoRotationFrameReportOverlayEnabled: libraryStore.videoRotationFrameReportOverlayEnabled,
            pictureInPictureEnabled: libraryStore.pictureInPictureEnabled,
            autoPictureInPictureOnExitEnabled: libraryStore.autoPictureInPictureOnExitEnabled,
            appTintColorHex: libraryStore.appTintColorHex,
            defaultPlaybackRate: libraryStore.defaultPlaybackRate,
            showsNetworkDiagnosticsButton: libraryStore.showsVideoDetailNetworkDiagnosticsButton,
            showsPinnedProgressBar: libraryStore.showsVideoDetailPinnedProgressBar,
            preferredVideoQuality: libraryStore.effectivePreferredVideoQuality,
            effectivePlaybackCDNPreference: libraryStore.effectivePlaybackCDNPreference,
            playbackAutoOptimizationEnabled: libraryStore.isPlaybackAutoOptimizationEnabled,
            minimizesTabBarOnScroll: libraryStore.minimizesTabBarOnScroll,
            defersVideoDetailSecondaryContent: true
        )
        guard next != snapshot else { return }
        snapshot = next
    }
}

struct DynamicCommentsRuntimeSettingsSnapshot: Equatable {
    var blocksGoodsComments = true
}

@MainActor
final class DynamicCommentsRuntimeSettingsStore: ObservableObject {
    @Published private(set) var snapshot = DynamicCommentsRuntimeSettingsSnapshot()
    private weak var libraryStore: LibraryStore?
    private var cancellable: AnyCancellable?

    var blocksGoodsComments: Bool { snapshot.blocksGoodsComments }

    func bind(_ libraryStore: LibraryStore) {
        guard self.libraryStore !== libraryStore else {
            refresh()
            return
        }
        self.libraryStore = libraryStore
        refresh()
        cancellable = libraryStore.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.refresh()
            }
        }
    }

    private func refresh() {
        guard let libraryStore else { return }
        let next = DynamicCommentsRuntimeSettingsSnapshot(
            blocksGoodsComments: libraryStore.blocksGoodsComments
        )
        guard next != snapshot else { return }
        snapshot = next
    }
}

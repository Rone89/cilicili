import Combine
import CoreFoundation
import Foundation
import Observation
import Security
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct KeychainOperations {
    let update: @MainActor ([String: Any], [String: Any]) -> OSStatus
    let add: @MainActor ([String: Any]) -> OSStatus
    let read: @MainActor ([String: Any]) -> (OSStatus, Data?)
    let delete: @MainActor ([String: Any]) -> OSStatus
    static var system: Self {
        Self(
            update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
            add: { SecItemAdd($0 as CFDictionary, nil) },
            read: { query in
                var item: CFTypeRef?
                return (SecItemCopyMatching(query as CFDictionary, &item), item as? Data)
            },
            delete: { SecItemDelete($0 as CFDictionary) })
    }
}

final class KeychainStore {
    private let service: String
    private let defaults: UserDefaults
    private let operations: KeychainOperations
    private(set) var failureCount = 0
    private(set) var lastFailure: KeychainError?
    init(service: String = "JKBili.Session", defaults: UserDefaults = .standard, operations: KeychainOperations = .system) {
        self.service = service
        self.defaults = defaults
        self.operations = operations
    }
    func save(_ value: String, for key: String) throws {
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let q = query(for: key)
        let status = operations.update(q, attributes)
        if status == errSecItemNotFound {
            let addStatus = operations.add(q.merging(attributes) { _, new in new })
            guard addStatus == errSecSuccess else { throw failure(addStatus) }
        } else if status != errSecSuccess { throw failure(status) }
        defaults.removeObject(forKey: fallbackKey(key))
    }
    func read(_ key: String) throws -> String? {
        var q = query(for: key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = operations.read(q)
        if status == errSecItemNotFound {
            guard let legacy = defaults.string(forKey: fallbackKey(key)) else { return nil }
            try save(legacy, for: key)
            return legacy
        }
        guard status == errSecSuccess else { throw failure(status) }
        guard let data, let value = String(data: data, encoding: .utf8) else {
            failureCount += 1
            lastFailure = .invalidData
            throw KeychainError.invalidData
        }
        defaults.removeObject(forKey: fallbackKey(key))
        return value
    }
    func delete(_ key: String) throws {
        let status = operations.delete(query(for: key))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
        defaults.removeObject(forKey: fallbackKey(key))
    }
    private func query(for key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: key]
    }
    private func fallbackKey(_ key: String) -> String { "\(service).Fallback.\(key)" }
    private func failure(_ status: OSStatus) -> KeychainError {
        let error = KeychainError.unhandled(status)
        failureCount += 1
        lastFailure = error
        return error
    }
    #if DEBUG
        static func inMemory(service: String) -> KeychainStore {
            let memory = MemoryStorage()
            return KeychainStore(
                service: service, operations: KeychainOperations(
                    update: { q, attrs in
                        let key = q[kSecAttrAccount as String] as! String
                        guard memory.values[key] != nil else { return errSecItemNotFound }
                        memory.values[key] = attrs[kSecValueData as String] as? Data
                        return errSecSuccess
                    },
                    add: { q in
                        memory.values[q[kSecAttrAccount as String] as! String] = q[kSecValueData as String] as? Data
                        return errSecSuccess
                    },
                    read: { q in
                        guard let data = memory.values[q[kSecAttrAccount as String] as! String] else {
                            return (errSecItemNotFound, nil)
                        }
                        return (errSecSuccess, data)
                    },
                    delete: { q in
                        memory.values[q[kSecAttrAccount as String] as! String] = nil
                        return errSecSuccess
                    }))
        }
        private final class MemoryStorage { var values: [String: Data] = [:] }
    #endif
}

enum KeychainError: LocalizedError {
    case unhandled(OSStatus), invalidData, recoveryRequired
    var errorDescription: String? {
        switch self {
        case .unhandled(let status): "无法访问安全凭据存储（\(status)），请解锁设备后重试；若仍失败，请检查应用签名权限。"
        case .invalidData: "安全凭据存储中的数据无法读取，请重试。"
        case .recoveryRequired: "请先在“我的”页面重试读取账号，再修改登录状态。"
        }
    }
}

@MainActor private final class RuntimeSettingsObservationRelay {
    var onInvalidated: (@MainActor (UInt64) -> Void)?
    nonisolated func dispatch(token: UInt64) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.onInvalidated?(token)
            }
        }
    }
}

@dynamicMemberLookup
@MainActor class RuntimeSettingsObserver<Snapshot: Equatable>: ObservableObject {
    @Published fileprivate(set) var snapshot: Snapshot
    fileprivate weak var libraryStore: LibraryStore?
    var isBound: Bool { libraryStore != nil }
    private(set) var snapshotBuildCount = 0
    private var observationToken: UInt64 = 0
    private let observationRelay = RuntimeSettingsObservationRelay()
    private let buildSnapshot: @MainActor (LibraryStore) -> Snapshot
    fileprivate init(initial: Snapshot, buildSnapshot: @escaping @MainActor (LibraryStore) -> Snapshot) {
        self.snapshot = initial
        self.buildSnapshot = buildSnapshot
        self.observationRelay.onInvalidated = { [weak self] expectedToken in
            self?.handleTrackedInvalidation(expectedToken: expectedToken)
        }
    }
    subscript<T>(dynamicMember keyPath: KeyPath<Snapshot, T>) -> T { snapshot[keyPath: keyPath] }
    func bind(_ libraryStore: LibraryStore) {
        if self.libraryStore !== libraryStore {
            self.libraryStore = libraryStore
        }
        refresh()
    }
    fileprivate func refresh() {
        guard libraryStore != nil else { return }
        observationToken &+= 1
        refreshAndTrack(expectedToken: observationToken)
    }
    private func refreshAndTrack(expectedToken: UInt64) {
        guard observationToken == expectedToken, let libraryStore else { return }
        let relay = observationRelay
        let next = withObservationTracking {
            snapshotBuildCount &+= 1
            return buildSnapshot(libraryStore)
        } onChange: { [weak relay] in
            relay?.dispatch(token: expectedToken)
        }
        if next != snapshot { snapshot = next }
    }
    private func handleTrackedInvalidation(expectedToken: UInt64) {
        guard observationToken == expectedToken else { return }
        observationToken &+= 1
        refreshAndTrack(expectedToken: observationToken)
    }
}

struct RootRuntimeSettingsSnapshot: Equatable {
    var appearanceMode: AppAppearanceMode = .system
    var showsTabBarLabels: Bool = LibraryStore.defaultShowsTabBarLabels
    var bottomScrollEdgeBlurEnabled: Bool = BottomScrollEdgeBlurPolicy.defaultIsEnabled
    var minimizesTabBarOnScroll = true
    var duoBarAxis: DuoBarAxisPreference = .horizontal
    var duoOuterBarAxis: DuoBarAxisPreference { duoBarAxis }
    var duoInnerBarAxis: DuoBarAxisPreference { duoBarAxis }
    var visibleRootTabs: [AppTab] = AppTab.defaultVisibleTabs
    var visibleHomePageOptions: [HomePageOption] = HomePageOption.defaultOrder
    var defaultHomePageOption: HomePageOption = HomePageOption.defaultDefaultPage
    var appTintColorHex: String = LibraryStore.defaultAppTintColorHex
    var appIconStyle: AppIconStyle = .defaultStyle
    var videoDetailActionButtonStyle: VideoDetailActionButtonStyle = .plain
    var showsVideoDetailActionCounts: Bool = LibraryStore.defaultShowsVideoDetailActionCounts
    var showsVideoCoverDurationBadges: Bool = VideoCoverDurationBadgeSettings.defaultIsEnabled
    var showsVideoCoverStats = false
    var videoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
    var padGridColumnDensity: PadGridColumnDensity = .defaultValue
    var nativePullRefreshSensitivity: NativePullRefreshSensitivity = LibraryStore.defaultNativePullRefreshSensitivity
    var visibleDynamicFeedKinds: [DynamicFeedKind] = DynamicFeedKind.defaultOrder
    var visibleDynamicFeedLayoutModes: [DynamicFeedLayoutMode] = DynamicFeedLayoutMode.defaultOrder
    var commentBodyCollapseLineLimit: Int = LibraryStore.defaultCommentBodyCollapseLineLimit
    var commentInlineReplyExpandThreshold: Int = LibraryStore.defaultCommentInlineReplyExpandThreshold
    var appTintColor: Color { AppThemeTintColor.color(for: appTintColorHex) }
    var appTintFillColor: Color { AppThemeTintColor.filledSurfaceColor(for: appTintColorHex) }
    var appSoftBadgeTextColor: Color { AppThemeTintColor.softBadgeTextColor(for: appTintColorHex) }
}

extension RootRuntimeSettingsSnapshot {
    @MainActor init(libraryStore: LibraryStore) {
        self.init(
            appearanceMode: libraryStore.appearanceMode,
            showsTabBarLabels: libraryStore.showsTabBarLabels,
            bottomScrollEdgeBlurEnabled: libraryStore.bottomScrollEdgeBlurEnabled,
            minimizesTabBarOnScroll: libraryStore.minimizesTabBarOnScroll,
            duoBarAxis: libraryStore.duoBarAxis,
            visibleRootTabs: libraryStore.visibleRootTabs,
            visibleHomePageOptions: libraryStore.visibleHomePageOptions,
            defaultHomePageOption: libraryStore.defaultHomePageOption,
            appTintColorHex: libraryStore.appTintColorHex,
            appIconStyle: libraryStore.appIconStyle,
            videoDetailActionButtonStyle: libraryStore.videoDetailActionButtonStyle,
            showsVideoDetailActionCounts: libraryStore.showsVideoDetailActionCounts,
            showsVideoCoverDurationBadges: libraryStore.showsVideoCoverDurationBadges,
            showsVideoCoverStats: libraryStore.showsVideoCoverStats,
            videoCoverAspectRatio: libraryStore.videoCoverAspectRatio,
            padGridColumnDensity: libraryStore.padGridColumnDensity,
            nativePullRefreshSensitivity: libraryStore.nativePullRefreshSensitivity,
            visibleDynamicFeedKinds: libraryStore.visibleDynamicFeedKinds,
            visibleDynamicFeedLayoutModes: libraryStore.visibleDynamicFeedLayoutModes,
            commentBodyCollapseLineLimit: libraryStore.commentBodyCollapseLineLimit,
            commentInlineReplyExpandThreshold: libraryStore.commentInlineReplyExpandThreshold)
    }
}

@MainActor final class RootRuntimeSettingsStore: RuntimeSettingsObserver<RootRuntimeSettingsSnapshot> {
    init() { super.init(initial: RootRuntimeSettingsSnapshot(), buildSnapshot: RootRuntimeSettingsSnapshot.init) }
    func currentSnapshot(fallback libraryStore: LibraryStore) -> RootRuntimeSettingsSnapshot {
        self.libraryStore != nil ? snapshot : RootRuntimeSettingsSnapshot(libraryStore: libraryStore)
    }
}

struct DynamicRuntimeSettingsSnapshot: Equatable {
    var dynamicFeedLayoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var visibleDynamicFeedKinds: [DynamicFeedKind] = DynamicFeedKind.defaultOrder
    var visibleDynamicFeedLayoutModes: [DynamicFeedLayoutMode] = DynamicFeedLayoutMode.defaultOrder
}

extension DynamicRuntimeSettingsSnapshot {
    @MainActor init(libraryStore: LibraryStore) {
        self.init(
            dynamicFeedLayoutMode: libraryStore.dynamicFeedLayoutMode,
            visibleDynamicFeedKinds: libraryStore.visibleDynamicFeedKinds,
            visibleDynamicFeedLayoutModes: libraryStore.visibleDynamicFeedLayoutModes)
    }
}

@MainActor final class DynamicRuntimeSettingsStore: RuntimeSettingsObserver<DynamicRuntimeSettingsSnapshot> {
    init(libraryStore: LibraryStore? = nil) {
        let initial = libraryStore.map(DynamicRuntimeSettingsSnapshot.init) ?? DynamicRuntimeSettingsSnapshot()
        super.init(initial: initial, buildSnapshot: DynamicRuntimeSettingsSnapshot.init)
        if let libraryStore { bind(libraryStore) }
    }
}

private struct VisibleRootTabsEnvironmentKey: EnvironmentKey {
    static let defaultValue: [AppTab] = AppTab.defaultVisibleTabs
}
private struct VisibleHomePageOptionsEnvironmentKey: EnvironmentKey {
    static let defaultValue: [HomePageOption] = HomePageOption.defaultOrder
}
private struct DefaultHomePageOptionEnvironmentKey: EnvironmentKey {
    static let defaultValue: HomePageOption = HomePageOption.defaultDefaultPage
}

extension EnvironmentValues {
    var visibleRootTabs: [AppTab] {
        get { self[VisibleRootTabsEnvironmentKey.self] }
        set { self[VisibleRootTabsEnvironmentKey.self] = newValue }
    }
    var visibleHomePageOptions: [HomePageOption] {
        get { self[VisibleHomePageOptionsEnvironmentKey.self] }
        set { self[VisibleHomePageOptionsEnvironmentKey.self] = newValue }
    }
    var defaultHomePageOption: HomePageOption {
        get { self[DefaultHomePageOptionEnvironmentKey.self] }
        set { self[DefaultHomePageOptionEnvironmentKey.self] = newValue }
    }
}

struct HomeRuntimeSettingsSnapshot: Equatable {
    var homeFeedLayout: HomeFeedLayout = LibraryStore.defaultHomeFeedLayout
}

@MainActor final class HomeRuntimeSettingsStore: RuntimeSettingsObserver<HomeRuntimeSettingsSnapshot> {
    init() {
        super.init(initial: HomeRuntimeSettingsSnapshot()) {
            HomeRuntimeSettingsSnapshot(homeFeedLayout: $0.homeFeedLayout)
        }
    }
    func currentSnapshot(fallback libraryStore: LibraryStore) -> HomeRuntimeSettingsSnapshot {
        self.libraryStore != nil ? snapshot : HomeRuntimeSettingsSnapshot(homeFeedLayout: libraryStore.homeFeedLayout)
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
    var portraitFeedControlsPinned = LibraryStore.defaultPortraitFeedControlsPinned
    var preferredVideoQuality: Int? = LibraryStore.defaultPreferredVideoQuality
    var effectivePlaybackCDNPreference: PlaybackCDNPreference = .automatic
    var minimizesTabBarOnScroll = true
    var bottomScrollEdgeBlurEnabled: Bool = BottomScrollEdgeBlurPolicy.defaultIsEnabled
    var duoBarAxis: DuoBarAxisPreference = .horizontal
    var hidesDuoVerticalRailDanmakuButton = false
    var defersVideoDetailSecondaryContent = true
    var defaultExpandDescriptionEnabled = LibraryStore.defaultVideoDetailDefaultExpandDescriptionEnabled
    var swipeTabSwitchEnabled = LibraryStore.defaultVideoDetailSwipeTabSwitchEnabled
    var defaultContentTab: VideoDetailContentTab = LibraryStore.defaultVideoDetailDefaultContentTab
    var portraitVideoDefaultStandardAspectEnabled =
        LibraryStore.defaultVideoDetailPortraitDefaultStandardAspectEnabled
    var showsActionCounts = LibraryStore.defaultShowsVideoDetailActionCounts
    var showsVideoDetailTags: Bool = LibraryStore.defaultShowsVideoDetailTags
    var usesCustomPlaybackControlsOverlay = true
    var commentBodyCollapseLineLimit = LibraryStore.defaultCommentBodyCollapseLineLimit
    var commentInlineReplyExpandThreshold = CommentInlineReplyExpandPolicy.defaultThreshold
    var allowsPictureInPictureController: Bool { pictureInPictureEnabled || autoPictureInPictureOnExitEnabled }
    var appTintColor: Color { AppThemeTintColor.color(for: appTintColorHex) }
    var appTintFillColor: Color { AppThemeTintColor.filledSurfaceColor(for: appTintColorHex) }
    var appSoftBadgeTextColor: Color { AppThemeTintColor.softBadgeTextColor(for: appTintColorHex) }
}

@MainActor final class VideoDetailRuntimeSettingsStore: RuntimeSettingsObserver<VideoDetailRuntimeSettingsSnapshot> {
    init() {
        super.init(initial: VideoDetailRuntimeSettingsSnapshot()) { store in
            _ = store.playbackCDNProbeSnapshot
            return VideoDetailRuntimeSettingsSnapshot(playerPerformanceOverlayEnabled: store.playerPerformanceOverlayEnabled,
                videoRotationFrameReportOverlayEnabled: store.videoRotationFrameReportOverlayEnabled,
                pictureInPictureEnabled: store.pictureInPictureEnabled,
                autoPictureInPictureOnExitEnabled: store.autoPictureInPictureOnExitEnabled,
                appTintColorHex: store.appTintColorHex, defaultPlaybackRate: store.defaultPlaybackRate,
                showsNetworkDiagnosticsButton: store.showsVideoDetailNetworkDiagnosticsButton,
                showsPinnedProgressBar: store.showsVideoDetailPinnedProgressBar,
                portraitFeedControlsPinned: store.portraitFeedControlsPinned,
                preferredVideoQuality: store.effectivePreferredVideoQuality,
                effectivePlaybackCDNPreference: store.effectivePlaybackCDNPreference,
                minimizesTabBarOnScroll: store.minimizesTabBarOnScroll,
                bottomScrollEdgeBlurEnabled: store.bottomScrollEdgeBlurEnabled,
                duoBarAxis: store.duoBarAxis,
                hidesDuoVerticalRailDanmakuButton: store.hidesDuoVerticalRailDanmakuButton,
                defersVideoDetailSecondaryContent: true,
                defaultExpandDescriptionEnabled: store.videoDetailDefaultExpandDescriptionEnabled,
                swipeTabSwitchEnabled: store.videoDetailSwipeTabSwitchEnabled,
                defaultContentTab: store.videoDetailDefaultContentTab,
                portraitVideoDefaultStandardAspectEnabled: store.videoDetailPortraitDefaultStandardAspectEnabled,
                showsActionCounts: store.showsVideoDetailActionCounts,
                showsVideoDetailTags: store.showsVideoDetailTags,
                usesCustomPlaybackControlsOverlay: store.usesCustomPlaybackControlsOverlay,
                commentBodyCollapseLineLimit: store.commentBodyCollapseLineLimit,
                commentInlineReplyExpandThreshold: store.commentInlineReplyExpandThreshold)
        }
    }
}

struct DynamicCommentsRuntimeSettingsSnapshot: Equatable {
    var blocksGoodsComments = true
    var blocksPinnedLotteryComments = false
    var blocksAtOnlyComments = false
    var blockedAtMentionLimit = 0
    var blockedCommentKeywords: [String] = []
    var blockedCommentAuthorMIDs: Set<Int64> = []
    var dynamicCommentHitAreaVisualizationExperimentEnabled = false
    var filterPolicy: BiliCommentFilterPolicy {
        BiliCommentFilterPolicy(blocksGoodsComments: blocksGoodsComments,
            blocksPinnedLotteryComments: blocksPinnedLotteryComments, blocksAtOnlyComments: blocksAtOnlyComments,
            blockedAtMentionLimit: blockedAtMentionLimit, blockedKeywords: blockedCommentKeywords,
            blockedAuthorMIDs: blockedCommentAuthorMIDs)
    }
}

extension DynamicCommentsRuntimeSettingsSnapshot {
    @MainActor init(libraryStore: LibraryStore) {
        self.init(blocksGoodsComments: libraryStore.blocksGoodsComments,
            blocksPinnedLotteryComments: libraryStore.blocksPinnedLotteryComments,
            blocksAtOnlyComments: libraryStore.blocksAtOnlyComments,
            blockedAtMentionLimit: libraryStore.blockedCommentAtLimit,
            blockedCommentKeywords: libraryStore.blockedCommentKeywords,
            blockedCommentAuthorMIDs: libraryStore.blockedCommentAuthorMIDs,
            dynamicCommentHitAreaVisualizationExperimentEnabled:
                libraryStore.dynamicCommentHitAreaVisualizationExperimentEnabled)
    }
}

@MainActor final class DynamicCommentsRuntimeSettingsStore:
    RuntimeSettingsObserver<DynamicCommentsRuntimeSettingsSnapshot>
{
    init(libraryStore: LibraryStore? = nil) {
        let initial = libraryStore.map(DynamicCommentsRuntimeSettingsSnapshot.init)
            ?? DynamicCommentsRuntimeSettingsSnapshot()
        super.init(initial: initial, buildSnapshot: DynamicCommentsRuntimeSettingsSnapshot.init)
        if let libraryStore { bind(libraryStore) }
    }
}

nonisolated enum SettingsBackupValue: Codable, Equatable, Sendable {
    case bool(Bool), int(Int), double(Double), string(String)
    case stringArray([String]), intArray([Int]), stringDictionary([String: String]), data(Data)
    init?(userDefaultsObject object: Any) {
        if let number = object as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { self = .bool(number.boolValue) }
            else if CFNumberIsFloatType(number) { self = .double(number.doubleValue) }
            else { self = .int(number.intValue) }
        } else if let v = object as? String {
            self = .string(v)
        } else if let v = object as? [String] {
            self = .stringArray(v)
        } else if let v = object as? [Int] {
            self = .intArray(v)
        } else if let v = object as? [String: String] {
            self = .stringDictionary(v)
        } else if let v = object as? Data {
            self = .data(v)
        } else { return nil }
    }
    var userDefaultsObject: Any {
        switch self {
        case .bool(let v): v
        case .int(let v): v
        case .double(let v): v
        case .string(let v): v
        case .stringArray(let v): v
        case .intArray(let v): v
        case .stringDictionary(let v): v
        case .data(let v): v
        }
    }
}

nonisolated struct SettingsBackupArchive: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    let schemaVersion: Int
    let exportedAt: Date
    let appVersion, buildNumber: String
    let entries: [String: SettingsBackupValue]
}

nonisolated enum SettingsBackupKeyFilter {
    private static let forbiddenTokens = ["cookie", "token", "session", "credential", "account", "auth", "buvid",
        "accesskey", "wbi", "deviceid", "draft", "cdnprobesnapshot", "progressbybvid", "watchlater", "warmcache",
        "snapshot", "selftest", "cursor", "exposure", "migration", "performance.sessions", "ui-tests"]
    static func isEligibleKey(_ key: String) -> Bool {
        guard key.hasPrefix("cc.bili.") else { return false }
        let lower = key.lowercased()
        return !forbiddenTokens.contains(where: lower.contains)
    }
}

nonisolated enum SettingsBackupServiceError: LocalizedError, Equatable {
    case unsupportedSchemaVersion(Int), emptyBackup, invalidJSON(String)
    var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let version): "不支持的备份格式版本（v\(version)），请更新应用后再试。"
        case .emptyBackup: "备份文件中没有可恢复的有效设置项。"
        case .invalidJSON(let message): "备份文件格式无效：\(message)"
        }
    }
}

nonisolated enum LocalBackupKind: String, Sendable {
    case settings
    case dailyPicks
}

nonisolated struct LocalBackupFileEntry: Identifiable, Equatable, Sendable {
    var id: String { url.standardizedFileURL.path }
    let url: URL
    let filename: String
    let modifiedAt: Date
    let fileSizeBytes: Int64
    let isInBackupsSubdirectory: Bool
}

nonisolated enum SettingsBackupService {
    static func exportArchive(from userDefaults: UserDefaults = .standard,
        appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
        buildNumber: String = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1",
        exportedAt: Date = Date()) -> SettingsBackupArchive {
        let entries = userDefaults.dictionaryRepresentation().reduce(into: [String: SettingsBackupValue]()) { acc,
            pair in
            if SettingsBackupKeyFilter.isEligibleKey(pair.key),
                let v = SettingsBackupValue(userDefaultsObject: pair.value) {
                acc[pair.key] = v
            }
        }
        return SettingsBackupArchive(schemaVersion: SettingsBackupArchive.currentSchemaVersion, exportedAt: exportedAt,
            appVersion: appVersion, buildNumber: buildNumber, entries: entries)
    }
    static func exportableEntryCount(in userDefaults: UserDefaults = .standard) -> Int {
        exportArchive(from: userDefaults).entries.count
    }
    static func encodeJSON(_ archive: SettingsBackupArchive) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }
    static func encodeJSONString(_ archive: SettingsBackupArchive) throws -> String {
        String(decoding: try encodeJSON(archive), as: UTF8.self)
    }
    static var allowedImportContentTypes: [UTType] {
        var types: [UTType] = [.json, .plainText, .utf8PlainText, .text, .data]
        if let jsonByExtension = UTType(filenameExtension: "json"), !types.contains(jsonByExtension) {
            types.insert(jsonByExtension, at: 1)
        }
        return types
    }

    static func strippingUTF8BOM(from data: Data) -> Data {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            return Data(data.dropFirst(3))
        }
        return data
    }

    static func decodeJSON(fromText text: String) throws -> SettingsBackupArchive {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SettingsBackupServiceError.invalidJSON("剪贴板中没有可恢复的备份文本")
        }
        return try decodeJSON(Data(trimmed.utf8))
    }

    static func decodeJSON(_ data: Data) throws -> SettingsBackupArchive {
        let normalizedData = strippingUTF8BOM(from: data)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive: SettingsBackupArchive
        do { archive = try decoder.decode(SettingsBackupArchive.self, from: normalizedData) } catch {
            throw SettingsBackupServiceError.invalidJSON(error.localizedDescription)
        }
        guard (1...SettingsBackupArchive.currentSchemaVersion).contains(archive.schemaVersion) else {
            throw SettingsBackupServiceError.unsupportedSchemaVersion(archive.schemaVersion)
        }
        return archive
    }
    static func readBackupData(from url: URL) throws -> Data {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var readResult: Result<Data, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            readResult = Result { try Data(contentsOf: coordinatedURL) }
        }
        if case .success(let data) = readResult {
            return data
        }
        if let directData = try? Data(contentsOf: url) {
            return directData
        }
        if case .failure(let readError) = readResult {
            throw readError
        }
        if let coordinationError {
            throw coordinationError
        }
        return try Data(contentsOf: url)
    }
    @discardableResult static func importArchive(_ archive: SettingsBackupArchive,
        into userDefaults: UserDefaults = .standard) throws -> Int {
        guard (1...SettingsBackupArchive.currentSchemaVersion).contains(archive.schemaVersion) else {
            throw SettingsBackupServiceError.unsupportedSchemaVersion(archive.schemaVersion)
        }
        var appliedCount = 0
        for (key, value) in archive.entries where SettingsBackupKeyFilter.isEligibleKey(key) {
            userDefaults.set(value.userDefaultsObject, forKey: key)
            appliedCount += 1
        }
        guard appliedCount > 0 else { throw SettingsBackupServiceError.emptyBackup }
        return appliedCount
    }
    static func defaultExportFilename(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "ccswift-settings-\(formatter.string(from: date)).json"
    }

    static func localBackupsDirectoryURL(
        baseDocumentsURL: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL? {
        (baseDocumentsURL ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask).first)?
            .appendingPathComponent("Backups", isDirectory: true)
    }

    @discardableResult
    static func saveLocalBackup(
        data: Data,
        filename: String,
        baseDocumentsURL: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        guard let directoryURL = localBackupsDirectoryURL(baseDocumentsURL: baseDocumentsURL, fileManager: fileManager)
        else {
            throw CocoaError(.fileNoSuchFile)
        }
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let sanitized = URL(fileURLWithPath: filename).lastPathComponent
        let resolvedFilename = sanitized.isEmpty ? "backup.json" : sanitized
        let baseURL = directoryURL.appendingPathComponent(resolvedFilename)
        let ext = baseURL.pathExtension
        let stem = baseURL.deletingPathExtension().lastPathComponent

        var candidateURL = baseURL
        var suffix = 2
        while fileManager.fileExists(atPath: candidateURL.path) {
            let nextName = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
            candidateURL = directoryURL.appendingPathComponent(nextName)
            suffix += 1
        }
        try data.write(to: candidateURL, options: .atomic)
        return candidateURL
    }

    static func listLocalBackupFiles(
        kind: LocalBackupKind,
        baseDocumentsURL: URL? = nil,
        fileManager: FileManager = .default
    ) -> [LocalBackupFileEntry] {
        guard let docsURL = baseDocumentsURL ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
        else {
            return []
        }
        let backupsURL = docsURL.appendingPathComponent("Backups", isDirectory: true)
        let resourceKeys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        var seenPaths = Set<String>()
        var entries: [LocalBackupFileEntry] = []

        for (directoryURL, isInSubdirectory) in [(backupsURL, true), (docsURL, false)] {
            guard let urls = try? fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: Array(resourceKeys),
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in urls {
                let standardizedPath = url.standardizedFileURL.path
                guard !seenPaths.contains(standardizedPath) else { continue }
                guard let values = try? url.resourceValues(forKeys: resourceKeys),
                    values.isRegularFile == true
                else { continue }

                let name = url.lastPathComponent
                let ext = url.pathExtension.lowercased()
                let isSupportedFile =
                    ext == "json"
                    || (ext.isEmpty
                        && (name.hasPrefix("ccswift-settings-") || name.hasPrefix("cilicili-daily-picks-backup-")))
                guard isSupportedFile else { continue }

                let matchesKind: Bool
                switch kind {
                case .settings:
                    matchesKind = !name.hasPrefix("cilicili-daily-picks-backup")
                case .dailyPicks:
                    if name.hasPrefix("cilicili-daily-picks-backup") {
                        matchesKind = true
                    } else if name.hasPrefix("ccswift-settings-") {
                        matchesKind = false
                    } else if let handle = try? FileHandle(forReadingFrom: url) {
                        defer { try? handle.close() }
                        let prefixData = (try? handle.read(upToCount: 1024)) ?? Data()
                        let prefixText = String(decoding: prefixData, as: UTF8.self)
                        matchesKind = prefixText.contains("\"weeklyReports\"") || prefixText.contains("\"formatVersion\"")
                    } else {
                        matchesKind = false
                    }
                }
                guard matchesKind else { continue }

                seenPaths.insert(standardizedPath)
                entries.append(
                    LocalBackupFileEntry(
                        url: url,
                        filename: name,
                        modifiedAt: values.contentModificationDate ?? .distantPast,
                        fileSizeBytes: Int64(values.fileSize ?? 0),
                        isInBackupsSubdirectory: isInSubdirectory
                    )
                )
            }
        }

        return entries.sorted { lhs, rhs in
            if lhs.modifiedAt != rhs.modifiedAt {
                return lhs.modifiedAt > rhs.modifiedAt
            }
            return lhs.filename > rhs.filename
        }
    }

    static func deleteLocalBackup(at url: URL, fileManager: FileManager = .default) throws {
        try fileManager.removeItem(at: url)
    }

    static func parseProvisioningBundleIDMismatch(
        provisioningData: Data,
        bundleIdentifier: String?
    ) -> (bundleID: String, profileAppID: String)? {
        guard let bundleID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleID.isEmpty else {
            return nil
        }
        guard let startRange = provisioningData.range(of: Data("<plist".utf8)),
            let endRange = provisioningData.range(of: Data("</plist>".utf8), in: startRange.lowerBound..<provisioningData.endIndex)
        else { return nil }

        let plistData = provisioningData[startRange.lowerBound..<endRange.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)
            as? [String: Any],
            let entitlements = plist["Entitlements"] as? [String: Any],
            let profileAppID = entitlements["application-identifier"] as? String,
            let dotIndex = profileAppID.firstIndex(of: ".")
        else { return nil }

        let pattern = String(profileAppID[profileAppID.index(after: dotIndex)...])
        guard !pattern.isEmpty else { return nil }

        if pattern.contains("*") {
            let parts = pattern.split(separator: "*", maxSplits: 1, omittingEmptySubsequences: false)
            let prefix = String(parts[0])
            let suffix = parts.count > 1 ? String(parts[1]) : ""
            if bundleID.hasPrefix(prefix) && bundleID.hasSuffix(suffix) {
                return nil
            }
            return (bundleID, profileAppID)
        }
        return pattern == bundleID ? nil : (bundleID, profileAppID)
    }

    static func provisioningBundleIDMismatchInfo(bundle: Bundle = .main) -> (bundleID: String, profileAppID: String)? {
        guard let profileURL = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
            let data = try? Data(contentsOf: profileURL)
        else { return nil }
        return parseProvisioningBundleIDMismatch(provisioningData: data, bundleIdentifier: bundle.bundleIdentifier)
    }
}

@MainActor final class BackupDocumentPickerPresenter: NSObject, UIDocumentPickerDelegate {
    static let shared = BackupDocumentPickerPresenter()

    enum ImportOutcome {
        case data(Data, filename: String)
        case cancelled
        case failed(Error)
    }

    private var activeImportCompletion: ((ImportOutcome) -> Void)?
    private weak var activePicker: UIDocumentPickerViewController?

    private override init() {
        super.init()
    }

    private func topMostPresenter() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene =
            scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
        let keyWindow =
            activeScene?.windows.first(where: \.isKeyWindow)
            ?? activeScene?.windows.first
        guard var top = keyWindow?.rootViewController else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        return top
    }

    func presentImportPicker(
        contentTypes: [UTType] = SettingsBackupService.allowedImportContentTypes,
        completion: @escaping (ImportOutcome) -> Void
    ) {
        if let staleCompletion = activeImportCompletion, activePicker == nil {
            activeImportCompletion = nil
            staleCompletion(.cancelled)
        }
        guard let presenter = topMostPresenter() else {
            completion(.failed(SettingsBackupServiceError.invalidJSON("当前无法打开文件选择器，请重试")))
            return
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = self
        activeImportCompletion = completion
        activePicker = picker
        presenter.present(picker, animated: true)
    }

    func presentShareExport(fileURL: URL, completion: ((Bool) -> Void)? = nil) {
        guard let presenter = topMostPresenter() else {
            completion?(false)
            return
        }
        let controller = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.minY + 60, width: 1, height: 1)
            popover.permittedArrowDirections = .any
        }
        controller.completionWithItemsHandler = { _, completed, _, _ in
            completion?(completed)
        }
        presenter.present(controller, animated: true)
    }

    private func deliverAfterDismissal(_ controller: UIDocumentPickerViewController, outcome: ImportOutcome) {
        let completion = activeImportCompletion
        activeImportCompletion = nil
        activePicker = nil
        guard let completion else { return }

        if let coordinator = controller.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { _ in
                DispatchQueue.main.async { completion(outcome) }
            }
        } else if controller.presentingViewController != nil && !controller.isBeingDismissed {
            controller.dismiss(animated: true) { completion(outcome) }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                completion(outcome)
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else {
            deliverAfterDismissal(controller, outcome: .cancelled)
            return
        }
        let outcome: ImportOutcome
        do {
            let data: Data
            if let direct = try? Data(contentsOf: url) {
                data = direct
            } else {
                data = try SettingsBackupService.readBackupData(from: url)
            }
            outcome = .data(data, filename: url.lastPathComponent)
        } catch {
            outcome = .failed(error)
        }
        deliverAfterDismissal(controller, outcome: outcome)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        deliverAfterDismissal(controller, outcome: .cancelled)
    }
}

struct SettingsBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { SettingsBackupService.allowedImportContentTypes }
    static var writableContentTypes: [UTType] { [.json] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { self.data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

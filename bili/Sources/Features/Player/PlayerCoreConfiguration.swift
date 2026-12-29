import Combine
import Foundation
import os

typealias DashStream = DASHStream

nonisolated final class PlaybackStandardDefaultsPolicyCache: Sendable {
    static let shared = PlaybackStandardDefaultsPolicyCache()
    private struct State: Sendable {
        var generation: UInt64 = 0
        var videoCodecPreference: VideoCodecPreference?
        var forceHardwareDecode: Bool?
        var prefersBackupAudioURL: Bool?
        var cacheHitCount: Int = 0
        var cacheMissCount: Int = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private nonisolated(unsafe) let didChangeObserver: NSObjectProtocol
    private init() {
        let state = self.state
        didChangeObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil
        ) { _ in
            state.withLock { s in
                s.generation &+= 1
                s.videoCodecPreference = nil
                s.forceHardwareDecode = nil
                s.prefersBackupAudioURL = nil
            }
        }
    }
    deinit {
        NotificationCenter.default.removeObserver(didChangeObserver)
    }
    func videoCodecPreference(compute: () -> VideoCodecPreference) -> VideoCodecPreference {
        let (cached, generation) = state.withLock { s -> (VideoCodecPreference?, UInt64) in
            if let cached = s.videoCodecPreference {
                s.cacheHitCount += 1
                return (cached, s.generation)
            }
            s.cacheMissCount += 1
            return (nil, s.generation)
        }
        if let cached { return cached }
        let value = compute()
        state.withLock { s in
            if s.generation == generation { s.videoCodecPreference = value }
        }
        return value
    }
    func forceHardwareDecode(compute: () -> Bool) -> Bool {
        let (cached, generation) = state.withLock { s -> (Bool?, UInt64) in
            if let cached = s.forceHardwareDecode {
                s.cacheHitCount += 1
                return (cached, s.generation)
            }
            s.cacheMissCount += 1
            return (nil, s.generation)
        }
        if let cached { return cached }
        let value = compute()
        state.withLock { s in
            if s.generation == generation { s.forceHardwareDecode = value }
        }
        return value
    }
    func prefersBackupAudioURL(compute: () -> Bool) -> Bool {
        let (cached, generation) = state.withLock { s -> (Bool?, UInt64) in
            if let cached = s.prefersBackupAudioURL {
                s.cacheHitCount += 1
                return (cached, s.generation)
            }
            s.cacheMissCount += 1
            return (nil, s.generation)
        }
        if let cached { return cached }
        let value = compute()
        state.withLock { s in
            if s.generation == generation { s.prefersBackupAudioURL = value }
        }
        return value
    }
    func invalidateVideoCodecPreference() {
        state.withLock { s in
            s.generation &+= 1
            s.videoCodecPreference = nil
        }
    }
    func invalidateForceHardwareDecode() {
        state.withLock { s in
            s.generation &+= 1
            s.forceHardwareDecode = nil
        }
    }
    func invalidatePrefersBackupAudioURL() {
        state.withLock { s in
            s.generation &+= 1
            s.prefersBackupAudioURL = nil
        }
    }
    func invalidateAll() {
        state.withLock { s in
            s.generation &+= 1
            s.videoCodecPreference = nil
            s.forceHardwareDecode = nil
            s.prefersBackupAudioURL = nil
        }
    }
    var cacheStatsForTesting: (hits: Int, misses: Int) {
        state.withLock { ($0.cacheHitCount, $0.cacheMissCount) }
    }
}

struct VideoCodecPreference: Identifiable, Codable, Equatable, Sendable {
    nonisolated static let storageKey = "cc.bili.playback.videoCodecPreference.v1"
    nonisolated static let preferAV1 = VideoCodecPreference(codecOrder: [.av1, .hevc, .h264])
    nonisolated static let fallbackWithoutAV1 = VideoCodecPreference(codecOrder: [.hevc, .h264])
    nonisolated static let forceHEVC = VideoCodecPreference(codecOrder: [.hevc])
    nonisolated static let forceH264 = VideoCodecPreference(codecOrder: [.h264])
    private nonisolated static let fallbackCodecOrder: [VideoCodecFamily] = [.hevc, .h264]
    nonisolated static func defaultPreference(supportsAV1Decode: Bool) -> VideoCodecPreference {
        supportsAV1Decode ? preferAV1 : fallbackWithoutAV1
    }
    nonisolated static var defaultValue: VideoCodecPreference {
        defaultPreference(supportsAV1Decode: PlaybackCodecPolicy.canDecodeAV1)
    }
    nonisolated static var auto: VideoCodecPreference { defaultValue }
    nonisolated let codecOrder: [VideoCodecFamily]
    nonisolated init(codecOrder: [VideoCodecFamily]) {
        var seen = Set<VideoCodecFamily>()
        let normalized = codecOrder.filter { $0 != .unknown && seen.insert($0).inserted }
        self.codecOrder = normalized.isEmpty ? Self.fallbackCodecOrder : normalized
    }
    nonisolated var id: String { rawValue }
    nonisolated var rawValue: String { codecOrder.map(\.storageToken).joined(separator: ",") }
    nonisolated var title: String {
        if codecOrder.count == 1, let codec = codecOrder.first { return "仅 \(codec.title)" }
        return codecOrder.map(\.title).joined(separator: " → ")
    }
    nonisolated var detail: String { "按 \(codecOrder.map(\.title).joined(separator: "、")) 的顺序自动选择；关闭的编码不会参与播放。" }
    nonisolated var forcedCodecFamily: VideoCodecFamily? { codecOrder.count == 1 ? codecOrder.first : nil }
    nonisolated var forcedUnavailableMessage: String? {
        forcedCodecFamily.map { "当前视频没有可硬解 \($0.title) 播放地址，可在设置中启用其他编码。" }
    }
    nonisolated static func stored(
        in userDefaults: UserDefaults = .standard, supportsAV1Decode: Bool = PlaybackCodecPolicy.canDecodeAV1
    ) -> VideoCodecPreference {
        if userDefaults === UserDefaults.standard, supportsAV1Decode == PlaybackCodecPolicy.canDecodeAV1 {
            return PlaybackStandardDefaultsPolicyCache.shared.videoCodecPreference {
                loadStoredUncached(in: userDefaults, supportsAV1Decode: supportsAV1Decode)
            }
        }
        return loadStoredUncached(in: userDefaults, supportsAV1Decode: supportsAV1Decode)
    }
    nonisolated static func invalidateStandardCache() {
        PlaybackStandardDefaultsPolicyCache.shared.invalidateVideoCodecPreference()
    }
    nonisolated private static func loadStoredUncached(
        in userDefaults: UserDefaults, supportsAV1Decode: Bool
    ) -> VideoCodecPreference {
        guard let rawValue = userDefaults.string(forKey: storageKey) else {
            return defaultPreference(supportsAV1Decode: supportsAV1Decode)
        }
        let storedPreference: VideoCodecPreference
        switch rawValue {
        case "auto": storedPreference = defaultPreference(supportsAV1Decode: supportsAV1Decode)
        case "forceAV1", "preferAV1": storedPreference = .preferAV1
        case "forceHEVC": storedPreference = .forceHEVC
        case "forceH264": storedPreference = .forceH264
        default:
            let parsed = rawValue.split(separator: ",").compactMap { VideoCodecFamily(storageToken: String($0)) }
            storedPreference = parsed.isEmpty
                ? defaultPreference(supportsAV1Decode: supportsAV1Decode) : VideoCodecPreference(codecOrder: parsed)
        }
        let resolvedPreference = storedPreference.resolved(supportsAV1Decode: supportsAV1Decode)
        if rawValue != resolvedPreference.rawValue { userDefaults.set(resolvedPreference.rawValue, forKey: storageKey) }
        return resolvedPreference
    }
    nonisolated var isAvailableOnCurrentDevice: Bool { !codecOrder.contains(.av1) || PlaybackCodecPolicy.canDecodeAV1 }
    nonisolated func resolved(supportsAV1Decode: Bool) -> VideoCodecPreference {
        guard !supportsAV1Decode, codecOrder.contains(.av1) else { return self }
        let filtered = codecOrder.filter { $0 != .av1 }
        return VideoCodecPreference(codecOrder: filtered.isEmpty ? Self.fallbackCodecOrder : filtered)
    }
    nonisolated var resolvedForCurrentDevice: VideoCodecPreference {
        resolved(supportsAV1Decode: PlaybackCodecPolicy.canDecodeAV1)
    }
}

enum VideoCodecFamily: Int, CaseIterable, Codable, Identifiable, Sendable {
    case unknown = 0, h264 = 1, hevc = 2, av1 = 3
    nonisolated var id: Int { rawValue }
    nonisolated static let configurableCases: [VideoCodecFamily] = [.av1, .hevc, .h264]
    nonisolated var isAvailableOnCurrentDevice: Bool { self != .av1 || PlaybackCodecPolicy.canDecodeAV1 }
    nonisolated var title: String {
        switch self {
        case .unknown: "Unknown"
        case .h264: "H.264"
        case .hevc: "HEVC"
        case .av1: "AV1"
        }
    }
    nonisolated var storageToken: String {
        switch self {
        case .unknown: "unknown"
        case .h264: "h264"
        case .hevc: "hevc"
        case .av1: "av1"
        }
    }
    nonisolated init?(storageToken: String) {
        switch storageToken.lowercased() {
        case "h264", "avc", "avc1": self = .h264
        case "hevc", "hvc1", "hev1": self = .hevc
        case "av1", "av01": self = .av1
        default: return nil
        }
    }
    nonisolated var systemImage: String {
        switch self {
        case .unknown: "questionmark.square"
        case .h264: "rectangle.compress.vertical"
        case .hevc: "rectangle.stack"
        case .av1: "sparkles.tv"
        }
    }
    nonisolated var detail: String {
        switch self {
        case .unknown: "未知编码"
        case .h264: "兼容性最好，通常文件更大。"
        case .hevc: "画质和体积均衡，Apple 设备硬解成熟。"
        case .av1: PlaybackCodecPolicy.canDecodeAV1 ? "压缩效率更高，当前设备支持硬解。" : "当前设备不支持 AV1 硬解，已自动关闭。"
        }
    }
}

nonisolated enum DashStreamDispatcher {
    static func selectBestStream(from streams: [DashStream], preference: VideoCodecPreference,
        supportsAV1HardwareDecode: Bool = PlaybackCodecPolicy.canDecodeAV1) -> DashStream? {
        let enabledFamilies = Set(preference.codecOrder)
        let playableStreams = streams.enumerated().filter { _, stream in
            stream.url != nil && (stream.videoCodecFamily != .av1 || supportsAV1HardwareDecode)
                && enabledFamilies.contains(stream.videoCodecFamily)
        }
        let codecOrder = preference.codecOrder
        return playableStreams.min { lhs, rhs in
            rankingKey(for: lhs.element, originalIndex: lhs.offset, codecOrder: codecOrder)
                < rankingKey(for: rhs.element, originalIndex: rhs.offset, codecOrder: codecOrder)
        }?.element
    }
    private static func rankingKey(for stream: DashStream, originalIndex: Int, codecOrder: [VideoCodecFamily]
    ) -> (Int, Int, Int, Int, Int) {
        (codecOrder.firstIndex(of: stream.videoCodecFamily) ?? codecOrder.count,
            stream.isDolbyVisionVideoCodec ? 1 : 0, stream.isHardwareDecodingCompatibleVideo ? 0 : 1,
            -(stream.bandwidth ?? 0), originalIndex)
    }
}

enum PlaybackHardwareDecodePolicy {
    nonisolated static let storageKey = "cc.bili.playback.forceHardwareDecode.v1"
    nonisolated static let defaultValue = true
    nonisolated static func stored(in userDefaults: UserDefaults = .standard) -> Bool {
        if userDefaults === UserDefaults.standard {
            return PlaybackStandardDefaultsPolicyCache.shared.forceHardwareDecode {
                userDefaults.object(forKey: storageKey) as? Bool ?? defaultValue
            }
        }
        return userDefaults.object(forKey: storageKey) as? Bool ?? defaultValue
    }
    nonisolated static func invalidateStandardCache() {
        PlaybackStandardDefaultsPolicyCache.shared.invalidateForceHardwareDecode()
    }
}

enum PlaybackAudioURLPolicy {
    nonisolated static let storageKey = "cc.bili.playback.prefersBackupAudioURL.v1"
    nonisolated static let defaultValue = false
    nonisolated static func stored(in userDefaults: UserDefaults = .standard) -> Bool {
        if userDefaults === UserDefaults.standard {
            return PlaybackStandardDefaultsPolicyCache.shared.prefersBackupAudioURL {
                userDefaults.object(forKey: storageKey) as? Bool ?? defaultValue
            }
        }
        return userDefaults.object(forKey: storageKey) as? Bool ?? defaultValue
    }
    nonisolated static func invalidateStandardCache() {
        PlaybackStandardDefaultsPolicyCache.shared.invalidatePrefersBackupAudioURL()
    }
}

extension DASHStream {
    nonisolated init(
        id: Int?, url: URL, backupURLs: [URL] = [], bandwidth: Int? = nil, codecs: String?, codecid: Int? = nil,
        width: Int? = nil, height: Int? = nil, frameRate: String? = nil, mimeType: String? = nil,
        segmentBase: DASHSegmentBase? = nil) {
        self.id = id
        self.baseURL = url.absoluteString
        self.backupURL = backupURLs.map(\.absoluteString)
        self.bandwidth = bandwidth
        self.codecs = codecs
        self.codecid = codecid
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.mimeType = mimeType
        self.segmentBase = segmentBase
    }
    nonisolated var url: URL? { playURL }
    nonisolated var videoCodecFamily: VideoCodecFamily {
        isAV1VideoCodec ? .av1 : isHEVCVideoCodec ? .hevc : isAVCVideoCodec ? .h264 : .unknown
    }
}

@MainActor final class PlayerSettings: ObservableObject {
    static let shared = PlayerSettings()
    @Published private(set) var videoCodecPreference: VideoCodecPreference
    @Published private(set) var forceHardwareDecodeEnabled: Bool
    private let userDefaults: UserDefaults
    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.videoCodecPreference = VideoCodecPreference.stored(in: userDefaults)
        self.forceHardwareDecodeEnabled = PlaybackHardwareDecodePolicy.stored(in: userDefaults)
    }
    func setVideoCodecPreference(_ preference: VideoCodecPreference) {
        let resolvedPreference = preference.resolvedForCurrentDevice
        guard videoCodecPreference != resolvedPreference
                || userDefaults.string(forKey: VideoCodecPreference.storageKey) != resolvedPreference.rawValue
        else { return }
        videoCodecPreference = resolvedPreference
        userDefaults.set(resolvedPreference.rawValue, forKey: VideoCodecPreference.storageKey)
        if userDefaults === UserDefaults.standard { VideoCodecPreference.invalidateStandardCache() }
    }
    func setForceHardwareDecodeEnabled(_ isEnabled: Bool) {
        guard forceHardwareDecodeEnabled != isEnabled
                || PlaybackHardwareDecodePolicy.stored(in: userDefaults) != isEnabled else { return }
        forceHardwareDecodeEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: PlaybackHardwareDecodePolicy.storageKey)
        if userDefaults === UserDefaults.standard { PlaybackHardwareDecodePolicy.invalidateStandardCache() }
    }
    func reload() {
        videoCodecPreference = VideoCodecPreference.stored(in: userDefaults)
        forceHardwareDecodeEnabled = PlaybackHardwareDecodePolicy.stored(in: userDefaults)
    }
}

@MainActor protocol VideoPlayerProtocol: AnyObject {}

@MainActor final class AVPlayerAdapter: VideoPlayerProtocol {}

@MainActor final class CoreVideoPlayerManager {
    static let shared = CoreVideoPlayerManager()
    func makePlayer() -> VideoPlayerProtocol { AVPlayerAdapter() }
    func makeRenderingEngine() -> PlayerRenderingEngine { AVPlayerHLSBridgeEngine() }
    nonisolated static func selectBestStream(from streams: [DashStream], preference: VideoCodecPreference,
        supportsAV1HardwareDecode: Bool = PlaybackCodecPolicy.canDecodeAV1) -> DashStream? {
        DashStreamDispatcher.selectBestStream(
            from: streams, preference: preference, supportsAV1HardwareDecode: supportsAV1HardwareDecode)
    }
}

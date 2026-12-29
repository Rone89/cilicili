import Combine
import CoreMedia
import CryptoKit
import Foundation
import Network
import QuartzCore
import UIKit
import VideoToolbox
import os

nonisolated struct PlaybackEnvironment: Sendable {
    enum NetworkClass: String, Sendable, Equatable {
        case wifi, cellular, constrained, unknown
    }
    enum ThermalPressure: Int, Sendable, Equatable {
        case nominal, fair, elevated, critical
    }
    let networkClass: NetworkClass
    let isLowPowerModeEnabled, isThermallyConstrained: Bool
    let thermalPressure: ThermalPressure
    nonisolated static var current: PlaybackEnvironment {
        let pressure: ThermalPressure =
            switch ProcessInfo.processInfo.thermalState {
            case .nominal: .nominal
            case .fair: .fair
            case .serious: .elevated
            case .critical: .critical
            @unknown default: .nominal
            }
        return PlaybackEnvironment(networkClass: NetworkPathSnapshot.shared.currentNetworkClass,
            isLowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled,
            isThermallyConstrained: pressure.rawValue >= ThermalPressure.elevated.rawValue, thermalPressure: pressure)
    }
    nonisolated var isThermallyElevated: Bool { thermalPressure.rawValue >= ThermalPressure.fair.rawValue }
    nonisolated var shouldPreferConservativePlayback: Bool {
        isLowPowerModeEnabled || isThermallyConstrained || networkClass == .cellular || networkClass == .constrained
    }
    nonisolated var preferredForwardBufferDuration: TimeInterval {
        switch networkClass {
        case .constrained: 3.0
        case .cellular: (isLowPowerModeEnabled || isThermallyConstrained) ? 4.0 : 6.0
        case .wifi: shouldPreferConservativePlayback ? 5.0 : 10.0
        case .unknown: shouldPreferConservativePlayback ? 4.5 : 8.0
        }
    }
    nonisolated var separatedTrackForwardBufferDuration: TimeInterval {
        switch networkClass {
        case .constrained: 3.5
        case .cellular: (isLowPowerModeEnabled || isThermallyConstrained) ? 5.0 : 8.0
        case .wifi: shouldPreferConservativePlayback ? 6.0 : 12.0
        case .unknown: shouldPreferConservativePlayback ? 5.0 : 9.0
        }
    }
    nonisolated var startupForwardBufferDuration: TimeInterval {
        switch networkClass {
        case .wifi: shouldPreferConservativePlayback ? 0.10 : 0.06
        case .unknown: shouldPreferConservativePlayback ? 0.12 : 0.08
        case .cellular: (isLowPowerModeEnabled || isThermallyConstrained) ? 0.14 : 0.09
        case .constrained: 0.14
        }
    }
    nonisolated var highRateForwardBufferDuration: TimeInterval { shouldPreferConservativePlayback ? 10.0 : 18.0 }
    nonisolated var maxBufferDuration: TimeInterval { shouldPreferConservativePlayback ? 12.0 : 24.0 }
    nonisolated var preferredPlayURLStartupGrace: UInt64 {
        switch networkClass {
        case .wifi: 180_000_000
        case .unknown: 140_000_000
        case .cellular, .constrained: 80_000_000
        }
    }
    /// Longer join window for an already-in-flight press/tap `VideoPreloadCenter` PlayURL task so we do not
    /// discard a 90%-finished ~200ms (Wi-Fi) / ~360ms (Cellular) request only to pay a full second RTT.
    nonisolated var preferredPendingPlayURLJoinGrace: UInt64 {
        switch networkClass {
        case .wifi: 420_000_000
        case .unknown: 300_000_000
        case .cellular: 520_000_000
        case .constrained: 260_000_000
        }
    }
    nonisolated var preferredCloudHistoryStartupGrace: UInt64 {
        switch networkClass {
        case .wifi: 150_000_000
        case .unknown: 120_000_000
        case .cellular, .constrained: 80_000_000
        }
    }
    nonisolated var diagnosticSummary: String {
        let networkTitle =
            switch networkClass {
            case .wifi: "Wi-Fi"
            case .cellular: "蜂窝网络"
            case .constrained: "受限网络"
            case .unknown: "未知网络"
            }
        var parts = [networkTitle]
        if isLowPowerModeEnabled { parts.append("省电") }
        if isThermallyConstrained { parts.append("温控") } else if isThermallyElevated { parts.append("温热") }
        if shouldPreferConservativePlayback { parts.append("保守") }
        return parts.joined(separator: " · ")
    }
}

extension PlaybackEnvironment.NetworkClass {
    nonisolated var performanceSampleKey: String { rawValue }
}

nonisolated enum AV1HardwareDecodeProbeResult: Equatable, Sendable {
    case supported, unsupported, simulator
    var isSupported: Bool { self == .supported }
    var settingsStatusTitle: String {
        switch self {
        case .supported: "可用"
        case .unsupported: "不支持"
        case .simulator: "模拟器"
        }
    }
    var detail: String {
        switch self {
        case .supported: "系统已确认此设备支持 AV1 硬解。首选编码中可以选择“优先 AV1”，没有 AV1 视频流时会自动降级。"
        case .unsupported: "系统未报告 AV1 硬解能力。为避免软件解码造成耗电、发热或卡顿，应用不会提供 AV1 播放选项。"
        case .simulator: "iOS 模拟器不提供可用的 AV1 硬解能力。请在真机上检测。"
        }
    }
}

nonisolated enum PlaybackCodecPolicy {
    nonisolated static let av1HardwareDecodeProbe: AV1HardwareDecodeProbeResult = {
        #if targetEnvironment(simulator)
            .simulator
        #else
            VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) ? .supported : .unsupported
        #endif
    }()
    nonisolated static let canDecodeAV1: Bool = av1HardwareDecodeProbe.isSupported
    nonisolated static let canDecodeHEVC: Bool = {
        #if targetEnvironment(simulator)
            true
        #else
            VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
        #endif
    }()
    nonisolated static let canDecodeHDRVideo: Bool = {
        #if targetEnvironment(simulator)
            false
        #else
            canDecodeHEVC
        #endif
    }()
    nonisolated static func canDecode(dynamicRange: BiliVideoDynamicRange) -> Bool {
        dynamicRange == .sdr ? true : canDecodeHDRVideo
    }
    nonisolated static func unsupportedDynamicRangeReason(for dynamicRange: BiliVideoDynamicRange) -> String? {
        guard !canDecode(dynamicRange: dynamicRange) else { return nil }
        #if targetEnvironment(simulator)
            return "模拟器暂不支持 HDR/Dolby"
        #else
            return "当前设备暂不可播"
        #endif
    }
    nonisolated static var requiresHEVCPlayback: Bool { true }
    nonisolated static var allowsNonHEVCHardwareFallback: Bool { true }
    nonisolated static var requiresAACAudioPlayback: Bool { true }
}

nonisolated final class NetworkPathSnapshot: Sendable {
    private struct State: Sendable {
        var cachedClass: PlaybackEnvironment.NetworkClass = .unknown
        var cachedUsesCellular = false
        var cachedNetworkUnavailable: Bool?
        var cachedPathStatus: String = "unknown"
        var primaryUnavailable: Bool?
        var primaryHasPhysicalInterface = false
        var physicalUnavailable: [String: Bool] = [:]
        #if DEBUG
            var cachedDiagnosticsFlags: (isConstrained: Bool, isExpensive: Bool)?
        #endif
        func resolvedUnavailable() -> Bool? {
            PlaybackConnectivityPolicy.isUnavailable(primary: primaryUnavailable,
                primaryHasPhysicalInterface: primaryHasPhysicalInterface, wifi: physicalUnavailable["wifi"],
                cellular: physicalUnavailable["cellular"], wired: physicalUnavailable["wired"])
        }
    }
    nonisolated static let shared = NetworkPathSnapshot()
    nonisolated private let monitor = NWPathMonitor()
    nonisolated private let wifiMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
    nonisolated private let cellularMonitor = NWPathMonitor(requiredInterfaceType: .cellular)
    nonisolated private let wiredMonitor = NWPathMonitor(requiredInterfaceType: .wiredEthernet)
    nonisolated private let queue = DispatchQueue(label: "cc.bili.network-path")
    nonisolated private let state = OSAllocatedUnfairLock(initialState: State())
    #if DEBUG
        nonisolated var recoveryDiagnosticsFlags: (isConstrained: Bool, isExpensive: Bool)? {
            state.withLock { $0.cachedDiagnosticsFlags }
        }
    #endif
    nonisolated private init() {
        monitor.pathUpdateHandler = { [weak self] path in self?.update(path) }
        monitor.start(queue: queue)
        startPhysicalMonitor(wifiMonitor, name: "wifi")
        startPhysicalMonitor(cellularMonitor, name: "cellular")
        startPhysicalMonitor(wiredMonitor, name: "wired")
    }
    nonisolated var currentNetworkClass: PlaybackEnvironment.NetworkClass { state.withLock { $0.cachedClass } }
    nonisolated var usesCellular: Bool { state.withLock { $0.cachedUsesCellular } }
    nonisolated var networkUnavailable: Bool? { state.withLock { $0.cachedNetworkUnavailable } }
    nonisolated var diagnosticPathStatus: String { state.withLock { $0.cachedPathStatus } }
    nonisolated var diagnosticConnectivityEvidence: String {
        state.withLock { s in
            "primaryHasPhysicalInterface=\(s.primaryHasPhysicalInterface) "
                + ["wifi", "cellular", "wired"].map { name in
                    "\(name)=\(s.physicalUnavailable[name].map { $0 ? "unsatisfied" : "notUnsatisfied" } ?? "unknown")"
                }.joined(separator: " ")
        }
    }
    nonisolated private func startPhysicalMonitor(_ monitor: NWPathMonitor, name: String) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let changed = self.state.withLock { s in
                s.physicalUnavailable[name] = path.status == .unsatisfied
                let resolved = s.resolvedUnavailable()
                let changed = s.cachedNetworkUnavailable != resolved
                s.cachedNetworkUnavailable = resolved
                return changed
            }
            if changed {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .biliPlaybackConnectivityDidChange, object: self)
                }
            }
        }
        monitor.start(queue: queue)
    }
    nonisolated private func update(_ path: NWPath) {
        let usesCellular = path.usesInterfaceType(.cellular)
        let value: PlaybackEnvironment.NetworkClass =
            if path.isConstrained {
                .constrained
            } else if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) {
                .wifi
            } else if usesCellular {
                .cellular
            } else { .unknown }
        let pathStatus =
            switch path.status {
            case .satisfied: "satisfied"
            case .unsatisfied: "unsatisfied"
            case .requiresConnection: "requiresConnection"
            @unknown default: "unknown"
            }
        let (didChange, connectivityChanged) = state.withLock { s in
            s.cachedPathStatus = pathStatus
            s.primaryHasPhysicalInterface = path.availableInterfaces.contains {
                $0.type == .wifi || $0.type == .cellular || $0.type == .wiredEthernet
            }
            s.primaryUnavailable = path.status == .unsatisfied
            let resolved = s.resolvedUnavailable()
            let connectivityChanged = s.cachedNetworkUnavailable != resolved
            s.cachedNetworkUnavailable = resolved
            #if DEBUG
                s.cachedDiagnosticsFlags = (path.isConstrained, path.isExpensive)
            #endif
            let didChange = s.cachedClass != value || s.cachedUsesCellular != usesCellular
            s.cachedClass = value
            s.cachedUsesCellular = usesCellular
            return (didChange, connectivityChanged)
        }
        if connectivityChanged {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .biliPlaybackConnectivityDidChange, object: self)
            }
        }
        if didChange {
            DispatchQueue.main.async {
                StageOneBaselineMetricsStore.shared.recordNetworkRawChange()
                NotificationCenter.default.post(name: .biliPlaybackNetworkClassDidChange, object: self)
            }
        }
    }
}

extension Notification.Name {
    static let biliPlaybackNetworkClassDidChange = Notification.Name("cc.bili.playbackNetworkClassDidChange")
    static let biliPlaybackConnectivityDidChange = Notification.Name("cc.bili.playbackConnectivityDidChange")
}

nonisolated enum PlaybackConnectivityPolicy {
    static func isUnavailable(primary: Bool?, primaryHasPhysicalInterface: Bool = false, wifi: Bool?, cellular: Bool?,
        wired: Bool?) -> Bool? {
        if primary == true { return true }
        if !primaryHasPhysicalInterface && wifi == true && cellular == true && wired == true { return true }
        return primary
    }
}

nonisolated enum CellularBiliTrafficCompatibility {
    enum HostClassification: String, Equatable, Sendable {
        case bili, external, unknown
        var diagnosticTitle: String {
            switch self {
            case .bili: "B站域名"
            case .external: "外部域名"
            case .unknown: "未知"
            }
        }
    }
    struct RuntimeState: Equatable, Sendable {
        let isCellularNetwork: Bool
        static let inactive = RuntimeState(isCellularNetwork: false)
        var isActive: Bool { isCellularNetwork }
        var diagnosticSummary: String { isActive ? "cellularBiliDomainsFirst" : "originalOrder" }
        var userFacingStatus: String { isActive ? "蜂窝网络：优先 B 站域名" : "Wi-Fi/其他网络：保持原线路排序" }
    }
    static var currentState: RuntimeState { RuntimeState(isCellularNetwork: NetworkPathSnapshot.shared.usesCellular) }
    private static let approvedBiliDomains = ["bilibili.com", "bilivideo.com", "bilivideo.cn", "bilivideo.net",
        "acgvideo.com", "acgvideo.cn"]
    static func classify(host: String?) -> HostClassification {
        guard let raw = host?.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased(), !raw.isEmpty
        else { return .unknown }
        return approvedBiliDomains.contains { raw == $0 || raw.hasSuffix(".\($0)") } ? .bili : .external
    }
    static func prioritizedURLs(_ urls: [URL], isCellularNetwork: Bool) -> [URL] {
        guard isCellularNetwork else { return urls }
        let biliURLs = urls.filter { classify(host: $0.host) == .bili }
        return biliURLs.isEmpty ? urls : biliURLs + urls.filter { classify(host: $0.host) != .bili }
    }
    static func prioritizedURLsForCurrentEnvironment(_ urls: [URL]) -> [URL] {
        prioritizedURLs(urls, isCellularNetwork: currentState.isCellularNetwork)
    }
    static func sourceHostSummary(videoHost: String?, audioHost: String?) -> String {
        "video=\(classify(host: videoHost).diagnosticTitle) audio=\(classify(host: audioHost).diagnosticTitle)"
    }
    static func hasExternalMediaHost(videoHost: String?, audioHost: String?) -> Bool {
        [videoHost, audioHost].contains { classify(host: $0) == .external }
    }
}

nonisolated enum BiliFastHexEncoder {
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
    static func sha256LowercaseHex(_ string: String, prefixBytes: Int = 32) -> String {
        let digest: SHA256Digest
        if let contiguous = string.utf8.withContiguousStorageIfAvailable({ buf -> SHA256Digest in
            SHA256.hash(data: UnsafeRawBufferPointer(buf))
        }) {
            digest = contiguous
        } else {
            var copy = string
            copy.makeContiguousUTF8()
            digest = copy.utf8.withContiguousStorageIfAvailable { buf in
                SHA256.hash(data: UnsafeRawBufferPointer(buf))
            } ?? SHA256.hash(data: Data(string.utf8))
        }
        return lowercaseHex(digest, prefixBytes: prefixBytes)
    }
    static func lowercaseHex(_ digest: SHA256Digest, prefixBytes: Int = 32) -> String {
        digest.withUnsafeBytes { raw in
            let clamped = max(0, min(prefixBytes, raw.count))
            let ptr = raw.bindMemory(to: UInt8.self).baseAddress
            return encodeBuffer(UnsafeBufferPointer(start: ptr, count: clamped))
        }
    }
    static func lowercaseHex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        if let result = bytes.withContiguousStorageIfAvailable({ encodeBuffer($0) }) {
            return result
        }
        if let contiguous = bytes as? any ContiguousBytes {
            return contiguous.withUnsafeBytes { raw in
                encodeBuffer(raw.bindMemory(to: UInt8.self))
            }
        }
        let array = Array(bytes)
        return array.withUnsafeBufferPointer { encodeBuffer($0) }
    }
    private static func encodeBuffer(_ buffer: UnsafeBufferPointer<UInt8>) -> String {
        guard !buffer.isEmpty else { return "" }
        return String(unsafeUninitializedCapacity: buffer.count * 2) { out in
            var index = 0
            for byte in buffer {
                out[index] = hexDigits[Int(byte >> 4)]
                out[index + 1] = hexDigits[Int(byte & 0x0F)]
                index += 2
            }
            return index
        }
    }
}

nonisolated enum BiliVideoID {
    private static let xorCode: UInt64 = 23_442_827_791_579
    private static let maxAID: UInt64 = 1 << 51
    private static let base: UInt64 = 58
    private static let alphabet = Array("FcwAPNKTMug3GV5Lj7EJnHpWsx4tb8haYeviqBz6rkCy12mUSDQX9RdoZf")
    @inline(__always) private static func isASCIIAlphanumeric(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
    }
    @inline(__always) private static func isBase58Byte(_ b: UInt8) -> Bool {
        (b >= 0x31 && b <= 0x39)  // 1-9
            || (b >= 0x41 && b <= 0x48)  // A-H
            || (b >= 0x4A && b <= 0x4E)  // J-N
            || (b >= 0x50 && b <= 0x5A)  // P-Z
            || (b >= 0x61 && b <= 0x6B)  // a-k
            || (b >= 0x6D && b <= 0x7A)  // m-z
    }
    static func extractBVID(from text: String?) -> String? {
        guard let text, text.utf8.count >= 12 else { return nil }
        let bytes = Array(text.utf8)
        let count = bytes.count
        var i = 0
        while i + 12 <= count {
            if bytes[i] == 0x42 && bytes[i + 1] == 0x56 && bytes[i + 2] == 0x31 {  // "BV1"
                let boundaryBefore = (i == 0) || !isASCIIAlphanumeric(bytes[i - 1])
                let boundaryAfter = (i + 12 == count) || !isASCIIAlphanumeric(bytes[i + 12])
                if boundaryBefore && boundaryAfter {
                    var valid = true
                    for offset in 3..<12 {
                        if !isBase58Byte(bytes[i + offset]) {
                            valid = false
                            break
                        }
                    }
                    if valid {
                        return String(decoding: bytes[i..<(i + 12)], as: UTF8.self)
                    }
                }
            }
            i += 1
        }
        return nil
    }
    static func avToBV(_ aid: Int) -> String? {
        guard aid > 0 else { return nil }
        let unsignedAID = UInt64(aid)
        guard unsignedAID < maxAID else { return nil }
        var chars = Array("BV1000000000")
        var index = 11
        var value = (maxAID | unsignedAID) ^ xorCode
        while value != 0, index >= 3 {
            chars[index] = alphabet[Int(value % base)]
            value /= base
            index -= 1
        }
        chars.swapAt(3, 9)
        chars.swapAt(4, 7)
        return String(chars)
    }
    static func bvToAV(_ identifier: String) -> Int? {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 12, trimmed.hasPrefix("BV1") else { return nil }
        var chars = Array(trimmed)
        chars.swapAt(3, 9)
        chars.swapAt(4, 7)
        var value: UInt64 = 0
        for index in 3..<12 {
            guard let digit = alphabet.firstIndex(of: chars[index]) else { return nil }
            value = value * base + UInt64(digit)
        }
        let decoded = (value & (maxAID - 1)) ^ xorCode
        guard decoded > 0, decoded < maxAID else { return nil }
        return Int(decoded)
    }
    static func parseSyntheticAVID(_ identifier: String) -> Int? {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 2, trimmed.prefix(2).caseInsensitiveCompare("av") == .orderedSame else { return nil }
        let digits = trimmed.dropFirst(2)
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber), let aid = Int(digits), aid > 0 else { return nil }
        return aid
    }
    static func canonicalPlayableID(_ identifier: String) -> String {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if let aid = parseSyntheticAVID(trimmed), let bvid = avToBV(aid) { return bvid }
        return trimmed
    }
    static func playURLIdentifierQueryItem(for identifier: String) -> (key: String, value: String) {
        identifierQueryItem(for: identifier, aidKey: "avid")
    }
    static func webViewIdentifierQueryItem(for identifier: String) -> (key: String, value: String) {
        identifierQueryItem(for: identifier, aidKey: "aid")
    }
    private static func identifierQueryItem(for identifier: String, aidKey: String) -> (key: String, value: String) {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if let aid = parseSyntheticAVID(trimmed) {
            return avToBV(aid).map { ("bvid", $0) } ?? (aidKey, String(aid))
        }
        return ("bvid", trimmed)
    }
}

nonisolated enum AppMemoryPressureLevel: Equatable, Sendable {
    case warning, critical
}

nonisolated struct AppMemoryPressureCooldownPolicy: Sendable {
    let minimumWarningInterval: TimeInterval
    private(set) var lastHandledDate: Date?
    init(minimumWarningInterval: TimeInterval = 2.0) { self.minimumWarningInterval = minimumWarningInterval }
    mutating func shouldHandle(level: AppMemoryPressureLevel, now: Date) -> Bool {
        if level == .warning, let lastHandledDate, now.timeIntervalSince(lastHandledDate) < minimumWarningInterval {
            return false
        }
        lastHandledDate = now
        return true
    }
}

final class AppMemoryPressureMonitor: @unchecked Sendable {
    private struct State {
        var source: DispatchSourceMemoryPressure?
        var cooldownPolicy = AppMemoryPressureCooldownPolicy()
    }
    static let shared = AppMemoryPressureMonitor()
    private let state = OSAllocatedUnfairLock(initialState: State())
    private init() {}
    func start() {
        let alreadyStarted = state.withLockUnchecked { $0.source != nil }
        guard !alreadyStarted else { return }
        let pressureSource = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical], queue: .global(qos: .utility))
        pressureSource.setEventHandler { [weak self, weak pressureSource] in
            guard let self, let pressureSource else { return }
            self.handleMemoryPressure(level: pressureSource.data.contains(.critical) ? .critical : .warning)
        }
        let installed = state.withLockUnchecked { s -> Bool in
            guard s.source == nil else { return false }
            s.source = pressureSource
            return true
        }
        if installed {
            pressureSource.resume()
        } else {
            pressureSource.setEventHandler {}
            pressureSource.cancel()
            pressureSource.resume()
        }
    }
    private func handleMemoryPressure(level: AppMemoryPressureLevel) {
        guard state.withLockUnchecked({ $0.cooldownPolicy.shouldHandle(level: level, now: Date()) }) else { return }
        Task(priority: .utility) {
            await RemoteImageCache.shared.clearMemoryCache(cancelInFlight: false)
            await VideoRangeCache.shared.clearHotMemoryCache()
            await PlayURLCache.shared.clearMemoryCache()
            await BiliAPIResponseMemoryCache.shared.clearMemoryOnly()
            await ProgressiveMediaSegmentCache.shared.clear()
            _ = ZoomyTemporaryMediaMaintenance.cleanupTemporaryFiles()
            if level == .critical {
                URLCache.shared.removeAllCachedResponses()
                await MainActor.run {
                    BiliEmoteMemoryCache.clear()
                    DynamicAttributedTextLabel.clearRenderCache()
                    VideoDetailSelectionDataCache.clearMemoryCache()
                    HomeFeedNativeLayoutCalculator.clearCaches()
                }
            }
        }
    }
}

@MainActor final class RefreshRateManager: NSObject {
    static let shared = RefreshRateManager()
    static let isEnabledKey = "cc.bili.display.force120HzScrollingEnabled.v1"
    static let displayLinkRunLoopMode: RunLoop.Mode = .tracking
    private nonisolated(unsafe) var displayLink: CADisplayLink?
    private(set) var isForce120HzEnabled = false
    private(set) var isPausedForAppLifecycle = false
    private(set) var isPausedForPowerOrThermalConstraint = false
    private nonisolated(unsafe) var lifecycleObservers: [NSObjectProtocol] = []
    private var shouldPauseDisplayLink: Bool { isPausedForAppLifecycle || isPausedForPowerOrThermalConstraint }
    var isDisplayLinkActive: Bool { displayLink.map { !$0.isPaused } ?? false }
    init(observesApplicationLifecycle: Bool = true) {
        super.init()
        guard observesApplicationLifecycle else { return }
        let processInfo = ProcessInfo.processInfo
        isPausedForPowerOrThermalConstraint = Self.isPowerOrThermalConstrained(
            isLowPowerMode: processInfo.isLowPowerModeEnabled, thermalState: processInfo.thermalState)
        let center = NotificationCenter.default
        lifecycleObservers = [
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) {
                [weak self] _ in Task { @MainActor [weak self] in self?.handleAppWillResignActive() }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) {
                [weak self] _ in Task { @MainActor [weak self] in self?.handleAppWillResignActive() }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) {
                [weak self] _ in Task { @MainActor [weak self] in self?.handleAppDidBecomeActive() }
            },
            center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) {
                [weak self] _ in Task { @MainActor [weak self] in self?.refreshPowerAndThermalConstraint() }
            },
            center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) {
                [weak self] _ in Task { @MainActor [weak self] in self?.refreshPowerAndThermalConstraint() }
            },
        ]
    }
    deinit {
        displayLink?.invalidate()
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }
    nonisolated static func isPowerOrThermalConstrained(
        isLowPowerMode: Bool, thermalState: ProcessInfo.ThermalState
    ) -> Bool {
        isLowPowerMode || thermalState == .serious || thermalState == .critical
    }
    func restorePersistedPreference() {
        setForce120HzEnabled(UserDefaults.standard.bool(forKey: Self.isEnabledKey), persists: false)
    }
    func setForce120HzEnabled(_ isEnabled: Bool, persists: Bool = true) {
        if persists { UserDefaults.standard.set(isEnabled, forKey: Self.isEnabledKey) }
        isForce120HzEnabled = isEnabled
        if isEnabled { enableForce120Hz() } else { disableForce120Hz() }
    }
    func enableForce120Hz() {
        isForce120HzEnabled = true
        if let displayLink {
            displayLink.isPaused = shouldPauseDisplayLink
            return
        }
        let link = CADisplayLink(target: self, selector: #selector(displayLinkDidFire(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: Self.displayLinkRunLoopMode)
        link.isPaused = shouldPauseDisplayLink
        displayLink = link
    }
    func disableForce120Hz() {
        isForce120HzEnabled = false
        displayLink?.invalidate()
        displayLink = nil
    }
    func handleAppWillResignActive() {
        isPausedForAppLifecycle = true
        displayLink?.isPaused = true
    }
    func handleAppDidBecomeActive() {
        isPausedForAppLifecycle = false
        guard isForce120HzEnabled else { return }
        if let displayLink { displayLink.isPaused = shouldPauseDisplayLink } else { enableForce120Hz() }
    }
    func refreshPowerAndThermalConstraint() {
        let processInfo = ProcessInfo.processInfo
        updatePowerAndThermalConstraint(
            isLowPowerMode: processInfo.isLowPowerModeEnabled, thermalState: processInfo.thermalState)
    }
    func updatePowerAndThermalConstraint(isLowPowerMode: Bool, thermalState: ProcessInfo.ThermalState) {
        let constrained = Self.isPowerOrThermalConstrained(
            isLowPowerMode: isLowPowerMode, thermalState: thermalState)
        isPausedForPowerOrThermalConstraint = constrained
        guard isForce120HzEnabled else { return }
        if let displayLink {
            displayLink.isPaused = shouldPauseDisplayLink
        } else if !shouldPauseDisplayLink {
            enableForce120Hz()
        }
    }
    @objc private func displayLinkDidFire(_: CADisplayLink) {}
}

@MainActor final class TaskDebouncer {
    private var task: Task<Void, Never>?
    func schedule(delay: Duration = .milliseconds(350), action: @escaping @MainActor () async -> Void) {
        task?.cancel()
        task = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await action()
        }
    }
    func cancel() {
        task?.cancel()
        task = nil
    }
}

nonisolated enum AVPlayerStartupPathOptimizationExperiment {
    static func stored() -> Bool { true }
    static func playerCreationWarmupWait(normalBudget _: TimeInterval) -> TimeInterval { 0 }
    static func diagnosticStateTitle(for isEnabled: Bool?) -> String {
        isEnabled.map { $0 ? "on" : "off" } ?? "unknown"
    }
    static func sampleGroupStateTitle(for isEnabled: Bool?) -> String {
        isEnabled.map { $0 ? "启动链路：已启用" : "启动链路：未启用" } ?? "启动链路：旧样本未知"
    }
    static func playerCreationMode(_ rawValue: String?) -> (key: String, title: String) {
        switch rawValue {
        case "immediateCreate", "immediateCreateExperiment": ("immediateCreate", "播放器：即时创建")
        case "packetGate": ("packetGate", "播放器：40ms 预热门槛")
        default: ("unknown", "播放器：旧样本未知")
        }
    }
}

nonisolated enum PiliPlusStylePlayURLSelectionExperiment {
    static let currentStrategyKey = "piliPlusTargetFirstCompatibilityRescueV18"
    static let webpageHedgeDelayNanoseconds: UInt64 = 280_000_000
    private static let legacyStrategies: [(needle: String, key: String, title: String)] = [
        ("strategy=piliPlusConditionalWBIRescueV17", "piliPlusConditionalWBIRescueV17", "取流策略：V17"),
        ("strategy=piliPlusPromptWinnerCancellationV16", "piliPlusPromptWinnerCancellationV16", "取流策略：V16"),
        ("strategy=piliPlusBaseQualitySelectionV15", "piliPlusBaseQualitySelectionV15", "取流策略：V15"),
        ("strategy=piliPlusWBIKeyRefreshRecoveryV14", "piliPlusWBIKeyRefreshRecoveryV14", "取流策略：V14"),
        ("strategy=piliPlusWBIResponseDiagnosticsV13", "piliPlusWBIResponseDiagnosticsV13", "取流策略：V13"),
        ("strategy=piliPlusImmediateStreamingWebpageHedgeV12", "piliPlusImmediateStreamingWebpageHedgeV12", "取流策略：V12"),
        ("strategy=piliPlusStreamingWebpagePlayInfoV11", "piliPlusStreamingWebpagePlayInfoV11", "取流策略：V11"),
        ("strategy=piliPlusScopedWBIHealthV10", "piliPlusScopedWBIHealthV10", "取流策略：V10"),
        ("strategy=piliPlusCancellableWebpageHedgeV9", "piliPlusCancellableWebpageHedgeV9", "取流策略：V9"),
        ("strategy=piliPlusBaseQualityWBIWebpageRaceV8", "piliPlusBaseQualityWBIWebpageRaceV8", "取流策略：V8"),
        ("strategy=piliPlusStandardWBIWebpageRaceV7", "piliPlusStandardWBIWebpageRaceV7", "取流策略：V7"),
        ("strategy=piliPlusStandardWBIRaceV6", "piliPlusStandardWBIRaceV6", "取流策略：V6"),
        ("strategy=piliPlusLegacyFirstFallbackV5", "piliPlusLegacyFirstFallbackV5", "取流策略：V5"),
        ("strategy=piliPlusStaggeredRescueV4", "piliPlusStaggeredRescueV4", "取流策略：V4"),
        ("strategy=piliPlusTargetRescueV3", "piliPlusTargetRescueV3", "取流策略：V3"),
        ("route=singleWBITargetQ", "piliPlusTargetRaceV2", "取流策略：V2"),
        ("route=singleWBIBaseQ80", "piliPlusSingleResponseV1", "取流策略：V1")]
    static func stored() -> Bool { true }
    static func diagnosticStateTitle(for isEnabled: Bool?) -> String {
        isEnabled.map { $0 ? "on" : "off" } ?? "unknown"
    }
    static func sampleGroupStateTitle(for isEnabled: Bool?) -> String {
        isEnabled.map { $0 ? "PiliPlus AV1 取流：已启用" : "PiliPlus AV1 取流：未启用" } ?? "PiliPlus AV1 取流：旧样本未知"
    }
    static func sampleGroupStrategy(startupSchedulerMessage: String?, isEnabled: Bool?) -> (key: String, title: String)
    {
        guard isEnabled == true else {
            return isEnabled == false ? ("disabled", "取流策略：非 PiliPlus") : ("unknown", "取流策略：旧样本未知")
        }
        let message = startupSchedulerMessage ?? ""
        if message.contains("fallbackDeadline=on") {
            return (PlayableFallbackDeadlineExperiment.strategyKey, "取流策略：V18 + 降级限时实验")
        }
        if message.contains("strategy=\(currentStrategyKey)") { return (currentStrategyKey, "取流策略：V18") }
        for item in legacyStrategies where message.contains(item.needle) { return (item.key, item.title) }
        return ("piliPlusUnknown", "取流策略：旧样本未知")
    }
}

nonisolated enum PlayableFallbackDeadlineExperiment {
    static let storageKey = "cc.bili.playback.playableFallbackDeadlineExperimentEnabled.v1"
    static let defaultIsEnabled = true
    static let strategyKey = "piliPlusPlayableFallbackDeadlineV1"
    static let fullFallbackGraceNanoseconds: UInt64 = 280_000_000
    static func stored(in userDefaults: UserDefaults = .standard) -> Bool {
        userDefaults.object(forKey: storageKey) as? Bool ?? defaultIsEnabled
    }
    static func allowsEarlyReturn(isEnabled: Bool, hasPlayableFallback: Bool) -> Bool {
        isEnabled && hasPlayableFallback
    }
}

nonisolated struct HLSStartupPacketWarmupResult: Equatable, Sendable {
    let videoReady, audioReady: Bool
    var isReady: Bool { videoReady && audioReady }
    var diagnosticState: String { "video=\(videoReady ? "ready" : "skip") audio=\(audioReady ? "ready" : "skip")" }
}

nonisolated enum PendingTaskDeadline {
    static func finishes<Value: Sendable, Failure: Error>(_ task: Task<Value, Failure>, within nanoseconds: UInt64)
        async -> Bool {
        guard nanoseconds > 0 else { return false }
        let (stream, continuation) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingOldest(1))
        let completionWaiter = Task {
            _ = await task.result
            guard !Task.isCancelled else { return }
            continuation.yield(true)
            continuation.finish()
        }
        let timeoutWaiter = Task {
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            continuation.yield(false)
            continuation.finish()
        }
        var iterator = stream.makeAsyncIterator()
        let didFinish = await iterator.next() ?? false
        completionWaiter.cancel()
        timeoutWaiter.cancel()
        continuation.finish()
        return didFinish
    }
    static func value<Value: Sendable>(within nanoseconds: UInt64,
        operation: @escaping @Sendable () async throws -> Value) async throws -> Value? {
        guard nanoseconds > 0 else { return nil }
        let operationTask = Task { try await operation() }
        guard await finishes(operationTask, within: nanoseconds) else {
            operationTask.cancel()
            return nil
        }
        return try await operationTask.value
    }
    /// Awaits an unstructured shared throwing `Task` while returning `CancellationError`
    /// immediately if the caller is cancelled (without cancelling the shared task itself).
    static func awaitCancellable<Value: Sendable>(_ task: Task<Value, Error>) async throws -> Value {
        try Task.checkCancellation()
        let waiter = PendingTaskWaiter<Value>()
        let bridge = Task(priority: .utility) {
            do { waiter.succeed(try await task.value) } catch { waiter.fail(error) }
        }
        return try await withTaskCancellationHandler {
            try await waiter.value()
        } onCancel: {
            bridge.cancel()
            waiter.fail(CancellationError())
        }
    }
    /// Awaits an unstructured shared non-throwing `Task` while returning `nil`
    /// immediately if the caller is cancelled (without cancelling the shared task itself).
    static func awaitCancellable<Value: Sendable>(_ task: Task<Value, Never>) async -> Value? {
        guard !Task.isCancelled else { return nil }
        let waiter = PendingTaskWaiter<Value>()
        let bridge = Task(priority: .utility) {
            waiter.succeed(await task.value)
        }
        return try? await withTaskCancellationHandler {
            try await waiter.value()
        } onCancel: {
            bridge.cancel()
            waiter.fail(CancellationError())
        }
    }
}

nonisolated enum NativePlaybackControlsExperiment {
    static let storageKey = "cc.bili.playback.nativePlaybackControlsExperimentEnabled.v1"
    static let primaryDefaultMigrationKey = "cc.bili.playback.nativePlaybackControlsPrimaryDefaultMigration.v2"
    static let overlayModeStorageKey = "cc.bili.playback.nativePlaybackControlsOverlayMode.v1"
    static let customOverlayDefaultMigrationKey = "cc.bili.playback.nativeSurfaceCustomOverlayDefaultMigration.v1"
    static let speedsStorageKey = "cc.bili.playback.nativePlaybackControlsSpeedsEnabled.v1"
    static let showsPlaybackControlsStorageKey = "cc.bili.playback.nativePlaybackControlsShowsPlaybackControls.v1"
    static let allowsPictureInPicturePlaybackStorageKey =
        "cc.bili.playback.nativePlaybackControlsAllowsPictureInPicturePlayback.v1"
    static let retiredKeys: [String] = [storageKey, primaryDefaultMigrationKey, overlayModeStorageKey,
        customOverlayDefaultMigrationKey, speedsStorageKey, showsPlaybackControlsStorageKey,
        allowsPictureInPicturePlaybackStorageKey]
    static let defaultIsEnabled = true
    static let defaultAllowsPictureInPicturePlayback = false
    static func stored(in _: UserDefaults = .standard) -> Bool { true }
    static func storedSpeedsEnabled(in _: UserDefaults = .standard) -> Bool { true }
    static func storedShowsPlaybackControls(in _: UserDefaults = .standard) -> Bool { false }
    static func usesSystemPlaybackControlsUI(in _: UserDefaults = .standard) -> Bool { false }
    static func usesCustomControlsOverlay(in _: UserDefaults = .standard) -> Bool { true }
    static func usesNativeSurfaceGestureController(in _: UserDefaults = .standard) -> Bool { false }
    static func storedAllowsPictureInPicturePlayback(in _: UserDefaults = .standard, fallback: Bool? = nil) -> Bool {
        fallback ?? defaultAllowsPictureInPicturePlayback
    }
}

nonisolated enum RelatedPlaybackStartupPackageWarmupPolicy {
    static func isEligible(environment: PlaybackEnvironment) -> Bool {
        environment.networkClass == .wifi && !environment.isLowPowerModeEnabled && !environment.isThermallyConstrained
    }
    static func diagnosticStateTitle(for isEnabled: Bool?) -> String {
        switch isEnabled {
        case true: "相关推荐首包：已启用"
        case false: "相关推荐首包：历史未启用"
        case nil: "相关推荐首包：旧样本未知"
        }
    }
    static func diagnosticMessage(event: String, targetBVID: String, result: String, packageState: String? = nil,
        leadMilliseconds: Int? = nil) -> String {
        var parts = ["relatedStartupPackageWarmup", "event=\(event)", "target=\(targetBVID)", "result=\(result)"]
        if let packageState { parts.append("package=\(packageState)") }
        if let leadMilliseconds { parts.append("lead=\(leadMilliseconds)ms") }
        return parts.joined(separator: " ")
    }
}

nonisolated enum RelatedPlaybackStartupPackageWarmupDisposition: String, Sendable {
    case cacheHit, joined, started, missingPlayURL, budgetSkipped
}

nonisolated struct RelatedPlaybackStartupPackageWarmupTrace: Sendable {
    let disposition: RelatedPlaybackStartupPackageWarmupDisposition
    let startedAt: Date
    func leadMilliseconds(at date: Date = Date()) -> Int {
        max(0, Int((date.timeIntervalSince(startedAt) * 1_000).rounded()))
    }
}

nonisolated enum RelatedPlaybackEarlyPlayURLPrefetchPolicy {
    static func isEligible(environment: PlaybackEnvironment) -> Bool {
        RelatedPlaybackStartupPackageWarmupPolicy.isEligible(environment: environment)
    }
    static func diagnosticStateTitle(for isEnabled: Bool?) -> String {
        switch isEnabled {
        case true: "相关推荐早取：已启用"
        case false: "相关推荐早取：历史未启用"
        case nil: "相关推荐早取：旧样本未知"
        }
    }
    static func diagnosticMessage(event: String, targetBVID: String,
        disposition: RelatedPlaybackEarlyPlayURLPrefetchDisposition, leadMilliseconds: Int? = nil) -> String {
        var parts = ["relatedEarlyPlayURLPrefetch", "event=\(event)", "target=\(targetBVID)",
            "result=\(disposition.rawValue)", "mediaWarm=off"]
        if let leadMilliseconds { parts.append("lead=\(leadMilliseconds)ms") }
        return parts.joined(separator: " ")
    }
}

nonisolated enum RelatedPlaybackEarlyPlayURLPrefetchDisposition: String, Sendable {
    case cacheHit, joined, started
}

nonisolated struct RelatedPlaybackEarlyPlayURLPrefetchTrace: Sendable {
    let disposition: RelatedPlaybackEarlyPlayURLPrefetchDisposition
    let startedAt: Date
    func leadMilliseconds(at date: Date = Date()) -> Int {
        max(0, Int((date.timeIntervalSince(startedAt) * 1_000).rounded()))
    }
}

enum PlaybackStartupURLProbeService {
    private static let throughputCandidateLimit = 4
    static func rankVariantCandidates(for variant: PlayVariant, cdnPreference: PlaybackCDNPreference,
        headers: [String: String]) async {
        let environment = PlaybackEnvironment.current
        guard !environment.shouldPreferConservativePlayback else { return }
        await rankURLs(
            candidateURLs(
                primary: variant.videoURL,
                backups: variant.videoStream?.backupPlayURLs(cdnPreference: cdnPreference) ?? []),
            headers: headers, byteLimit: environment.networkClass == .wifi ? 512 * 1024 : 256 * 1024, timeout: 1.8)
        if variant.audioURL != nil {
            await rankURLs(
                candidateURLs(
                    primary: variant.audioURL,
                    backups: variant.audioStream?.backupPlayURLs(cdnPreference: cdnPreference) ?? []),
                headers: headers, byteLimit: 128 * 1024, timeout: 1.4)
        }
    }
    private static func candidateURLs(primary: URL?, backups: [URL]) -> [URL] {
        Array(([primary].compactMap { $0 } + backups).removingDuplicates().prefix(throughputCandidateLimit))
    }
    private static func rankURLs(_ urls: [URL], headers: [String: String], byteLimit: Int, timeout: TimeInterval) async
    {
        guard urls.count > 1 else { return }
        for url in urls {
            guard !Task.isCancelled else { return }
            if let (elapsed, bytes) = await throughputProbe(
                url: url, headers: headers, byteLimit: byteLimit, timeout: timeout) {
                PlaybackURLPreferenceStore.shared.record(
                    url: url, elapsedMilliseconds: Double(elapsed), bytes: bytes, succeeded: true)
            } else {
                PlaybackURLPreferenceStore.shared.record(
                    url: url, elapsedMilliseconds: timeout * 1000, bytes: 0, succeeded: false)
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
    }
    private static func throughputProbe(url: URL, headers: [String: String], byteLimit: Int, timeout: TimeInterval)
        async -> (Int, Int64)? {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = timeout
        request.networkServiceType = .responsiveData
        request.setValue("bytes=0-\(max(byteLimit - 1, 0))", forHTTPHeaderField: "Range")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let start = Date()
        do {
            let (data, response) = try await BiliNetworkRetry.data(
                sessionProvider: { BiliPlaybackNetworkSessionPool.shared.playbackProbeSessionLease() },
                request: request, policy: .playbackProbe)
            guard !Task.isCancelled, let statusCode = (response as? HTTPURLResponse)?.statusCode,
                (200..<400).contains(statusCode)
            else { return nil }
            return (max(Int(Date().timeIntervalSince(start) * 1000), 1), Int64(min(data.count, byteLimit)))
        } catch { return nil }
    }
}

nonisolated enum PlaybackStartupRequestSchedulingPolicy {
    static let staggeredFallbackDelayNanoseconds: UInt64 = 180_000_000
    static let wbiFailureThreshold = 2
    static let wbiFailureWindow: TimeInterval = 20
    static let wbiSuppressionDuration: TimeInterval = 30
    static let wbiRouteHintDuration: TimeInterval = 2 * 60
}

nonisolated final class StartupPlayURLRequestLease: Sendable {
    private let active = OSAllocatedUnfairLock(initialState: true)
    var isActive: Bool { active.withLock { $0 } }
    func invalidate() { active.withLock { $0 = false } }
}

nonisolated enum StartupPlayURLFeedbackEligibility {
    static func allows(_ lease: StartupPlayURLRequestLease?) -> Bool { lease?.isActive ?? true }
}

nonisolated enum StartupPlayURLRequestSource: String, Sendable {
    case foreground, preload
    var recordsSchedulerFeedback: Bool { self == .foreground }
}

nonisolated struct StartupWBISuppressionStatus: Equatable, Sendable {
    let reason: String
    let remainingMilliseconds: Int
}

nonisolated enum StartupWBIHealthUpdate: Equatable, Sendable {
    case observed(consecutiveFailures: Int)
    case suppressed(StartupWBISuppressionStatus)
}

actor StartupWBIHealthStore {
    private let failureThreshold: Int
    private let failureWindow, suppressionDuration: TimeInterval
    private var consecutiveFailures = 0
    private var lastFailureAt, suppressionUntil: TimeInterval?
    private var suppressionReason: String?
    init(failureThreshold: Int = PlaybackStartupRequestSchedulingPolicy.wbiFailureThreshold,
        failureWindow: TimeInterval = PlaybackStartupRequestSchedulingPolicy.wbiFailureWindow,
        suppressionDuration: TimeInterval = PlaybackStartupRequestSchedulingPolicy.wbiSuppressionDuration) {
        self.failureThreshold = max(failureThreshold, 1)
        self.failureWindow = max(failureWindow, 0)
        self.suppressionDuration = max(suppressionDuration, 1)
    }
    func suppressionStatus(now: TimeInterval = Date().timeIntervalSinceReferenceDate) -> StartupWBISuppressionStatus? {
        guard let suppressionUntil, now < suppressionUntil else {
            self.suppressionUntil = nil
            suppressionReason = nil
            return nil
        }
        return StartupWBISuppressionStatus(reason: suppressionReason ?? "unknown",
            remainingMilliseconds: max(Int(((suppressionUntil - now) * 1000).rounded()), 1))
    }
    @discardableResult func recordSuccess() -> Bool {
        let didReset = consecutiveFailures > 0
        consecutiveFailures = 0
        lastFailureAt = nil
        return didReset
    }
    func recordFailure(reason: String, now: TimeInterval = Date().timeIntervalSinceReferenceDate)
        -> StartupWBIHealthUpdate {
        if let status = suppressionStatus(now: now) { return .suppressed(status) }
        if let lastFailureAt, now - lastFailureAt > failureWindow { consecutiveFailures = 0 }
        consecutiveFailures += 1
        lastFailureAt = now
        guard consecutiveFailures >= failureThreshold else {
            return .observed(consecutiveFailures: consecutiveFailures)
        }
        consecutiveFailures = 0
        lastFailureAt = nil
        suppressionUntil = now + suppressionDuration
        suppressionReason = reason
        return .suppressed(
            StartupWBISuppressionStatus(
                reason: reason, remainingMilliseconds: Int((suppressionDuration * 1000).rounded())))
    }
}

nonisolated struct StartupWBIRouteHintKey: Hashable, Sendable {
    let bvid: String
    let cid, requestedQuality: Int
    let accountMID: Int?
    let credentialVersion: Int
}

nonisolated enum StartupWBIRouteHint: String, Equatable, Sendable {
    case compatibilityWBI, webpageOnly
}

actor StartupWBIRouteHintStore {
    private struct Entry: Sendable {
        let hint: StartupWBIRouteHint
        let expiresAt: TimeInterval
    }
    private let duration: TimeInterval
    private let limit: Int
    private var entries = [StartupWBIRouteHintKey: Entry]()
    init(duration: TimeInterval = PlaybackStartupRequestSchedulingPolicy.wbiRouteHintDuration, limit: Int = 64) {
        self.duration = max(duration, 1)
        self.limit = max(limit, 1)
    }
    func hint(for key: StartupWBIRouteHintKey, now: TimeInterval = Date().timeIntervalSinceReferenceDate)
        -> StartupWBIRouteHint? {
        guard let entry = entries[key] else { return nil }
        guard entry.expiresAt > now else {
            entries[key] = nil
            return nil
        }
        return entry.hint
    }
    func store(_ hint: StartupWBIRouteHint, for key: StartupWBIRouteHintKey,
        now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        entries[key] = Entry(hint: hint, expiresAt: now + duration)
        guard entries.count > limit else { return }
        entries.sorted { $0.value.expiresAt < $1.value.expiresAt }.prefix(entries.count - limit).forEach {
            entries[$0.key] = nil
        }
    }
    func clear(containing bvid: String) { entries.keys.filter { $0.bvid == bvid }.forEach { entries[$0] = nil } }
    func clear() { entries.removeAll() }
}

nonisolated enum StartupPlayURLRoute: String, CaseIterable, Hashable, Sendable {
    case webpage, wbi
}

nonisolated struct StartupPlayURLSchedulingDecision: Equatable, Sendable {
    let primaryRoute, fallbackRoute: StartupPlayURLRoute?
    static let race = StartupPlayURLSchedulingDecision(primaryRoute: nil, fallbackRoute: nil)
    var usesStaggeredFallback: Bool { primaryRoute != nil && fallbackRoute != nil }
    func preferringWBIForPiliPlus(piliPlusStyleEnabled: Bool, wbiAvailable: Bool) -> StartupPlayURLSchedulingDecision {
        piliPlusStyleEnabled && wbiAvailable
            ? StartupPlayURLSchedulingDecision(primaryRoute: .wbi, fallbackRoute: .webpage) : self
    }
    var diagnosticMessage: String {
        guard let primaryRoute, let fallbackRoute else { return "startupScheduler=adaptive mode=race learning" }
        let delayMilliseconds = PlaybackStartupRequestSchedulingPolicy.staggeredFallbackDelayNanoseconds / 1_000_000
        return
            "startupScheduler=adaptive mode=staggered primary=\(primaryRoute.rawValue) fallback=\(fallbackRoute.rawValue) delay=\(delayMilliseconds)ms"
    }
    func defersWebpageFallbackUntilWBIFailure(piliPlusStyleEnabled: Bool) -> Bool {
        piliPlusStyleEnabled && primaryRoute == .wbi && fallbackRoute == .webpage
    }
    func diagnosticMessage(piliPlusStyleEnabled: Bool) -> String {
        guard defersWebpageFallbackUntilWBIFailure(piliPlusStyleEnabled: piliPlusStyleEnabled) else {
            return diagnosticMessage
        }
        let delayMilliseconds = PiliPlusStylePlayURLSelectionExperiment.webpageHedgeDelayNanoseconds / 1_000_000
        let startMode = delayMilliseconds == 0 ? "immediate" : "delayed"
        return
            "startupScheduler=adaptive mode=hedged primary=wbi fallback=webpage delay=\(delayMilliseconds)ms start=\(startMode) cancel=promptWaiter+underlying"
    }
}

nonisolated struct StartupPlayURLRoutingPlan: Equatable, Sendable {
    let schedulingDecision: StartupPlayURLSchedulingDecision
    let shouldRaceWBI, defersWebpageFallbackUntilWBIFailure: Bool
    init(schedulingDecision: StartupPlayURLSchedulingDecision, shouldRaceWBI: Bool, piliPlusStyleEnabled: Bool) {
        self.schedulingDecision = schedulingDecision
        self.shouldRaceWBI = shouldRaceWBI
        defersWebpageFallbackUntilWBIFailure = schedulingDecision.defersWebpageFallbackUntilWBIFailure(
            piliPlusStyleEnabled: piliPlusStyleEnabled)
    }
    var usesStaggeredFallback: Bool { schedulingDecision.usesStaggeredFallback }
    var parallelRoutes: [StartupPlayURLRoute] {
        guard !usesStaggeredFallback else { return [] }
        return shouldRaceWBI ? [.webpage, .wbi] : [.webpage]
    }
    var startsWebpageHedge: Bool { defersWebpageFallbackUntilWBIFailure }
    func deferredFallbackRoute(forUnacceptableResultFrom route: StartupPlayURLRoute?) -> StartupPlayURLRoute? {
        defersWebpageFallbackUntilWBIFailure && route == .wbi ? schedulingDecision.fallbackRoute : nil
    }
}

actor StartupPlayURLFallbackTracker {
    enum Status: String, Equatable, Sendable {
        case waiting, deferred, started, startedAfterWBIFailure, cancelledBeforeStart, notNeeded
    }
    private var status: Status
    init(initialStatus: Status = .waiting) { status = initialStatus }
    func markStarted() { if status == .waiting { status = .started } }
    func markCancelledBeforeStart() { if status == .waiting { status = .cancelledBeforeStart } }
    func markStartedAfterWBIFailure() { if status == .deferred { status = .startedAfterWBIFailure } }
    func markNotNeeded() { if status == .deferred { status = .notNeeded } }
    func currentStatus() -> Status { status }
}

actor StartupPlayURLRoutePerformanceStore {
    static let shared = StartupPlayURLRoutePerformanceStore()
    private struct RouteStatistics: Sendable {
        var acceptedSamples = [Int]()
        var rejectedCount = 0
        mutating func record(elapsedMilliseconds: Int, accepted: Bool, sampleLimit: Int) {
            if accepted {
                acceptedSamples.append(max(elapsedMilliseconds, 1))
                rejectedCount = max(rejectedCount - 1, 0)
                if acceptedSamples.count > sampleLimit {
                    acceptedSamples.removeFirst(acceptedSamples.count - sampleLimit)
                }
            } else { rejectedCount = min(rejectedCount + 1, sampleLimit) }
        }
        func medianElapsedMilliseconds() -> Int? {
            guard !acceptedSamples.isEmpty else { return nil }
            let sorted = acceptedSamples.sorted()
            return sorted[sorted.count / 2]
        }
    }
    private let sampleLimit, minimumAcceptedSamples, minimumMedianAdvantageMilliseconds: Int
    private var statisticsByNetwork = [String: [StartupPlayURLRoute: RouteStatistics]]()
    init(sampleLimit: Int = 8, minimumAcceptedSamples: Int = 3, minimumMedianAdvantageMilliseconds: Int = 35) {
        self.sampleLimit = max(sampleLimit, 1)
        self.minimumAcceptedSamples = max(minimumAcceptedSamples, 1)
        self.minimumMedianAdvantageMilliseconds = max(minimumMedianAdvantageMilliseconds, 0)
    }
    func decision(networkClass: PlaybackEnvironment.NetworkClass, wbiAvailable: Bool)
        -> StartupPlayURLSchedulingDecision {
        guard wbiAvailable, let statistics = statisticsByNetwork[networkClass.rawValue] else { return .race }
        let webpage = statistics[.webpage]
        let wbi = statistics[.wbi]
        switch ((webpage?.acceptedSamples.count ?? 0) >= minimumAcceptedSamples,
            (wbi?.acceptedSamples.count ?? 0) >= minimumAcceptedSamples) {
        case (false, false): return .race
        case (true, false): return StartupPlayURLSchedulingDecision(primaryRoute: .webpage, fallbackRoute: .wbi)
        case (false, true): return StartupPlayURLSchedulingDecision(primaryRoute: .wbi, fallbackRoute: .webpage)
        case (true, true): break
        }
        guard let webpage, let wbi, let webpageMedian = webpage.medianElapsedMilliseconds(),
            let wbiMedian = wbi.medianElapsedMilliseconds()
        else { return .race }
        let webpageScore = webpageMedian + webpage.rejectedCount * minimumMedianAdvantageMilliseconds
        let wbiScore = wbiMedian + wbi.rejectedCount * minimumMedianAdvantageMilliseconds
        guard abs(webpageScore - wbiScore) >= minimumMedianAdvantageMilliseconds else { return .race }
        return wbiScore < webpageScore ? StartupPlayURLSchedulingDecision(primaryRoute: .wbi, fallbackRoute: .webpage)
            : StartupPlayURLSchedulingDecision(primaryRoute: .webpage, fallbackRoute: .wbi)
    }
    @discardableResult func record(route: StartupPlayURLRoute, networkClass: PlaybackEnvironment.NetworkClass,
        elapsedMilliseconds: Int, accepted: Bool, requestLease: StartupPlayURLRequestLease? = nil) -> Bool {
        guard StartupPlayURLFeedbackEligibility.allows(requestLease) else { return false }
        statisticsByNetwork[networkClass.rawValue, default: [:]][route, default: RouteStatistics()].record(
            elapsedMilliseconds: elapsedMilliseconds, accepted: accepted, sampleLimit: sampleLimit)
        return true
    }
    func reset() { statisticsByNetwork.removeAll() }
}

nonisolated struct StageOneBaselineSnapshot: Codable, Equatable, Sendable {
    let launchStartedAt: Date
    var homeFirstInteractiveMilliseconds, homeFirstDataMilliseconds, dynamicFirstDataMilliseconds: Int?
    var startupWarmupStartedMilliseconds, startupWarmupFinishedMilliseconds: Int?
    var networkRawChangeCount = 0, networkRefreshBatchCount = 0
    init(launchStartedAt: Date) { self.launchStartedAt = launchStartedAt }
    private enum CodingKeys: String, CodingKey {
        case launchStartedAt, homeFirstInteractiveMilliseconds, homeFirstDataMilliseconds
        case dynamicFirstDataMilliseconds, startupWarmupStartedMilliseconds, startupWarmupFinishedMilliseconds
        case deferredWarmupStartedMilliseconds, deferredWarmupFinishedMilliseconds, networkRawChangeCount
        case networkRefreshBatchCount
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        launchStartedAt = try c.req(.launchStartedAt)
        homeFirstInteractiveMilliseconds = try c.opt(.homeFirstInteractiveMilliseconds)
        homeFirstDataMilliseconds = try c.opt(.homeFirstDataMilliseconds)
        dynamicFirstDataMilliseconds = try c.opt(.dynamicFirstDataMilliseconds)
        startupWarmupStartedMilliseconds = try c.firstOpt(
            .startupWarmupStartedMilliseconds, .deferredWarmupStartedMilliseconds)
        startupWarmupFinishedMilliseconds = try c.firstOpt(
            .startupWarmupFinishedMilliseconds, .deferredWarmupFinishedMilliseconds)
        networkRawChangeCount = try c.opt(.networkRawChangeCount) ?? 0
        networkRefreshBatchCount = try c.opt(.networkRefreshBatchCount) ?? 0
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(launchStartedAt, forKey: .launchStartedAt)
        try c.encodeIfPresent(homeFirstInteractiveMilliseconds, forKey: .homeFirstInteractiveMilliseconds)
        try c.encodeIfPresent(homeFirstDataMilliseconds, forKey: .homeFirstDataMilliseconds)
        try c.encodeIfPresent(dynamicFirstDataMilliseconds, forKey: .dynamicFirstDataMilliseconds)
        try c.encodeIfPresent(startupWarmupStartedMilliseconds, forKey: .startupWarmupStartedMilliseconds)
        try c.encodeIfPresent(startupWarmupFinishedMilliseconds, forKey: .startupWarmupFinishedMilliseconds)
        try c.encode(networkRawChangeCount, forKey: .networkRawChangeCount)
        try c.encode(networkRefreshBatchCount, forKey: .networkRefreshBatchCount)
    }
    mutating func markHomeFirstInteractive(elapsedMilliseconds: Int) {
        homeFirstInteractiveMilliseconds = homeFirstInteractiveMilliseconds ?? elapsedMilliseconds
    }
    mutating func markHomeFirstData(elapsedMilliseconds: Int) {
        homeFirstDataMilliseconds = homeFirstDataMilliseconds ?? elapsedMilliseconds
    }
    mutating func markDynamicFirstData(elapsedMilliseconds: Int) {
        dynamicFirstDataMilliseconds = dynamicFirstDataMilliseconds ?? elapsedMilliseconds
    }
    mutating func markStartupWarmupStarted(elapsedMilliseconds: Int) {
        startupWarmupStartedMilliseconds = startupWarmupStartedMilliseconds ?? elapsedMilliseconds
    }
    mutating func markStartupWarmupFinished(elapsedMilliseconds: Int) {
        startupWarmupFinishedMilliseconds = startupWarmupFinishedMilliseconds ?? elapsedMilliseconds
    }
    mutating func recordNetworkRawChange() { networkRawChangeCount += 1 }
    mutating func recordNetworkRefreshBatch() { networkRefreshBatchCount += 1 }
}

nonisolated struct StageOneBaselineHistory: Codable, Equatable, Sendable {
    static let capacity = 20
    private(set) var snapshots: [StageOneBaselineSnapshot]
    init(snapshots: [StageOneBaselineSnapshot] = []) { self.snapshots = Array(snapshots.suffix(Self.capacity)) }
    mutating func upsert(_ snapshot: StageOneBaselineSnapshot) {
        if let index = snapshots.firstIndex(where: { $0.launchStartedAt == snapshot.launchStartedAt }) {
            snapshots[index] = snapshot
        } else { snapshots.append(snapshot) }
        snapshots = Array(snapshots.suffix(Self.capacity))
    }
    func networkSummary(excludingLaunchStartedAt: Date? = nil) -> StageOneNetworkSummary {
        StageOneNetworkSummary(snapshots: snapshots.filter { $0.launchStartedAt != excludingLaunchStartedAt })
    }
    static func decode(historyData: Data?, legacyLatestData: Data?) -> Self {
        let decoder = JSONDecoder()
        if let historyData, let history = try? decoder.decode(Self.self, from: historyData) { return history }
        if let historyData, let snapshots = try? decoder.decode([StageOneBaselineSnapshot].self, from: historyData) {
            return Self(snapshots: snapshots)
        }
        if let legacyLatestData,
            let snapshot = try? decoder.decode(StageOneBaselineSnapshot.self, from: legacyLatestData)
        { return Self(snapshots: [snapshot]) }
        return Self()
    }
}

nonisolated struct StageOneNetworkSummary: Equatable, Sendable {
    let sessionCount, rawChangeCount, refreshBatchCount: Int
    init(snapshots: [StageOneBaselineSnapshot]) {
        sessionCount = snapshots.count
        rawChangeCount = snapshots.reduce(0) { $0 + $1.networkRawChangeCount }
        refreshBatchCount = snapshots.reduce(0) { $0 + $1.networkRefreshBatchCount }
    }
    var averageRawChangeCount: Double { sessionCount > 0 ? Double(rawChangeCount) / Double(sessionCount) : 0 }
    var averageRefreshBatchCount: Double { sessionCount > 0 ? Double(refreshBatchCount) / Double(sessionCount) : 0 }
    var coalescingRatePercent: Int? {
        guard rawChangeCount > 0 else { return nil }
        return Int((Double(max(0, rawChangeCount - refreshBatchCount)) / Double(rawChangeCount) * 100).rounded())
    }
}

nonisolated final class CoalescedDiskPersistenceQueue: Sendable {
    private struct State: Sendable {
        var revision: UInt64 = 0
        var pendingWork: (@Sendable () -> Void)?
    }
    private let queue: DispatchQueue
    private let delay: TimeInterval
    private let state = OSAllocatedUnfairLock(initialState: State())
    init(label: String, delay: TimeInterval = 0.35) {
        self.queue = DispatchQueue(label: label, qos: .utility)
        self.delay = max(0, delay)
    }
    func enqueueRead<T: Sendable>(_ operation: @escaping @Sendable () -> T, completion: @escaping @Sendable (T) -> Void)
    { queue.async { completion(operation()) } }
    func scheduleWrite(_ operation: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            let scheduledRevision = state.withLock { s -> UInt64 in
                s.revision &+= 1
                s.pendingWork = operation
                return s.revision
            }
            guard delay > 0 else {
                flushOnQueue()
                return
            }
            queue.asyncAfter(deadline: .now() + delay) { [self] in
                let shouldFlush = state.withLock { $0.revision == scheduledRevision }
                if shouldFlush { flushOnQueue() }
            }
        }
    }
    func flush() { queue.async { [self] in flushOnQueue() } }
    func waitForPendingOperations() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                flushOnQueue()
                continuation.resume()
            }
        }
    }
    private func flushOnQueue() {
        let work = state.withLock { s -> (@Sendable () -> Void)? in
            let pending = s.pendingWork
            s.pendingWork = nil
            return pending
        }
        work?()
    }
}

nonisolated private final class StageOneBaselineDiskHistoryBox: Sendable {
    private let loadedHistory = OSAllocatedUnfairLock<StageOneBaselineHistory?>(initialState: nil)
    func loadIfNeeded(historyURL: URL, legacyLatestURL: URL) -> StageOneBaselineHistory {
        if let existing = loadedHistory.withLock({ $0 }) { return existing }
        let decoded = StageOneBaselineHistory.decode(
            historyData: try? Data(contentsOf: historyURL), legacyLatestData: try? Data(contentsOf: legacyLatestURL))
        return loadedHistory.withLock { current in
            if let current { return current }
            current = decoded
            return decoded
        }
    }
    func persist(snapshot: StageOneBaselineSnapshot, legacyDirectoryURL: URL, historyDirectoryURL: URL,
        latestSnapshotURL: URL, historyURL: URL) -> StageOneBaselineHistory {
        let baseHistory = loadIfNeeded(historyURL: historyURL, legacyLatestURL: latestSnapshotURL)
        let mergedHistory = loadedHistory.withLock { current -> StageOneBaselineHistory in
            var updated = current ?? baseHistory
            updated.upsert(snapshot)
            current = updated
            return updated
        }
        do {
            try FileManager.default.createDirectory(at: legacyDirectoryURL, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: historyDirectoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(snapshot).write(to: latestSnapshotURL, options: .atomic)
            try encoder.encode(mergedHistory).write(to: historyURL, options: .atomic)
        } catch {}
        return mergedHistory
    }
}

@MainActor final class StageOneBaselineMetricsStore: ObservableObject {
    static let shared = StageOneBaselineMetricsStore()
    private static let legacyDirectoryURL = URL.cachesDirectory.appending(
        path: "StageOneBaseline", directoryHint: .isDirectory)
    private static let historyDirectoryURL = URL.applicationSupportDirectory.appending(
        path: "StageOneBaseline", directoryHint: .isDirectory)
    static let latestSnapshotURL = legacyDirectoryURL.appending(path: "latest.json")
    static let historyURL = historyDirectoryURL.appending(path: "history.json")
    @Published private(set) var snapshot = StageOneBaselineSnapshot(launchStartedAt: Date())
    @Published private(set) var history = StageOneBaselineHistory()
    private var launchStartedUptime = ProcessInfo.processInfo.systemUptime
    private var hasRecordedCurrentLaunch = false
    private let persistenceQueue = CoalescedDiskPersistenceQueue(
        label: "cc.bili.stage-one-baseline-persistence", delay: 0.35)
    private let diskHistoryBox = StageOneBaselineDiskHistoryBox()
    private init() {
        let diskBox = diskHistoryBox
        let historyURL = Self.historyURL
        let latestURL = Self.latestSnapshotURL
        persistenceQueue.enqueueRead(
            { diskBox.loadIfNeeded(historyURL: historyURL, legacyLatestURL: latestURL) },
            completion: { [weak self] loadedHistory in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    var merged = loadedHistory
                    if self.hasRecordedCurrentLaunch {
                        merged.upsert(self.snapshot)
                    } else if let last = loadedHistory.snapshots.last { self.snapshot = last }
                    self.history = merged
                }
            })
    }
    func beginLaunch() {
        launchStartedUptime = ProcessInfo.processInfo.systemUptime
        commitMutation { $0 = StageOneBaselineSnapshot(launchStartedAt: Date()) }
    }
    func markHomeFirstInteractive() { markOnce(\.homeFirstInteractiveMilliseconds) }
    func markHomeFirstData() { markOnce(\.homeFirstDataMilliseconds) }
    func markDynamicFirstData() { markOnce(\.dynamicFirstDataMilliseconds) }
    func markStartupWarmupStarted() { markOnce(\.startupWarmupStartedMilliseconds) }
    func markStartupWarmupFinished() { markOnce(\.startupWarmupFinishedMilliseconds) }
    func recordNetworkRawChange() { commitMutation { $0.recordNetworkRawChange() } }
    func recordNetworkRefreshBatch() { commitMutation { $0.recordNetworkRefreshBatch() } }
    func flushPendingSaves() { persistenceQueue.flush() }
    private func markOnce(_ keyPath: WritableKeyPath<StageOneBaselineSnapshot, Int?>) {
        guard snapshot[keyPath: keyPath] == nil else { return }
        let elapsed = max(0, Int(((ProcessInfo.processInfo.systemUptime - launchStartedUptime) * 1_000).rounded()))
        commitMutation { $0[keyPath: keyPath] = elapsed }
    }
    private func commitMutation(_ mutate: (inout StageOneBaselineSnapshot) -> Void) {
        hasRecordedCurrentLaunch = true
        mutate(&snapshot)
        history.upsert(snapshot)
        let snapshotToWrite = snapshot
        let diskBox = diskHistoryBox
        let (legacyDir, historyDir, latestURL, historyURL) = (
            Self.legacyDirectoryURL, Self.historyDirectoryURL, Self.latestSnapshotURL, Self.historyURL)
        persistenceQueue.scheduleWrite {
            _ = diskBox.persist(snapshot: snapshotToWrite, legacyDirectoryURL: legacyDir,
                historyDirectoryURL: historyDir, latestSnapshotURL: latestURL, historyURL: historyURL)
        }
    }
}

struct VideoRotationFrameReport: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let metricsID: String
    let title: String?
    let message: String
    var copyText: String {
        ["CiliCili 旋转帧报告", "generated: \(Self.dateFormatter.string(from: date))", "metricsID: \(metricsID)",
            "title: \(title ?? "-")", message].joined(separator: "\n")
    }
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}

@MainActor final class VideoRotationFrameReportStore: ObservableObject {
    static let shared = VideoRotationFrameReportStore()
    @Published private(set) var latestReport: VideoRotationFrameReport?
    private init() {}
    func record(metricsID: String, title: String?, message: String) {
        latestReport = VideoRotationFrameReport(date: Date(), metricsID: metricsID, title: title, message: message)
    }
}

@MainActor final class VideoRotationFrameProbe: NSObject {
    private struct Sample { let elapsedMilliseconds, frameMilliseconds: Double }
    private struct ProbeEvent {
        let elapsedMilliseconds: Double
        let message: String
    }
    private var displayLink: CADisplayLink?
    private var finishTask: Task<Void, Never>?
    private var metricsID, title: String?
    private var startTimestamp: CFTimeInterval = 0
    private var previousFrameTimestamp: CFTimeInterval?
    private var samples = [Sample]()
    private var events = [ProbeEvent]()
    private var isRecording: Bool { displayLink != nil }
    func start(metricsID: String, title: String?, mode: String, generation: Int, toLandscape: Bool,
        coordinatorSummary: String, maximumFrameRate: Int) {
        finishTask?.cancel()
        if isRecording {
            mark("结束 reason=被新的旋转打断")
            stopAndRecordReport()
        }
        self.metricsID = metricsID
        self.title = title
        startTimestamp = CACurrentMediaTime()
        previousFrameTimestamp = nil
        samples.removeAll(keepingCapacity: true)
        events.removeAll(keepingCapacity: true)
        mark("开始 mode=\(mode) generation=\(generation) to=\(toLandscape ? "横屏" : "竖屏") \(coordinatorSummary)")
        let link = CADisplayLink(target: self, selector: #selector(displayLinkDidFire(_:)))
        let maxFPS = Float(max(maximumFrameRate, 60))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: maxFPS, preferred: maxFPS)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }
    func mark(_ message: String) {
        guard startTimestamp > 0 else { return }
        events.append(ProbeEvent(elapsedMilliseconds: (CACurrentMediaTime() - startTimestamp) * 1000, message: message))
        if events.count > 24 { events.removeFirst(events.count - 24) }
    }
    func finish(reason: String, delayNanoseconds: UInt64 = 1_200_000_000) {
        guard isRecording else { return }
        mark("结束 reason=\(reason)")
        finishTask?.cancel()
        finishTask = Task { @MainActor [weak self] in
            if delayNanoseconds > 0 { try? await Task.sleep(nanoseconds: delayNanoseconds) }
            guard let self, !Task.isCancelled else { return }
            self.stopAndRecordReport()
        }
    }
    func cancel() {
        finishTask?.cancel()
        stopDisplayLink()
        reset()
    }
    @objc private func displayLinkDidFire(_ link: CADisplayLink) {
        defer { previousFrameTimestamp = link.timestamp }
        guard let previousFrameTimestamp else { return }
        samples.append(
            Sample(
                elapsedMilliseconds: max(0, (link.timestamp - startTimestamp) * 1000),
                frameMilliseconds: max(0, (link.timestamp - previousFrameTimestamp) * 1000)))
        if samples.count > 420 { samples.removeFirst(samples.count - 420) }
    }
    private func stopAndRecordReport() {
        stopDisplayLink()
        defer { reset() }
        guard let metricsID else { return }
        VideoRotationFrameReportStore.shared.record(metricsID: metricsID, title: title, message: reportMessage())
    }
    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        finishTask = nil
    }
    private func reset() {
        metricsID = nil
        title = nil
        startTimestamp = 0
        previousFrameTimestamp = nil
        samples.removeAll(keepingCapacity: true)
        events.removeAll(keepingCapacity: true)
    }
    private func reportMessage() -> String {
        guard !samples.isEmpty else { return "旋转帧报告 samples=0 events=\(eventSummary)" }
        let frameValues = samples.map(\.frameMilliseconds).sorted()
        let targetFrameRate = percentile(0.5, in: frameValues) <= 12 ? 120 : 60
        let budget = 1000 / Double(targetFrameRate)
        let dropCount = samples.reduce(0) { $0 + max(0, Int(($1.frameMilliseconds / budget).rounded(.down)) - 1) }
        let avg = frameValues.reduce(0, +) / Double(frameValues.count)
        let worst = samples.sorted { $0.frameMilliseconds > $1.frameMilliseconds }.prefix(5).map { sample in
            let dropped = max(0, Int((sample.frameMilliseconds / budget).rounded(.down)) - 1)
            let near =
                events.min {
                    abs($0.elapsedMilliseconds - sample.elapsedMilliseconds)
                        < abs($1.elapsedMilliseconds - sample.elapsedMilliseconds)
                }?.message ?? "-"
            return "+\(secondsText(sample.elapsedMilliseconds))/\(millisecondsText(sample.frameMilliseconds))/drop=\(dropped)/near=\(near)"
        }.joined(separator: ";")
        return ["旋转帧报告", "duration=\(secondsText(samples.last?.elapsedMilliseconds ?? 0))", "samples=\(samples.count)",
            "target=\(targetFrameRate)fps", "budget=\(millisecondsText(budget))", "avg=\(millisecondsText(avg))",
            "p95=\(millisecondsText(percentile(0.95, in: frameValues)))",
            "p99=\(millisecondsText(percentile(0.99, in: frameValues)))",
            "max=\(millisecondsText(frameValues.last ?? 0))", "drop=\(dropCount)",
            "over=\(samples.filter { $0.frameMilliseconds > budget * 1.2 }.count)",
            "severe=\(samples.filter { $0.frameMilliseconds >= budget * 2 }.count)",
            "hitch=\(samples.filter { $0.frameMilliseconds >= 50 }.count)", "worst=\(worst)", "events=\(eventSummary)"
        ].joined(separator: " ")
    }
    private var eventSummary: String {
        events.suffix(8).map { "+\(secondsText($0.elapsedMilliseconds)):\($0.message)" }.joined(separator: ";")
    }
    private func percentile(_ p: Double, in values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let index = Int((Double(values.count - 1) * min(max(p, 0), 1)).rounded())
        return values[min(max(index, 0), values.count - 1)]
    }
    private func millisecondsText(_ value: Double) -> String { String(format: "%.1fms", value) }
    private func secondsText(_ milliseconds: Double) -> String { String(format: "%.2fs", milliseconds / 1000) }
}

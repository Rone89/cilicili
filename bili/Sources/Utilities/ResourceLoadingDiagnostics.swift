import Foundation
import os

nonisolated struct ResourceLoadingDiagnosticEvent: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case firstScreenWindow, backgroundPreloadDeferred, visibleImagePromoted
        case readRequestOwner, readRequestShared, readRequestFailure
        case dynamicSnapshotHit, dynamicSnapshotMiss, dynamicSnapshotExpired, dynamicSnapshotSaved
        case resumeWarmupHit, resumeWarmupTimeout
        var title: String {
            switch self {
            case .firstScreenWindow: "首屏优先窗口"
            case .backgroundPreloadDeferred: "后台预热延后"
            case .visibleImagePromoted: "屏幕图片提权"
            case .readRequestOwner: "接口新请求"
            case .readRequestShared: "接口复用结果"
            case .readRequestFailure: "合并接口失败"
            case .dynamicSnapshotHit: "动态快照命中"
            case .dynamicSnapshotMiss: "动态快照未命中"
            case .dynamicSnapshotExpired: "动态快照过期"
            case .dynamicSnapshotSaved: "动态快照已保存"
            case .resumeWarmupHit: "续播预热完成"
            case .resumeWarmupTimeout: "续播预热超时"
            }
        }
    }
    let id: UUID
    let timestamp: Date
    let kind: Kind
    let durationMilliseconds: Int
    let details: [String: String]
    var detailText: String { details.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ") }
}

nonisolated struct ResourceLoadingDiagnosticsSnapshot: Equatable, Sendable {
    var firstScreenWindowCount = 0, backgroundPreloadDeferredCount = 0, totalBackgroundPreloadDeferredMilliseconds = 0
    var visibleImagePromotionCount = 0
    var readRequestOwnerCount = 0, readRequestSharedCount = 0, readRequestFailureCount = 0
    var totalReadRequestMilliseconds = 0
    var dynamicSnapshotHitCount = 0, dynamicSnapshotMissCount = 0, dynamicSnapshotExpiredCount = 0
    var dynamicSnapshotSavedCount = 0, dynamicSnapshotSavedBytes = 0, totalDynamicSnapshotAgeMilliseconds = 0
    var resumeWarmupHitCount = 0, resumeWarmupTimeoutCount = 0, totalResumeWarmupMilliseconds = 0
    var events: [ResourceLoadingDiagnosticEvent] = []
    static let empty = Self()
    var averageBackgroundPreloadDeferredMilliseconds: Int {
        average(totalBackgroundPreloadDeferredMilliseconds, count: backgroundPreloadDeferredCount)
    }
    var averageReadRequestMilliseconds: Int {
        average(totalReadRequestMilliseconds, count: readRequestOwnerCount + readRequestSharedCount)
    }
    var averageDynamicSnapshotAgeMilliseconds: Int {
        average(totalDynamicSnapshotAgeMilliseconds, count: dynamicSnapshotHitCount)
    }
    var averageResumeWarmupMilliseconds: Int {
        average(totalResumeWarmupMilliseconds, count: resumeWarmupHitCount + resumeWarmupTimeoutCount)
    }
    private func average(_ total: Int, count: Int) -> Int { count > 0 ? total / count : 0 }
}

nonisolated final class ResourceLoadingDiagnostics: Sendable {
    static let shared = ResourceLoadingDiagnostics()
    private let maximumEventCount: Int
    private let shouldRecord: @Sendable () -> Bool
    private let storedSnapshot = OSAllocatedUnfairLock(initialState: ResourceLoadingDiagnosticsSnapshot.empty)
    init(maximumEventCount: Int = 60, shouldRecord: @escaping @Sendable () -> Bool = { true }) {
        self.maximumEventCount = max(maximumEventCount, 1)
        self.shouldRecord = shouldRecord
    }
    func record(_ kind: ResourceLoadingDiagnosticEvent.Kind, durationMilliseconds: Int = 0, value: Int = 0,
        details: [String: String] = [:]) {
        guard shouldRecord() else { return }
        let durationMs = max(durationMilliseconds, 0)
        let event = ResourceLoadingDiagnosticEvent(
            id: UUID(), timestamp: Date(), kind: kind, durationMilliseconds: durationMs, details: details)
        storedSnapshot.withLock { snapshot in
            switch kind {
            case .firstScreenWindow: snapshot.firstScreenWindowCount += 1
            case .backgroundPreloadDeferred:
                snapshot.backgroundPreloadDeferredCount += 1
                snapshot.totalBackgroundPreloadDeferredMilliseconds += durationMs
            case .visibleImagePromoted: snapshot.visibleImagePromotionCount += 1
            case .readRequestOwner:
                snapshot.readRequestOwnerCount += 1
                snapshot.totalReadRequestMilliseconds += durationMs
            case .readRequestShared:
                snapshot.readRequestSharedCount += 1
                snapshot.totalReadRequestMilliseconds += durationMs
            case .readRequestFailure: snapshot.readRequestFailureCount += 1
            case .dynamicSnapshotHit:
                snapshot.dynamicSnapshotHitCount += 1
                snapshot.totalDynamicSnapshotAgeMilliseconds += durationMs
            case .dynamicSnapshotMiss: snapshot.dynamicSnapshotMissCount += 1
            case .dynamicSnapshotExpired: snapshot.dynamicSnapshotExpiredCount += 1
            case .dynamicSnapshotSaved:
                snapshot.dynamicSnapshotSavedCount += 1
                snapshot.dynamicSnapshotSavedBytes += max(value, 0)
            case .resumeWarmupHit:
                snapshot.resumeWarmupHitCount += 1
                snapshot.totalResumeWarmupMilliseconds += durationMs
            case .resumeWarmupTimeout:
                snapshot.resumeWarmupTimeoutCount += 1
                snapshot.totalResumeWarmupMilliseconds += durationMs
            }
            snapshot.events.append(event)
            if snapshot.events.count > maximumEventCount {
                snapshot.events.removeFirst(snapshot.events.count - maximumEventCount)
            }
        }
    }
    func snapshot() -> ResourceLoadingDiagnosticsSnapshot { storedSnapshot.withLock { $0 } }
    func reset() { storedSnapshot.withLock { $0 = .empty } }
}

nonisolated enum ResourceLoadingDiagnosticsTextFormatter {
    private static let dateFormatterLock: OSAllocatedUnfairLock<DateFormatter> = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return OSAllocatedUnfairLock(initialState: formatter)
    }()
    private static func formatTimestamp(_ date: Date) -> String {
        dateFormatterLock.withLock { $0.string(from: date) }
    }
    static func makeText(snapshot: ResourceLoadingDiagnosticsSnapshot, featureStates: [(String, Bool)]) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
        let featureText = featureStates.map { "\($0.0)=\($0.1 ? "on" : "off")" }.joined(separator: " ")
        let savedSize = ByteCountFormatter.string(
            fromByteCount: Int64(snapshot.dynamicSnapshotSavedBytes), countStyle: .file)
        var lines = ["CiliCili 资源加载诊断", "generated: \(formatTimestamp(Date()))",
            "version: \(version) (\(build))", "资源加载调度: 已启用", "小功能: \(featureText)", "", "首屏资源优先",
            "  首屏优先窗口: \(snapshot.firstScreenWindowCount)",
            "  后台预热延后: \(snapshot.backgroundPreloadDeferredCount) · 平均 \(snapshot.averageBackgroundPreloadDeferredMilliseconds)ms",
            "", "屏幕图片提权", "  进行中预取提权: \(snapshot.visibleImagePromotionCount)", "", "重复接口合并",
            "  新请求: \(snapshot.readRequestOwnerCount)", "  复用结果: \(snapshot.readRequestSharedCount)",
            "  失败: \(snapshot.readRequestFailureCount)", "  平均等待: \(snapshot.averageReadRequestMilliseconds)ms", "",
            "动态页快速恢复",
            "  快照命中: \(snapshot.dynamicSnapshotHitCount) · 平均缓存年龄 \(snapshot.averageDynamicSnapshotAgeMilliseconds)ms",
            "  未命中: \(snapshot.dynamicSnapshotMissCount) · 过期: \(snapshot.dynamicSnapshotExpiredCount)",
            "  已保存: \(snapshot.dynamicSnapshotSavedCount) · 数据量: \(savedSize)", "", "断点续播预热",
            "  完成: \(snapshot.resumeWarmupHitCount) · 超时: \(snapshot.resumeWarmupTimeoutCount) · 平均 \(snapshot.averageResumeWarmupMilliseconds)ms",
            "", "最近事件"]
        if snapshot.events.isEmpty {
            lines.append("  暂无记录")
        } else {
            for event in snapshot.events.suffix(40).reversed() {
                let detail = event.detailText.isEmpty ? "" : " · \(event.detailText)"
                let dur = event.durationMilliseconds > 0 ? " · \(event.durationMilliseconds)ms" : ""
                lines.append("  \(formatTimestamp(event.timestamp)) · \(event.kind.title)\(dur)\(detail)")
            }
        }
        lines.append(contentsOf: ["", "隐私: 仅包含次数、耗时、缓存大小和功能状态，不包含链接、图片内容、账号、Cookie 或视频标题。"])
        return lines.joined(separator: "\n")
    }
}

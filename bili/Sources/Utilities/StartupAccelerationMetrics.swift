import Foundation
import os

nonisolated enum SWRSnapshotSurface: String, CaseIterable, Identifiable, Sendable {
    case home
    case dynamic
    case history
    case watchLater
    case favorites
    case favoriteFolder

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "首页"
        case .dynamic: "动态"
        case .history: "观看记录"
        case .watchLater: "稍后再看"
        case .favorites: "收藏夹"
        case .favoriteFolder: "收藏夹内容"
        }
    }
}

nonisolated enum SWRSnapshotOutcome: Sendable {
    case hit
    case miss
    case expired
}

nonisolated struct StartupStagePercentileStats: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let sampleCount: Int
    let p50Milliseconds: Int?
    let p90Milliseconds: Int?
    let maxMilliseconds: Int?
    let averageMilliseconds: Int?
}

nonisolated struct StartupStandbyStats: Equatable, Sendable {
    var prewarmStarted = 0
    var hit = 0
    var missEmpty = 0
    var missExpired = 0
    var missMismatch = 0
    var evicted = 0
    var rejectedByPolicy = 0
    var missOtherVideo = 0
    var missVariantMismatch = 0
    var pressCancelled = 0
    var lastVariantMismatchReason: String? = nil

    var totalConsumeAttempts: Int { hit + missEmpty + missExpired + missMismatch }

    var hitRatePercent: Int? {
        let total = totalConsumeAttempts
        guard total > 0 else { return nil }
        return Int((Double(hit) * 100 / Double(total)).rounded())
    }
}

nonisolated struct SWRSnapshotCounter: Identifiable, Equatable, Sendable {
    let surface: SWRSnapshotSurface
    var hit = 0
    var miss = 0
    var expired = 0

    var id: SWRSnapshotSurface { surface }

    var totalAttempts: Int { hit + miss + expired }

    var hitRatePercent: Int? {
        let total = totalAttempts
        guard total > 0 else { return nil }
        return Int((Double(hit) * 100 / Double(total)).rounded())
    }
}

nonisolated enum StartupAccelerationReportBuilder {
    static func percentiles(for values: [Int]) -> (p50: Int, p90: Int, max: Int, average: Int)? {
        let valid = values.filter { $0 >= 0 }.sorted()
        guard let last = valid.last else { return nil }
        let count = valid.count
        let p50Index = min(max(Int((Double(count) * 0.5).rounded(.up)) - 1, 0), count - 1)
        let p90Index = min(max(Int((Double(count) * 0.9).rounded(.up)) - 1, 0), count - 1)
        let sum = valid.reduce(0, +)
        let avg = Int((Double(sum) / Double(count)).rounded())
        return (p50: valid[p50Index], p90: valid[p90Index], max: last, average: avg)
    }

    static func stageSummaries(from sessions: [PlayerPerformanceSession]) -> [StartupStagePercentileStats] {
        let specs: [(id: String, title: String, value: (PlayerPerformanceSession) -> Int?)] = [
            ("detail", "详情加载", { $0.detailLoadMilliseconds }),
            ("playURL", "播放地址 PlayURL", { $0.playURLMilliseconds }),
            ("prepare", "播放器 Prepare", { $0.prepareMilliseconds }),
            ("prepareToFirstFrame", "Prepare → 首帧", {
                guard let playerFF = $0.firstFramePlayerMilliseconds,
                    let prepare = $0.prepareMilliseconds,
                    playerFF >= prepare
                else { return nil }
                return playerFF - prepare
            }),
            ("playerFirstFrame", "播放器首帧", { $0.firstFramePlayerMilliseconds }),
            ("totalFirstFrame", "总首帧", { $0.firstFrameTotalMilliseconds }),
        ]
        return specs.map { spec in
            let values = sessions.compactMap(spec.value).filter { $0 >= 0 }
            let stats = percentiles(for: values)
            return StartupStagePercentileStats(
                id: spec.id,
                title: spec.title,
                sampleCount: values.count,
                p50Milliseconds: stats?.p50,
                p90Milliseconds: stats?.p90,
                maxMilliseconds: stats?.max,
                averageMilliseconds: stats?.average)
        }
    }

    static func slowestSessions(from sessions: [PlayerPerformanceSession], limit: Int = 5) -> [PlayerPerformanceSession] {
        sessions
            .filter { $0.firstFrameTotalMilliseconds != nil || $0.firstFramePlayerMilliseconds != nil }
            .sorted {
                let lhs = $0.firstFrameTotalMilliseconds ?? $0.firstFramePlayerMilliseconds ?? 0
                let rhs = $1.firstFrameTotalMilliseconds ?? $1.firstFramePlayerMilliseconds ?? 0
                return lhs > rhs
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    static func bottleneckHint(stages: [StartupStagePercentileStats], standby: StartupStandbyStats) -> String {
        let candidateIDs: Set<String> = ["detail", "playURL", "prepare", "prepareToFirstFrame", "playerFirstFrame"]
        let dominant = stages
            .filter { candidateIDs.contains($0.id) && ($0.p90Milliseconds ?? 0) > 0 }
            .max { ($0.p90Milliseconds ?? 0) < ($1.p90Milliseconds ?? 0) }
        guard let dominant, let p90 = dominant.p90Milliseconds else {
            return "暂无足够的起播样本，先正常打开 3–5 个视频后再回来查看。"
        }
        var parts: [String] = []
        switch dominant.id {
        case "playURL":
            parts.append("主要耗时集中在「播放地址 PlayURL」（P90 \(p90) ms），优先检查网络 RTT、WBI/降级路径或预热命中率。")
        case "detail":
            parts.append("主要耗时集中在「详情加载」（P90 \(p90) ms），建议关注未携带 CID 的入口或番剧详情解析。")
        case "prepare":
            parts.append("主要耗时集中在「播放器 Prepare」（P90 \(p90) ms），重点看本地 HLS 建桥与 init/sidx 拉取。")
        case "prepareToFirstFrame":
            parts.append("主要耗时集中在「Prepare → 首帧」（P90 \(p90) ms），重点看首片 seg-0 CDN 传输、对冲延迟或 VideoToolbox 首帧解码。")
        case "playerFirstFrame":
            parts.append("主要耗时集中在「播放器首帧」（P90 \(p90) ms），主要受 CDN 首片传输或 AVPlayer/VideoToolbox 首帧解码影响。")
        default:
            parts.append("当前最慢阶段为「\(dominant.title)」（P90 \(p90) ms）。")
        }
        if standby.totalConsumeAttempts >= 3, let rate = standby.hitRatePercent, rate < 30 {
            parts.append("预解码池命中率仅 \(rate)%（空 \(standby.missEmpty) / 过期 \(standby.missExpired) / 不匹配 \(standby.missMismatch)）。")
        }
        return parts.joined(separator: " ")
    }

    static func stageGapSummary(for session: PlayerPerformanceSession, minimumMilliseconds: Int = 20) -> String? {
        let pairs: [(String, Date?, Date?)] = [
            ("开→详", session.openedAt, session.detailStartedAt),
            ("详→流", session.detailStartedAt, session.playURLStartedAt),
            ("流→播", session.playURLLoadedAt, session.playerCreatedAt),
            ("播→准", session.playerCreatedAt, session.prepareStartedAt),
            ("准→放", session.prepareReturnedAt, session.playRequestedAt),
        ]
        let parts = pairs.compactMap { label, start, end -> String? in
            guard let start, let end else { return nil }
            let ms = Int((end.timeIntervalSince(start) * 1_000).rounded())
            guard ms >= minimumMilliseconds else { return nil }
            return "\(label)=\(ms)ms"
        }
        guard !parts.isEmpty else { return nil }
        return "缝隙(\(parts.joined(separator: " ")))"
    }

    static func formattedReport(
        stages: [StartupStagePercentileStats],
        standby: StartupStandbyStats,
        snapshots: [SWRSnapshotCounter],
        slowSessions: [PlayerPerformanceSession],
        appVersion: String,
        buildNumber: String
    ) -> String {
        var lines: [String] = [
            "cilicili 起播耗时与命中率汇总",
            "版本: v\(appVersion) (\(buildNumber))",
            "诊断结论: \(bottleneckHint(stages: stages, standby: standby))",
            "",
            "[起播各阶段耗时]",
        ]
        for stage in stages {
            let p50 = stage.p50Milliseconds.map { "\($0)ms" } ?? "-"
            let p90 = stage.p90Milliseconds.map { "\($0)ms" } ?? "-"
            let maxMs = stage.maxMilliseconds.map { "\($0)ms" } ?? "-"
            let avg = stage.averageMilliseconds.map { "\($0)ms" } ?? "-"
            lines.append("- \(stage.title) (n=\(stage.sampleCount)): P50=\(p50) P90=\(p90) 平均=\(avg) 最慢=\(maxMs)")
        }
        if let prepareStage = stages.first(where: { $0.id == "prepare" }),
            let totalStage = stages.first(where: { $0.id == "totalFirstFrame" }),
            prepareStage.sampleCount > totalStage.sampleCount
        {
            lines.append("  (注: Prepare 含 \(prepareStage.sampleCount - totalStage.sampleCount) 次未出帧/中断样本)")
        }
        lines.append("")
        lines.append("[预解码池 VideoPlaybackStandbyPool]")
        let standbyRate = standby.hitRatePercent.map { "\($0)%" } ?? "-"
        let hasRecordedSessions = stages.contains { $0.sampleCount > 0 }
        let restartNote =
            (standby.totalConsumeAttempts == 0 && standby.prewarmStarted == 0 && hasRecordedSessions)
            ? " [注: 进程重启后本轮尚无新起播，上方耗时含持久化历史样本]" : ""
        let variantReasonSuffix = standby.lastVariantMismatchReason.map { ":\($0)" } ?? ""
        let mismatchDetail =
            (standby.missOtherVideo > 0 || standby.missVariantMismatch > 0)
            ? "(跨视频\(standby.missOtherVideo)/同视频\(standby.missVariantMismatch)\(variantReasonSuffix))" : ""
        let pressCancelPart = standby.pressCancelled > 0 ? " 滑屏回收=\(standby.pressCancelled)" : ""
        lines.append(
            "- 命中率=\(standbyRate) (命中=\(standby.hit) 空=\(standby.missEmpty) 过期=\(standby.missExpired) 不匹配=\(standby.missMismatch)\(mismatchDetail) 驱逐=\(standby.evicted)\(pressCancelPart) 跳过=\(standby.rejectedByPolicy) 启动=\(standby.prewarmStarted))\(restartNote)")
        lines.append("")
        lines.append("[SWR 本地磁盘快照命中率]")
        for item in snapshots {
            let rate = item.hitRatePercent.map { "\($0)%" } ?? "-"
            lines.append("- \(item.surface.title): 命中率=\(rate) (命中=\(item.hit) 未命中=\(item.miss) 过期=\(item.expired))")
        }
        if !slowSessions.isEmpty {
            lines.append("")
            lines.append("[最慢 \(slowSessions.count) 次起播]")
            for session in slowSessions {
                let rawTitle = (session.title ?? session.id).replacingOccurrences(of: "\n", with: " ")
                let title = String(rawTitle.prefix(24))
                let total = session.firstFrameTotalMilliseconds.map { "\($0)ms" } ?? "-"
                let detail = session.detailLoadMilliseconds.map { "\($0)ms" } ?? "-"
                let playURL = session.playURLMilliseconds.map { "\($0)ms" } ?? "-"
                let prepare = session.prepareMilliseconds.map { "\($0)ms" } ?? "-"
                let playerFF = session.firstFramePlayerMilliseconds.map { "\($0)ms" } ?? "-"
                var tags: [String] = []
                if let network = session.startupNetworkTitle, !network.isEmpty { tags.append(network) }
                if let q = session.startupQuality, q > 0 { tags.append("q\(q)") }
                if let codec = session.startupCodec, !codec.isEmpty { tags.append(codec) }
                if let source = (session.startupPlayURLSource ?? session.startupSource)?.trimmingCharacters(
                    in: .whitespacesAndNewlines), !source.isEmpty, source.lowercased() != "unknown"
                {
                    tags.append(source)
                }
                if let stalls = session.accessLogStallCount, stalls > 0 { tags.append("卡顿\(stalls)") }
                let suffix = tags.isEmpty ? "" : " [\(tags.joined(separator: "/"))]"
                let gapSuffix = stageGapSummary(for: session).map { " \($0)" } ?? ""
                lines.append("- \(title): 总首帧=\(total) 详情=\(detail) PlayURL=\(playURL) Prepare=\(prepare) 播放器首帧=\(playerFF)\(suffix)\(gapSuffix)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

nonisolated final class StartupAccelerationMetricsStore: @unchecked Sendable {
    static let shared = StartupAccelerationMetricsStore()

    private struct State {
        var standby = StartupStandbyStats()
        var snapshots: [SWRSnapshotSurface: SWRSnapshotCounter] = Dictionary(
            uniqueKeysWithValues: SWRSnapshotSurface.allCases.map { ($0, SWRSnapshotCounter(surface: $0)) })
    }

    private let lock = OSAllocatedUnfairLock<State>(initialState: State())

    func recordStandbyPrewarmStarted() {
        lock.withLock { $0.standby.prewarmStarted &+= 1 }
    }

    func recordStandbyHit() {
        lock.withLock { $0.standby.hit &+= 1 }
    }

    func recordStandbyMissEmpty() {
        lock.withLock { $0.standby.missEmpty &+= 1 }
    }

    func recordStandbyMissExpired() {
        lock.withLock { $0.standby.missExpired &+= 1 }
    }

    func recordStandbyMissMismatch() {
        lock.withLock { $0.standby.missMismatch &+= 1 }
    }

    func recordStandbyMissOtherVideo() {
        lock.withLock {
            $0.standby.missMismatch &+= 1
            $0.standby.missOtherVideo &+= 1
        }
    }

    func recordStandbyMissVariantMismatch(reason: String? = nil) {
        lock.withLock {
            $0.standby.missMismatch &+= 1
            $0.standby.missVariantMismatch &+= 1
            if let reason, !reason.isEmpty {
                $0.standby.lastVariantMismatchReason = reason
            }
        }
    }

    func recordStandbyPressCancelled() {
        lock.withLock { $0.standby.pressCancelled &+= 1 }
    }

    func recordStandbyEvicted() {
        lock.withLock { $0.standby.evicted &+= 1 }
    }

    func recordStandbyRejectedByPolicy() {
        lock.withLock { $0.standby.rejectedByPolicy &+= 1 }
    }

    func recordSnapshot(_ outcome: SWRSnapshotOutcome, surface: SWRSnapshotSurface) {
        lock.withLock { state in
            var counter = state.snapshots[surface] ?? SWRSnapshotCounter(surface: surface)
            switch outcome {
            case .hit: counter.hit &+= 1
            case .miss: counter.miss &+= 1
            case .expired: counter.expired &+= 1
            }
            state.snapshots[surface] = counter
        }
    }

    func standbySnapshot() -> StartupStandbyStats {
        lock.withLock { $0.standby }
    }

    func snapshotCounters() -> [SWRSnapshotCounter] {
        lock.withLock { state in
            SWRSnapshotSurface.allCases.map { state.snapshots[$0] ?? SWRSnapshotCounter(surface: $0) }
        }
    }

    func reset() {
        lock.withLock { $0 = State() }
    }
}

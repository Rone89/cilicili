import Combine
import Foundation
import MetricKit
import os

nonisolated enum HangDiagnosticKind: String, Codable, Sendable, CaseIterable {
    case hang
    case crash
    case cpuException
    case diskWriteException
    case hangMetricSummary

    var title: String {
        switch self {
        case .hang: "主线程卡顿"
        case .crash: "崩溃"
        case .cpuException: "CPU 异常"
        case .diskWriteException: "磁盘写入异常"
        case .hangMetricSummary: "系统卡顿周期汇总"
        }
    }
}

nonisolated struct HangDiagnosticRecord: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let kind: HangDiagnosticKind
    let recordedAt: Date
    let appVersion: String
    let buildNumber: String
    let osVersion: String
    let durationMilliseconds: Int?
    let summary: String
    let callStackPreview: String
}

nonisolated enum HangCallStackTreeParser {
    private static let redactedPlaceholder = "[redacted]"
    private static let urlRegex = try? NSRegularExpression(pattern: #"https?://\S+"#, options: [.caseInsensitive])
    private static let credentialRegexes: [NSRegularExpression] = [
        try? NSRegularExpression(pattern: #"SESSDATA=[^;\s&]+"#, options: [.caseInsensitive]),
        try? NSRegularExpression(pattern: #"bili_jct=[^;\s&]+"#, options: [.caseInsensitive]),
        try? NSRegularExpression(pattern: #"access_key=[^;\s&]+"#, options: [.caseInsensitive]),
        try? NSRegularExpression(pattern: #"DedeUserID=[^;\s&]+"#, options: [.caseInsensitive]),
        try? NSRegularExpression(pattern: #"Cookie:\s*[^\r\n]+"#, options: [.caseInsensitive]),
    ].compactMap { $0 }

    static func summarize(jsonData: Data, maxFrames: Int = 12) -> (headline: String, preview: String) {
        guard !jsonData.isEmpty,
            let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
            let callStacks = root["callStacks"] as? [[String: Any]], !callStacks.isEmpty
        else {
            return ("无可用调用栈", "")
        }

        let targetStack = callStacks.first(where: { ($0["threadAttributed"] as? Bool) == true }) ?? callStacks[0]
        guard let rootFrames = targetStack["callStackRootFrames"] as? [[String: Any]], !rootFrames.isEmpty else {
            return ("无可用调用栈", "")
        }

        var lines: [String] = []
        let limit = max(1, maxFrames)
        var currentCandidates = rootFrames

        while lines.count < limit, let bestFrame = heaviestFrame(in: currentCandidates) {
            let binaryName = redactSensitiveText((bestFrame["binaryName"] as? String) ?? "unknown")
            let symbol = (bestFrame["symbolName"] as? String).map(redactSensitiveText)
            let offsetBytes = (bestFrame["offsetIntoBinaryTextSegment"] as? NSNumber)?.uint64Value
            let sampleCount = (bestFrame["sampleCount"] as? NSNumber)?.intValue ?? 0

            var line = "#\(lines.count) \(binaryName)"
            if let symbol, !symbol.isEmpty {
                line += " \(symbol)"
            }
            if let offsetBytes {
                line += " +0x" + String(offsetBytes, radix: 16)
            }
            if sampleCount > 0 {
                line += " (samples: \(sampleCount))"
            }
            lines.append(line)

            guard let subFrames = bestFrame["subFrames"] as? [[String: Any]], !subFrames.isEmpty else { break }
            currentCandidates = subFrames
        }

        guard !lines.isEmpty else { return ("无可用调用栈", "") }
        let previewText = String(lines.joined(separator: "\n").prefix(2_000))
        return (lines[0], previewText)
    }

    static func summarizeHangHistogram(_ buckets: [(startMs: Double, endMs: Double, count: Int)])
        -> (totalCount: Int, worstBucketEndMs: Int)?
    {
        var totalCount = 0
        var worstEndMs: Double = 0
        for bucket in buckets where bucket.count > 0 {
            totalCount += bucket.count
            worstEndMs = max(worstEndMs, bucket.endMs)
        }
        guard totalCount > 0 else { return nil }
        return (totalCount, max(0, Int(worstEndMs.rounded())))
    }

    static func redactSensitiveText(_ raw: String) -> String {
        var output = raw
        if let urlRegex {
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            output = urlRegex.stringByReplacingMatches(in: output, range: range, withTemplate: redactedPlaceholder)
        }
        for regex in credentialRegexes {
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            output = regex.stringByReplacingMatches(in: output, range: range, withTemplate: redactedPlaceholder)
        }
        return output
    }

    private static func heaviestFrame(in frames: [[String: Any]]) -> [String: Any]? {
        frames.max { lhs, rhs in
            let lCount = (lhs["sampleCount"] as? NSNumber)?.intValue ?? 0
            let rCount = (rhs["sampleCount"] as? NSNumber)?.intValue ?? 0
            return lCount < rCount
        }
    }
}

@MainActor final class MainThreadHangDiagnosticsStore: ObservableObject {
    static let shared = MainThreadHangDiagnosticsStore(defersInitialDiskLoad: true)
    static let maxRecordCount = 30
    static let maxStorageBytes = 256 * 1024

    nonisolated private struct PersistedPayload: Codable, Sendable {
        let lastDeliveryAt: Date?
        let records: [HangDiagnosticRecord]
    }

    @Published private(set) var records: [HangDiagnosticRecord] = []
    @Published private(set) var lastDeliveryAt: Date?
    @Published private(set) var isSubscribed = false

    private let storageURL: URL
    private let fileManager: FileManager
    private var hasLoadedFromDisk = false
    private var isLoadingFromDiskAsync = false

    init(storageURL: URL? = nil, fileManager: FileManager = .default, defersInitialDiskLoad: Bool = false) {
        self.storageURL = storageURL
            ?? URL.cachesDirectory.appending(path: "MainThreadHangDiagnostics/reports.json")
        self.fileManager = fileManager
        if !defersInitialDiskLoad {
            loadFromDisk()
        }
    }

    func loadFromDiskIfNeededAsync() {
        guard !hasLoadedFromDisk, !isLoadingFromDiskAsync else { return }
        isLoadingFromDiskAsync = true
        let url = storageURL
        Task.detached(priority: .utility) {
            let decoded: PersistedPayload? = {
                guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
                return try? JSONDecoder().decode(PersistedPayload.self, from: data)
            }()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isLoadingFromDiskAsync = false
                guard !self.hasLoadedFromDisk else { return }
                self.hasLoadedFromDisk = true
                if let payload = decoded {
                    if self.records.isEmpty {
                        self.records = payload.records
                    } else {
                        var merged = Dictionary(
                            payload.records.map { ($0.id, $0) }, uniquingKeysWith: { existing, _ in existing })
                        for record in self.records { merged[record.id] = record }
                        self.records = Array(
                            merged.values.sorted {
                                if $0.recordedAt != $1.recordedAt { return $0.recordedAt > $1.recordedAt }
                                return $0.id > $1.id
                            }.prefix(Self.maxRecordCount))
                    }
                    if self.lastDeliveryAt == nil { self.lastDeliveryAt = payload.lastDeliveryAt }
                }
            }
        }
    }

    func setSubscribed(_ subscribed: Bool) {
        if isSubscribed != subscribed { isSubscribed = subscribed }
    }

    func append(_ newRecords: [HangDiagnosticRecord], deliveredAt: Date = Date()) {
        if !hasLoadedFromDisk { loadFromDisk() }
        guard !newRecords.isEmpty else {
            lastDeliveryAt = deliveredAt
            saveToDisk()
            return
        }
        var mergedByID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { existing, _ in existing })
        for record in newRecords {
            mergedByID[record.id] = record
        }
        var sorted = mergedByID.values.sorted {
            if $0.recordedAt != $1.recordedAt { return $0.recordedAt > $1.recordedAt }
            return $0.id > $1.id
        }
        if sorted.count > Self.maxRecordCount {
            sorted = Array(sorted.prefix(Self.maxRecordCount))
        }
        records = trimToByteBudget(sorted)
        lastDeliveryAt = deliveredAt
        saveToDisk()
    }

    func clearAll() {
        hasLoadedFromDisk = true
        records = []
        lastDeliveryAt = nil
        try? fileManager.removeItem(at: storageURL)
    }

    var hangCount: Int { records.filter { $0.kind == .hang }.count }
    var crashCount: Int { records.filter { $0.kind == .crash }.count }
    var cpuExceptionCount: Int { records.filter { $0.kind == .cpuException }.count }
    var diskWriteExceptionCount: Int { records.filter { $0.kind == .diskWriteException }.count }
    var worstHangMilliseconds: Int? {
        records.compactMap { ($0.kind == .hang || $0.kind == .hangMetricSummary) ? $0.durationMilliseconds : nil }
            .max()
    }

    func formattedExportReport() -> String {
        let formatter = ISO8601DateFormatter()
        var lines: [String] = [
            "cilicili 主线程卡顿与崩溃诊断报告 (MetricKit)",
            "订阅状态: \(isSubscribed ? "已启用" : "未启用")",
            "最近投递: \(lastDeliveryAt.map { formatter.string(from: $0) } ?? "-")",
            "统计: 卡顿=\(hangCount), 崩溃=\(crashCount), CPU异常=\(cpuExceptionCount), 磁盘写入异常=\(diskWriteExceptionCount), 最长卡顿=\(worstHangMilliseconds.map { "\($0)ms" } ?? "-")",
            "",
        ]
        for (index, record) in records.enumerated() {
            lines.append("[\(index + 1)] \(record.kind.title) | \(formatter.string(from: record.recordedAt)) | v\(record.appVersion) (\(record.buildNumber)) | \(record.osVersion)")
            if let ms = record.durationMilliseconds {
                lines.append("耗时: \(ms)ms")
            }
            lines.append("摘要: \(HangCallStackTreeParser.redactSensitiveText(record.summary))")
            if !record.callStackPreview.isEmpty {
                lines.append(HangCallStackTreeParser.redactSensitiveText(record.callStackPreview))
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private func trimToByteBudget(_ sorted: [HangDiagnosticRecord]) -> [HangDiagnosticRecord] {
        var candidate = sorted
        let encoder = JSONEncoder()
        while candidate.count > 1,
            let data = try? encoder.encode(PersistedPayload(lastDeliveryAt: lastDeliveryAt, records: candidate)),
            data.count > Self.maxStorageBytes
        {
            candidate.removeLast()
        }
        return candidate
    }

    private func loadFromDisk() {
        hasLoadedFromDisk = true
        guard let data = try? Data(contentsOf: storageURL, options: .mappedIfSafe),
            let payload = try? JSONDecoder().decode(PersistedPayload.self, from: data)
        else { return }
        records = payload.records
        lastDeliveryAt = payload.lastDeliveryAt
    }

    private func saveToDisk() {
        let directory = storageURL.deletingLastPathComponent()
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let payload = PersistedPayload(lastDeliveryAt: lastDeliveryAt, records: records)
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}

final class MainThreadHangDiagnosticsCollector: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = MainThreadHangDiagnosticsCollector()
    private let startedLock = OSAllocatedUnfairLock(initialState: false)

    func start() {
        let shouldStart = startedLock.withLock { started -> Bool in
            guard !started else { return false }
            started = true
            return true
        }
        guard shouldStart else { return }
        MXMetricManager.shared.add(self)
        Task { @MainActor in
            MainThreadHangDiagnosticsStore.shared.setSubscribed(true)
        }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var extracted: [HangDiagnosticRecord] = []
        let deliveryDate = Date()

        func resolveMetadata(_ diagnostic: MXDiagnostic) -> (appVersion: String, buildNumber: String, osVersion: String) {
            let appVersion = diagnostic.applicationVersion
            let buildNumber = diagnostic.metaData.applicationBuildVersion
            let osVersion = diagnostic.metaData.osVersion
            return (appVersion, buildNumber, osVersion)
        }

        for payload in payloads {
            let timestamp = payload.timeStampEnd

            if let hangs = payload.hangDiagnostics {
                for (index, hang) in hangs.enumerated() {
                    let meta = resolveMetadata(hang)
                    let durationMs = Int(hang.hangDuration.converted(to: .milliseconds).value.rounded())
                    let stack = HangCallStackTreeParser.summarize(jsonData: hang.callStackTree.jsonRepresentation())
                    let id = "hang-\(Int(timestamp.timeIntervalSince1970))-\(durationMs)-\(index)-\(stack.headline.hashValue)"
                    extracted.append(
                        HangDiagnosticRecord(
                            id: id, kind: .hang, recordedAt: timestamp, appVersion: meta.appVersion,
                            buildNumber: meta.buildNumber, osVersion: meta.osVersion, durationMilliseconds: durationMs,
                            summary: "主线程阻塞 \(durationMs)ms · \(stack.headline)", callStackPreview: stack.preview))
                }
            }

            if let crashes = payload.crashDiagnostics {
                for (index, crash) in crashes.enumerated() {
                    let meta = resolveMetadata(crash)
                    let stack = HangCallStackTreeParser.summarize(jsonData: crash.callStackTree.jsonRepresentation())
                    let signal = crash.signal?.stringValue ?? "-"
                    let code = crash.exceptionCode?.stringValue ?? "-"
                    let reason = HangCallStackTreeParser.redactSensitiveText(crash.terminationReason ?? "")
                    let summary = reason.isEmpty
                        ? "Signal \(signal) / Code \(code) · \(stack.headline)"
                        : "\(reason) (Signal \(signal)) · \(stack.headline)"
                    let id = "crash-\(Int(timestamp.timeIntervalSince1970))-\(index)-\(stack.headline.hashValue)"
                    extracted.append(
                        HangDiagnosticRecord(
                            id: id, kind: .crash, recordedAt: timestamp, appVersion: meta.appVersion,
                            buildNumber: meta.buildNumber, osVersion: meta.osVersion, durationMilliseconds: nil,
                            summary: summary, callStackPreview: stack.preview))
                }
            }

            if let cpuExceptions = payload.cpuExceptionDiagnostics {
                for (index, cpu) in cpuExceptions.enumerated() {
                    let meta = resolveMetadata(cpu)
                    let stack = HangCallStackTreeParser.summarize(jsonData: cpu.callStackTree.jsonRepresentation())
                    let cpuTimeSec = Int(cpu.totalCPUTime.converted(to: .seconds).value.rounded())
                    let id = "cpu-\(Int(timestamp.timeIntervalSince1970))-\(cpuTimeSec)-\(index)"
                    extracted.append(
                        HangDiagnosticRecord(
                            id: id, kind: .cpuException, recordedAt: timestamp, appVersion: meta.appVersion,
                            buildNumber: meta.buildNumber, osVersion: meta.osVersion, durationMilliseconds: nil,
                            summary: "CPU 异常 (总CPU \(cpuTimeSec)s) · \(stack.headline)", callStackPreview: stack.preview))
                }
            }

            if let diskExceptions = payload.diskWriteExceptionDiagnostics {
                for (index, disk) in diskExceptions.enumerated() {
                    let meta = resolveMetadata(disk)
                    let stack = HangCallStackTreeParser.summarize(jsonData: disk.callStackTree.jsonRepresentation())
                    let writesMB = Int(disk.totalWritesCaused.converted(to: .megabytes).value.rounded())
                    let id = "disk-\(Int(timestamp.timeIntervalSince1970))-\(writesMB)-\(index)"
                    extracted.append(
                        HangDiagnosticRecord(
                            id: id, kind: .diskWriteException, recordedAt: timestamp, appVersion: meta.appVersion,
                            buildNumber: meta.buildNumber, osVersion: meta.osVersion, durationMilliseconds: nil,
                            summary: "异常磁盘写入 \(writesMB)MB · \(stack.headline)", callStackPreview: stack.preview))
                }
            }
        }

        Task { @MainActor in
            MainThreadHangDiagnosticsStore.shared.append(extracted, deliveredAt: deliveryDate)
        }
    }

    nonisolated static func makeHangMetricSummaryRecord(
        buckets: [(startMs: Double, endMs: Double, count: Int)],
        endDate: Date,
        latestApplicationVersion: String,
        applicationBuildVersion: String?,
        osVersion: String?
    ) -> HangDiagnosticRecord? {
        guard let summary = HangCallStackTreeParser.summarizeHangHistogram(buckets) else { return nil }
        let trimmedVersion = latestApplicationVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let appVersion = trimmedVersion.isEmpty ? "-" : trimmedVersion
        let trimmedBuild = applicationBuildVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let buildNumber = trimmedBuild.isEmpty ? "-" : trimmedBuild
        let trimmedOS = osVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedOS = trimmedOS.isEmpty ? "-" : trimmedOS
        let id = "metric-hang-\(Int(endDate.timeIntervalSince1970))-\(summary.totalCount)-\(summary.worstBucketEndMs)"
        return HangDiagnosticRecord(
            id: id, kind: .hangMetricSummary, recordedAt: endDate, appVersion: appVersion,
            buildNumber: buildNumber, osVersion: resolvedOS, durationMilliseconds: summary.worstBucketEndMs,
            summary: "周期卡顿样本 \(summary.totalCount) 次，最长桶上界 \(summary.worstBucketEndMs)ms",
            callStackPreview: "")
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        var summaries: [HangDiagnosticRecord] = []
        let deliveryDate = Date()

        for payload in payloads {
            guard let hangHistogram = payload.applicationResponsivenessMetrics?.histogrammedApplicationHangTime else {
                continue
            }
            var buckets: [(startMs: Double, endMs: Double, count: Int)] = []
            let enumerator = hangHistogram.bucketEnumerator
            while let bucket = enumerator.nextObject() as? MXHistogramBucket<UnitDuration> {
                buckets.append((
                    startMs: bucket.bucketStart.converted(to: .milliseconds).value,
                    endMs: bucket.bucketEnd.converted(to: .milliseconds).value,
                    count: bucket.bucketCount
                ))
            }
            if let record = Self.makeHangMetricSummaryRecord(
                buckets: buckets,
                endDate: payload.timeStampEnd,
                latestApplicationVersion: payload.latestApplicationVersion,
                applicationBuildVersion: payload.metaData?.applicationBuildVersion,
                osVersion: payload.metaData?.osVersion)
            {
                summaries.append(record)
            }
        }

        guard !summaries.isEmpty else { return }
        Task { @MainActor in
            MainThreadHangDiagnosticsStore.shared.append(summaries, deliveredAt: deliveryDate)
        }
    }
}

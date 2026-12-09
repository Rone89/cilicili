import Foundation
import SwiftUI
import UIKit

nonisolated struct ResourceCacheCategoryBreakdown: Equatable, Sendable {
    let imageBytes: Int
    let videoBytes: Int
    let otherBytes: Int
    var totalBytes: Int { imageBytes + videoBytes + otherBytes }
    var imageFraction: Double { fraction(of: imageBytes) }
    var videoFraction: Double { fraction(of: videoBytes) }
    var otherFraction: Double { fraction(of: otherBytes) }
    init(imageBytes: Int, videoBytes: Int, otherBytes: Int) {
        self.imageBytes = max(0, imageBytes)
        self.videoBytes = max(0, videoBytes)
        self.otherBytes = max(0, otherBytes)
    }
    init(summary: ResourceCacheSummary) {
        self.init(
            imageBytes: summary.image.diskUsage,
            videoBytes: max(0, summary.videoRangeMedia.estimatedBytes) + max(0, summary.progressiveMedia.estimatedBytes),
            otherBytes: max(0, summary.api.diskUsage) + max(0, summary.apiMemory.estimatedBytes)
                + max(0, summary.danmakuSegments.estimatedBytes))
    }
    private func fraction(of part: Int) -> Double {
        let total = totalBytes
        guard total > 0 else { return 0 }
        return Double(part) / Double(total)
    }
}

nonisolated enum ResourceCachePresentationPolicy {
    static let offersUserCategoryClearActions = true

    static func navigationTitle(isDeveloperMode: Bool) -> String {
        isDeveloperMode ? "资源缓存管理" : "缓存管理"
    }

    static func segmentWidths(
        totalWidth: CGFloat, spacing: CGFloat = 2, breakdown: ResourceCacheCategoryBreakdown
    ) -> (image: CGFloat, video: CGFloat, other: CGFloat) {
        let clampedTotal = max(totalWidth, 0)
        guard breakdown.totalBytes > 0, clampedTotal > 0 else { return (0, 0, 0) }
        let parts: [Int] = [breakdown.imageBytes, breakdown.videoBytes, breakdown.otherBytes]
        let activeCount = parts.filter { $0 > 0 }.count
        let available = max(0, clampedTotal - spacing * CGFloat(max(0, activeCount - 1)))
        guard available > 0 else { return (0, 0, 0) }

        let minSegment: CGFloat = min(4, available / CGFloat(max(activeCount, 1)))
        var widths: [CGFloat] = parts.map { bytes in
            bytes > 0 ? max(minSegment, available * CGFloat(bytes) / CGFloat(breakdown.totalBytes)) : 0
        }
        let sum = widths.reduce(0, +)
        if sum > available, sum > 0 {
            let scale = available / sum
            widths = widths.map { $0 * scale }
        }
        return (widths[0], widths[1], widths[2])
    }
}

struct ResourceCacheManagementView: View {
    enum Mode: Equatable { case user, developer }
    @EnvironmentObject private var libraryStore: LibraryStore
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let mode: Mode
    @AppStorage(ResourceCacheLimitSettings.isEnabledKey) private var isCacheLimitEnabled = ResourceCacheLimitSettings
        .defaultIsEnabled
    @AppStorage(ResourceCacheLimitSettings.megabytesKey) private var cacheLimitMegabytes = ResourceCacheLimitSettings
        .defaultLimitMegabytes
    @State private var summary: ResourceCacheSummary?
    @State private var isWorking = false
    @State private var isReloading = false
    @State private var isConfirmingClearAll = false
    @State private var clearResultMessage: String?
    @State private var isTechnicalDetailsExpanded = false
    var body: some View {
        let isDev = mode == .developer
        List {
            if let summary {
                let breakdown = ResourceCacheCategoryBreakdown(summary: summary)
                Section("空间占用") {
                    storageOverviewCard(summary: summary, breakdown: breakdown)
                    if isDev {
                        technicalDetailRows(summary: summary, isDev: true)
                    } else {
                        cacheRow("图片缓存", ResourceCacheByteFormatter.bytes(breakdown.imageBytes), subtitle: "封面、头像与动态配图")
                        cacheRow("视频与播放缓存", ResourceCacheByteFormatter.bytes(breakdown.videoBytes), subtitle: "视频分段与预热片段")
                        cacheRow("弹幕与其他缓存", ResourceCacheByteFormatter.bytes(breakdown.otherBytes), subtitle: "弹幕分段与接口缓存")
                        DisclosureGroup("查看技术分项", isExpanded: $isTechnicalDetailsExpanded) {
                            technicalDetailRows(summary: summary, isDev: false)
                        }
                    }
                }
            } else {
                Section("空间占用") {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在统计缓存占用…").font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.vertical, 6)
                }
            }
            if isDev {
                Section {
                    Toggle("启用缓存上限", isOn: $isCacheLimitEnabled)
                    MineSettingsMenuPicker(
                        "缓存上限", get: { ResourceCacheLimitSettings.normalizedLimitMegabytes(cacheLimitMegabytes) },
                        set: { cacheLimitMegabytes = ResourceCacheLimitSettings.normalizedLimitMegabytes($0) }
                    ) {
                        ForEach(ResourceCacheLimitSettings.limitMegabytePresets, id: \.self) { mb in
                            Text(ResourceCacheByteFormatter.megabytes(mb)).tag(mb)
                        }
                    }.disabled(!isCacheLimitEnabled)
                    Button {
                        performClear { await ResourceCacheCenter.enforceConfiguredLimit() }
                    } label: {
                        MineSettingsLabel("立即应用上限")
                    }.disabled(!isCacheLimitEnabled)
                } header: {
                    MineSettingsSectionHeader("缓存上限", info: "超过上限时会自动优先清理视频分片和图片磁盘缓存，再清理 API、字幕/弹幕等可重新获取的缓存。")
                }
            }
            Section("清理") {
                if isDev {
                    clearButton("清理播放源缓存") { await ResourceCacheCenter.clearPlayURL() }
                    clearButton("清理图片缓存") { await ResourceCacheCenter.clearImages(includeDisk: true) }
                    clearButton("清理 API 缓存") { await ResourceCacheCenter.clearAPI() }
                    clearButton("清理播放片段缓存") { await ResourceCacheCenter.clearProgressiveMedia() }
                    clearButton("清理弹幕缓存") { await ResourceCacheCenter.clearDanmakuSegments() }
                } else if ResourceCachePresentationPolicy.offersUserCategoryClearActions {
                    let breakdown = summary.map(ResourceCacheCategoryBreakdown.init(summary:))
                    let imageBytes = breakdown?.imageBytes ?? 0
                    let videoBytes = breakdown?.videoBytes ?? 0
                    userCategoryClearButton(title: "清理图片缓存", bytes: imageBytes) {
                        let beforeBytes = summary?.managedBytes ?? 0
                        performClear(completionMessage: { afterBytes in
                            let freed = max(beforeBytes - afterBytes, 0)
                            return freed > 0
                                ? "已清理图片缓存，释放 \(ResourceCacheByteFormatter.bytes(freed))" : "已清理图片缓存"
                        }) { await ResourceCacheCenter.clearImages(includeDisk: true) }
                    }
                    userCategoryClearButton(title: "清理视频与播放缓存", bytes: videoBytes) {
                        let beforeBytes = summary?.managedBytes ?? 0
                        performClear(completionMessage: { afterBytes in
                            let freed = max(beforeBytes - afterBytes, 0)
                            return freed > 0
                                ? "已清理视频与播放缓存，释放 \(ResourceCacheByteFormatter.bytes(freed))" : "已清理视频与播放缓存"
                        }) { await ResourceCacheCenter.clearProgressiveMedia() }
                    }
                }
                Button(role: .destructive) {
                    isConfirmingClearAll = true
                } label: {
                    HStack(spacing: 10) {
                        if isWorking { ProgressView().controlSize(.small) }
                        MineSettingsLabel(isWorking ? "正在清理缓存…" : (isDev ? "清理全部资源缓存" : "清理全部缓存"))
                    }
                }
                if let clearResultMessage {
                    Label(clearResultMessage, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("mine.cache.clearResult")
                }
            }
        }.confirmationDialog(
            isDev ? "清理全部资源缓存？" : "清理全部本地缓存？", isPresented: $isConfirmingClearAll, titleVisibility: .visible
        ) {
            Button(isDev ? "清理全部资源缓存" : "清理全部缓存", role: .destructive) {
                let beforeBytes = summary?.managedBytes ?? 0
                performClear(completionMessage: { afterBytes in
                    let freed = max(beforeBytes - afterBytes, 0)
                    return freed > 0 ? "已清理缓存，释放 \(ResourceCacheByteFormatter.bytes(freed))" : "已清理全部缓存"
                }) { await ResourceCacheCenter.clearAll() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(
                summary.map { "当前已统计缓存约 \(ResourceCacheByteFormatter.bytes($0.managedBytes))，清理后下次浏览将重新加载资源。" }
                    ?? "清理后下次浏览将重新加载封面与缓存资源。")
        }.tint(libraryStore.appTintColor).listStyle(.insetGrouped).standardPageHorizontalContentMargins()
            .nativeTopScrollEdgeEffect()
            .visibleInlineNavigationTitle(ResourceCachePresentationPolicy.navigationTitle(isDeveloperMode: isDev))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.light()
                        Task { await reload() }
                    } label: {
                        if isReloading {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("刷新缓存统计", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                        }
                    }.tint(.primary).foregroundStyle(.primary).disabled(isWorking || isReloading)
                        .accessibilityLabel("刷新缓存统计")
                }
            }
            .disabled(isWorking).task { await reload() }.refreshable { await reload() }
            .onChange(of: isCacheLimitEnabled) { _, _ in scheduleCacheLimitApply() }.onChange(of: cacheLimitMegabytes) {
                _, value in
                let clamped = ResourceCacheLimitSettings.clampedMegabytes(value)
                if clamped != value { cacheLimitMegabytes = clamped }
                scheduleCacheLimitApply()
            }
    }
    private func storageOverviewCard(summary: ResourceCacheSummary, breakdown: ResourceCacheCategoryBreakdown) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已占用本地缓存").font(.subheadline.weight(.semibold))
                    Text(cacheLimitSubtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(ResourceCacheByteFormatter.bytes(summary.managedBytes)).font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            GeometryReader { proxy in
                let widths = ResourceCachePresentationPolicy.segmentWidths(
                    totalWidth: proxy.size.width, spacing: 2, breakdown: breakdown)
                HStack(spacing: 2) {
                    if breakdown.totalBytes > 0 {
                        if widths.image > 0 { RoundedRectangle(cornerRadius: 4).fill(appTintFillColor).frame(width: widths.image) }
                        if widths.video > 0 { RoundedRectangle(cornerRadius: 4).fill(Color.blue).frame(width: widths.video) }
                        if widths.other > 0 { RoundedRectangle(cornerRadius: 4).fill(Color.orange).frame(width: widths.other) }
                    } else {
                        RoundedRectangle(cornerRadius: 6).fill(Color(.tertiarySystemFill))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 12).clipShape(Capsule()).overlay {
                if colorSchemeContrast == .increased {
                    Capsule().strokeBorder(Color(.separator).opacity(0.6), lineWidth: 0.75)
                }
            }.accessibilityHidden(true)
            PlaybackSettingsWrappingFlowLayout(spacing: 12, rowSpacing: 6) {
                storageLegend(title: "图片", bytes: breakdown.imageBytes, color: appTintFillColor)
                storageLegend(title: "视频播放", bytes: breakdown.videoBytes, color: .blue)
                storageLegend(title: "其他", bytes: breakdown.otherBytes, color: .orange)
            }
        }.padding(.vertical, 6).accessibilityElement(children: .combine)
            .accessibilityLabel(
                "已占用本地缓存 \(ResourceCacheByteFormatter.bytes(summary.managedBytes))，其中图片 \(ResourceCacheByteFormatter.bytes(breakdown.imageBytes))，视频与播放 \(ResourceCacheByteFormatter.bytes(breakdown.videoBytes))，其他 \(ResourceCacheByteFormatter.bytes(breakdown.otherBytes))")
    }
    private func storageLegend(title: String, bytes: Int, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text("\(title) \(ResourceCacheByteFormatter.bytes(bytes))").font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private func technicalDetailRows(summary: ResourceCacheSummary, isDev: Bool) -> some View {
        cacheRow("磁盘缓存", ResourceCacheByteFormatter.bytes(summary.diskBytes), subtitle: "图片、网络响应和视频分片")
        cacheRow(
            "内存缓存（估算）", ResourceCacheByteFormatter.bytes(summary.estimatedMemoryBytes),
            subtitle: "仅包含部分缓存，不代表应用总内存")
        cacheRow(
            "PlayURL", "\(summary.playURL.count)/\(summary.playURL.capacity)",
            subtitle: isDev ? "命中 \(summary.playURL.hits) · 未命中 \(summary.playURL.misses)" : "播放地址缓存")
        cacheRow(
            "图片", "\(summary.image.memoryEntryCount) 张",
            subtitle:
                "磁盘 \(ResourceCacheByteFormatter.bytes(summary.image.diskUsage)) / \(ResourceCacheByteFormatter.bytes(summary.image.diskCapacity))"
        )
        cacheRow(
            "API", ResourceCacheByteFormatter.bytes(summary.api.diskUsage),
            subtitle: "内存 \(ResourceCacheByteFormatter.bytes(summary.api.memoryUsage))")
        cacheRow(
            "视频分片", "\(summary.videoRangeMedia.entryCount) 段",
            subtitle:
                "\(ResourceCacheByteFormatter.bytes(summary.videoRangeMedia.estimatedBytes)) / \(ResourceCacheByteFormatter.bytes(summary.videoRangeMedia.byteCapacity))"
        )
        cacheRow(
            "播放小片段", "\(summary.progressiveMedia.entryCount) 段",
            subtitle:
                "\(ResourceCacheByteFormatter.bytes(summary.progressiveMedia.estimatedBytes)) / \(ResourceCacheByteFormatter.bytes(summary.progressiveMedia.byteCapacity))"
        )
        cacheRow(
            "弹幕", "\(summary.danmakuSegments.danmakuSegmentCount) 段",
            subtitle:
                "\(ResourceCacheByteFormatter.bytes(summary.danmakuSegments.estimatedBytes)) / \(ResourceCacheByteFormatter.bytes(summary.danmakuSegments.byteCapacity))"
        )
    }
    private func cacheRow(_ title: String, _ value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(value).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(subtitle).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
        }.padding(.vertical, 2)
    }
    private func userCategoryClearButton(title: String, bytes: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(bytes > 0 ? .primary : .secondary)
                Spacer(minLength: 8)
                Text(ResourceCacheByteFormatter.bytes(bytes)).font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }.disabled(bytes <= 0 || isWorking)
    }
    private func clearButton(_ title: String, operation: @escaping () async -> Void) -> some View {
        Button {
            performClear(operation)
        } label: {
            MineSettingsLabel(title)
        }
    }
    private var cacheLimitSubtitle: String {
        guard mode == .developer else { return "由系统自动管理" }
        return isCacheLimitEnabled
            ? "上限 \(ResourceCacheByteFormatter.megabytes(ResourceCacheLimitSettings.clampedMegabytes(cacheLimitMegabytes)))"
            : "未启用自动上限"
    }
    private func performClear(
        completionMessage: ((Int) -> String)? = nil, _ operation: @escaping () async -> Void
    ) {
        Task {
            isWorking = true
            await operation()
            await reload()
            if let completionMessage {
                let message = completionMessage(summary?.managedBytes ?? 0)
                clearResultMessage = message
                Haptics.success()
                AccessibilityNotification.Announcement(message).post()
            } else {
                Haptics.light()
            }
            isWorking = false
        }
    }
    private func reload() async {
        isReloading = true
        defer { isReloading = false }
        summary = await ResourceCacheCenter.summary()
    }
    private func scheduleCacheLimitApply() {
        Task {
            if isCacheLimitEnabled {
                isWorking = true
                await ResourceCacheCenter.enforceConfiguredLimit()
                isWorking = false
            }
            await reload()
        }
    }
}

enum ResourceCacheByteFormatter {
    static func bytes(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    static func megabytes(_ megabytes: Int) -> String { bytes(megabytes * 1024 * 1024) }
}

struct ResourceLoadingDiagnosticsView: View {
    @ObservedObject var libraryStore: LibraryStore
    @State private var snapshot = ResourceLoadingDiagnosticsSnapshot.empty
    @State private var didCopy = false
    var body: some View {
        Form {
            Section {
                LabeledContent("资源加载调度", value: "已启用")
                LabeledContent("已开启小功能", value: "\(featureStates.filter(\.1).count) / 5")
            } header: {
                Text("功能状态")
            } footer: {
                Text("前四项为正式功能；断点续播预热仍可独立调整。")
            }
            Section("首屏资源优先") {
                LabeledContent("首屏优先窗口", value: snapshot.firstScreenWindowCount.formatted())
                LabeledContent("后台预热延后", value: snapshot.backgroundPreloadDeferredCount.formatted())
                LabeledContent("平均延后", value: milliseconds(snapshot.averageBackgroundPreloadDeferredMilliseconds))
            }
            Section {
                LabeledContent("进行中预取提权", value: snapshot.visibleImagePromotionCount.formatted())
            } header: {
                Text("屏幕图片提权")
            } footer: {
                Text("指原本在后台加载的图片，被屏幕中的图片请求接管优先级。")
            }
            Section("重复接口合并") {
                LabeledContent("新请求", value: snapshot.readRequestOwnerCount.formatted())
                LabeledContent("复用结果", value: snapshot.readRequestSharedCount.formatted())
                LabeledContent("失败", value: snapshot.readRequestFailureCount.formatted())
                LabeledContent("平均等待", value: milliseconds(snapshot.averageReadRequestMilliseconds))
            }
            Section("动态页快速恢复") {
                LabeledContent("快照命中", value: snapshot.dynamicSnapshotHitCount.formatted())
                LabeledContent("快照未命中", value: snapshot.dynamicSnapshotMissCount.formatted())
                LabeledContent("快照过期", value: snapshot.dynamicSnapshotExpiredCount.formatted())
                LabeledContent("已保存", value: snapshot.dynamicSnapshotSavedCount.formatted())
                LabeledContent("已保存数据量", value: ResourceCacheByteFormatter.bytes(snapshot.dynamicSnapshotSavedBytes))
                LabeledContent("平均缓存年龄", value: milliseconds(snapshot.averageDynamicSnapshotAgeMilliseconds))
            }
            Section("断点续播预热") {
                LabeledContent("预热完成", value: snapshot.resumeWarmupHitCount.formatted())
                LabeledContent("预热超时", value: snapshot.resumeWarmupTimeoutCount.formatted())
                LabeledContent("平均等待", value: milliseconds(snapshot.averageResumeWarmupMilliseconds))
            }
            Section("最近事件") {
                if snapshot.events.isEmpty {
                    Text("暂无记录").foregroundStyle(.secondary)
                } else {
                    ForEach(snapshot.events.suffix(20).reversed()) { event in
                        let timestamp = event.timestamp.formatted(date: .omitted, time: .standard)
                        let duration = event.durationMilliseconds > 0 ? " · \(event.durationMilliseconds)ms" : ""
                        let details = event.detailText.isEmpty ? "" : " · \(event.detailText)"
                        VStack(alignment: .leading, spacing: 3) {
                            Text(event.kind.title)
                            Text("\(timestamp)\(duration)\(details)").appTypography(
                                .settingsSubtitle, fallback: .caption
                            ).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                Button {
                    UIPasteboard.general.string = ResourceLoadingDiagnosticsTextFormatter.makeText(
                        snapshot: snapshot, featureStates: featureStates)
                    didCopy = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        didCopy = false
                    }
                } label: {
                    Label(didCopy ? "已复制" : "复制测试数据", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                }
            } footer: {
                Text("仅包含次数、耗时、缓存大小和功能状态，不包含链接、图片内容、账号、Cookie 或视频标题。")
            }
        }.mineSettingsFormChrome(title: "资源加载诊断", tint: libraryStore.appTintColor).toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("刷新资源加载诊断")
                Button {
                    ResourceLoadingDiagnostics.shared.reset()
                    reload()
                } label: {
                    Image(systemName: "trash")
                }.tint(.primary).foregroundStyle(.primary).disabled(snapshot.events.isEmpty)
                    .accessibilityLabel("清空资源加载诊断")
            }
        }.task { reload() }
    }
    private var featureStates: [(String, Bool)] {
        [
            ("首屏资源优先", true), ("屏幕图片提权", true), ("重复接口合并", true), ("动态页快速恢复", true),
            ("断点续播预热", libraryStore.resourceLoadingResumePacketWarmupEnabled),
        ]
    }
    private func reload() { snapshot = ResourceLoadingDiagnostics.shared.snapshot() }
    private func milliseconds(_ value: Int) -> String { value > 0 ? "\(value)ms" : "-" }
}

struct RemoteImageDiagnosticsView: View {
    @ObservedObject var libraryStore: LibraryStore
    @State private var cacheStatistics: RemoteImageCacheStatistics?
    @State private var displayCacheStatistics: RemoteImageDisplayCacheStatistics?
    @State private var scrollStatistics: RemoteImageScrollLoadSuppressionStatistics?
    @State private var cdnStatistics: RemoteImageCDNDiagnosticsSnapshot?
    @State private var isLoading = false
    @State private var didCopy = false
    var body: some View {
        Form {
            if libraryStore.remoteImageDiagnosticsEnabled {
                Section("缓存") {
                    if let cache = cacheStatistics, let display = displayCacheStatistics {
                        LabeledContent("显示缓存命中", value: display.hits.formatted())
                        LabeledContent("显示缓存未命中", value: display.misses.formatted())
                        LabeledContent("显示缓存命中率", value: cacheHitRate(hits: display.hits, misses: display.misses))
                        LabeledContent("图片内存命中", value: cache.hits.formatted())
                        LabeledContent("图片内存未命中", value: cache.misses.formatted())
                        LabeledContent("图片内存命中率", value: cacheHitRate(hits: cache.hits, misses: cache.misses))
                        LabeledContent("复用进行中加载", value: cache.inFlightReuseCount.formatted())
                        LabeledContent("新建图片加载任务", value: cache.loadTaskCount.formatted())
                        LabeledContent("内存条目", value: cache.memoryEntryCount.formatted())
                        LabeledContent("正在加载", value: cache.inFlightCount.formatted())
                        LabeledContent(
                            "磁盘占用",
                            value:
                                "\(ResourceCacheByteFormatter.bytes(cache.diskUsage)) / \(ResourceCacheByteFormatter.bytes(cache.diskCapacity))"
                        )
                    } else {
                        loadingRow
                    }
                }
                Section("滚动图片调度") {
                    LabeledContent("快速滚动负载抑制", value: "已启用")
                    if let scroll = scrollStatistics {
                        LabeledContent("滚动中可见请求放行", value: scroll.visibleBypassCount.formatted())
                        LabeledContent("滚动中后台预取延后", value: scroll.deferredPrefetchCount.formatted())
                        LabeledContent("当前抑制滚动容器", value: scroll.activeScopeCount.formatted())
                    } else {
                        loadingRow
                    }
                }
                Section("B站图片 CDN") {
                    LabeledContent("自动切换", value: "已启用")
                    if let cdn = cdnStatistics {
                        LabeledContent("加载任务", value: cdn.requestCount.formatted())
                        LabeledContent("成功响应", value: cdn.successCount.formatted())
                        LabeledContent("瞬时失败", value: cdn.transientFailureCount.formatted())
                        LabeledContent("HTTP 非瞬时失败", value: cdn.httpFailureCount.formatted())
                        LabeledContent("图片解码失败", value: cdn.decodeFailureCount.formatted())
                        LabeledContent("其他网络失败", value: cdn.otherFailureCount.formatted())
                        LabeledContent("取消", value: cdn.cancellationCount.formatted())
                        LabeledContent("自动切换", value: cdn.automaticSwitchCount.formatted())
                    } else {
                        loadingRow
                    }
                }
                Section("CDN 节点") {
                    if let cdn = cdnStatistics {
                        ForEach(cdn.hosts) { node in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(node.host).font(.body.monospaced())
                                Text(
                                    "请求 \(node.requestCount) · 成功 \(node.successCount) · 瞬时失败 \(node.transientFailureCount) · HTTP失败 \(node.httpFailureCount)"
                                ).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        loadingRow
                    }
                }
                Section("当前降级节点") {
                    if let cdn = cdnStatistics {
                        if cdn.degradedHosts.isEmpty {
                            Text("无").foregroundStyle(.secondary)
                        } else {
                            ForEach(cdn.degradedHosts) { node in
                                LabeledContent(node.host, value: "剩余 \(Int(node.remainingTime.rounded(.up))) 秒")
                            }
                        }
                    } else {
                        loadingRow
                    }
                }
                Section {
                    Button(action: copyDiagnostics) {
                        Label(didCopy ? "已复制" : "复制测试数据", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                    }.disabled(
                        isLoading || cacheStatistics == nil || displayCacheStatistics == nil || scrollStatistics == nil
                            || cdnStatistics == nil)
                    Button(role: .destructive) {
                        Task { await resetDiagnostics() }
                    } label: {
                        Label("重置诊断数据", systemImage: "arrow.counterclockwise")
                    }.disabled(isLoading)
                } footer: {
                    Text("只统计数量和 CDN 节点名，不记录图片地址、图片内容或账号信息。重置不会清理图片缓存，也不会改变当前节点降级状态。")
                }
            } else {
                Section { Text("图片加载诊断已关闭。图片会照常加载；回到“开发者与诊断”打开“记录图片加载诊断”后，新的统计会从零开始。").foregroundStyle(.secondary) }
            }
        }.tint(libraryStore.appTintColor).formStyle(.grouped).standardPageHorizontalContentMargins()
            .nativeTopScrollEdgeEffect().navigationTitle("图片加载诊断").toolbarTitleDisplayMode(.inline).toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await reload() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }.tint(.primary).foregroundStyle(.primary)
                        .disabled(isLoading || !libraryStore.remoteImageDiagnosticsEnabled)
                        .accessibilityLabel("刷新图片加载诊断")
                }
            }.task { await reload() }.onChange(of: libraryStore.remoteImageDiagnosticsEnabled) { _, isEnabled in
                if isEnabled { Task { await reload() } } else { clearVisibleStatistics() }
            }
    }
    private var loadingRow: some View {
        HStack {
            Text("读取中")
            Spacer(minLength: 8)
            ProgressView().controlSize(.small)
        }
    }
    private func cacheHitRate(hits: Int, misses: Int) -> String {
        let total = hits + misses
        return total > 0 ? "\(Int((Double(hits) / Double(total) * 100).rounded()))%" : "-"
    }
    @MainActor private func reload() async {
        guard !isLoading else { return }
        guard libraryStore.remoteImageDiagnosticsEnabled else {
            clearVisibleStatistics()
            return
        }
        isLoading = true
        displayCacheStatistics = RemoteImageDisplayMemoryCache.shared.statistics()
        cacheStatistics = await RemoteImageCache.shared.statistics()
        scrollStatistics = await RemoteImageLoadSuppressionGate.shared.statistics()
        cdnStatistics = RemoteImageCDNHealthMemory.shared.diagnostics()
        isLoading = false
    }
    @MainActor private func resetDiagnostics() async {
        RemoteImageDisplayMemoryCache.shared.resetDiagnostics()
        await RemoteImageCache.shared.resetDiagnostics()
        await RemoteImageLoadSuppressionGate.shared.resetDiagnostics()
        clearVisibleStatistics()
        await reload()
    }
    @MainActor private func copyDiagnostics() {
        guard let cacheStatistics, let displayCacheStatistics, let scrollStatistics, let cdnStatistics,
            libraryStore.remoteImageDiagnosticsEnabled
        else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
        UIPasteboard.general.string = RemoteImageDiagnosticsTextFormatter.makeText(
            cache: cacheStatistics, displayCache: displayCacheStatistics, scroll: scrollStatistics, cdn: cdnStatistics,
            isDiagnosticsEnabled: libraryStore.remoteImageDiagnosticsEnabled, version: version, build: build,
            generatedAt: Date.now.formatted(date: .numeric, time: .standard))
        didCopy = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            didCopy = false
        }
    }
    private func clearVisibleStatistics() {
        cacheStatistics = nil
        displayCacheStatistics = nil
        scrollStatistics = nil
        cdnStatistics = nil
    }
}

nonisolated enum RemoteImageDiagnosticsTextFormatter {
    static func makeText(
        cache: RemoteImageCacheStatistics, displayCache: RemoteImageDisplayCacheStatistics,
        scroll: RemoteImageScrollLoadSuppressionStatistics = .empty, cdn: RemoteImageCDNDiagnosticsSnapshot,
        isDiagnosticsEnabled: Bool = true, version: String, build: String, generatedAt: String
    ) -> String {
        var lines = [
            "CiliCili 图片加载诊断", "generated: \(generatedAt)", "version: \(version) (\(build))",
            "图片加载诊断: \(isDiagnosticsEnabled ? "已开启" : "已关闭")", "", "显示内存缓存", "  命中: \(displayCache.hits)",
            "  未命中: \(displayCache.misses)",
            "  命中率: \(percentage(numerator: displayCache.hits, denominator: displayCache.hits + displayCache.misses))",
            "", "图片内存缓存", "  命中: \(cache.hits)", "  未命中: \(cache.misses)",
            "  命中率: \(percentage(numerator: cache.hits, denominator: cache.hits + cache.misses))",
            "  复用进行中加载: \(cache.inFlightReuseCount)", "  新建图片加载任务: \(cache.loadTaskCount)",
            "  内存条目: \(cache.memoryEntryCount)", "  正在加载: \(cache.inFlightCount)",
            "  磁盘占用: \(byteCount(cache.diskUsage)) / \(byteCount(cache.diskCapacity))", "", "滚动图片调度", "  快速滚动负载抑制: 已启用",
            "  滚动中可见请求放行: \(scroll.visibleBypassCount)", "  滚动中后台预取延后: \(scroll.deferredPrefetchCount)",
            "  当前抑制滚动容器: \(scroll.activeScopeCount)", "", "B站图片 CDN", "  自动切换: 已启用", "  加载任务: \(cdn.requestCount)",
            "  成功响应: \(cdn.successCount)", "  瞬时失败: \(cdn.transientFailureCount)",
            "  HTTP 非瞬时失败: \(cdn.httpFailureCount)", "  图片解码失败: \(cdn.decodeFailureCount)",
            "  其他网络失败: \(cdn.otherFailureCount)", "  取消: \(cdn.cancellationCount)",
            "  自动切换: \(cdn.automaticSwitchCount)", "", "CDN 节点",
        ]
        for host in cdn.hosts {
            lines.append(
                "  \(host.host): 请求 \(host.requestCount) · 成功 \(host.successCount) · 瞬时失败 \(host.transientFailureCount) · HTTP失败 \(host.httpFailureCount) · 解码失败 \(host.decodeFailureCount) · 其他失败 \(host.otherFailureCount) · 取消 \(host.cancellationCount)"
            )
        }
        lines += ["", "当前降级节点"]
        if cdn.degradedHosts.isEmpty {
            lines.append("  无")
        } else {
            for host in cdn.degradedHosts {
                lines.append("  \(host.host): 剩余 \(Int(host.remainingTime.rounded(.up))) 秒")
            }
        }
        lines += ["", "隐私: 仅包含统计数字和 CDN 节点名，不包含图片链接、图片内容、账号或 Cookie。"]
        return lines.joined(separator: "\n")
    }
    private static func percentage(numerator: Int, denominator: Int) -> String {
        denominator > 0 ? "\(Int((Double(numerator) / Double(denominator) * 100).rounded()))%" : "-"
    }
    private static func byteCount(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

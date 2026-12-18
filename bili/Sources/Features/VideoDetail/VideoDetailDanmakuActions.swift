import Foundation
import SwiftUI
import UIKit

struct DanmakuScheduleKey: Equatable {
    let cid, segmentIndex: Int
    let includesPreviousSegment: Bool
}

extension VideoDetailViewModel {
    func scheduleDanmakuLoadIfNeeded(force: Bool = false) {
        guard !isPlaybackInvalidatedForNavigation else { return }
        guard let cid = selectedCID, isDanmakuEnabled else {
            resetDanmakuLoad(clearItems: true)
            return
        }
        let playbackTime = stablePlayerViewModel?.currentTime ?? 0
        scheduleDanmakuSegmentsAfterFirstFrameIfNeeded(cid: cid, around: playbackTime, force: force)
    }
    func updateDanmakuPlaybackTime(_ playbackTime: TimeInterval, underLoad: Bool = false) {
        guard !isPlaybackInvalidatedForNavigation, isDanmakuEnabled, let cid = selectedCID else { return }
        isDanmakuUnderPlaybackLoad = underLoad
        scheduleDanmakuSegmentsAfterFirstFrameIfNeeded(cid: cid, around: playbackTime, force: false)
    }
    func scheduleDanmakuSegmentsAfterFirstFrameIfNeeded(cid: Int, around playbackTime: TimeInterval, force: Bool) {
        guard stablePlayerViewModel?.hasPresentedPlayback != true else {
            scheduleDanmakuSegments(cid: cid, around: playbackTime, force: force)
            return
        }
        if force { resetDanmakuLoad(clearItems: true) }
        danmakuStartupLoadTask?.cancel()
        let token = UUID()
        let generation = danmakuLoadGeneration
        danmakuStartupLoadToken = token
        prefetchInitialDanmakuSegmentIfEligible(cid: cid, around: playbackTime, generation: generation)
        danmakuStartupLoadTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.clearDanmakuStartupLoadTaskIfCurrent(token) }
            guard let release = await self.waitForPlaybackStartupRelease(acceptsFailure: false),
                case .firstFrame = release, !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                self.selectedCID == cid, self.isDanmakuEnabled, self.danmakuLoadGeneration == generation
            else { return }
            let currentPlaybackTime = self.stablePlayerViewModel?.currentTime ?? playbackTime
            self.scheduleDanmakuSegments(cid: cid, around: currentPlaybackTime, force: false, generation: generation)
        }
    }
    nonisolated static func initialDanmakuPrefetchDelayNanoseconds(
        environment: PlaybackEnvironment = .current
    ) -> UInt64 {
        environment.shouldPreferConservativePlayback ? 120_000_000 : 0
    }
    private func prefetchInitialDanmakuSegmentIfEligible(cid: Int, around playbackTime: TimeInterval, generation: Int) {
        danmakuPrefetchTask?.cancel()
        let initialSegment = danmakuSegmentIndex(for: playbackTime)
        let environment = PlaybackEnvironment.current
        let conservative = environment.shouldPreferConservativePlayback
        let delayNanoseconds = Self.initialDanmakuPrefetchDelayNanoseconds(environment: environment)
        let api = api
        danmakuPrefetchTask = Task(priority: .utility) { [weak self] in
            let alreadyCached = await DanmakuResourceCache.shared.hasCachedDanmaku(
                for: cid, segmentIndex: initialSegment)
            if alreadyCached {
                guard let self, !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                    self.selectedCID == cid, self.isDanmakuEnabled, self.danmakuLoadGeneration == generation
                else { return }
                self.scheduleDanmakuSegments(cid: cid, around: playbackTime, force: false, generation: generation)
                return
            }
            guard !conservative else { return }
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
                guard !Task.isCancelled else { return }
            }
            let stillValid = self.map {
                !$0.isPlaybackInvalidatedForNavigation && $0.selectedCID == cid && $0.isDanmakuEnabled
                    && $0.danmakuLoadGeneration == generation
            } ?? false
            guard stillValid else { return }
            _ = try? await api.fetchDanmakuSegmentWithState(
                cid: cid, segmentIndex: initialSegment, priority: URLSessionTask.lowPriority)
        }
    }
    func loadFullDanmakuFallback(cid: Int, generation: Int) async {
        guard danmakuLoadGeneration == generation else { return }
        didFallbackToFullDanmakuLoad = true
        danmakuSegmentTasks.values.forEach { $0.cancel() }
        danmakuSegmentTasks.removeAll()
        loadingDanmakuSegments.removeAll()
        loadedDanmakuSegments.removeAll()
        danmakuSegmentItems.removeAll()
        danmakuTask?.cancel()
        let fallbackGeneration = advanceDanmakuLoadGeneration()
        danmakuState = .loading
        danmakuTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.clearFullDanmakuTaskIfCurrent(generation: fallbackGeneration) }
            do {
                let rawItems = try await self.api.fetchDanmaku(cid: cid)
                let sortedItems = await Task.detached(priority: .utility) {
                    VideoDetailViewModel.sortedDanmakuItems(rawItems)
                }.value
                guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.selectedCID == cid,
                    self.isDanmakuEnabled, self.danmakuLoadGeneration == fallbackGeneration
                else { return }
                self.updateDanmakuItems(sortedItems)
                self.danmakuState = .loaded
            } catch {
                guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, self.selectedCID == cid,
                    self.danmakuLoadGeneration == fallbackGeneration
                else { return }
                self.updateDanmakuItems([])
                self.danmakuState = .failed(error.localizedDescription)
            }
        }
    }
    func refreshDanmakuItemsFromSegments() { updateDanmakuItems(Self.mergedDanmakuItems(from: danmakuSegmentItems)) }
    nonisolated static func mergedDanmakuItems(from segmentsByIndex: [Int: [DanmakuItem]]) -> [DanmakuItem] {
        let segmentArrays: [[DanmakuItem]] = segmentsByIndex.keys.sorted().compactMap { key in
            guard let slice = segmentsByIndex[key], !slice.isEmpty else { return nil }
            return isSegmentSorted(slice) ? slice : sortedDanmakuItems(slice)
        }
        guard !segmentArrays.isEmpty else { return [] }
        let totalItemCount = segmentArrays.reduce(0) { $0 + $1.count }
        var seen = Set<String>(minimumCapacity: totalItemCount)
        var merged = [DanmakuItem]()
        merged.reserveCapacity(totalItemCount)
        if segmentArrays.count == 1 {
            for item in segmentArrays[0] where seen.insert(item.id).inserted { merged.append(item) }
            return merged
        }
        var cursors = [Int](repeating: 0, count: segmentArrays.count)
        while true {
            var bestSegment = -1
            var bestItem: DanmakuItem?
            for segmentIdx in segmentArrays.indices {
                let cursor = cursors[segmentIdx]
                let segment = segmentArrays[segmentIdx]
                guard cursor < segment.count else { continue }
                let candidate = segment[cursor]
                if let currentBest = bestItem {
                    if candidate.time < currentBest.time
                        || (candidate.time == currentBest.time && candidate.id < currentBest.id)
                    {
                        bestSegment = segmentIdx
                        bestItem = candidate
                    }
                } else {
                    bestSegment = segmentIdx
                    bestItem = candidate
                }
            }
            guard bestSegment >= 0, let item = bestItem else { break }
            cursors[bestSegment] += 1
            if seen.insert(item.id).inserted { merged.append(item) }
        }
        return merged
    }
    private nonisolated static func isSegmentSorted(_ items: [DanmakuItem]) -> Bool {
        guard items.count > 1 else { return true }
        for index in 1..<items.count {
            let prev = items[index - 1]
            let curr = items[index]
            if curr.time < prev.time || (curr.time == prev.time && curr.id < prev.id) { return false }
        }
        return true
    }
    func updateDanmakuItems(_ items: [DanmakuItem]) {
        danmakuItems = items
        danmakuItemsRevision &+= 1
        syncDanmakuRenderStore()
        refreshLocalSponsorBlockSegmentsIfNeeded()
    }
    func updateDanmakuMaskInfo(_ maskInfo: VideoPlayerDanmakuMaskInfo?, forCID cid: Int) {
        guard selectedCID == cid else { return }
        if danmakuMaskInfo != maskInfo {
            danmakuMaskInfo = maskInfo
            syncDanmakuRenderStore()
        }
    }
    func markDanmakuMaskUnavailable(forCID cid: Int) {
        guard selectedCID == cid else { return }
        if danmakuMaskInfo != nil {
            danmakuMaskInfo = nil
            syncDanmakuRenderStore()
        }
    }
    nonisolated static func sortedDanmakuItems(_ items: [DanmakuItem]) -> [DanmakuItem] {
        items.sorted { lhs, rhs in
            if lhs.time != rhs.time { return lhs.time < rhs.time }
            return lhs.id < rhs.id
        }
    }
    func sortedDanmakuItems(_ items: [DanmakuItem]) -> [DanmakuItem] { Self.sortedDanmakuItems(items) }
    static let danmakuSendCooldownSeconds: TimeInterval = 5
    func danmakuDraft(for cid: Int?) -> String {
        guard let cid else { return "" }
        return danmakuDraftsByCID[cid] ?? ""
    }
    func updateDanmakuDraft(_ text: String, for cid: Int?) {
        guard let cid else { return }
        if text.isEmpty { danmakuDraftsByCID.removeValue(forKey: cid) } else { danmakuDraftsByCID[cid] = text }
    }
    func remainingDanmakuCooldownSeconds(now: Date = Date()) -> Int {
        guard let lastSentAt = lastDanmakuSentAt else { return 0 }
        let elapsed = now.timeIntervalSince(lastSentAt)
        guard elapsed >= 0, elapsed < Self.danmakuSendCooldownSeconds else { return 0 }
        return Int(ceil(Self.danmakuSendCooldownSeconds - elapsed))
    }
    @discardableResult func sendVideoDanmaku(
        message: String, progressMilliseconds: Int, style: DanmakuSendStylePreference
    ) async throws -> DanmakuItem {
        guard let cid = selectedCID, cid > 0, !detail.bvid.isEmpty else { throw BiliAPIError.missingPayload }
        guard !isDanmakuClosedByOwner else { throw BiliAPIError.api(code: 36_704, message: "UP 主已关闭弹幕") }
        let remainingCooldown = remainingDanmakuCooldownSeconds()
        if remainingCooldown > 0 {
            throw BiliAPIError.api(code: 36_703, message: "发送弹幕过于频繁，请 \(remainingCooldown) 秒后再试")
        }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedStyle = style.normalized
        libraryStore.setDanmakuSendStyle(normalizedStyle)
        let request = DanmakuPostRequest(
            cid: cid, bvid: detail.bvid, message: trimmed, progressMilliseconds: progressMilliseconds,
            mode: normalizedStyle.mode, fontSize: normalizedStyle.fontSize, colorRGB: normalizedStyle.colorRGB,
            isVIPColorful: normalizedStyle.isVIPColorful)
        let response = try await api.sendVideoDanmaku(request)
        lastDanmakuSentAt = Date()
        danmakuDraftsByCID.removeValue(forKey: cid)
        if !isDanmakuEnabled {
            isDanmakuEnabled = true
            libraryStore.setDanmakuEnabled(true)
        }
        let presentationTime = max(0, Double(progressMilliseconds) / 1_000)
        let sentItem = DanmakuItem(
            id: "\(cid)-self-\(response.resolvedIdentifier)", time: presentationTime,
            mode: normalizedStyle.mode.rawValue, fontSize: Double(normalizedStyle.fontSize.rawValue),
            color: normalizedStyle.isVIPColorful
                ? DanmakuSendStylePreference.defaultColorRGB : normalizedStyle.colorRGB,
            colorful: normalizedStyle.isVIPColorful ? DanmakuItem.vipGradualColorType : 0, text: trimmed,
            isSelfSent: true)
        insertSelfSentDanmaku(sentItem, cid: cid)
        return sentItem
    }
    func insertSelfSentDanmaku(_ item: DanmakuItem, cid: Int) {
        let segmentIndex = danmakuSegmentIndex(for: item.time)
        var existingSegment = danmakuSegmentItems[segmentIndex] ?? []
        if !existingSegment.contains(where: { $0.id == item.id }) {
            existingSegment.append(item)
            danmakuSegmentItems[segmentIndex] = sortedDanmakuItems(existingSegment)
        }
        if didFallbackToFullDanmakuLoad {
            var merged = danmakuItems
            if !merged.contains(where: { $0.id == item.id }) {
                merged.append(item)
                updateDanmakuItems(sortedDanmakuItems(merged))
            }
        } else {
            refreshDanmakuItemsFromSegments()
        }
        if danmakuState == .idle { danmakuState = .loaded }
        let fallbackCache = didFallbackToFullDanmakuLoad
        Task(priority: .utility) {
            await DanmakuResourceCache.shared.appendDanmaku(
                item, for: cid, segmentIndex: fallbackCache ? 0 : segmentIndex)
        }
    }
    func loadDanmakuSegment(cid: Int, segmentIndex: Int, generation: Int) {
        guard danmakuLoadGeneration == generation else { return }
        loadingDanmakuSegments.insert(segmentIndex)
        let task = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.clearDanmakuSegmentTaskIfCurrent(segmentIndex: segmentIndex, generation: generation) }
            do {
                let result = try await self.api.fetchDanmakuSegmentWithState(cid: cid, segmentIndex: segmentIndex)
                guard self.canApplyDanmakuSegment(cid: cid, segmentIndex: segmentIndex, generation: generation) else {
                    return
                }
                let existingSegmentsSnapshot = self.danmakuSegmentItems
                let existingKeysAndCounts = existingSegmentsSnapshot.mapValues(\.count)
                let selfSent = (existingSegmentsSnapshot[segmentIndex] ?? []).filter(\.isSelfSent)
                let (finalSegment, premerged) = await Task.detached(priority: .utility) {
                    let sorted = VideoDetailViewModel.sortedDanmakuItems(result.items)
                    let combined = selfSent.isEmpty ? sorted : VideoDetailViewModel.sortedDanmakuItems(sorted + selfSent)
                    var candidateSegments = existingSegmentsSnapshot
                    candidateSegments[segmentIndex] = combined
                    let merged = VideoDetailViewModel.mergedDanmakuItems(from: candidateSegments)
                    return (combined, merged)
                }.value
                guard self.canApplyDanmakuSegment(cid: cid, segmentIndex: segmentIndex, generation: generation) else {
                    return
                }
                let snapshotStillMatches = self.danmakuSegmentItems.mapValues(\.count) == existingKeysAndCounts
                if result.isClosedByOwner { self.isDanmakuClosedByOwner = true }
                self.danmakuSegmentItems[segmentIndex] = finalSegment
                self.loadedDanmakuSegments.insert(segmentIndex)
                if snapshotStillMatches {
                    self.updateDanmakuItems(premerged)
                } else {
                    self.refreshDanmakuItemsFromSegments()
                }
                self.danmakuState = .loaded
            } catch {
                guard self.canApplyDanmakuSegment(cid: cid, segmentIndex: segmentIndex, generation: generation) else {
                    return
                }
                if segmentIndex == 1, self.danmakuItems.isEmpty, !self.didFallbackToFullDanmakuLoad {
                    await self.loadFullDanmakuFallback(cid: cid, generation: generation)
                } else if self.loadedDanmakuSegments.isEmpty, self.danmakuItems.isEmpty,
                    self.danmakuSegmentTasks.count <= 1
                {
                    self.danmakuState = .failed(error.localizedDescription)
                }
            }
        }
        danmakuSegmentTasks[segmentIndex] = task
    }
    private func canApplyDanmakuSegment(cid: Int, segmentIndex: Int, generation: Int) -> Bool {
        guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation, selectedCID == cid, isDanmakuEnabled,
            !didFallbackToFullDanmakuLoad, danmakuLoadGeneration == generation
        else { return false }
        guard let currentSegment = lastDanmakuScheduleKey?.segmentIndex else { return true }
        return retainedDanmakuSegmentRange(around: currentSegment).contains(segmentIndex)
    }
    func danmakuSegmentsToLoad(around playbackTime: TimeInterval) -> [Int] {
        let current = danmakuSegmentIndex(for: playbackTime)
        var segments = [current]
        guard !isDanmakuUnderPlaybackLoad else { return boundedDanmakuSegments(segments) }
        if !shouldThrottleDanmakuSegmentPrefetch { segments.append(current + 1) }
        let offset = playbackTime - TimeInterval(current - 1) * Self.danmakuSegmentDuration
        if current > 1, offset < 18, !shouldThrottleDanmakuSegmentPrefetch { segments.insert(current - 1, at: 0) }
        return boundedDanmakuSegments(segments)
    }
    var shouldThrottleDanmakuSegmentPrefetch: Bool {
        isDanmakuUnderPlaybackLoad || PlaybackEnvironment.current.shouldPreferConservativePlayback
            || effectiveDanmakuSettings.loadFactor < 0.72
    }
    func boundedDanmakuSegments(_ segments: [Int]) -> [Int] {
        var bounded = Array(Set(segments.filter { $0 >= 1 })).sorted()
        if let maxSegment = maxDanmakuSegmentIndex { bounded = bounded.filter { $0 <= maxSegment } }
        return bounded
    }
    func trimRetainedDanmakuSegments(around segmentIndex: Int) {
        guard !danmakuSegmentItems.isEmpty else { return }
        let retainedRange = retainedDanmakuSegmentRange(around: segmentIndex)
        let removableSegments = danmakuSegmentItems.keys.filter { !retainedRange.contains($0) }
        guard !removableSegments.isEmpty else { return }
        removableSegments.forEach { danmakuSegmentItems[$0] = nil }
        loadedDanmakuSegments.subtract(removableSegments)
        refreshDanmakuItemsFromSegments()
    }
    func retainedDanmakuSegmentRange(around segmentIndex: Int) -> ClosedRange<Int> {
        isDanmakuUnderPlaybackLoad
            ? max(1, segmentIndex - 1)...(segmentIndex + 1) : max(1, segmentIndex - 2)...(segmentIndex + 3)
    }
    func danmakuSegmentIndex(for playbackTime: TimeInterval) -> Int {
        max(1, Int(max(0, playbackTime) / Self.danmakuSegmentDuration) + 1)
    }
    func danmakuScheduleKey(cid: Int, playbackTime: TimeInterval, segmentIndex: Int) -> DanmakuScheduleKey {
        let segmentStart = TimeInterval(segmentIndex - 1) * Self.danmakuSegmentDuration
        let secondsIntoSegment = max(0, playbackTime - segmentStart)
        let isNearPreviousBoundary = segmentIndex > 1 && secondsIntoSegment < 18
        return DanmakuScheduleKey(cid: cid, segmentIndex: segmentIndex, includesPreviousSegment: isNearPreviousBoundary)
    }
    var maxDanmakuSegmentIndex: Int? {
        guard let duration = detail.duration, duration > 0 else { return nil }
        return max(1, Int(ceil(Double(duration) / Self.danmakuSegmentDuration)))
    }
    func toggleDanmaku() {
        isDanmakuEnabled.toggle()
        libraryStore.setDanmakuEnabled(isDanmakuEnabled)
        syncDanmakuSettingsRenderStore()
        syncPlaybackRenderStore()
        syncDanmakuRenderStore()
        if isDanmakuEnabled, danmakuItems.isEmpty {
            scheduleDanmakuLoadIfNeeded()
        } else if !isDanmakuEnabled {
            resetDanmakuLoad(clearItems: false)
        }
    }
    func updateDanmakuSettings(_ settings: DanmakuSettings) {
        let normalizedSettings = settings.normalized
        danmakuSettings = normalizedSettings
        libraryStore.setDanmakuSettings(normalizedSettings)
        syncDanmakuSettingsRenderStore()
        syncDanmakuRenderStore()
    }
    var effectiveDanmakuSettings: DanmakuSettings {
        var settings = danmakuSettings
        settings.loadFactor = 1.0
        return settings.normalized
    }
    func scheduleDanmakuSegments(cid: Int, around playbackTime: TimeInterval, force: Bool, generation: Int? = nil) {
        if force { resetDanmakuLoad(clearItems: true) }
        let loadGeneration = generation ?? danmakuLoadGeneration
        guard danmakuLoadGeneration == loadGeneration else { return }
        guard !didFallbackToFullDanmakuLoad else { return }
        let currentSegment = danmakuSegmentIndex(for: playbackTime)
        let scheduleKey = danmakuScheduleKey(cid: cid, playbackTime: playbackTime, segmentIndex: currentSegment)
        guard force || scheduleKey != lastDanmakuScheduleKey else {
            if danmakuSegmentTasks.isEmpty, danmakuState.isLoading { danmakuState = .loaded }
            return
        }
        lastDanmakuScheduleKey = scheduleKey
        trimRetainedDanmakuSegments(around: currentSegment)
        let segments = danmakuSegmentsToLoad(around: playbackTime).filter { segment in
            !loadedDanmakuSegments.contains(segment) && !loadingDanmakuSegments.contains(segment)
                && danmakuSegmentTasks[segment] == nil
        }
        guard !segments.isEmpty else {
            if danmakuSegmentTasks.isEmpty, danmakuState.isLoading { danmakuState = .loaded }
            return
        }
        if danmakuItems.isEmpty { danmakuState = .loading }
        for segment in segments { loadDanmakuSegment(cid: cid, segmentIndex: segment, generation: loadGeneration) }
    }
    func resetDanmakuLoad(clearItems: Bool, clearMask: Bool = false) {
        danmakuStartupLoadTask?.cancel()
        danmakuStartupLoadTask = nil
        danmakuStartupLoadToken = nil
        danmakuPrefetchTask?.cancel()
        danmakuPrefetchTask = nil
        danmakuTask?.cancel()
        danmakuTask = nil
        danmakuSegmentTasks.values.forEach { $0.cancel() }
        danmakuSegmentTasks.removeAll()
        advanceDanmakuLoadGeneration()
        loadedDanmakuSegments.removeAll()
        loadingDanmakuSegments.removeAll()
        danmakuSegmentItems.removeAll()
        didFallbackToFullDanmakuLoad = false
        lastDanmakuScheduleKey = nil
        isDanmakuUnderPlaybackLoad = false
        if clearItems {
            isDanmakuClosedByOwner = false
            if clearMask {
                danmakuMaskInfo = nil
            }
            updateDanmakuItems([])
        }
        danmakuState = .idle
    }
    @discardableResult func advanceDanmakuLoadGeneration() -> Int {
        danmakuLoadGeneration += 1
        return danmakuLoadGeneration
    }
    func clearFullDanmakuTaskIfCurrent(generation: Int) {
        guard danmakuLoadGeneration == generation else { return }
        danmakuTask = nil
    }
    func clearDanmakuSegmentTaskIfCurrent(segmentIndex: Int, generation: Int) {
        guard danmakuLoadGeneration == generation else { return }
        loadingDanmakuSegments.remove(segmentIndex)
        danmakuSegmentTasks[segmentIndex] = nil
        if danmakuSegmentTasks.isEmpty, danmakuTask == nil, danmakuState.isLoading { danmakuState = .loaded }
    }
}

struct VideoDetailDanmakuComposerTarget: Identifiable, Equatable {
    let cid: Int
    let bvid: String
    let progressMilliseconds: Int
    let wasPlayingBeforeOpen: Bool
    var id: String { "\(bvid)-\(cid)-\(progressMilliseconds)" }
}

private final class VideoDetailDanmakuComposerHostViewController: UIHostingController<AnyView> {
    var onEscapeDismiss: (() -> Void)?
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if let window = viewIfLoaded?.window { return AppOrientationLock.resolvedSupportedOrientations(for: window) }
        return presentingViewController?.supportedInterfaceOrientations ?? AppOrientationLock.supportedOrientations
    }
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        presentingViewController?.preferredInterfaceOrientationForPresentation
            ?? super.preferredInterfaceOrientationForPresentation
    }
    override var shouldAutorotate: Bool { presentingViewController?.shouldAutorotate ?? true }
    override var keyCommands: [UIKeyCommand]? {
        let escape = UIKeyCommand(
            input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleEscapeKeyCommand))
        escape.wantsPriorityOverSystemBehavior = true
        return [escape]
    }
    @objc private func handleEscapeKeyCommand() { onEscapeDismiss?() }
    override func accessibilityPerformEscape() -> Bool {
        guard let onEscapeDismiss else { return false }
        onEscapeDismiss()
        return true
    }
}

nonisolated enum DanmakuComposerAccessibilityPolicy {
    static let presetColorNames: [UInt32: String] = [
        0xFF_FF_FF: "白色",
        0xFE_03_02: "红色",
        0xFF_72_04: "橙色",
        0xFF_AA_02: "橘黄色",
        0xFF_D3_02: "金黄色",
        0xFF_FF_00: "明黄色",
        0xA0_EE_00: "嫩绿色",
        0x00_CD_00: "翠绿色",
        0x01_98_99: "青绿色",
        0x42_66_BE: "深蓝色",
        0x89_D5_FF: "天蓝色",
        0xCC_02_73: "玫红色",
        0x22_22_22: "炭黑色",
        0x9B_9B_9B: "银灰色",
    ]
    static func canSend(draftText: String, isLoggedIn: Bool, isSubmitting: Bool) -> Bool {
        isLoggedIn && !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSubmitting
    }
    static func colorAccessibilityName(for rgb: UInt32) -> String {
        let masked = rgb & 0xFF_FF_FF
        if let name = presetColorNames[masked] { return "弹幕颜色 \(name)" }
        return String(format: "自定义弹幕颜色 #%06X", masked)
    }
    static func usesDarkSwatchCheckmark(for rgb: UInt32) -> Bool {
        let r = Double((rgb >> 16) & 0xFF) / 255
        let g = Double((rgb >> 8) & 0xFF) / 255
        let b = Double(rgb & 0xFF) / 255
        func linearize(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
        return luminance > 0.45
    }
    static func usesStackedStyleLabels(isAccessibilitySize: Bool) -> Bool { isAccessibilitySize }
}

struct VideoDetailDanmakuComposerPresenter: UIViewControllerRepresentable {
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    @Binding var target: VideoDetailDanmakuComposerTarget?
    @Binding var style: DanmakuSendStylePreference
    let initialDraft: String
    let isVIPAccount, isLoggedIn: Bool
    let horizontalPadding: CGFloat
    let onDraftChange: (String) -> Void
    let onSubmit: (String, DanmakuSendStylePreference) async throws -> Void
    let onDismiss: (VideoDetailDanmakuComposerTarget, Bool) -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> PresenterViewController {
        let controller = PresenterViewController()
        controller.view.backgroundColor = .clear
        controller.view.isOpaque = false
        return controller
    }
    func updateUIViewController(_ controller: PresenterViewController, context: Context) {
        context.coordinator.update(
            target: target, colorScheme: appContentColorScheme ?? inheritedColorScheme, style: $style,
            initialDraft: initialDraft, isVIPAccount: isVIPAccount, isLoggedIn: isLoggedIn,
            horizontalPadding: horizontalPadding, onDraftChange: onDraftChange, onSubmit: onSubmit,
            onDismiss: onDismiss, presenter: controller, targetBinding: $target, splitColumnOverlay: splitColumnOverlay)
    }
    static func dismantleUIViewController(_ uiViewController: PresenterViewController, coordinator: Coordinator) {
        coordinator.dismantle()
    }
    final class PresenterViewController: UIViewController {}
    @MainActor final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        private weak var presentedController: VideoDetailDanmakuComposerHostViewController?
        private var activeTarget: VideoDetailDanmakuComposerTarget?
        private var pendingPresentationTask: Task<Void, Never>?
        private weak var activeSplitOverlay: VideoDetailSplitColumnOverlayController?
        private var onDismissHandler: ((VideoDetailDanmakuComposerTarget, Bool) -> Void)?
        private var didSendCurrentTarget = false
        private func dismissPresentedController(animated: Bool, completion: (() -> Void)? = nil) -> Bool {
            guard let host = presentedController else { return false }
            presentedController = nil
            guard host.presentingViewController != nil || host.isBeingPresented else { return false }
            host.dismiss(animated: animated, completion: completion)
            return true
        }
        func dismantle() {
            activeSplitOverlay?.dismissInlineComposerIfOwned(by: ObjectIdentifier(self))
            activeSplitOverlay = nil
            pendingPresentationTask?.cancel()
            pendingPresentationTask = nil
            _ = dismissPresentedController(animated: false)
            activeTarget = nil
        }
        func update(
            target: VideoDetailDanmakuComposerTarget?, colorScheme: ColorScheme,
            style: Binding<DanmakuSendStylePreference>, initialDraft: String, isVIPAccount: Bool, isLoggedIn: Bool,
            horizontalPadding: CGFloat, onDraftChange: @escaping (String) -> Void,
            onSubmit: @escaping (String, DanmakuSendStylePreference) async throws -> Void,
            onDismiss: @escaping (VideoDetailDanmakuComposerTarget, Bool) -> Void, presenter: UIViewController,
            targetBinding: Binding<VideoDetailDanmakuComposerTarget?>,
            splitColumnOverlay: VideoDetailSplitColumnOverlayController?
        ) {
            onDismissHandler = onDismiss
            let ownerID = ObjectIdentifier(self)
            guard let target else {
                pendingPresentationTask?.cancel()
                pendingPresentationTask = nil
                if let overlay = splitColumnOverlay ?? activeSplitOverlay {
                    DispatchQueue.main.async { overlay.dismissInlineComposerIfOwned(by: ownerID) }
                }
                activeSplitOverlay = nil
                let (dismissedTarget, didSend) = (activeTarget, didSendCurrentTarget)
                activeTarget = nil
                didSendCurrentTarget = false
                let notifyDismiss = { if let dismissedTarget { onDismiss(dismissedTarget, didSend) } }
                if !dismissPresentedController(animated: true, completion: notifyDismiss) { notifyDismiss() }
                return
            }
            if activeTarget?.id != target.id {
                activeTarget = target
                didSendCurrentTarget = false
            }
            let closeComposer: (Bool) -> Void = { [weak self] didSend in
                if didSend { self?.didSendCurrentTarget = true }
                targetBinding.wrappedValue = nil
            }
            let effectiveHorizontalPadding: CGFloat =
                (splitColumnOverlay?.isSplitColumnMode == true)
                ? min(horizontalPadding, 10)
                : horizontalPadding
            let rootView = AnyView(
                ZStack(alignment: .bottom) {
                    Color.black.opacity(0.24).ignoresSafeArea().contentShape(Rectangle()).onTapGesture {
                        closeComposer(false)
                    }.accessibilityElement().accessibilityLabel("关闭弹幕输入").accessibilityAddTraits(.isButton)
                    VideoDetailDanmakuComposerView(
                        initialDraft: initialDraft, style: style, isVIPAccount: isVIPAccount, isLoggedIn: isLoggedIn,
                        horizontalPadding: effectiveHorizontalPadding, onDraftChange: onDraftChange, onSubmit: onSubmit,
                        onClose: closeComposer)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).environment(
                    \.colorScheme, colorScheme
                ).environment(\.appContentColorScheme, colorScheme).preferredColorScheme(colorScheme))
            if let splitColumnOverlay, splitColumnOverlay.isSplitColumnMode {
                _ = dismissPresentedController(animated: false)
                activeSplitOverlay = splitColumnOverlay
                let targetID = "danmaku-\(target.id)"
                DispatchQueue.main.async {
                    splitColumnOverlay.presentInlineComposer(
                        ownerID: ownerID, targetID: targetID, content: rootView,
                        onDismiss: { targetBinding.wrappedValue = nil })
                }
                return
            }
            if let overlay = activeSplitOverlay {
                DispatchQueue.main.async { overlay.dismissInlineComposerIfOwned(by: ownerID) }
                activeSplitOverlay = nil
            }
            if let presentedController {
                presentedController.onEscapeDismiss = { closeComposer(false) }
                presentedController.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
                presentedController.rootView = rootView
                return
            }
            let host = VideoDetailDanmakuComposerHostViewController(rootView: rootView)
            host.onEscapeDismiss = { closeComposer(false) }
            host.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
            host.view.backgroundColor = .clear
            host.view.isOpaque = false
            host.view.alpha = UIAccessibility.isReduceMotionEnabled ? 1 : 0
            host.modalPresentationStyle = .overFullScreen
            host.modalTransitionStyle = .crossDissolve
            host.presentationController?.delegate = self
            presentedController = host
            presentWhenAvailable(host, from: presenter)
        }
        private func presentWhenAvailable(
            _ host: VideoDetailDanmakuComposerHostViewController, from presenter: UIViewController
        ) {
            pendingPresentationTask?.cancel()
            pendingPresentationTask = Task { @MainActor [weak self, weak presenter] in
                guard let self else { return }
                while !Task.isCancelled {
                    guard let presenter, self.presentedController === host else { return }
                    var root = presenter
                    while let parent = root.parent { root = parent }
                    var anchor = root
                    while let presented = anchor.presentedViewController, !presented.isBeingDismissed {
                        anchor = presented
                    }
                    if anchor.viewIfLoaded?.window != nil, anchor.transitionCoordinator == nil,
                        !anchor.isBeingPresented, !anchor.isBeingDismissed, anchor !== host
                    {
                        anchor.present(host, animated: false) {
                            if UIAccessibility.isReduceMotionEnabled {
                                host.view.alpha = 1
                            } else {
                                UIView.animate(
                                    withDuration: 0.16, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]
                                ) { host.view.alpha = 1 }
                            }
                        }
                        self.pendingPresentationTask = nil
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }
        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            pendingPresentationTask?.cancel()
            pendingPresentationTask = nil
            presentedController = nil
            if let dismissedTarget = activeTarget {
                let didSend = didSendCurrentTarget
                activeTarget = nil
                didSendCurrentTarget = false
                onDismissHandler?(dismissedTarget, didSend)
            }
        }
    }
}

struct VideoDetailDanmakuComposerView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var style: DanmakuSendStylePreference
    let isVIPAccount, isLoggedIn: Bool
    let horizontalPadding: CGFloat
    let onDraftChange: (String) -> Void
    let onSubmit: (String, DanmakuSendStylePreference) async throws -> Void
    let onClose: (Bool) -> Void
    @State private var draftText: String
    @State private var showsStylePanel = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var isInputFocused = false
    init(
        initialDraft: String, style: Binding<DanmakuSendStylePreference>, isVIPAccount: Bool, isLoggedIn: Bool,
        horizontalPadding: CGFloat, onDraftChange: @escaping (String) -> Void,
        onSubmit: @escaping (String, DanmakuSendStylePreference) async throws -> Void, onClose: @escaping (Bool) -> Void
    ) {
        _draftText = State(initialValue: initialDraft)
        _style = style
        self.isVIPAccount = isVIPAccount
        self.isLoggedIn = isLoggedIn
        self.horizontalPadding = horizontalPadding
        self.onDraftChange = onDraftChange
        self.onSubmit = onSubmit
        self.onClose = onClose
    }
    private var trimmedText: String { draftText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool {
        DanmakuComposerAccessibilityPolicy.canSend(
            draftText: draftText, isLoggedIn: isLoggedIn, isSubmitting: isSubmitting)
    }
    private var isCompactHeight: Bool { verticalSizeClass == .compact }
    private var maxEditorLines: Int { isCompactHeight ? 2 : 4 }
    var body: some View {
        VStack(alignment: .leading, spacing: isCompactHeight ? 8 : 10) {
            if let errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill").font(.footnote)
                    Text(errorMessage).font(.footnote).lineLimit(2)
                    Spacer(minLength: 0)
                }.foregroundStyle(.red).padding(.horizontal, 4).accessibilityIdentifier(
                    "video.detail.danmakuComposer.error")
            } else if !isLoggedIn {
                HStack(spacing: 6) {
                    Image(systemName: "person.crop.circle.badge.exclamationmark").font(.footnote)
                    Text("请先登录账号后再发送弹幕").font(.footnote)
                }.foregroundStyle(.secondary).padding(.horizontal, 4)
            }
            inputBar
            if showsStylePanel {
                Divider().opacity(0.35)
                stylePanel.transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }.padding(isCompactHeight ? 10 : 12).frame(maxWidth: 560).biliGlassEffect(
            interactive: true, in: .rect(cornerRadius: 24, style: .continuous)
        ).padding(.horizontal, min(horizontalPadding, 16)).padding(.vertical, isCompactHeight ? 6 : 10).animation(
            reduceMotion ? nil : .snappy(duration: 0.22), value: showsStylePanel
        ).accessibilityAction(.escape) {
            isInputFocused = false
            onClose(false)
        }.onAppear {
            if !isVIPAccount && style.isVIPColorful { style.isVIPColorful = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { if !showsStylePanel { isInputFocused = true } }
        }.onChange(of: draftText) { _, nextValue in
            if errorMessage != nil { errorMessage = nil }
            onDraftChange(nextValue)
        }.onChange(of: isInputFocused) { _, focused in if focused && showsStylePanel { showsStylePanel = false } }
    }
    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                isInputFocused = false
                onClose(false)
            } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 34, height: 34).background(Color(uiColor: .secondarySystemFill), in: Circle())
                    .padding(.vertical, 5).padding(.horizontal, 3).contentShape(Rectangle()).padding(.vertical, -5)
                    .padding(.horizontal, -3)
            }.buttonStyle(.plain).padding(.bottom, 2).keyboardShortcut(.escape, modifiers: [])
                .accessibilityLabel("关闭弹幕输入").accessibilityIdentifier("video.detail.danmakuComposer.close")
            Button {
                showsStylePanel.toggle()
                isInputFocused = !showsStylePanel
            } label: {
                Image(systemName: "textformat").font(.system(size: 16, weight: .semibold)).foregroundStyle(
                    showsStylePanel ? appTintColor : .secondary
                ).frame(width: 36, height: 36).background(
                    (showsStylePanel ? appTintColor.opacity(0.14) : Color(uiColor: .secondarySystemFill)), in: Circle()
                ).padding(.vertical, 4).padding(.horizontal, 2).contentShape(Rectangle()).padding(.vertical, -4)
                    .padding(.horizontal, -2)
            }.buttonStyle(.plain).padding(.bottom, 1).accessibilityLabel("弹幕样式")
                .accessibilityValue(showsStylePanel ? "已展开" : "已收起")
                .accessibilityIdentifier("video.detail.danmakuComposer.styleToggle")
            HStack(alignment: .bottom, spacing: 6) {
                DanmakuAutoGrowingTextView(
                    text: $draftText, isFocused: $isInputFocused, placeholder: "发条弹幕见证当下……", maxLines: maxEditorLines,
                    maxLength: DanmakuSendStylePreference.maxMessageLength, isEditable: !isSubmitting,
                    onSubmit: { submitIfReady() })
                if draftText.count >= 80 || (!draftText.isEmpty && !isSubmitting) {
                    HStack(spacing: 4) {
                        if draftText.count >= 80 {
                            Text("\(draftText.count)/\(DanmakuSendStylePreference.maxMessageLength)").font(
                                .caption2.monospacedDigit()
                            ).foregroundStyle(
                                draftText.count >= DanmakuSendStylePreference.maxMessageLength ? .red : .secondary
                            ).accessibilityIdentifier("video.detail.danmakuComposer.counter")
                        }
                        if !draftText.isEmpty && !isSubmitting {
                            Button {
                                draftText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill").font(.subheadline).foregroundStyle(.secondary)
                                    .frame(minWidth: 32, minHeight: 32).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel("清空弹幕内容")
                        }
                    }.padding(.bottom, 3)
                }
            }.padding(.horizontal, 12).frame(minHeight: 38).background(
                Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            Button {
                submitIfReady()
            } label: {
                Group {
                    if isSubmitting {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold))
                            .foregroundStyle(canSend ? Color.white : Color.secondary)
                    }
                }.frame(width: 36, height: 36).background(
                    canSend ? appTintColor : Color(uiColor: .tertiarySystemFill), in: Circle()
                ).padding(.vertical, 4).padding(.horizontal, 2).contentShape(Rectangle()).padding(.vertical, -4)
                    .padding(.horizontal, -2)
            }.buttonStyle(.plain).padding(.bottom, 1).disabled(!canSend).accessibilityLabel("发送弹幕")
                .accessibilityHint(isLoggedIn ? "" : "请先登录账号后再发送弹幕")
                .accessibilityIdentifier("video.detail.danmakuComposer.send")
        }
    }
    private var stylePanel: some View {
        let usesStackedLabels = DanmakuComposerAccessibilityPolicy.usesStackedStyleLabels(
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return VStack(alignment: .leading, spacing: 12) {
            styleOptionRow(
                label: "字号", options: DanmakuSendFontSize.allCases, selected: style.fontSize, title: \.title,
                usesStackedLabels: usesStackedLabels
            ) { style.fontSize = $0 }
            styleOptionRow(
                label: "位置", options: DanmakuSendMode.allCases, selected: style.mode, title: \.title,
                usesStackedLabels: usesStackedLabels
            ) { style.mode = $0 }
            styleSectionLayout(label: "颜色", usesStackedLabels: usesStackedLabels) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 10)], spacing: 10) {
                    ForEach(DanmakuSendStylePreference.presetColors, id: \.self) { rgb in
                        swatchButton(
                            fill: AnyShapeStyle(color(from: rgb)), innerBorderOpacity: rgb == 0xFF_FF_FF ? 0.28 : 0.12,
                            isSelected: !style.isVIPColorful && style.colorRGB == rgb,
                            usesDarkCheckmark: DanmakuComposerAccessibilityPolicy.usesDarkSwatchCheckmark(for: rgb),
                            label: DanmakuComposerAccessibilityPolicy.colorAccessibilityName(for: rgb)
                        ) {
                            style.isVIPColorful = false
                            style.colorRGB = rgb
                        }
                    }
                    if isVIPAccount {
                        swatchButton(
                            fill: AnyShapeStyle(
                                LinearGradient(
                                    colors: [
                                        Color(red: 1.0, green: 0.42, blue: 0.62),
                                        Color(red: 1.0, green: 0.60, blue: 0.38),
                                        Color(red: 1.0, green: 0.82, blue: 0.40),
                                    ], startPoint: .topLeading, endPoint: .bottomTrailing)), innerBorderOpacity: nil,
                            isSelected: style.isVIPColorful, usesDarkCheckmark: false, label: "弹幕颜色 大会员渐变彩色"
                        ) { style.isVIPColorful = true }
                    }
                    ColorPicker("自定义弹幕颜色", selection: customColorBinding, supportsOpacity: false).labelsHidden().frame(
                        width: 36, height: 36
                    ).accessibilityLabel("自定义弹幕颜色")
                }
            }
        }.padding(.top, 2).padding(.bottom, 4).accessibilityIdentifier("video.detail.danmakuComposer.stylePanel")
    }
    @ViewBuilder private func styleSectionLayout<Content: View>(
        label: String, usesStackedLabels: Bool, @ViewBuilder content: () -> Content
    ) -> some View {
        if usesStackedLabels {
            VStack(alignment: .leading, spacing: 6) {
                Text(label).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                content()
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                Text(label).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    .frame(minWidth: 34, alignment: .leading).padding(.top, 8)
                content()
            }
        }
    }
    private func styleOptionRow<Option: Identifiable & Equatable>(
        label: String, options: [Option], selected: Option, title: KeyPath<Option, String>, usesStackedLabels: Bool,
        onSelect: @escaping (Option) -> Void
    ) -> some View {
        styleSectionLayout(label: label, usesStackedLabels: usesStackedLabels) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options) { option in
                        let isSelected = selected == option
                        Button {
                            onSelect(option)
                        } label: {
                            Text(option[keyPath: title]).font(.footnote.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? appTintColor : .primary).padding(.horizontal, 14)
                                .frame(minHeight: 36).background(
                                    isSelected ? appTintColor.opacity(0.16) : Color(uiColor: .secondarySystemFill),
                                    in: Capsule()
                                ).overlay {
                                    if isSelected { Capsule().strokeBorder(appTintColor.opacity(0.4), lineWidth: 0.8) }
                                }
                        }.buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
    }
    private func swatchButton(
        fill: AnyShapeStyle, innerBorderOpacity: Double?, isSelected: Bool, usesDarkCheckmark: Bool, label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Circle().fill(fill).overlay {
                if let innerBorderOpacity {
                    Circle().strokeBorder(Color.primary.opacity(innerBorderOpacity), lineWidth: 1)
                }
                if isSelected {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(usesDarkCheckmark ? Color.black.opacity(0.85) : Color.white)
                }
            }.frame(width: 28, height: 28).padding(3).overlay {
                Circle().strokeBorder(isSelected ? appTintColor : .clear, lineWidth: 2)
            }.frame(width: 36, height: 36).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    private func color(from rgb: UInt32) -> Color {
        Color(
            red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255)
    }
    private var customColorBinding: Binding<Color> {
        Binding(
            get: { color(from: style.colorRGB) },
            set: { nextColor in
                var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (1, 1, 1, 1)
                UIColor(nextColor).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                let r = UInt32(min(max(Int((red * 255).rounded()), 0), 255))
                let g = UInt32(min(max(Int((green * 255).rounded()), 0), 255))
                let b = UInt32(min(max(Int((blue * 255).rounded()), 0), 255))
                style.isVIPColorful = false
                style.colorRGB = (r << 16) | (g << 8) | b
            })
    }
    private func submitIfReady() {
        guard canSend else { return }
        let message = trimmedText
        let effectiveStyle =
            isVIPAccount
            ? style
            : DanmakuSendStylePreference(
                mode: style.mode, fontSize: style.fontSize, colorRGB: style.colorRGB, isVIPColorful: false)
        errorMessage = nil
        isSubmitting = true
        Task { @MainActor in
            do {
                try await onSubmit(message, effectiveStyle)
                isSubmitting = false
                isInputFocused = false
                onClose(true)
            } catch {
                isSubmitting = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

@MainActor final class DanmakuComposerTextView: UITextView {
    static let verticalInset: CGFloat = 9
    static let minimumControlHeight: CGFloat = 38
    let placeholderLabel: UILabel = {
        let label = UILabel()
        label.font = UIFont.preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .placeholderText
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.isUserInteractionEnabled = false
        label.isAccessibilityElement = false
        return label
    }()
    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        backgroundColor = .clear
        font = UIFont.preferredFont(forTextStyle: .subheadline)
        adjustsFontForContentSizeCategory = true
        textColor = .label
        returnKeyType = .send
        enablesReturnKeyAutomatically = true
        isScrollEnabled = false
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = true
        textContainerInset = UIEdgeInsets(top: Self.verticalInset, left: 0, bottom: Self.verticalInset, right: 0)
        self.textContainer.lineFragmentPadding = 0
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        addSubview(placeholderLabel)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let lineHeight = ceil((font ?? UIFont.preferredFont(forTextStyle: .subheadline)).lineHeight)
        let availableWidth = max(0, bounds.width - textContainerInset.left - textContainerInset.right)
        placeholderLabel.frame = CGRect(
            x: textContainerInset.left, y: textContainerInset.top, width: availableWidth, height: lineHeight)
    }
    func updatePlaceholderVisibility() { placeholderLabel.isHidden = !(text ?? "").isEmpty || markedTextRange != nil }
    func measuredFittingHeight(forWidth width: CGFloat, maxLines: Int) -> (height: CGFloat, exceedsLimit: Bool) {
        let lineHeight = (font ?? UIFont.preferredFont(forTextStyle: .subheadline)).lineHeight
        let insetsHeight = textContainerInset.top + textContainerInset.bottom
        let minHeight = max(Self.minimumControlHeight, ceil(lineHeight + insetsHeight))
        let maxHeight = max(minHeight, ceil(lineHeight * CGFloat(max(1, maxLines)) + insetsHeight))
        let rawHeight = ceil(sizeThatFits(CGSize(width: max(width, 40), height: .greatestFiniteMagnitude)).height)
        return (height: min(max(rawHeight, minHeight), maxHeight), exceedsLimit: rawHeight > maxHeight + 1)
    }
    func syncScrollEnabled(forWidth width: CGFloat, maxLines: Int) {
        let widthToMeasure = width > 1 ? width : bounds.width
        guard widthToMeasure > 1 else { return }
        let exceeds = measuredFittingHeight(forWidth: widthToMeasure, maxLines: maxLines).exceedsLimit
        if isScrollEnabled != exceeds {
            isScrollEnabled = exceeds
            if !exceeds { contentOffset = .zero }
        }
    }
}

struct DanmakuAutoGrowingTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let placeholder: String
    let maxLines, maxLength: Int
    let isEditable: Bool
    let onSubmit: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIView(context: Context) -> DanmakuComposerTextView {
        let textView = DanmakuComposerTextView()
        textView.delegate = context.coordinator
        textView.placeholderLabel.text = placeholder
        textView.text = text
        textView.isEditable = isEditable
        textView.accessibilityLabel = placeholder
        textView.accessibilityIdentifier = "video.detail.danmakuComposer.editor"
        textView.updatePlaceholderVisibility()
        return textView
    }
    func updateUIView(_ uiView: DanmakuComposerTextView, context: Context) {
        context.coordinator.parent = self
        uiView.placeholderLabel.text = placeholder
        uiView.isEditable = isEditable
        if uiView.markedTextRange == nil && uiView.text != text {
            uiView.text = text
            uiView.updatePlaceholderVisibility()
            if text.isEmpty {
                uiView.isScrollEnabled = false
                uiView.contentOffset = .zero
            } else {
                uiView.syncScrollEnabled(forWidth: uiView.bounds.width, maxLines: maxLines)
            }
            uiView.invalidateIntrinsicContentSize()
        } else {
            uiView.updatePlaceholderVisibility()
            uiView.syncScrollEnabled(forWidth: uiView.bounds.width, maxLines: maxLines)
        }
        if isFocused, !uiView.isFirstResponder, uiView.isEditable {
            DispatchQueue.main.async {
                if uiView.window != nil, uiView.isEditable, !uiView.isFirstResponder { uiView.becomeFirstResponder() }
            }
        } else if !isFocused, uiView.isFirstResponder {
            DispatchQueue.main.async { if uiView.isFirstResponder { uiView.resignFirstResponder() } }
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: DanmakuComposerTextView, context: Context) -> CGSize? {
        let proposedWidth = proposal.width ?? uiView.bounds.width
        let resolvedWidth = proposedWidth > 1 ? proposedWidth : 240
        return CGSize(
            width: resolvedWidth,
            height: uiView.measuredFittingHeight(forWidth: resolvedWidth, maxLines: maxLines).height)
    }
    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var parent: DanmakuAutoGrowingTextView
        init(parent: DanmakuAutoGrowingTextView) { self.parent = parent }
        static func sanitizedSingleLineText(_ raw: String) -> String {
            raw.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
        }
        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused { DispatchQueue.main.async { self.parent.isFocused = true } }
        }
        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused { DispatchQueue.main.async { self.parent.isFocused = false } }
        }
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String)
            -> Bool
        {
            if replacement == "\n", textView.markedTextRange == nil {
                parent.onSubmit()
                return false
            }
            if textView.markedTextRange != nil { return true }
            let containsNewline = replacement.contains("\n") || replacement.contains("\r")
            let current = textView.text ?? ""
            guard let swiftRange = Range(range, in: current) else { return true }
            let sanitized = containsNewline ? Self.sanitizedSingleLineText(replacement) : replacement
            let remainingBudget = max(
                0, parent.maxLength - current[..<swiftRange.lowerBound].count - current[swiftRange.upperBound...].count)
            if !containsNewline && sanitized.count <= remainingBudget { return true }
            let clipped = String(sanitized.prefix(remainingBudget))
            textView.text = current.replacingCharacters(in: swiftRange, with: clipped)
            textView.selectedRange = NSRange(location: range.location + (clipped as NSString).length, length: 0)
            syncChangedText(textView)
            return false
        }
        func textViewDidChange(_ textView: UITextView) { syncChangedText(textView) }
        private func syncChangedText(_ textView: UITextView) {
            let composerView = textView as? DanmakuComposerTextView
            composerView?.updatePlaceholderVisibility()
            if textView.markedTextRange != nil {
                composerView?.syncScrollEnabled(forWidth: textView.bounds.width, maxLines: parent.maxLines)
                textView.invalidateIntrinsicContentSize()
                return
            }
            var current = textView.text ?? ""
            let sanitized = Self.sanitizedSingleLineText(current)
            let limited = sanitized.count > parent.maxLength ? String(sanitized.prefix(parent.maxLength)) : sanitized
            if limited != current {
                let clampedLocation = min(textView.selectedRange.location, (limited as NSString).length)
                current = limited
                textView.text = limited
                textView.selectedRange = NSRange(location: clampedLocation, length: 0)
                composerView?.updatePlaceholderVisibility()
            }
            composerView?.syncScrollEnabled(forWidth: textView.bounds.width, maxLines: parent.maxLines)
            textView.invalidateIntrinsicContentSize()
            if parent.text != current { parent.text = current }
        }
    }
}

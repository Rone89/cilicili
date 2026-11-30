import Foundation

extension VideoDetailViewModel {
    func refreshDanmakuItemsFromSegments() {
        updateDanmakuItems(Self.mergedDanmakuItems(from: danmakuSegmentItems))
    }

    nonisolated static func mergedDanmakuItems(from segmentsByIndex: [Int: [DanmakuItem]]) -> [DanmakuItem] {
        var seen = Set<String>()
        var merged = [DanmakuItem]()
        let segments = segmentsByIndex.keys.sorted()
        let totalItemCount = segments.reduce(0) { count, segment in
            count + (segmentsByIndex[segment]?.count ?? 0)
        }
        merged.reserveCapacity(totalItemCount)
        var previousItem: DanmakuItem?
        var isAlreadySorted = true

        for segment in segments {
            for item in segmentsByIndex[segment] ?? [] where seen.insert(item.id).inserted {
                if let previousItem,
                   item.time < previousItem.time || (item.time == previousItem.time && item.id < previousItem.id) {
                    isAlreadySorted = false
                }
                merged.append(item)
                previousItem = item
            }
        }
        return isAlreadySorted ? merged : sortedDanmakuItems(merged)
    }

    func updateDanmakuItems(_ items: [DanmakuItem]) {
        danmakuItems = items
        danmakuItemsRevision &+= 1
        syncDanmakuRenderStore()
    }

    nonisolated static func sortedDanmakuItems(_ items: [DanmakuItem]) -> [DanmakuItem] {
        items.sorted { lhs, rhs in
            if lhs.time != rhs.time {
                return lhs.time < rhs.time
            }
            return lhs.id < rhs.id
        }
    }

    func sortedDanmakuItems(_ items: [DanmakuItem]) -> [DanmakuItem] {
        Self.sortedDanmakuItems(items)
    }

    static let danmakuSendCooldownSeconds: TimeInterval = 5

    func danmakuDraft(for cid: Int?) -> String {
        guard let cid else { return "" }
        return danmakuDraftsByCID[cid] ?? ""
    }

    func updateDanmakuDraft(_ text: String, for cid: Int?) {
        guard let cid else { return }
        if text.isEmpty {
            danmakuDraftsByCID.removeValue(forKey: cid)
        } else {
            danmakuDraftsByCID[cid] = text
        }
    }

    func remainingDanmakuCooldownSeconds(now: Date = Date()) -> Int {
        guard let lastSentAt = lastDanmakuSentAt else { return 0 }
        let elapsed = now.timeIntervalSince(lastSentAt)
        guard elapsed >= 0, elapsed < Self.danmakuSendCooldownSeconds else { return 0 }
        return Int(ceil(Self.danmakuSendCooldownSeconds - elapsed))
    }

    @discardableResult
    func sendVideoDanmaku(
        message: String,
        progressMilliseconds: Int,
        style: DanmakuSendStylePreference
    ) async throws -> DanmakuItem {
        guard let cid = selectedCID, cid > 0, !detail.bvid.isEmpty else {
            throw BiliAPIError.missingPayload
        }
        guard !isDanmakuClosedByOwner else {
            throw BiliAPIError.api(code: 36_704, message: "UP 主已关闭弹幕")
        }
        let remainingCooldown = remainingDanmakuCooldownSeconds()
        if remainingCooldown > 0 {
            throw BiliAPIError.api(
                code: 36_703,
                message: "发送弹幕过于频繁，请 \(remainingCooldown) 秒后再试"
            )
        }

        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedStyle = style.normalized
        libraryStore.setDanmakuSendStyle(normalizedStyle)

        let request = DanmakuPostRequest(
            cid: cid,
            bvid: detail.bvid,
            message: trimmed,
            progressMilliseconds: progressMilliseconds,
            mode: normalizedStyle.mode,
            fontSize: normalizedStyle.fontSize,
            colorRGB: normalizedStyle.colorRGB,
            isVIPColorful: normalizedStyle.isVIPColorful
        )
        let response = try await api.sendVideoDanmaku(request)
        lastDanmakuSentAt = Date()
        danmakuDraftsByCID.removeValue(forKey: cid)

        if !isDanmakuEnabled {
            isDanmakuEnabled = true
            libraryStore.setDanmakuEnabled(true)
        }

        let presentationTime = max(0, Double(progressMilliseconds) / 1_000)
        let sentItem = DanmakuItem(
            id: "\(cid)-self-\(response.resolvedIdentifier)",
            time: presentationTime,
            mode: normalizedStyle.mode.rawValue,
            fontSize: Double(normalizedStyle.fontSize.rawValue),
            color: normalizedStyle.isVIPColorful
                ? DanmakuSendStylePreference.defaultColorRGB
                : normalizedStyle.colorRGB,
            colorful: normalizedStyle.isVIPColorful ? DanmakuItem.vipGradualColorType : 0,
            text: trimmed,
            isSelfSent: true
        )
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
        if danmakuState == .idle {
            danmakuState = .loaded
        }
        let fallbackCache = didFallbackToFullDanmakuLoad
        Task(priority: .utility) {
            await DanmakuResourceCache.shared.appendDanmaku(
                item,
                for: cid,
                segmentIndex: fallbackCache ? 0 : segmentIndex
            )
        }
    }
}

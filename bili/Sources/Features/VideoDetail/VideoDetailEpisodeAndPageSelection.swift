import Combine
import Foundation
import SwiftUI
import UIKit

nonisolated struct VideoDetailSelectionSection: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let count: Int
}

nonisolated enum VideoDetailEpisodeWatchStatus: Equatable, Sendable {
    case unwatched
    case inProgress(Double)
    case completed
}

nonisolated enum VideoDetailSelectionPresentationPolicy {
    static let inlineSearchThreshold = 8

    static func resolvedSheetTitle(sectionTitle: String, itemCount: Int) -> String {
        itemCount > 0 ? "\(sectionTitle)（\(itemCount)）" : sectionTitle
    }

    static func singleColumnCoverSize(isAccessibilitySize: Bool) -> CGSize {
        isAccessibilitySize ? CGSize(width: 88, height: 50) : CGSize(width: 108, height: 61)
    }

    static func metadataLineLimit(isAccessibilitySize: Bool) -> Int? {
        isAccessibilitySize ? 3 : 1
    }

    static func rowAccessibilityValue(isSelected: Bool, isSelectable: Bool) -> String {
        isSelected ? "当前播放" : (isSelectable ? "" : "暂不可播放")
    }

    static func compactProgressBadgeText(selectedIndex: Int?, totalCount: Int, countUnit: String) -> String {
        let clampedTotal = max(totalCount, 0)
        if let selectedIndex, selectedIndex >= 0, clampedTotal > 0 {
            return "\(min(selectedIndex + 1, clampedTotal)) / \(clampedTotal) \(countUnit)"
        }
        return "共 \(clampedTotal) \(countUnit)"
    }

    static func showsInlineSearch(itemCount: Int) -> Bool {
        itemCount >= inlineSearchThreshold
    }

    static func topBarNavigationTitle(sectionTitle: String, itemCount: Int) -> String {
        showsInlineSearch(itemCount: itemCount) ? "" : resolvedSheetTitle(sectionTitle: sectionTitle, itemCount: itemCount)
    }

    static func topBarSearchPlaceholder(sectionTitle: String = "分集", itemCount: Int) -> String {
        let trimmed = sectionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = trimmed.isEmpty ? "分集" : trimmed
        return itemCount > 0 ? "搜索\(label)（\(itemCount)）" : "搜索\(label)"
    }

    static func topBarSearchFieldWidth(containerWidth: CGFloat, hasLocateButton: Bool) -> CGFloat {
        let effectiveWidth = containerWidth > 0 ? containerWidth : 390
        let reservedWidth: CGFloat = hasLocateButton ? 196 : 148
        return min(360, max(120, effectiveWidth - reservedWidth))
    }

    static func watchStatus(for completionRatio: Double?) -> VideoDetailEpisodeWatchStatus {
        guard let ratio = completionRatio, ratio.isFinite else { return .unwatched }
        if ratio >= 0.95 { return .completed }
        if ratio >= 0.03 { return .inProgress(min(max(ratio, 0), 1)) }
        return .unwatched
    }

    static func watchStatusLabel(for status: VideoDetailEpisodeWatchStatus) -> String? {
        switch status {
        case .unwatched: nil
        case .inProgress(let ratio): "看到 \(Int((ratio * 100).rounded()))%"
        case .completed: "已看完"
        }
    }

    static func matchesSearch(item: VideoDetailCompactSelectionItem, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if item.displayTitle.localizedStandardContains(trimmed) { return true }
        if let numberLabel = item.numberLabel, numberLabel.localizedStandardContains(trimmed) { return true }
        return false
    }

    static func filterAndOrder(
        items: [VideoDetailCompactSelectionItem],
        sectionID: String?,
        query: String,
        isReverseOrder: Bool
    ) -> [VideoDetailCompactSelectionItem] {
        let filtered = items.filter { item in
            if let sectionID, item.sectionID != sectionID { return false }
            return matchesSearch(item: item, query: query)
        }
        return isReverseOrder ? filtered.reversed() : filtered
    }

    static func adjacentSelectableItem(
        in items: [VideoDetailCompactSelectionItem],
        offset: Int
    ) -> VideoDetailCompactSelectionItem? {
        guard offset != 0, let currentIndex = items.firstIndex(where: \.isSelected) else { return nil }
        let step = offset > 0 ? 1 : -1
        var idx = currentIndex + step
        while idx >= 0 && idx < items.count {
            if items[idx].isSelectable { return items[idx] }
            idx += step
        }
        return nil
    }
}

struct VideoDetailPageSelectorRenderSnapshot: Equatable {
    var pages: [VideoPage] = []
    var coverDisplay: VideoCardDisplayModel?
    var selectedCID: Int?
    var pageCountText = "0P"
    var shouldShowPageSelector: Bool { pages.count > 1 }
    init() {}
    init(playback: VideoDetailPlaybackRenderSnapshot) {
        pages = playback.pages
        coverDisplay = playback.coverDisplay
        selectedCID = playback.selectedCID
        pageCountText = "\(playback.pages.count)P"
    }
}

@MainActor final class VideoDetailPageSelectorRenderStore: ObservableObject {
    @Published private var snapshot = VideoDetailPageSelectorRenderSnapshot()
    private var deferredSnapshot = VideoDetailDeferredValue<VideoDetailPageSelectorRenderSnapshot>()
    var pages: [VideoPage] { snapshot.pages }
    var coverDisplay: VideoCardDisplayModel? { snapshot.coverDisplay }
    var selectedCID: Int? { snapshot.selectedCID }
    var pageCountText: String { snapshot.pageCountText }
    var shouldShowPageSelector: Bool { snapshot.shouldShowPageSelector }
    func update(_ next: VideoDetailPageSelectorRenderSnapshot) {
        guard let next = deferredSnapshot.submit(next, current: snapshot, isEquivalent: ==) else { return }
        snapshot = next
    }
    func setUpdatesDeferred(_ deferred: Bool) {
        guard let pending = deferredSnapshot.setDeferred(deferred), pending != snapshot else { return }
        snapshot = pending
    }
}

struct VideoDetailCompactSelectionItem: Identifiable, Equatable {
    let id: Int
    let displayTitle: String
    let numberLabel, durationText, badgeText, coverURLString: String?
    let isSelected, isSelectable: Bool
    let selectVideo: VideoItem?
    let sectionID: String?
    let watchedProgress: Double?

    init(
        id: Int,
        displayTitle: String,
        numberLabel: String?,
        durationText: String?,
        badgeText: String?,
        coverURLString: String?,
        isSelected: Bool,
        isSelectable: Bool,
        selectVideo: VideoItem?,
        sectionID: String? = nil,
        watchedProgress: Double? = nil
    ) {
        self.id = id
        self.displayTitle = displayTitle
        self.numberLabel = numberLabel
        self.durationText = durationText
        self.badgeText = badgeText
        self.coverURLString = coverURLString
        self.isSelected = isSelected
        self.isSelectable = isSelectable
        self.selectVideo = selectVideo
        self.sectionID = sectionID
        self.watchedProgress = watchedProgress
    }
}

extension VideoDetailCompactSelectionItem {
    init(
        page: VideoPage,
        isSelected: Bool,
        fallbackCoverURL: String?,
        sectionID: String? = nil,
        watchedProgress: Double? = nil
    ) {
        let number = "P\(page.page ?? 1)"
        let part = page.part?.trimmedNonEmpty ?? ""
        self.init(
            id: page.cid, displayTitle: part.isEmpty ? number : part, numberLabel: number,
            durationText: page.duration.map(BiliFormatters.duration), badgeText: nil, coverURLString: fallbackCoverURL,
            isSelected: isSelected, isSelectable: true, selectVideo: nil,
            sectionID: sectionID, watchedProgress: watchedProgress)
    }
    init(
        ugcSeasonEpisode episode: UgcSeasonEpisode,
        season: UgcSeason,
        isSelected: Bool,
        episodeIndex: Int? = nil,
        sectionID: String? = nil,
        watchedProgress: Double? = nil
    ) {
        let video = episode.videoItem(in: season)
        let title = episode.displayTitle
        let numberLabel = episodeIndex.map { "第\($0 + 1)集" }
        self.init(
            id: episode.id ?? episode.cid ?? episode.aid ?? 0, displayTitle: title.isEmpty ? "合集视频" : title,
            numberLabel: numberLabel, durationText: episode.durationSeconds.map(BiliFormatters.duration), badgeText: nil,
            coverURLString: episode.resolvedCover ?? season.normalizedCover, isSelected: isSelected,
            isSelectable: video != nil, selectVideo: video,
            sectionID: sectionID, watchedProgress: watchedProgress)
    }
    init(
        episode: PgcEpisode,
        season: PgcSeasonInfo,
        isSelected: Bool,
        sectionID: String? = nil,
        watchedProgress: Double? = nil
    ) {
        let video = episode.videoItem(in: season)
        let cover =
            episode.cover?.trimmedNonEmpty?.normalizedBiliURL() ?? season.cover?.trimmedNonEmpty?.normalizedBiliURL()
        let selectable = video != nil && cover != nil
        self.init(
            id: episode.id, displayTitle: episode.displayTitle, numberLabel: nil,
            durationText: episode.durationSeconds.map(BiliFormatters.duration),
            badgeText: episode.badge?.trimmedNonEmpty, coverURLString: cover, isSelected: isSelected,
            isSelectable: selectable, selectVideo: selectable ? video : nil,
            sectionID: sectionID, watchedProgress: watchedProgress)
    }
}

struct VideoDetailCompactEntryButton: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    let sectionTitle, countUnit: String
    let items: [VideoDetailCompactSelectionItem]
    let accessibilityIdentifier: String
    @Binding var showsSheet: Bool
    var collectionTitle: String? = nil
    var onStepItem: ((VideoDetailCompactSelectionItem) -> Void)? = nil

    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    private var selectedIndex: Int? { items.firstIndex { $0.isSelected } }
    private var currentItem: VideoDetailCompactSelectionItem? {
        selectedIndex.map { items[$0] } ?? items.first
    }
    private var progressBadgeText: String {
        VideoDetailSelectionPresentationPolicy.compactProgressBadgeText(
            selectedIndex: selectedIndex, totalCount: items.count, countUnit: countUnit)
    }
    private var previousSelectableItem: VideoDetailCompactSelectionItem? {
        VideoDetailSelectionPresentationPolicy.adjacentSelectableItem(in: items, offset: -1)
    }
    private var nextSelectableItem: VideoDetailCompactSelectionItem? {
        VideoDetailSelectionPresentationPolicy.adjacentSelectableItem(in: items, offset: 1)
    }
    private var usesEnhancedTwoRowCard: Bool {
        collectionTitle?.trimmedNil != nil || onStepItem != nil
    }

    var body: some View {
        if usesEnhancedTwoRowCard {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    Haptics.light()
                    showsSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Text(sectionTitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(CommentPalette.tertiaryMeta)
                            .fixedSize()

                        if let title = collectionTitle?.trimmedNil {
                            Text(title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }

                        Spacer(minLength: 8)

                        Text(progressBadgeText)
                            .appTypography(.commentMeta, fallback: .caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(CommentPalette.secondaryMeta)

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CommentPalette.tertiaryMeta)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityText)
                .accessibilityHint("点按查看全部\(sectionTitle)")
                .accessibilityIdentifier(accessibilityIdentifier)

                HStack(spacing: 8) {
                    Button {
                        Haptics.light()
                        showsSheet = true
                    } label: {
                        Text(currentText)
                            .appTypography(.videoDetailEntryValue, fallback: .subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if let onStepItem {
                        HStack(spacing: 8) {
                            Button {
                                guard let prev = previousSelectableItem else { return }
                                Haptics.light()
                                onStepItem(prev)
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.caption.weight(.semibold))
                                    .frame(width: 34, height: 34)
                                    .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(previousSelectableItem != nil ? .primary : .tertiary)
                            .disabled(previousSelectableItem == nil)
                            .accessibilityLabel("上一\(countUnit)")

                            Button {
                                guard let next = nextSelectableItem else { return }
                                Haptics.light()
                                onStepItem(next)
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .frame(width: 34, height: 34)
                                    .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(nextSelectableItem != nil ? .primary : .tertiary)
                            .disabled(nextSelectableItem == nil)
                            .accessibilityLabel("下一\(countUnit)")
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(VideoDetailTheme.surface, in: shape)
            .overlay {
                shape.strokeBorder(Color(uiColor: .separator).opacity(0.15), lineWidth: 0.6)
            }
        } else {
            Button {
                Haptics.light()
                showsSheet = true
            } label: {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: "waveform")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(softBadgeTextColor)
                            .accessibilityHidden(true)
                        Text(sectionTitle)
                            .appTypography(.videoDetailMetaAuthor, fallback: .footnote.weight(.semibold))
                            .foregroundStyle(CommentPalette.authorName)
                    }
                    Circle().fill(CommentPalette.tertiaryMeta).frame(width: 3, height: 3).accessibilityHidden(true)
                    Text(currentText).appTypography(.videoDetailEntryValue, fallback: .subheadline.weight(.medium))
                        .foregroundStyle(.primary).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(progressBadgeText)
                        .appTypography(.commentMeta, fallback: .caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(softBadgeTextColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(appTintColor.opacity(0.12), in: Capsule())
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(
                        CommentPalette.tertiaryMeta
                    ).accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(VideoDetailTheme.surface, in: shape)
                .overlay {
                    shape.strokeBorder(Color(uiColor: .separator).opacity(0.15), lineWidth: 0.6)
                }
                .contentShape(shape)
            }.buttonStyle(.plain).accessibilityLabel(accessibilityText).accessibilityHint("点按查看全部\(sectionTitle)")
                .accessibilityIdentifier(accessibilityIdentifier)
        }
    }
    private var currentText: String {
        guard let current = currentItem else { return "" }
        guard let numberLabel = current.numberLabel, current.displayTitle != numberLabel else {
            return current.displayTitle
        }
        return "\(numberLabel) · \(current.displayTitle)"
    }
    private var accessibilityText: String {
        guard let current = currentItem else { return sectionTitle }
        let numberPart = current.numberLabel.map { "\($0) " } ?? ""
        let collectionPart = collectionTitle?.trimmedNil.map { "\($0)，" } ?? ""
        return "\(sectionTitle)，\(collectionPart)当前 \(numberPart)\(current.displayTitle)，进度 \(progressBadgeText)"
    }
}

struct VideoDetailCompactSelectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    @Environment(\.videoDetailBelowPlayerSheetMaxHeight) private var belowPlayerMaxHeight
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isSplitPlayerSelectionSheet) private var isSplitPlayerSelectionSheet
    @Environment(\.isSplitPlayerTwoColumnGridEnabled) private var isSplitPlayerTwoColumnGridEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let sectionTitle: String
    var searchCategoryTitle: String? = nil
    let items: [VideoDetailCompactSelectionItem]
    var sections: [VideoDetailSelectionSection] = []
    let selectItem: (VideoDetailCompactSelectionItem) -> Void
    private var resolvedSearchCategory: String {
        searchCategoryTitle?.trimmedNil ?? sectionTitle
    }
    @State private var isReverseOrder = false
    @State private var selectedSectionID: String?
    @State private var searchQuery = ""
    @State private var locateTriggerToken = 0
    @State private var highlightedItemID: Int?
    @State private var sheetWidth: CGFloat = 0
    private var displayedItems: [VideoDetailCompactSelectionItem] {
        VideoDetailSelectionPresentationPolicy.filterAndOrder(
            items: items,
            sectionID: selectedSectionID,
            query: searchQuery,
            isReverseOrder: isReverseOrder)
    }
    private var usesTwoColumnGrid: Bool {
        isSplitPlayerSelectionSheet
            && isSplitPlayerTwoColumnGridEnabled
            && !dynamicTypeSize.isAccessibilitySize
            && displayedItems.count >= 2
    }
    private var showsTopBarSearch: Bool {
        VideoDetailSelectionPresentationPolicy.showsInlineSearch(itemCount: items.count)
    }
    private var hasLocateButton: Bool {
        items.contains(where: \.isSelected)
    }
    private var topBarSearchWidth: CGFloat {
        VideoDetailSelectionPresentationPolicy.topBarSearchFieldWidth(
            containerWidth: sheetWidth,
            hasLocateButton: hasLocateButton)
    }
    private func closeSheet() { if let splitSheetDismiss { splitSheetDismiss() } else { dismiss() } }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if sections.count >= 2 {
                    sectionStrip
                }
                selectionScrollView
            }
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
            .applyManagedStackedBelowVideoDetents()
            .appNativeSheetRootChrome(
                title: VideoDetailSelectionPresentationPolicy.topBarNavigationTitle(
                    sectionTitle: sectionTitle,
                    itemCount: items.count),
                closeAccessibilityIdentifier: "video.detail.pageSheet.close"
            ) {
                closeSheet()
            } trailing: {
                HStack(spacing: 4) {
                    if hasLocateButton {
                        locateCurrentToolbarButton
                    }
                    reverseOrderToolbarButton
                }
            }
            .toolbar {
                if showsTopBarSearch {
                    ToolbarItem(placement: .principal) {
                        VideoDetailSelectionSearchBar(
                            text: $searchQuery,
                            placeholder: VideoDetailSelectionPresentationPolicy.topBarSearchPlaceholder(
                                sectionTitle: resolvedSearchCategory,
                                itemCount: items.count)
                        )
                        .frame(idealWidth: topBarSearchWidth, maxWidth: topBarSearchWidth)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: { _, width in
                if abs(sheetWidth - width) > 0.5 {
                    sheetWidth = width
                }
            }
        }
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        .accessibilityIdentifier("video.detail.pageSheet")
    }
    private var sectionStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                sectionPill(id: nil, title: "全部", count: items.count)
                ForEach(sections) { section in
                    sectionPill(id: section.id, title: section.title, count: section.count)
                }
            }
            .padding(.horizontal, isSplitPlayerSelectionSheet ? 12 : 14)
            .padding(.vertical, 6)
        }
    }
    private func sectionPill(id: String?, title: String, count: Int) -> some View {
        let isSelected = selectedSectionID == id
        return Button {
            Haptics.light()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                selectedSectionID = id
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.footnote.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
                Text("\(count)")
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? softBadgeTextColor.opacity(0.85) : .secondary)
            }
            .foregroundStyle(isSelected ? softBadgeTextColor : .primary)
            .padding(.horizontal, 11)
            .frame(minHeight: 32)
            .background(
                isSelected ? appTintColor.opacity(0.13) : Color(uiColor: .tertiarySystemFill),
                in: Capsule()
            )
            .overlay {
                if isSelected {
                    Capsule().strokeBorder(appTintColor.opacity(0.30), lineWidth: 0.75)
                }
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("video.detail.pageSheet.section.\(id ?? "all")")
    }
    private var selectionScrollView: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                if displayedItems.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("未找到匹配\(resolvedSearchCategory)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        if selectedSectionID != nil || !searchQuery.isEmpty {
                            Button("清除筛选") {
                                Haptics.light()
                                selectedSectionID = nil
                                searchQuery = ""
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(.primary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else if usesTwoColumnGrid {
                    let columns = [
                        GridItem(.flexible(minimum: 180), spacing: 8, alignment: .top),
                        GridItem(.flexible(minimum: 180), spacing: 8, alignment: .top),
                    ]
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                        ForEach(displayedItems) { item in
                            splitSelectionGridCard(item)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 14)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(displayedItems.enumerated()), id: \.element.id) { index, item in
                            selectionRow(item)
                                .id(item.id)
                            if index < displayedItems.count - 1 { Divider() }
                        }
                    }
                    .padding(.horizontal, isSplitPlayerSelectionSheet ? 12 : 14)
                    .padding(.top, isSplitPlayerSelectionSheet ? 6 : 8)
                    .padding(.bottom, isSplitPlayerSelectionSheet ? 14 : 18)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                scrollToSelectedItemIfNeeded(using: scrollProxy, animated: false, onlyWhenBeyondInitialFold: true)
            }
            .onChange(of: isReverseOrder) { _, _ in
                scrollToSelectedItemIfNeeded(using: scrollProxy, animated: true, onlyWhenBeyondInitialFold: false)
            }
            .onChange(of: locateTriggerToken) { _, _ in
                scrollToSelectedItemIfNeeded(using: scrollProxy, animated: true, onlyWhenBeyondInitialFold: false)
            }
        }
    }
    private func scrollToSelectedItemIfNeeded(
        using scrollProxy: ScrollViewProxy,
        animated: Bool,
        onlyWhenBeyondInitialFold: Bool
    ) {
        guard let selectedIndex = displayedItems.firstIndex(where: \.isSelected) else { return }
        let initialFoldCount = usesTwoColumnGrid ? 4 : 2
        if onlyWhenBeyondInitialFold && selectedIndex < initialFoldCount {
            return
        }
        let targetID = displayedItems[selectedIndex].id
        DispatchQueue.main.async {
            if animated && !reduceMotion {
                withAnimation(.smooth(duration: 0.2)) {
                    scrollProxy.scrollTo(targetID, anchor: .center)
                }
            } else {
                scrollProxy.scrollTo(targetID, anchor: .center)
            }
        }
    }
    private func rowAccessibilityLabel(for item: VideoDetailCompactSelectionItem) -> String {
        if let numberLabel = item.numberLabel, numberLabel != item.displayTitle {
            return "\(numberLabel) \(item.displayTitle)"
        }
        return item.displayTitle
    }
    private func splitSelectionGridCard(_ item: VideoDetailCompactSelectionItem) -> some View {
        let rowLabel = rowAccessibilityLabel(for: item)
        let cardShape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let watchStatus = VideoDetailSelectionPresentationPolicy.watchStatus(for: item.watchedProgress)
        let watchLabel = VideoDetailSelectionPresentationPolicy.watchStatusLabel(for: watchStatus)
        let isHighlighted = highlightedItemID == item.id
        return Button {
            guard item.isSelectable else { return }
            closeSheet()
            if !item.isSelected { selectItem(item) }
        } label: {
            HStack(alignment: .center, spacing: 8) {
                rowCover(item.coverURLString, watchedProgress: item.watchedProgress)
                    .frame(width: 76, height: 43)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayTitle)
                        .appTypography(.videoDetailEntryValue, fallback: .footnote.weight(.medium))
                        .fontWeight(item.isSelected ? .semibold : .medium)
                        .foregroundStyle(item.isSelected ? softBadgeTextColor : Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 5) {
                        if item.isSelected {
                            HStack(spacing: 2.5) {
                                Image(systemName: "waveform")
                                    .font(.caption2.weight(.semibold))
                                    .accessibilityHidden(true)
                                Text("播放中")
                            }
                        } else if let watchLabel {
                            Text(watchLabel)
                                .foregroundStyle(watchStatus == .completed ? completedWatchColor : CommentPalette.secondaryMeta)
                        }
                        if let numberLabel = item.numberLabel, numberLabel != item.displayTitle {
                            Text(numberLabel)
                        }
                        if let durationText = item.durationText {
                            Text(durationText)
                        }
                        if let badgeText = item.badgeText, !badgeText.isEmpty {
                            SearchSoftPill(badgeText)
                        }
                    }
                    .appTypography(.commentMeta, fallback: .caption2)
                    .monospacedDigit()
                    .foregroundStyle(item.isSelected ? softBadgeTextColor.opacity(0.9) : CommentPalette.secondaryMeta)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(
                item.isSelected
                    ? appTintColor.opacity(0.13)
                    : Color(uiColor: .secondarySystemFill).opacity(0.55),
                in: cardShape
            )
            .overlay {
                cardShape.strokeBorder(
                    isHighlighted
                        ? appTintColor
                        : (item.isSelected ? appTintColor.opacity(0.36) : Color.primary.opacity(0.06)),
                    lineWidth: isHighlighted ? 1.5 : (item.isSelected ? 1 : 0.5)
                )
            }
            .contentShape(cardShape)
        }
        .buttonStyle(.plain)
        .opacity(item.isSelectable ? 1 : 0.55)
        .accessibilityLabel(rowLabel)
        .accessibilityValue(
            VideoDetailSelectionPresentationPolicy.rowAccessibilityValue(
                isSelected: item.isSelected,
                isSelectable: item.isSelectable)
        )
        .accessibilityAddTraits(item.isSelected ? .isSelected : [])
        .accessibilityIdentifier("video.detail.pageSheet.item.\(item.id)")
    }
    private func selectionRow(_ item: VideoDetailCompactSelectionItem) -> some View {
        let rowLabel = rowAccessibilityLabel(for: item)
        let isAX = dynamicTypeSize.isAccessibilitySize
        let coverSize = VideoDetailSelectionPresentationPolicy.singleColumnCoverSize(isAccessibilitySize: isAX)
        let metaLimit = VideoDetailSelectionPresentationPolicy.metadataLineLimit(isAccessibilitySize: isAX)
        let watchStatus = VideoDetailSelectionPresentationPolicy.watchStatus(for: item.watchedProgress)
        let watchLabel = VideoDetailSelectionPresentationPolicy.watchStatusLabel(for: watchStatus)
        let isHighlighted = highlightedItemID == item.id
        return Button {
            guard item.isSelectable else { return }
            closeSheet()
            if !item.isSelected { selectItem(item) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                rowCover(item.coverURLString, watchedProgress: item.watchedProgress)
                    .frame(width: coverSize.width, height: coverSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.displayTitle).appTypography(
                        .videoDetailEntryValue, fallback: .subheadline.weight(.medium)
                    ).fontWeight(item.isSelected ? .semibold : .medium).foregroundStyle(
                        item.isSelected ? softBadgeTextColor : Color.primary
                    ).lineLimit(isAX ? 3 : 2).frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        if isAX {
                            VStack(alignment: .leading, spacing: 3) {
                                if item.isSelected {
                                    HStack(spacing: 3) {
                                        Image(systemName: "waveform").font(.caption2.weight(.semibold))
                                            .accessibilityHidden(true)
                                        Text("正在播放")
                                    }
                                } else if let watchLabel {
                                    Text(watchLabel)
                                        .foregroundStyle(watchStatus == .completed ? completedWatchColor : CommentPalette.secondaryMeta)
                                }
                                HStack(spacing: 6) {
                                    if let numberLabel = item.numberLabel, numberLabel != item.displayTitle {
                                        Text(numberLabel)
                                    }
                                    if let durationText = item.durationText { Text(durationText) }
                                    if let badgeText = item.badgeText, !badgeText.isEmpty { SearchSoftPill(badgeText) }
                                }
                            }
                        } else {
                            HStack(spacing: 6) {
                                if item.isSelected {
                                    HStack(spacing: 3) {
                                        Image(systemName: "waveform").font(.caption2.weight(.semibold))
                                            .accessibilityHidden(true)
                                        Text("正在播放")
                                    }
                                } else if let watchLabel {
                                    Text(watchLabel)
                                        .foregroundStyle(watchStatus == .completed ? completedWatchColor : CommentPalette.secondaryMeta)
                                }
                                if let numberLabel = item.numberLabel, numberLabel != item.displayTitle {
                                    Text(numberLabel)
                                }
                                if let durationText = item.durationText { Text(durationText) }
                                if let badgeText = item.badgeText, !badgeText.isEmpty { SearchSoftPill(badgeText) }
                            }
                        }
                    }
                    .appTypography(.commentMeta, fallback: .caption)
                    .monospacedDigit()
                    .foregroundStyle(item.isSelected ? softBadgeTextColor.opacity(0.9) : CommentPalette.secondaryMeta)
                    .lineLimit(metaLimit)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 10).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading).background(
                item.isSelected ? appTintColor.opacity(0.10) : Color.clear,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                if isHighlighted {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(appTintColor, lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(item.isSelectable ? 1 : 0.55)
        .accessibilityLabel(rowLabel)
        .accessibilityValue(
            VideoDetailSelectionPresentationPolicy.rowAccessibilityValue(
                isSelected: item.isSelected,
                isSelectable: item.isSelectable)
        )
        .accessibilityAddTraits(item.isSelected ? .isSelected : [])
        .accessibilityIdentifier("video.detail.pageSheet.item.\(item.id)")
    }
    private var completedWatchColor: Color {
        Color(uiColor: UIColor { traits in
            let isHigh = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return AppThemeTintColor.staticUIColor(hex: isHigh ? "#5CE076" : "#34C759")
            }
            return AppThemeTintColor.staticUIColor(hex: isHigh ? "#14622B" : "#1B7A37")
        })
    }
    @ViewBuilder private func rowCover(_ urlString: String?, watchedProgress: Double?) -> some View {
        let status = VideoDetailSelectionPresentationPolicy.watchStatus(for: watchedProgress)
        Group {
            if let normalized = urlString?.normalizedBiliURL(), let fallbackURL = URL(string: normalized) {
                let thumbnailURL = URL(string: normalized.biliCoverThumbnailURL(width: 320, height: 180)) ?? fallbackURL
                CachedRemoteImage(
                    url: thumbnailURL, fallbackURL: thumbnailURL == fallbackURL ? nil : fallbackURL, targetPixelSize: 320,
                    animatesAppearance: false
                ) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    BiliMediaPlaceholder(style: .video, iconSize: 16)
                }
            } else {
                BiliMediaPlaceholder(style: .video, iconSize: 16)
            }
        }
        .overlay(alignment: .bottomLeading) {
            switch status {
            case .unwatched:
                EmptyView()
            case .inProgress(let ratio):
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.black.opacity(0.35))
                        Rectangle()
                            .fill(appTintColor)
                            .frame(width: max(4, geo.size.width * CGFloat(ratio)))
                    }
                }
                .frame(height: 3)
            case .completed:
                Rectangle()
                    .fill(completedWatchColor)
                    .frame(height: 3)
            }
        }
    }
    private var locateCurrentToolbarButton: some View {
        Button {
            Haptics.light()
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            selectedSectionID = nil
            searchQuery = ""
            locateTriggerToken &+= 1
            if let currentID = items.first(where: \.isSelected)?.id {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    highlightedItemID = currentID
                }
                Task {
                    try? await Task.sleep(for: .milliseconds(700))
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        if highlightedItemID == currentID { highlightedItemID = nil }
                    }
                }
            }
        } label: {
            Label("定位当前", systemImage: "scope")
                .font(.body.weight(.semibold))
        }
        .tint(.primary)
        .foregroundStyle(.primary)
        .accessibilityLabel("定位到当前播放")
        .accessibilityIdentifier("video.detail.pageSheet.locate")
    }
    private var reverseOrderToolbarButton: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            if reduceMotion {
                isReverseOrder.toggle()
            } else {
                withAnimation(.smooth(duration: 0.2)) { isReverseOrder.toggle() }
            }
        } label: {
            Label(isReverseOrder ? "正序" : "倒序", systemImage: isReverseOrder ? "arrow.down" : "arrow.up")
                .font(.body.weight(.semibold))
        }.tint(.primary).foregroundStyle(.primary).accessibilityLabel(isReverseOrder ? "切换为正序" : "切换为倒序").accessibilityIdentifier(
            "video.detail.pageSheet.order")
    }
}

private struct VideoDetailSelectionSearchBar: View {
    @Binding var text: String
    var placeholder: String = "搜索分集"
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .focused($isFocused)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("video.detail.pageSheet.search")
            if !text.isEmpty {
                Button {
                    Haptics.light()
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 44)
        .biliRegularGlassEffect(interactive: true, in: Capsule())
    }
}

private struct VideoDetailCompactEntryWithSheet: View {
    @Environment(\.videoDetailSplitColumnOverlay) private var splitOverlay
    @Environment(\.appVideoSheetContext) private var videoSheetContext
    let sectionTitle, sheetTitle, countUnit: String
    let items: [VideoDetailCompactSelectionItem]
    var sheetItemsProvider: (() -> [VideoDetailCompactSelectionItem])? = nil
    var collectionTitle: String? = nil
    var sections: [VideoDetailSelectionSection] = []
    let accessibilityIdentifier: String
    let selectItem: (VideoDetailCompactSelectionItem) -> Void
    @State private var isSheetPresented = false
    var body: some View {
        let context = splitOverlay?.videoSheetContext ?? videoSheetContext
        VideoDetailCompactEntryButton(
            sectionTitle: sectionTitle, countUnit: countUnit, items: items,
            accessibilityIdentifier: accessibilityIdentifier,
            showsSheet: $isSheetPresented,
            collectionTitle: collectionTitle,
            onStepItem: selectItem
        ).appFullWidthVideoSheet(
            isPresented: $isSheetPresented,
            context: context,
            kind: .mediumOrLarge,
            anchorsToSplitPlayerColumn: true,
            splitSelectionItemCount: items.count
        ) {
            VideoDetailCompactSelectionSheet(
                sectionTitle: sheetTitle, searchCategoryTitle: sectionTitle,
                items: sheetItemsProvider?() ?? items, sections: sections, selectItem: selectItem)
        }
    }
}

@MainActor enum VideoDetailSelectionDataCache {
    struct PageKey: Hashable {
        let selectedCID: Int?
        let pageCount: Int
        let firstCID: Int?
        let lastCID: Int?
        let coverURL: String?
    }

    struct UgcSeasonKey: Hashable {
        let seasonID: Int?
        let title: String?
        let sectionCount: Int
        let episodeCount: Int
        let firstEpisodeBVID: String?
        let lastEpisodeBVID: String?
        let currentBVID: String
    }

    private static let maxEntries = 16
    private static var pageCache: [PageKey: [VideoDetailCompactSelectionItem]] = [:]
    private static var seasonCache: [UgcSeasonKey: (items: [VideoDetailCompactSelectionItem], sections: [VideoDetailSelectionSection])] = [:]
    private(set) static var pageBuildCountForTesting = 0
    private(set) static var seasonBuildCountForTesting = 0

    static func clearMemoryCache() {
        pageCache.removeAll(keepingCapacity: false)
        seasonCache.removeAll(keepingCapacity: false)
    }

    static func resetForTesting() {
        pageCache.removeAll()
        seasonCache.removeAll()
        pageBuildCountForTesting = 0
        seasonBuildCountForTesting = 0
    }

    static func pageItems(
        pages: [VideoPage], selectedCID: Int?, fallbackCoverURL: String?
    ) -> [VideoDetailCompactSelectionItem] {
        let key = PageKey(
            selectedCID: selectedCID, pageCount: pages.count, firstCID: pages.first?.cid,
            lastCID: pages.last?.cid, coverURL: fallbackCoverURL)
        if let cached = pageCache[key] { return cached }
        pageBuildCountForTesting += 1
        let built = pages.map { page in
            VideoDetailCompactSelectionItem(
                page: page, isSelected: page.cid == selectedCID, fallbackCoverURL: fallbackCoverURL)
        }
        if pageCache.count >= maxEntries { pageCache.removeAll(keepingCapacity: true) }
        pageCache[key] = built
        return built
    }

    static func ugcSeasonEntryData(
        season: UgcSeason, detail: VideoItem
    ) -> (items: [VideoDetailCompactSelectionItem], sections: [VideoDetailSelectionSection]) {
        let episodes = season.episodes
        let key = UgcSeasonKey(
            seasonID: season.id, title: season.title, sectionCount: season.sections?.count ?? 0,
            episodeCount: episodes.count, firstEpisodeBVID: episodes.first?.bvid,
            lastEpisodeBVID: episodes.last?.bvid, currentBVID: detail.bvid)
        if let cached = seasonCache[key] { return cached }
        seasonBuildCountForTesting += 1
        let built = VideoDetailUgcSeasonSection.buildSelectionData(
            season: season, detail: detail, watchedProgressLookup: nil)
        if seasonCache.count >= maxEntries { seasonCache.removeAll(keepingCapacity: true) }
        seasonCache[key] = built
        return built
    }
}

struct VideoDetailPageMenu: View {
    @ObservedObject var store: VideoDetailPageSelectorRenderStore
    let selectPage: (VideoPage) -> Void
    var body: some View {
        if store.shouldShowPageSelector {
            let items = VideoDetailSelectionDataCache.pageItems(
                pages: store.pages, selectedCID: store.selectedCID,
                fallbackCoverURL: store.coverDisplay?.sourceCoverURL?.absoluteString)
            VideoDetailCompactEntryWithSheet(
                sectionTitle: "分P", sheetTitle: "全部分P", countUnit: "P", items: items,
                accessibilityIdentifier: "video.detail.pageMenu.compact"
            ) { item in if let page = store.pages.first(where: { $0.cid == item.id }) { selectPage(page) } }
        }
    }
}

struct VideoDetailUgcSeasonSection: View {
    let season: UgcSeason?
    let detail: VideoItem
    var watchedProgressLookup: ((String, Int?) -> Double?)? = nil
    let selectEpisode: (VideoItem) -> Void
    var body: some View {
        if let season, season.episodes.count > 1 {
            let built = VideoDetailSelectionDataCache.ugcSeasonEntryData(season: season, detail: detail)
            let resolvedTitle = season.displayTitle ?? "全部合集"
            VideoDetailCompactEntryWithSheet(
                sectionTitle: "合集", sheetTitle: resolvedTitle, countUnit: "集", items: built.items,
                sheetItemsProvider: watchedProgressLookup.map { lookup in
                    {
                        Self.buildSelectionData(
                            season: season, detail: detail, watchedProgressLookup: lookup
                        ).items
                    }
                },
                collectionTitle: season.displayTitle, sections: built.sections,
                accessibilityIdentifier: "video.detail.seasonMenu.compact"
            ) { item in if let video = item.selectVideo { selectEpisode(video) } }
        }
    }

    static func buildSelectionData(
        season: UgcSeason,
        detail: VideoItem,
        watchedProgressLookup: ((String, Int?) -> Double?)? = nil
    ) -> (items: [VideoDetailCompactSelectionItem], sections: [VideoDetailSelectionSection]) {
        let rawSections = season.sections ?? []
        var sections: [VideoDetailSelectionSection] = []
        var items: [VideoDetailCompactSelectionItem] = []
        var globalIndex = 0
        for (secIdx, section) in rawSections.enumerated() {
            let episodes = section.episodes ?? []
            guard !episodes.isEmpty else { continue }
            let secID = String(section.id ?? (secIdx + 1))
            let secTitle = section.title?.trimmedNil ?? "第\(secIdx + 1)章"
            sections.append(VideoDetailSelectionSection(id: secID, title: secTitle, count: episodes.count))
            for episode in episodes {
                let progress = episode.bvid.flatMap { watchedProgressLookup?($0, episode.durationSeconds) }
                items.append(
                    VideoDetailCompactSelectionItem(
                        ugcSeasonEpisode: episode,
                        season: season,
                        isSelected: episode.matches(detail: detail),
                        episodeIndex: globalIndex,
                        sectionID: secID,
                        watchedProgress: progress))
                globalIndex += 1
            }
        }
        return (items, sections)
    }
}

extension UgcSeasonEpisode { func matches(detail: VideoItem) -> Bool { bvid == detail.bvid } }

struct VideoDetailCompactEpisodePlaceholderCard: View {
    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("分集")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                SkeletonBlock(width: 96, height: 12, shape: .capsule)
                Spacer(minLength: 8)
                SkeletonBlock(width: 58, height: 18, shape: .capsule)
            }
            HStack(spacing: 8) {
                SkeletonBlock(width: 170, height: 15, shape: .capsule)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Circle().fill(Color(uiColor: .tertiarySystemFill)).frame(width: 30, height: 30)
                    Circle().fill(Color(uiColor: .tertiarySystemFill)).frame(width: 30, height: 30)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(VideoDetailTheme.surface, in: shape)
        .overlay {
            shape.strokeBorder(Color(uiColor: .separator).opacity(0.15), lineWidth: 0.6)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct VideoDetailPgcEpisodeSection<ActionContent: View>: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let detail: VideoItem
    let api: BiliAPIClient
    var defaultExpandDescription: Bool = LibraryStore.defaultVideoDetailDefaultExpandDescriptionEnabled
    var tagsStore: VideoDetailDescriptionRenderStore? = nil
    var showsTags: Bool = LibraryStore.defaultShowsVideoDetailTags
    var watchedProgressLookup: ((String, Int?) -> Double?)? = nil
    var onResolvedSeason: ((PgcSeasonInfo) -> Void)? = nil
    let selectEpisode: (VideoItem) -> Void
    @ViewBuilder let actionContent: () -> ActionContent
    @State private var season: PgcSeasonInfo?
    @State private var state: LoadingState = .idle
    private var resolvedEpisodeID: Int? { detail.pgcEpisodeID ?? detail.bvid.pgcRouteEpisodeID }
    var body: some View {
        Group {
            if let season {
                VStack(alignment: .leading, spacing: 0) {
                    VideoDetailPgcSeasonInfoBlock(
                        season: season, detail: detail, defaultExpanded: defaultExpandDescription,
                        showsDescription: !defaultExpandDescription,
                        tagsStore: defaultExpandDescription ? nil : tagsStore,
                        showsTags: defaultExpandDescription ? false : showsTags)
                    actionContent()
                        .padding(.top, VideoDetailSummarySpacingPolicy.infoToActions)
                    if defaultExpandDescription {
                        let trimmedDesc = season.evaluate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if let tagsStore, showsTags {
                            VideoDetailPgcExpandedDescriptionObserverView(
                                descriptionText: trimmedDesc, tagsStore: tagsStore)
                        } else if !trimmedDesc.isEmpty {
                            Text(trimmedDesc)
                                .appTypography(.videoDetailBody, fallback: .subheadline)
                                .lineSpacing(3.5)
                                .foregroundStyle(CommentPalette.authorName)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .commentCopyContextMenu(text: trimmedDesc, title: "复制简介")
                                .padding(.top, VideoDetailSummarySpacingPolicy.actionsToDescription)
                        }
                    }
                    if season.selectableEpisodes.count > 1 {
                        let items = season.selectableEpisodes.map { episode in
                            let progress = episode.bvid.flatMap { watchedProgressLookup?($0, episode.durationSeconds) }
                            return VideoDetailCompactSelectionItem(
                                episode: episode, season: season, isSelected: episode.matches(detail: detail),
                                watchedProgress: progress)
                        }
                        VideoDetailCompactEntryWithSheet(
                            sectionTitle: "分集", sheetTitle: season.displayTitle, countUnit: "集", items: items,
                            collectionTitle: season.displayTitle,
                            accessibilityIdentifier: "video.detail.episodeMenu.compact"
                        ) { item in if let video = item.selectVideo { selectEpisode(video) } }
                        .padding(.top, VideoDetailSummarySpacingPolicy.overviewToCard)
                    }
                }
            } else if state == .idle || state.isLoading {
                VStack(alignment: .leading, spacing: 0) {
                    VideoDetailInfoLoadingPlaceholder(titleText: detail.title)
                    actionContent()
                        .padding(.top, VideoDetailSummarySpacingPolicy.infoToActions)
                    VideoDetailCompactEpisodePlaceholderCard()
                        .padding(.top, VideoDetailSummarySpacingPolicy.overviewToCard)
                }.allowsHitTesting(false).accessibilityLabel("正在加载分集")
            } else if case .failed(let message) = state {
                VStack(alignment: .leading, spacing: 0) {
                    VideoDetailInfoLoadingPlaceholder(titleText: detail.title)
                    actionContent()
                        .padding(.top, VideoDetailSummarySpacingPolicy.infoToActions)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("分集加载失败", systemImage: "exclamationmark.circle").font(.subheadline.weight(.semibold))
                            Spacer()
                            Button {
                                Task { await load(force: true) }
                            } label: {
                                Label("重试", systemImage: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 36)
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(appTintColor)
                            .frame(minHeight: 44)
                        }
                        Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .padding(13)
                    .background(VideoDetailTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.top, VideoDetailSummarySpacingPolicy.overviewToCard)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).task(
            id: "\(detail.pgcSeasonID ?? 0)-\(resolvedEpisodeID ?? 0)-\(detail.cid ?? 0)"
        ) { await load(force: false) }
    }
    private func load(force: Bool) async {
        guard force || season == nil, detail.cid != nil else { return }
        let epID = resolvedEpisodeID
        guard detail.pgcSeasonID != nil || epID != nil else {
            state = .failed("暂无分集信息")
            return
        }
        state = .loading
        do {
            let fetchedSeason = try await api.fetchPgcSeasonInfo(seasonID: detail.pgcSeasonID, epID: epID)
            season = fetchedSeason
            state = .loaded
            onResolvedSeason?(fetchedSeason)
        } catch is CancellationError { return } catch { state = .failed(error.localizedDescription) }
    }
}

extension PgcEpisode {
    fileprivate func matches(detail: VideoItem) -> Bool {
        if let episodeID = detail.pgcEpisodeID ?? detail.bvid.pgcRouteEpisodeID,
            epID == episodeID || idValue == episodeID
        {
            return true
        }
        if let cid = detail.cid, self.cid == cid { return true }
        if let bvid = bvid?.trimmedNonEmpty, bvid == detail.bvid { return true }
        return false
    }
}

extension String {
    fileprivate var pgcRouteEpisodeID: Int? {
        guard hasPrefix("ep") else { return nil }
        return Int(dropFirst(2))
    }
    fileprivate var trimmedNonEmpty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

struct VideoDetailPgcSeasonInfoBlock: View {
    let season: PgcSeasonInfo
    let detail: VideoItem
    let defaultExpanded: Bool
    var showsDescription = true
    var tagsStore: VideoDetailDescriptionRenderStore? = nil
    var showsTags: Bool = LibraryStore.defaultShowsVideoDetailTags
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDescriptionExpanded: Bool
    init(
        season: PgcSeasonInfo, detail: VideoItem,
        defaultExpanded: Bool = LibraryStore.defaultVideoDetailDefaultExpandDescriptionEnabled,
        showsDescription: Bool = true,
        tagsStore: VideoDetailDescriptionRenderStore? = nil,
        showsTags: Bool = LibraryStore.defaultShowsVideoDetailTags
    ) {
        self.season = season
        self.detail = detail
        self.defaultExpanded = defaultExpanded
        self.showsDescription = showsDescription
        self.tagsStore = tagsStore
        self.showsTags = showsTags
        _isDescriptionExpanded = State(initialValue: defaultExpanded)
    }
    private var episodeCount: Int { season.selectableEpisodes.count }
    private var descriptionText: String? { normalizedText(season.evaluate) }
    private var subtitleText: String? { normalizedText(season.subtitle) }
    private var effectiveIsDescriptionExpanded: Bool { defaultExpanded || isDescriptionExpanded }
    private var needsDescriptionExpansion: Bool {
        guard let descriptionText else { return false }
        return descriptionText.count > 88 || descriptionText.contains("\n")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                seasonCoverView
                VStack(alignment: .leading, spacing: 7) {
                    Text(season.displayTitle).appTypography(.videoDetailTitle, fallback: .headline).foregroundStyle(
                        .primary
                    ).lineLimit(2)
                    HStack(spacing: 8) {
                        if let score = season.rating?.displayScore {
                            Label("评分 \(score)", systemImage: "star.fill").foregroundStyle(.orange)
                        }
                        if episodeCount > 0 { Text("共 \(episodeCount) 集") }
                    }.appTypography(.commentMeta, fallback: .caption).monospacedDigit().foregroundStyle(
                        CommentPalette.secondaryMeta)
                    if let subtitleText { Text(subtitleText).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if showsDescription {
                if let tagsStore, showsTags {
                    VideoDetailPgcCollapsedDescriptionObserverView(
                        descriptionText: descriptionText,
                        tagsStore: tagsStore,
                        effectiveIsDescriptionExpanded: effectiveIsDescriptionExpanded,
                        baseNeedsExpansionToggle: needsDescriptionExpansion,
                        defaultExpanded: defaultExpanded,
                        isExpanded: $isDescriptionExpanded,
                        appTintColor: appTintColor,
                        reduceMotion: reduceMotion)
                } else if let descriptionText {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(descriptionText).appTypography(.videoDetailBody, fallback: .subheadline).lineSpacing(3.5)
                            .foregroundStyle(CommentPalette.authorName).lineLimit(effectiveIsDescriptionExpanded ? nil : 3)
                            .textSelection(.enabled).padding(.horizontal, 14).padding(.vertical, 12).frame(
                                maxWidth: .infinity, alignment: .leading
                            ).background(
                                VideoDetailTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        if needsDescriptionExpansion && !defaultExpanded {
                            descriptionToggleButton
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).onChange(of: season.seasonID) { oldValue, newValue in
            guard oldValue != newValue else { return }
            isDescriptionExpanded = defaultExpanded
        }.onChange(of: defaultExpanded) { _, newValue in isDescriptionExpanded = newValue }
    }
    private var descriptionToggleButton: some View {
        Button {
            Haptics.light()
            if reduceMotion {
                isDescriptionExpanded.toggle()
            } else {
                withAnimation(.snappy(duration: 0.22)) { isDescriptionExpanded.toggle() }
            }
        } label: {
            Label(
                isDescriptionExpanded ? "收起简介" : "展开简介",
                systemImage: isDescriptionExpanded ? "chevron.up" : "chevron.down"
            )
            .font(.footnote.weight(.semibold))
            .foregroundStyle(appTintColor)
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private var seasonCoverView: some View {
        let normalized = season.normalizedCover?.normalizedBiliURL()
        let fallbackURL = normalized.flatMap(URL.init(string:))
        let thumbnailURL =
            normalized.map { $0.biliImageThumbnailURL(maxSide: 360) }.flatMap(URL.init(string:)) ?? fallbackURL
        return CachedRemoteImage(
            url: thumbnailURL, fallbackURL: thumbnailURL == fallbackURL ? nil : fallbackURL, targetPixelSize: 360,
            animatesAppearance: true
        ) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            BiliMediaPlaceholder(style: .video, iconSize: 24)
        }.frame(width: 88, height: 118).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
    private func normalizedText(_ text: String?) -> String? {
        let value = (text ?? "").removingHTMLTags().trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

private struct VideoDetailPgcCollapsedDescriptionObserverView: View {
    let descriptionText: String?
    @ObservedObject var tagsStore: VideoDetailDescriptionRenderStore
    let effectiveIsDescriptionExpanded: Bool
    let baseNeedsExpansionToggle: Bool
    let defaultExpanded: Bool
    @Binding var isExpanded: Bool
    let appTintColor: Color
    let reduceMotion: Bool

    var body: some View {
        let tags = tagsStore.tags
        let hasTags = !tags.isEmpty
        let needsExpansionToggle = (baseNeedsExpansionToggle || hasTags) && !defaultExpanded
        if descriptionText != nil || hasTags {
            VStack(alignment: .leading, spacing: 6) {
                if let descriptionText {
                    Text(descriptionText).appTypography(.videoDetailBody, fallback: .subheadline).lineSpacing(3.5)
                        .foregroundStyle(CommentPalette.authorName).lineLimit(effectiveIsDescriptionExpanded ? nil : 3)
                        .textSelection(.enabled).padding(.horizontal, 14).padding(.vertical, 12).frame(
                            maxWidth: .infinity, alignment: .leading
                        ).background(
                            VideoDetailTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                if effectiveIsDescriptionExpanded && hasTags {
                    VideoDetailTagsFlowView(tags: tags)
                        .padding(.top, descriptionText != nil ? 2 : 0)
                }
                if needsExpansionToggle {
                    Button {
                        Haptics.light()
                        if reduceMotion {
                            isExpanded.toggle()
                        } else {
                            withAnimation(.snappy(duration: 0.22)) { isExpanded.toggle() }
                        }
                    } label: {
                        Label(
                            isExpanded ? "收起简介" : "展开简介",
                            systemImage: isExpanded ? "chevron.up" : "chevron.down"
                        )
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(appTintColor)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct VideoDetailPgcExpandedDescriptionObserverView: View {
    let descriptionText: String
    @ObservedObject var tagsStore: VideoDetailDescriptionRenderStore

    var body: some View {
        let tags = tagsStore.tags
        let hasDesc = !descriptionText.isEmpty
        if hasDesc || !tags.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if hasDesc {
                    Text(descriptionText)
                        .appTypography(.videoDetailBody, fallback: .subheadline)
                        .lineSpacing(3.5)
                        .foregroundStyle(CommentPalette.authorName)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .commentCopyContextMenu(text: descriptionText, title: "复制简介")
                }
                if !tags.isEmpty {
                    VideoDetailTagsFlowView(tags: tags)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, VideoDetailSummarySpacingPolicy.actionsToDescription)
        }
    }
}

struct VideoDetailPgcResolutionPlaceholder: View {
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @ObservedObject var store: VideoDetailPlayerPlaceholderRenderStore
    let episodeID: Int
    let retry: () async -> Void
    @State private var retryRevision = 0
    @State private var isRetrying = false
    var body: some View {
        let isBusy = isRetrying || store.isDetailLoading
        ZStack {
            Color.black
            if let message = store.failedMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.85))
                        .accessibilityHidden(true)
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                    HStack(spacing: 10) {
                        Button {
                            isRetrying = true
                            retryRevision &+= 1
                        } label: {
                            HStack(spacing: 6) {
                                if isBusy { ProgressView().controlSize(.small).tint(.white) }
                                Text(isBusy ? "重试中…" : "重试")
                            }
                            .padding(.horizontal, 6)
                            .frame(minHeight: 32)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.roundedRectangle(radius: 10))
                        .tint(appTintFillColor)
                        .disabled(isBusy)
                        .accessibilityIdentifier("pgc.detail.retry")
                        if let url = URL(string: "https://www.bilibili.com/bangumi/play/ep\(episodeID)") {
                            AppLinkButton(url: url) {
                                Text("网页查看").font(.subheadline.weight(.medium)).foregroundStyle(.white)
                                    .padding(.horizontal, 14).frame(minHeight: 44).background(
                                        Color.white.opacity(0.18),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    ).overlay {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8)
                                    }.contentShape(Rectangle())
                            }.accessibilityIdentifier("pgc.detail.openWeb")
                        }
                    }
                }.padding()
            }
        }.environment(\.colorScheme, .dark)
            .onChange(of: store.failedMessage) { _, message in
                if let message, !message.isEmpty {
                    AccessibilityNotification.Announcement(message).post()
                }
            }
            .task(id: retryRevision) {
                guard retryRevision > 0 else { return }
                defer { isRetrying = false }
                await retry()
            }
    }
}

extension VideoDetailViewModel {
    func resumeDurationHint(for cid: Int?) -> TimeInterval? {
        if let cid, let pageDuration = detail.pages?.first(where: { $0.cid == cid })?.duration, pageDuration > 0 {
            return TimeInterval(pageDuration)
        }
        return detail.duration.map(TimeInterval.init)
    }
    func startPagePlayURLLoadTask(matchesCurrent: @escaping (VideoDetailViewModel, UUID) -> Bool) {
        pageLoadingTask?.cancel()
        let token = UUID()
        pageLoadingToken = token
        pageLoadingTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            defer { self.clearPageLoadingTaskIfCurrent(token) }
            guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation, matchesCurrent(self, token) else {
                return
            }
            await self.loadPlayURL()
        }
    }
    func selectPage(_ page: VideoPage, cancelsCompletionTask: Bool = true) {
        guard !isPlaybackTerminatedForNavigation else { return }
        if cancelsCompletionTask {
            playbackCompletionTask?.cancel()
            playbackCompletionTask = nil
            playbackCompletionTaskToken = nil
        }
        captureVideoListenPlaybackIntentForContentSwitch()
        isPlaybackInvalidatedForNavigation = false
        cancelBackgroundTasks()
        manuallySelectedPageCID = page.cid
        pendingPlaybackHistoryResumeTime = nil
        pendingPlaybackHistoryResumeCID = nil
        didResolveCloudHistoryResume = true
        selectedCID = page.cid
        resetPlaybackStateForSelectedPage()
        if tagsLoadIdentity == nil {
            scheduleTagsLoadIfNeeded()
        }
        startPagePlayURLLoadTask { vm, token in vm.pageLoadingToken == token && vm.selectedCID == page.cid }
    }
    func resetPlaybackStateForSelectedPage() {
        resetDanmakuLoad(clearItems: true, clearMask: true)
        currentPlayURLData = nil
        clearVideoListenAudioVariants()
        playVariants = []
        selectedPlayVariant = nil
        playURLElapsedMilliseconds = nil
        lastPlayURLSource = nil
        clearManualPlayVariantSelection()
        failedPlayVariantIDs.removeAll()
        playbackRecoveryAttemptCount = 0
        playbackRecoveryCoordinator.reset()
        lastBufferingCDNRefreshCount = 0
        cancelPlaybackRecoveryReloadTask()
        cancelBufferingCDNRefreshTask()
        finishPlaybackStartupWaiters(with: nil)
        stopAndClearStablePlayer()
        playbackFallbackMessage = nil
        cancelPlayVariantSwitchTask()
        cancelCommentsLoadingTask()
        clearCommentThreadLoads()
        cancelStartupPlayURLTask()
        cancelHLSRenditionPrebuildTask()
        cancelSponsorBlockTask()
        sponsorBlockSegments = []
        sponsorBlockRemoteSegments = []
        sponsorBlockViewPoints = []
        sponsorBlockLocalSubtitleCues = []
        sponsorBlockSubtitleCueCID = nil
        sponsorBlockIdentity = nil
        playURLState = .idle
    }
    func clearManualPlayVariantSelection() {
        didSelectPlayVariantManually = false
        manuallySelectedPlayVariantQuality = nil
    }
    func selectPgcEpisode(_ video: VideoItem, startsFromBeginning: Bool = false) {
        guard !isPlaybackTerminatedForNavigation, video.isPGCEpisode,
            video.bvid != detail.bvid || video.cid != selectedCID
        else { return }
        switchEpisodeContent(to: video, startsFromBeginning: startsFromBeginning, reloadsInlineContent: false)
    }
    func selectUgcSeasonEpisode(_ video: VideoItem, startsFromBeginning: Bool = false) {
        guard !isPlaybackTerminatedForNavigation, video.bvid != detail.bvid else { return }
        switchEpisodeContent(
            to: video, startsFromBeginning: startsFromBeginning, reloadsInlineContent: startsFromBeginning)
        // `resetInlineStateForContentSwitch()` always clears related videos. Manual episode selection skips the
        // inline content reload above, so schedule the related list explicitly instead of leaving it idle forever.
        scheduleRelatedLoadIfNeeded()
        scheduleTagsLoadIfNeeded()
        let switchedBVID = video.bvid
        Task(priority: .userInitiated) { [weak self] in
            guard let self, self.detail.bvid == switchedBVID else { return }
            await self.refreshDetailMetadata()
        }
    }
    func applySwitchedVideoContent(
        _ video: VideoItem, targetCID: Int?, didResolveResume: Bool, reloadsInlineContent: Bool,
        setsLoadedState: Bool = false, beforeReset: () -> Void = {}
    ) {
        saveCurrentPlaybackProgressBeforeContentSwitch()
        isPlaybackInvalidatedForNavigation = false
        cancelBackgroundTasks()
        let previousTagsIdentity = currentTagsLoadIdentity
        detail = video
        selectedCID = targetCID
        let tagsIdentityChanged = previousTagsIdentity != currentTagsLoadIdentity
        if tagsIdentityChanged {
            cancelTagsLoadTask()
            tagsLoadIdentity = nil
            videoTags = []
        }
        detailLoadStartTime = nil
        detailLoadElapsedMilliseconds = nil
        didRecordDetailLoadedEvent = false
        didInferSelectedCIDFromWebPage = false
        hasResolvedDetailMetadata = true
        manuallySelectedPageCID = nil
        didResolveCloudHistoryResume = didResolveResume
        pendingPlaybackHistoryResumeTime = nil
        pendingPlaybackHistoryResumeCID = nil
        resumeDiagnostics = .none
        beforeReset()
        resetPlaybackStateForSelectedPage()
        resetInlineStateForContentSwitch()
        if setsLoadedState { state = .loaded }
        if reloadsInlineContent || !isPortraitFeedPresentationActive {
            syncCommentsRenderStore()
            syncRelatedRenderStore()
        }
        if reloadsInlineContent {
            scheduleRelatedLoadIfNeeded()
            scheduleUploaderAndInteractionLoadIfNeeded()
            scheduleTagsLoadIfNeeded()
            beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: false)
        } else if tagsIdentityChanged || tagsLoadIdentity == nil {
            scheduleTagsLoadIfNeeded()
        }
    }
    private func switchEpisodeContent(to video: VideoItem, startsFromBeginning: Bool, reloadsInlineContent: Bool) {
        if !startsFromBeginning {
            playbackCompletionTask?.cancel()
            playbackCompletionTask = nil
            playbackCompletionTaskToken = nil
        }
        captureVideoListenPlaybackIntentForContentSwitch()
        let targetCID = video.cid ?? video.pages?.first?.cid
        applySwitchedVideoContent(
            video, targetCID: targetCID, didResolveResume: startsFromBeginning,
            reloadsInlineContent: reloadsInlineContent)
        startPagePlayURLLoadTask { vm, token in
            vm.pageLoadingToken == token && vm.detail.bvid == video.bvid && vm.selectedCID == targetCID
        }
    }
    func resetInlineStateForContentSwitch() {
        comments = []
        commentCursor = ""
        commentsEnd = false
        commentState = .idle
        commentLoadMoreState = .idle
        didCompleteInitialCommentLoad = false
        resetCommentThreadStateForNewComments()
        related = []
        relatedState = .idle
        lastRelatedLoadTimedOut = false
        interactionState = VideoInteractionState()
        mutatingFollowMIDs.removeAll()
        interactionMessage = nil
        favoriteFolders = []
        favoriteFolderState = .idle
        pendingFavoriteFolderConfirmation = nil
        uploaderProfile = nil
    }
    func saveCurrentPlaybackProgressBeforeContentSwitch() {
        guard playbackOptions.recordsPlaybackHistory else { return }
        Self.flushPlaybackHistoryProgress(
            video: detail, cid: selectedCID ?? detail.cid, resumeTime: currentPlaybackResumeTime(),
            libraryStore: libraryStore, api: api)
    }
}

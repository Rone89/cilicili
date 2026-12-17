import Combine
import Foundation
import SwiftUI
import UIKit

nonisolated enum VideoDetailSelectionPresentationPolicy {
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
}

extension VideoDetailCompactSelectionItem {
    init(page: VideoPage, isSelected: Bool, fallbackCoverURL: String?) {
        let number = "P\(page.page ?? 1)"
        let part = page.part?.trimmedNonEmpty ?? ""
        self.init(
            id: page.cid, displayTitle: part.isEmpty ? number : part, numberLabel: number,
            durationText: page.duration.map(BiliFormatters.duration), badgeText: nil, coverURLString: fallbackCoverURL,
            isSelected: isSelected, isSelectable: true, selectVideo: nil)
    }
    init(ugcSeasonEpisode episode: UgcSeasonEpisode, season: UgcSeason, isSelected: Bool) {
        let video = episode.videoItem(in: season)
        let title = episode.displayTitle
        self.init(
            id: episode.id ?? episode.cid ?? episode.aid ?? 0, displayTitle: title.isEmpty ? "合集视频" : title,
            numberLabel: nil, durationText: episode.durationSeconds.map(BiliFormatters.duration), badgeText: nil,
            coverURLString: episode.resolvedCover ?? season.normalizedCover, isSelected: isSelected,
            isSelectable: video != nil, selectVideo: video)
    }
    init(episode: PgcEpisode, season: PgcSeasonInfo, isSelected: Bool) {
        let video = episode.videoItem(in: season)
        let cover =
            episode.cover?.trimmedNonEmpty?.normalizedBiliURL() ?? season.cover?.trimmedNonEmpty?.normalizedBiliURL()
        let selectable = video != nil && cover != nil
        self.init(
            id: episode.id, displayTitle: episode.displayTitle, numberLabel: nil,
            durationText: episode.durationSeconds.map(BiliFormatters.duration),
            badgeText: episode.badge?.trimmedNonEmpty, coverURLString: cover, isSelected: isSelected,
            isSelectable: selectable, selectVideo: selectable ? video : nil)
    }
}

struct VideoDetailCompactEntryButton: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let sectionTitle, countUnit: String
    let items: [VideoDetailCompactSelectionItem]
    let accessibilityIdentifier: String
    @Binding var showsSheet: Bool
    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    private var selectedIndex: Int? { items.firstIndex { $0.isSelected } }
    private var currentItem: VideoDetailCompactSelectionItem? {
        selectedIndex.map { items[$0] } ?? items.first
    }
    private var progressBadgeText: String {
        VideoDetailSelectionPresentationPolicy.compactProgressBadgeText(
            selectedIndex: selectedIndex, totalCount: items.count, countUnit: countUnit)
    }
    var body: some View {
        Button {
            Haptics.light()
            showsSheet = true
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "waveform")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(appTintColor)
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
                    .foregroundStyle(appTintColor)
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
        return "\(sectionTitle)，当前 \(numberPart)\(current.displayTitle)，进度 \(progressBadgeText)"
    }
}

struct VideoDetailCompactSelectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    @Environment(\.videoDetailBelowPlayerSheetMaxHeight) private var belowPlayerMaxHeight
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.isSplitPlayerSelectionSheet) private var isSplitPlayerSelectionSheet
    @Environment(\.isSplitPlayerTwoColumnGridEnabled) private var isSplitPlayerTwoColumnGridEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let sectionTitle: String
    let items: [VideoDetailCompactSelectionItem]
    let selectItem: (VideoDetailCompactSelectionItem) -> Void
    @State private var isReverseOrder = false
    private var displayedItems: [VideoDetailCompactSelectionItem] { isReverseOrder ? items.reversed() : items }
    private var usesTwoColumnGrid: Bool {
        isSplitPlayerSelectionSheet
            && isSplitPlayerTwoColumnGridEnabled
            && !dynamicTypeSize.isAccessibilitySize
            && displayedItems.count >= 2
    }
    private var resolvedNavigationTitle: String {
        VideoDetailSelectionPresentationPolicy.resolvedSheetTitle(
            sectionTitle: sectionTitle,
            itemCount: items.count)
    }
    private func closeSheet() { if let splitSheetDismiss { splitSheetDismiss() } else { dismiss() } }
    var body: some View {
        NavigationStack {
            selectionScrollView
                .scrollContentBackground(.hidden)
                .applyManagedStackedBelowVideoDetents()
                .appNativeSheetRootChrome(
                    title: resolvedNavigationTitle,
                    closeAccessibilityIdentifier: "video.detail.pageSheet.close"
                ) {
                    closeSheet()
                } trailing: {
                    reverseOrderToolbarButton
                }
        }
        .accessibilityIdentifier("video.detail.pageSheet")
    }
    private var selectionScrollView: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                if usesTwoColumnGrid {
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
            .onAppear {
                scrollToSelectedItemIfNeeded(using: scrollProxy, animated: false, onlyWhenBeyondInitialFold: true)
            }
            .onChange(of: isReverseOrder) { _, _ in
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
        return Button {
            guard item.isSelectable else { return }
            closeSheet()
            if !item.isSelected { selectItem(item) }
        } label: {
            HStack(alignment: .center, spacing: 8) {
                rowCover(item.coverURLString)
                    .frame(width: 76, height: 43)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayTitle)
                        .appTypography(.videoDetailEntryValue, fallback: .footnote.weight(.medium))
                        .fontWeight(item.isSelected ? .semibold : .medium)
                        .foregroundStyle(item.isSelected ? appTintColor : Color.primary)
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
                    .foregroundStyle(item.isSelected ? appTintColor.opacity(0.85) : CommentPalette.secondaryMeta)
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
                    item.isSelected ? appTintColor.opacity(0.36) : Color.primary.opacity(0.06),
                    lineWidth: item.isSelected ? 1 : 0.5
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
        return Button {
            guard item.isSelectable else { return }
            closeSheet()
            if !item.isSelected { selectItem(item) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                rowCover(item.coverURLString).frame(width: coverSize.width, height: coverSize.height).clipShape(
                    RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.displayTitle).appTypography(
                        .videoDetailEntryValue, fallback: .subheadline.weight(.medium)
                    ).fontWeight(item.isSelected ? .semibold : .medium).foregroundStyle(
                        item.isSelected ? appTintColor : Color.primary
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
                    .foregroundStyle(item.isSelected ? appTintColor.opacity(0.82) : CommentPalette.secondaryMeta)
                    .lineLimit(metaLimit)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 10).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading).background(
                item.isSelected ? appTintColor.opacity(0.10) : Color.clear,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            ).contentShape(Rectangle())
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
    @ViewBuilder private func rowCover(_ urlString: String?) -> some View {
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
        }.tint(.primary).accessibilityLabel(isReverseOrder ? "切换为正序" : "切换为倒序").accessibilityIdentifier(
            "video.detail.pageSheet.order")
    }
}

private struct VideoDetailCompactEntryWithSheet: View {
    @Environment(\.videoDetailSplitColumnOverlay) private var splitOverlay
    @Environment(\.appVideoSheetContext) private var videoSheetContext
    let sectionTitle, sheetTitle, countUnit: String
    let items: [VideoDetailCompactSelectionItem]
    let accessibilityIdentifier: String
    let selectItem: (VideoDetailCompactSelectionItem) -> Void
    @State private var isSheetPresented = false
    var body: some View {
        let context = splitOverlay?.videoSheetContext ?? videoSheetContext
        VideoDetailCompactEntryButton(
            sectionTitle: sectionTitle, countUnit: countUnit, items: items,
            accessibilityIdentifier: accessibilityIdentifier,
            showsSheet: $isSheetPresented
        ).appFullWidthVideoSheet(
            isPresented: $isSheetPresented,
            context: context,
            kind: .mediumOrLarge,
            anchorsToSplitPlayerColumn: true,
            splitSelectionItemCount: items.count
        ) {
            VideoDetailCompactSelectionSheet(sectionTitle: sheetTitle, items: items, selectItem: selectItem)
        }
    }
}

struct VideoDetailPageMenu: View {
    @ObservedObject var store: VideoDetailPageSelectorRenderStore
    let selectPage: (VideoPage) -> Void
    var body: some View {
        if store.shouldShowPageSelector {
            let items = store.pages.map { page in
                VideoDetailCompactSelectionItem(
                    page: page, isSelected: page.cid == store.selectedCID,
                    fallbackCoverURL: store.coverDisplay?.sourceCoverURL?.absoluteString)
            }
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
    let selectEpisode: (VideoItem) -> Void
    var body: some View {
        if let season, season.episodes.count > 1 {
            let items = season.episodes.map { episode in
                VideoDetailCompactSelectionItem(
                    ugcSeasonEpisode: episode, season: season, isSelected: episode.matches(detail: detail))
            }
            VideoDetailCompactEntryWithSheet(
                sectionTitle: "合集", sheetTitle: "全部合集", countUnit: "个", items: items,
                accessibilityIdentifier: "video.detail.seasonMenu.compact"
            ) { item in if let video = item.selectVideo { selectEpisode(video) } }
        }
    }
}

extension UgcSeasonEpisode { func matches(detail: VideoItem) -> Bool { bvid == detail.bvid } }

struct VideoDetailPgcEpisodeSection<ActionContent: View>: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let detail: VideoItem
    let api: BiliAPIClient
    var defaultExpandDescription: Bool = LibraryStore.defaultVideoDetailDefaultExpandDescriptionEnabled
    let selectEpisode: (VideoItem) -> Void
    @ViewBuilder let actionContent: () -> ActionContent
    @State private var season: PgcSeasonInfo?
    @State private var state: LoadingState = .idle
    private var resolvedEpisodeID: Int? { detail.pgcEpisodeID ?? detail.bvid.pgcRouteEpisodeID }
    var body: some View {
        Group {
            if let season {
                VStack(alignment: .leading, spacing: 18) {
                    VideoDetailPgcSeasonInfoBlock(
                        season: season, detail: detail, defaultExpanded: defaultExpandDescription)
                    actionContent()
                    if season.selectableEpisodes.count > 1 {
                        let items = season.selectableEpisodes.map { episode in
                            VideoDetailCompactSelectionItem(
                                episode: episode, season: season, isSelected: episode.matches(detail: detail))
                        }
                        VideoDetailCompactEntryWithSheet(
                            sectionTitle: "分集", sheetTitle: "全部分集", countUnit: "集", items: items,
                            accessibilityIdentifier: "video.detail.episodeMenu.compact"
                        ) { item in if let video = item.selectVideo { selectEpisode(video) } }
                    }
                }
            } else if state == .idle || state.isLoading {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("分集").font(.headline).foregroundStyle(.secondary)
                        Spacer()
                        SkeletonBlock(width: 54, height: 13, shape: .capsule)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(0..<8, id: \.self) { _ in SkeletonBlock(width: 118, height: 56, shape: .rounded(12))
                            }
                        }
                    }.scrollDisabled(true)
                }.allowsHitTesting(false).accessibilityLabel("正在加载分集")
            } else if case .failed(let message) = state {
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
            season = try await api.fetchPgcSeasonInfo(seasonID: detail.pgcSeasonID, epID: epID)
            state = .loaded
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
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDescriptionExpanded: Bool
    init(
        season: PgcSeasonInfo, detail: VideoItem,
        defaultExpanded: Bool = LibraryStore.defaultVideoDetailDefaultExpandDescriptionEnabled
    ) {
        self.season = season
        self.detail = detail
        self.defaultExpanded = defaultExpanded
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
            if let descriptionText {
                VStack(alignment: .leading, spacing: 6) {
                    Text(descriptionText).appTypography(.videoDetailBody, fallback: .subheadline).lineSpacing(3.5)
                        .foregroundStyle(CommentPalette.authorName).lineLimit(effectiveIsDescriptionExpanded ? nil : 3)
                        .textSelection(.enabled).padding(.horizontal, 14).padding(.vertical, 12).frame(
                            maxWidth: .infinity, alignment: .leading
                        ).background(
                            VideoDetailTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    if needsDescriptionExpansion && !defaultExpanded {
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
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).onChange(of: season.seasonID) { oldValue, newValue in
            guard oldValue != newValue else { return }
            isDescriptionExpanded = defaultExpanded
        }.onChange(of: defaultExpanded) { _, newValue in isDescriptionExpanded = newValue }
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
        detail = video
        selectedCID = targetCID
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
            beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: false)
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

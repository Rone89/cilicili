import AVFoundation
import Combine
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UIKit

nonisolated struct ZoomyViewerInitialImageLayout: Equatable {
    let contentSize: CGSize
    let usesLongImageScrolling: Bool
}

nonisolated enum ZoomyViewerImageQuality {
    static func shouldKeepCurrent(currentPixelSize: CGSize, candidatePixelSize: CGSize) -> Bool {
        guard currentPixelSize.width > 0, currentPixelSize.height > 0, candidatePixelSize.width > 0,
            candidatePixelSize.height > 0
        else { return false }
        let currentAspectRatio = currentPixelSize.width / currentPixelSize.height
        let candidateAspectRatio = candidatePixelSize.width / candidatePixelSize.height
        guard abs(currentAspectRatio - candidateAspectRatio) / max(currentAspectRatio, candidateAspectRatio) < 0.04
        else { return false }
        return (currentPixelSize.width * currentPixelSize.height)
            > (candidatePixelSize.width * candidatePixelSize.height) * 1.01
    }
}

nonisolated enum ZoomyViewerDismissGesturePolicy {
    static func isDownwardVerticalPull(_ translation: CGSize) -> Bool {
        translation.height > 0 && translation.height > abs(translation.width) * 1.15
    }
    static func shouldDismiss(translationY: CGFloat, velocityY: CGFloat) -> Bool {
        let clampedY = max(translationY, 0)
        return clampedY > 120 || (clampedY + max(velocityY, 0) * 0.18) > 220
    }
}

nonisolated enum ZoomyViewerInteractionPolicy {
    static let maximumDotPageCount = 10
    static let showsBottomDotPageIndicator = false
    static let minimumControlSide: CGFloat = 44
    static func dismissScale(translationY: CGFloat, viewportHeight: CGFloat = 844) -> CGFloat {
        max(0.65, 1 - max(0, translationY) / max(1, viewportHeight) * 0.45)
    }
    static func dismissBackgroundOpacity(translationY: CGFloat, viewportHeight: CGFloat = 844) -> Double {
        max(0, 1 - Double(max(0, translationY) / max(1, viewportHeight * 0.55)))
    }
    static func retainedPageIndices(pageCount: Int, selectedIndex: Int) -> Set<Int> {
        guard pageCount > 0 else { return [] }
        return Set([selectedIndex - 1, selectedIndex, selectedIndex + 1].filter { (0..<pageCount).contains($0) })
    }
    static func usesNumericPageIndicator(pageCount: Int) -> Bool { pageCount > maximumDotPageCount }
    static func adjacentItemID(itemIDs: [String], currentID: String, delta: Int) -> String? {
        guard let currentIndex = itemIDs.firstIndex(of: currentID) else { return nil }
        let targetIndex = currentIndex + delta
        guard itemIDs.indices.contains(targetIndex) else { return nil }
        return itemIDs[targetIndex]
    }
    static func pageCounterAccessibilityLabel(currentIndex: Int, totalCount: Int) -> String {
        "第 \(currentIndex + 1) 张，共 \(totalCount) 张"
    }
    static func toastAutoDismissNanoseconds(isAssistiveTechActive: Bool) -> UInt64 {
        isAssistiveTechActive ? 4_000_000_000 : 1_600_000_000
    }
    static func chromeEdgeInsets(for windowSafeAreaInsets: UIEdgeInsets) -> EdgeInsets {
        EdgeInsets(
            top: max(windowSafeAreaInsets.top, 16) + 8,
            leading: max(windowSafeAreaInsets.left, 0) + 16,
            bottom: max(windowSafeAreaInsets.bottom, 12) + 12,
            trailing: max(windowSafeAreaInsets.right, 0) + 16)
    }
    static func canBeginDismiss(
        usesLongImageScrolling: Bool, zoomScale: CGFloat, minimumZoomScale: CGFloat, contentOffsetY: CGFloat,
        topContentInset: CGFloat
    ) -> Bool {
        guard zoomScale <= minimumZoomScale + 0.01 else { return false }
        return !usesLongImageScrolling || contentOffsetY <= -topContentInset + 1
    }
}

nonisolated enum ZoomyViewerImageSizing {
    static let defaultPreviewPixelSize = 1600
    static let longImageHeightToWidthThreshold: CGFloat = 2.6
    private static let maximumDecodedPixelCount: CGFloat = 12_000_000
    private static let originalMaximumDecodedPixelCount: CGFloat = 24_000_000
    private static let preferredDecodedWidth: CGFloat = 1_200
    private static let maximumDecodedDimension: CGFloat = 16_000
    static func usesLongImageScrolling(widthToHeightAspectRatio: CGFloat?) -> Bool {
        guard let widthToHeightAspectRatio, widthToHeightAspectRatio > 0 else { return false }
        return 1 / widthToHeightAspectRatio > longImageHeightToWidthThreshold
    }
    static func initialLayout(imageSize: CGSize, boundsSize: CGSize) -> ZoomyViewerInitialImageLayout {
        guard imageSize.width > 0, imageSize.height > 0, boundsSize.width > 0, boundsSize.height > 0 else {
            return ZoomyViewerInitialImageLayout(contentSize: .zero, usesLongImageScrolling: false)
        }
        let heightToWidthRatio = imageSize.height / imageSize.width
        let widthFittedHeight = boundsSize.width * heightToWidthRatio
        if heightToWidthRatio > longImageHeightToWidthThreshold, widthFittedHeight > boundsSize.height {
            return ZoomyViewerInitialImageLayout(
                contentSize: CGSize(width: boundsSize.width, height: widthFittedHeight), usesLongImageScrolling: true)
        }
        let scale = min(boundsSize.width / imageSize.width, boundsSize.height / imageSize.height)
        return ZoomyViewerInitialImageLayout(
            contentSize: CGSize(width: imageSize.width * scale, height: imageSize.height * scale),
            usesLongImageScrolling: false)
    }
    static func targetPixelSize(baseTargetPixelSize: Int, widthToHeightAspectRatio: CGFloat?) -> Int {
        let base = max(baseTargetPixelSize, 1)
        guard usesLongImageScrolling(widthToHeightAspectRatio: widthToHeightAspectRatio), let widthToHeightAspectRatio
        else { return base }
        let heightToWidthRatio = 1 / widthToHeightAspectRatio
        let decodedWidth = min(preferredDecodedWidth, sqrt(maximumDecodedPixelCount / heightToWidthRatio))
        let decodedHeight = min(maximumDecodedDimension, decodedWidth * heightToWidthRatio)
        return max(base, Int(decodedHeight.rounded(.up)))
    }
    static func shouldOfferOriginalUpgrade(sourcePixelSize: CGSize?, baseTargetPixelSize: Int) -> Bool {
        guard let sourcePixelSize, sourcePixelSize.width > 0, sourcePixelSize.height > 0 else { return true }
        return max(sourcePixelSize.width, sourcePixelSize.height) > CGFloat(max(baseTargetPixelSize, 1))
    }
    static func originalTargetPixelSize(widthToHeightAspectRatio: CGFloat?) -> Int {
        guard let widthToHeightAspectRatio, widthToHeightAspectRatio > 0 else { return Int(maximumDecodedDimension) }
        let longestSide =
            widthToHeightAspectRatio >= 1
            ? sqrt(originalMaximumDecodedPixelCount * widthToHeightAspectRatio)
            : sqrt(originalMaximumDecodedPixelCount / widthToHeightAspectRatio)
        return max(1, Int(min(maximumDecodedDimension, longestSide).rounded(.down)))
    }
}

nonisolated enum ZoomyOriginalLoadState: Equatable {
    case idle, loading, failed
    var buttonTitle: String {
        switch self {
        case .idle: "查看原图"
        case .loading: "加载原图"
        case .failed: "重试原图"
        }
    }
}

struct ZoomyFullScreenImageViewer: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let initialImage: UIImage?
    let url: URL?
    let items: [ZoomyImagePreviewItem]
    let initialItemID: String
    let viewerGroup: ZoomyImagePreviewGroup?
    let targetPixelSize: Int
    let onSelectedItemChanged: (ZoomyImagePreviewItem, UIImage?) -> Void
    let onDismissDragChanged: (CGSize, CGFloat, Double) -> Void
    let onImageUpdated: (UIImage) -> Void
    @Binding var isPresented: Bool
    @State private var selectedItemID: String
    @State private var dismissDragOffset: CGSize = .zero
    @State private var dismissDragScale: CGFloat = 1
    @State private var viewportHeight: CGFloat = 844
    @State private var windowSafeAreaInsets: UIEdgeInsets = ZoomyFullScreenImageViewer.currentWindowSafeAreaInsets()
    @State private var isPagingTransitioning = false
    @State private var isLongPressActionSheetPresented = false
    @State private var selectedSnapshot: ZoomyViewerMediaSnapshot?
    @State private var isSavingImage = false
    @State private var isPreparingShare = false
    @State private var sharePayload: ZoomySharePayload?
    @State private var toastMessage: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var areActionControlsVisible = true
    @State private var originalRequestedItemIDs = Set<String>()
    @State private var originalLoadStates: [String: ZoomyOriginalLoadState] = [:]
    @State private var originalRetryRequests: [String: Int] = [:]
    init(
        initialImage: UIImage?, url: URL?, items: [ZoomyImagePreviewItem], initialItemID: String,
        viewerGroup: ZoomyImagePreviewGroup?, targetPixelSize: Int, isPresented: Binding<Bool>,
        onSelectedItemChanged: @escaping (ZoomyImagePreviewItem, UIImage?) -> Void,
        onDismissDragChanged: @escaping (CGSize, CGFloat, Double) -> Void, onImageUpdated: @escaping (UIImage) -> Void
    ) {
        self.initialImage = initialImage
        self.url = url
        self.items = items
        self.initialItemID = initialItemID
        self.viewerGroup = viewerGroup
        self.targetPixelSize = targetPixelSize
        self.onSelectedItemChanged = onSelectedItemChanged
        self.onDismissDragChanged = onDismissDragChanged
        self.onImageUpdated = onImageUpdated
        _isPresented = isPresented
        _selectedItemID = State(initialValue: initialItemID)
    }
    var body: some View {
        ZStack {
            (colorScheme == .dark ? Color.black : Color.white).opacity(backgroundOpacity).ignoresSafeArea()
            viewerPages.scaleEffect(dismissDragScale).offset(x: dismissDragOffset.width, y: dismissDragOffset.height)
            pageIndicator
        }.background {
            ZoomyWindowSafeAreaObserver { insets in
                if windowSafeAreaInsets != insets { windowSafeAreaInsets = insets }
            }.frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
        }.onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: { nextHeight in
            if nextHeight > 1 { viewportHeight = nextHeight }
        }.onAppear {
            syncSelectedItemContext()
            prewarmNeighborImages()
        }.onChange(of: selectedItemID) { _, _ in
            syncSelectedItemContext()
            prewarmNeighborImages()
        }.confirmationDialog("图片操作", isPresented: $isLongPressActionSheetPresented, titleVisibility: .hidden) {
            Button("保存图片") { saveCurrentImage() }
            Button("分享图片") { shareCurrentImage() }
            if canRequestOriginalSelectedMedia {
                Button(selectedOriginalLoadState.buttonTitle) { requestOriginalSelectedMedia() }
            }
        }.sheet(item: $sharePayload) { payload in ZoomyActivityView(activityItems: payload.activityItems) }.onDisappear
        { toastTask?.cancel() }.statusBarHidden(true).accessibilityLabel("图片预览")
    }
    @ViewBuilder private var viewerPages: some View {
        if items.count > 1 {
            ZoomyImagePager(
                items: items, selectedItemID: selectedItemID,
                onSelect: { if selectedItemID != $0 { selectedItemID = $0 } },
                onPagingStateChanged: { isPagingTransitioning = $0 }, pageBuilder: { imagePage(for: $0) }
            ).ignoresSafeArea()
        } else {
            imagePage(for: items.first).ignoresSafeArea()
        }
    }
    private var backgroundOpacity: Double {
        ZoomyViewerInteractionPolicy.dismissBackgroundOpacity(
            translationY: dismissDragOffset.height, viewportHeight: viewportHeight)
    }
    private static func currentWindowSafeAreaInsets() -> UIEdgeInsets {
        UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets ?? .zero
    }
    private var pageIndicator: some View {
        let actionBarOpacity = areActionControlsVisible ? 1 - min(max(abs(dismissDragOffset.height) / 180, 0), 1) : 0
        let chromeInsets = ZoomyViewerInteractionPolicy.chromeEdgeInsets(for: windowSafeAreaInsets)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    isPresented = false
                } label: {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44)
                        .contentShape(Circle())
                }.buttonStyle(.plain).foregroundStyle(.primary).biliGlassEffect(interactive: true, in: Circle())
                    .accessibilityLabel("关闭图片预览").accessibilityIdentifier("zoomy.viewer.close")
                    .keyboardShortcut(.escape, modifiers: [])
                Spacer(minLength: 8)
                if items.count > 1 {
                    Text("\(selectedIndex + 1) / \(items.count)").font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.primary).padding(.horizontal, 12).frame(minWidth: 52, minHeight: 34)
                        .biliGlassEffect(in: Capsule())
                        .accessibilityLabel(
                            ZoomyViewerInteractionPolicy.pageCounterAccessibilityLabel(
                                currentIndex: selectedIndex, totalCount: items.count))
                }
                Spacer(minLength: 8)
                Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            }.padding(.leading, chromeInsets.leading).padding(.trailing, chromeInsets.trailing)
                .padding(.top, chromeInsets.top).opacity(actionBarOpacity)
                .allowsHitTesting(areActionControlsVisible).accessibilityHidden(!areActionControlsVisible)
            Spacer()
            if let toastMessage {
                let forcesHighContrast = reduceTransparency || colorSchemeContrast == .increased
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) { self.toastMessage = nil }
                } label: {
                    Text(toastMessage).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1).padding(
                        .horizontal, 16
                    ).frame(minHeight: ZoomyViewerInteractionPolicy.minimumControlSide).background(
                        Color.black.opacity(forcesHighContrast ? 0.88 : 0.68), in: Capsule()
                    ).overlay {
                        Capsule().strokeBorder(
                            Color.white.opacity(forcesHighContrast ? 0.42 : 0.20),
                            lineWidth: forcesHighContrast ? 0.75 : 0.5)
                    }
                }.buttonStyle(.plain).padding(.bottom, 10).accessibilityLabel(toastMessage)
                    .accessibilityHint("轻点关闭提示")
                    .accessibilityAction(named: "关闭提示") { self.toastMessage = nil }
            }
            HStack(spacing: 10) {
                HStack(spacing: 12) {
                    viewerActionButton(
                        systemImage: "square.and.arrow.down", accessibilityLabel: "保存图片", isBusy: isSavingImage
                    ) {
                        saveCurrentImage()
                    }.disabled(!canExportSelectedMedia || isSavingImage || isPreparingShare)
                        .keyboardShortcut("s", modifiers: .command)
                    if ZoomyViewerInteractionPolicy.showsBottomDotPageIndicator, items.count > 1,
                        !ZoomyViewerInteractionPolicy.usesNumericPageIndicator(pageCount: items.count)
                    {
                        ZoomyViewerPageControl(numberOfPages: items.count, currentPage: selectedIndex).frame(
                            width: min(CGFloat(items.count) * 18 + 24, 180), height: 22
                        ).allowsHitTesting(false).accessibilityHidden(true)
                    }
                    viewerActionButton(
                        systemImage: "square.and.arrow.up", accessibilityLabel: "分享图片", isBusy: isPreparingShare
                    ) {
                        shareCurrentImage()
                    }.disabled(!canExportSelectedMedia || isSavingImage || isPreparingShare)
                }.padding(.horizontal, 10).padding(.vertical, 2).biliGlassEffect(interactive: true, in: Capsule())
                if canRequestOriginalSelectedMedia {
                    Button(action: requestOriginalSelectedMedia) {
                        HStack(spacing: 6) {
                            if selectedOriginalLoadState == .loading { ProgressView().controlSize(.small) }
                            Text(selectedOriginalLoadState.buttonTitle)
                        }.frame(minHeight: ZoomyViewerInteractionPolicy.minimumControlSide).padding(.horizontal, 14)
                    }.disabled(selectedOriginalLoadState == .loading).font(.caption.weight(.semibold)).buttonStyle(
                        .plain
                    ).foregroundStyle(.primary).biliGlassEffect(interactive: true, in: Capsule()).accessibilityLabel(
                        selectedOriginalLoadState.buttonTitle)
                }
            }.padding(.leading, chromeInsets.leading).padding(.trailing, chromeInsets.trailing)
                .padding(.bottom, chromeInsets.bottom).opacity(actionBarOpacity)
                .allowsHitTesting(areActionControlsVisible).accessibilityHidden(!areActionControlsVisible)
        }.background {
            if items.count > 1 {
                HStack(spacing: 0) {
                    Button("上一张") { stepSelection(delta: -1) }.keyboardShortcut(.leftArrow, modifiers: [])
                    Button("下一张") { stepSelection(delta: 1) }.keyboardShortcut(.rightArrow, modifiers: [])
                }.frame(width: 0, height: 0).opacity(0.001).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
    private func stepSelection(delta: Int) {
        guard
            let nextID = ZoomyViewerInteractionPolicy.adjacentItemID(
                itemIDs: items.map(\.id), currentID: selectedItemID, delta: delta)
        else { return }
        selectedItemID = nextID
    }
    private func viewerActionButton(
        systemImage: String, accessibilityLabel: String, isBusy: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: systemImage).font(.system(size: 16, weight: .semibold))
                }
            }.frame(
                width: ZoomyViewerInteractionPolicy.minimumControlSide,
                height: ZoomyViewerInteractionPolicy.minimumControlSide
            ).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(.primary).accessibilityLabel(accessibilityLabel)
    }
    @ViewBuilder private func imagePage(for item: ZoomyImagePreviewItem?) -> some View {
        let fallbackItem = url.map { ZoomyImagePreviewItem(id: $0.absoluteString, viewerURL: $0) }
        if let resolved = item ?? fallbackItem {
            let isExplicitItem = item != nil
            let isItemSelected = isExplicitItem ? resolved.id == selectedItemID : true
            let initImg =
                isExplicitItem
                ? (resolved.id == initialItemID
                    ? (initialImage ?? viewerGroup?.image(for: resolved.id)) : viewerGroup?.image(for: resolved.id))
                : initialImage
            ZoomyViewerImagePage(
                item: resolved, initialImage: initImg, targetPixelSize: targetPixelSize,
                loadsOriginalImage: originalRequestedItemIDs.contains(resolved.id),
                originalRetryRequestID: originalRetryRequests[resolved.id, default: 0],
                onOriginalLoadStateChanged: { originalLoadStates[resolved.id] = $0 }, isSelected: isItemSelected,
                isDismissGestureEnabled: isItemSelected && !isPagingTransitioning, isPresented: $isPresented,
                onSingleTap: {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { areActionControlsVisible.toggle() }
                },
                onLongPress: {
                    guard canExportSelectedMedia else { return }
                    Haptics.light()
                    isLongPressActionSheetPresented = true
                }, onDismissDragChanged: updateDismissDrag, onDismissDragEnded: finishDismissDrag,
                onMediaUpdated: { itemID, snapshot in
                    if isExplicitItem {
                        if let image = snapshot.image { viewerGroup?.setImage(image, for: itemID, quality: .viewer) }
                        guard itemID == selectedItemID else { return }
                    }
                    selectedSnapshot = snapshot
                    if let image = snapshot.image { onImageUpdated(image) }
                })
        } else {
            ProgressView().tint(.primary)
        }
    }
    private var selectedIndex: Int { items.firstIndex { $0.id == selectedItemID } ?? 0 }
    private var selectedItem: ZoomyImagePreviewItem {
        let item = items.indices.contains(selectedIndex) ? items[selectedIndex] : items.first
        return item ?? ZoomyImagePreviewItem(id: url?.absoluteString ?? initialItemID, viewerURL: url)
    }
    private var canExportSelectedMedia: Bool {
        selectedItem.needsOriginalMedia
            ? selectedSnapshot?.isFinal == true : (selectedItem.displayURL != nil || selectedSnapshot?.isFinal == true)
    }
    private var selectedOriginalLoadState: ZoomyOriginalLoadState {
        originalLoadStates[selectedItem.id, default: .idle]
    }
    private var canRequestOriginalSelectedMedia: Bool {
        !selectedItem.needsOriginalMedia && selectedItem.displayURL != nil && selectedSnapshot?.isFinal == true
            && ZoomyViewerImageSizing.shouldOfferOriginalUpgrade(
                sourcePixelSize: selectedItem.originalPixelSize ?? selectedSnapshot?.sourcePixelSize,
                baseTargetPixelSize: targetPixelSize)
            && selectedSnapshot?.isOriginalQuality != true
    }
    private func requestOriginalSelectedMedia() {
        guard canRequestOriginalSelectedMedia, selectedOriginalLoadState != .loading else { return }
        originalLoadStates[selectedItem.id] = .loading
        if originalRequestedItemIDs.contains(selectedItem.id) {
            originalRetryRequests[selectedItem.id, default: 0] &+= 1
        } else {
            originalRequestedItemIDs.insert(selectedItem.id)
        }
    }
    private func applyDismissMetrics(for clamped: CGSize) {
        let scale =
            !selectedUsesLongImageScrolling
            ? ZoomyViewerInteractionPolicy.dismissScale(translationY: clamped.height, viewportHeight: viewportHeight)
            : 1
        dismissDragScale = scale
        let bgOpacity = ZoomyViewerInteractionPolicy.dismissBackgroundOpacity(
            translationY: clamped.height, viewportHeight: viewportHeight)
        onDismissDragChanged(clamped, scale, bgOpacity)
    }
    private func updateDismissDrag(itemID: String, translation: CGPoint) {
        guard itemID == selectedItemID, !isPagingTransitioning else { return }
        let clamped = CGSize(width: translation.x, height: max(translation.y, 0))
        dismissDragOffset = clamped
        applyDismissMetrics(for: clamped)
    }
    private func finishDismissDrag(itemID: String, translation: CGPoint, velocity: CGPoint, cancelled: Bool) {
        guard itemID == selectedItemID else {
            resetDismissDrag()
            return
        }
        let clamped = CGSize(width: translation.x, height: max(translation.y, 0))
        if !cancelled,
            ZoomyViewerDismissGesturePolicy.shouldDismiss(translationY: clamped.height, velocityY: velocity.y)
        {
            applyDismissMetrics(for: clamped)
            isPresented = false
            return
        }
        resetDismissDrag()
    }
    private func resetDismissDrag() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.88)) {
            dismissDragOffset = .zero
            dismissDragScale = 1
            onDismissDragChanged(.zero, 1, 1)
        }
    }
    private var selectedUsesLongImageScrolling: Bool {
        if ZoomyViewerImageSizing.usesLongImageScrolling(widthToHeightAspectRatio: selectedItem.resolvedAspectRatio) {
            return true
        }
        guard let image = selectedSnapshot?.image, image.size.width > 0, image.size.height > 0 else { return false }
        return ZoomyViewerImageSizing.usesLongImageScrolling(
            widthToHeightAspectRatio: image.size.width / image.size.height)
    }
    private func syncSelectedItemContext() {
        guard let item = items.first(where: { $0.id == selectedItemID }) else { return }
        let retainedIDs = Set(
            ZoomyViewerInteractionPolicy.retainedPageIndices(pageCount: items.count, selectedIndex: selectedIndex).map {
                items[$0].id
            })
        viewerGroup?.releaseViewerImages(except: retainedIDs)
        let cachedImage = viewerGroup?.image(for: item.id)
        onSelectedItemChanged(item, cachedImage)
        selectedSnapshot =
            item.needsOriginalMedia ? nil : cachedImage.map { ZoomyViewerMediaSnapshot(image: $0, isFinal: false) }
        if let cachedImage { onImageUpdated(cachedImage) }
    }
    private func prewarmNeighborImages() {
        guard items.count > 1 else { return }
        let neighborItems = [selectedIndex - 1, selectedIndex + 1].compactMap { index -> ZoomyImagePreviewItem? in
            guard items.indices.contains(index), !items[index].needsOriginalMedia, items[index].displayURL != nil else {
                return nil
            }
            return items[index]
        }
        guard !neighborItems.isEmpty else { return }
        let prewarmTargetPixelSize = targetPixelSize
        Task(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                for item in neighborItems {
                    guard let url = item.loadingURL(targetPixelSize: prewarmTargetPixelSize) else { continue }
                    group.addTask {
                        await RemoteImageCache.shared.prefetch(
                            [RemoteImageSource(url: url)], targetPixelSize: prewarmTargetPixelSize,
                            maximumConcurrentLoads: 1, decodePolicy: .highQualityViewer)
                    }
                }
            }
        }
    }
    private func saveCurrentImage() {
        runExportAction(busy: $isSavingImage) { exportSnapshot, _ in
            let didSave = await ZoomyPhotoLibrarySaver.save(exportSnapshot)
            if didSave { Haptics.success() }
            showToast(didSave ? "已保存到照片" : "保存失败")
        }
    }
    private func shareCurrentImage() {
        runExportAction(busy: $isPreparingShare) { exportSnapshot, item in
            let activityItems = ZoomyShareItemBuilder.activityItems(snapshot: exportSnapshot, item: item)
            guard !activityItems.isEmpty else {
                showToast("分享准备失败")
                return
            }
            Haptics.light()
            sharePayload = ZoomySharePayload(activityItems: activityItems)
        }
    }
    private func runExportAction(
        busy: Binding<Bool>,
        finish: @escaping @MainActor (ZoomyViewerMediaSnapshot, ZoomyImagePreviewItem) async -> Void
    ) {
        guard canExportSelectedMedia, !busy.wrappedValue else { return }
        let item = selectedItem
        let snapshot = selectedSnapshot
        busy.wrappedValue = true
        showToast("正在准备原图")
        Task { @MainActor in
            guard let exportSnapshot = await ZoomyViewerMediaLoader.exportSnapshot(snapshot, for: item) else {
                busy.wrappedValue = false
                showToast("原图加载失败")
                return
            }
            if item.id == selectedItemID { selectedSnapshot = exportSnapshot }
            busy.wrappedValue = false
            await finish(exportSnapshot, item)
        }
    }
    private func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) { toastMessage = message }
        let duration = ZoomyViewerInteractionPolicy.toastAutoDismissNanoseconds(
            isAssistiveTechActive: UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning)
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: duration)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) { toastMessage = nil }
        }
    }
}

private struct ZoomyWindowSafeAreaObserver: UIViewRepresentable {
    let onChange: (UIEdgeInsets) -> Void
    func makeUIView(context _: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = onChange
        return view
    }
    func updateUIView(_ view: ProbeView, context _: Context) {
        view.onChange = onChange
        view.reportWindowSafeArea()
    }
    final class ProbeView: UIView {
        var onChange: ((UIEdgeInsets) -> Void)?
        private var lastReported: UIEdgeInsets?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportWindowSafeArea()
        }
        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            reportWindowSafeArea()
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            reportWindowSafeArea()
        }
        func reportWindowSafeArea() {
            guard let window else { return }
            let insets = window.safeAreaInsets
            guard insets != lastReported else { return }
            lastReported = insets
            DispatchQueue.main.async { [weak self] in self?.onChange?(insets) }
        }
    }
}

private struct ZoomyImagePager<PageContent: View>: UIViewControllerRepresentable {
    let items: [ZoomyImagePreviewItem]
    let selectedItemID: String
    let onSelect: (String) -> Void
    let onPagingStateChanged: (Bool) -> Void
    let pageBuilder: (ZoomyImagePreviewItem) -> PageContent
    func makeUIViewController(context: Context) -> ZoomyImagePagerController<PageContent> {
        let controller = ZoomyImagePagerController<PageContent>(
            transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 16])
        updateUIViewController(controller, context: context)
        return controller
    }
    func updateUIViewController(_ controller: ZoomyImagePagerController<PageContent>, context: Context) {
        controller.onSelect = onSelect
        controller.onPagingStateChanged = onPagingStateChanged
        controller.pageBuilder = pageBuilder
        controller.update(items: items, selectedItemID: selectedItemID)
    }
}

@MainActor
private final class ZoomyImagePagerController<PageContent: View>: UIPageViewController, UIPageViewControllerDataSource,
    UIPageViewControllerDelegate
{
    var onSelect: (String) -> Void = { _ in }
    var onPagingStateChanged: (Bool) -> Void = { _ in }
    var pageBuilder: ((ZoomyImagePreviewItem) -> PageContent)?
    private var items: [ZoomyImagePreviewItem] = []
    private var selectedIndex = 0
    private var pages: [Int: UIHostingController<PageContent>] = [:]
    private var isTransitioning = false
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        dataSource = self
        delegate = self
        if items.indices.contains(selectedIndex), let vc = pageController(at: selectedIndex) {
            setViewControllers([vc], direction: .forward, animated: false)
        }
    }
    func update(items newItems: [ZoomyImagePreviewItem], selectedItemID: String) {
        guard !newItems.isEmpty else { return }
        let targetIndex = newItems.firstIndex { $0.id == selectedItemID } ?? 0
        let itemsChanged = items.map(\.id) != newItems.map(\.id)
        items = newItems
        if itemsChanged { pages.removeAll() }
        if !isTransitioning && (itemsChanged || targetIndex != selectedIndex || viewControllers?.isEmpty != false) {
            let direction: UIPageViewController.NavigationDirection = targetIndex >= selectedIndex ? .forward : .reverse
            selectedIndex = targetIndex
            if isViewLoaded, let vc = pageController(at: targetIndex) {
                setViewControllers([vc], direction: direction, animated: false)
            }
            trimPages()
        } else if let pageBuilder {
            for (index, hosting) in pages where items.indices.contains(index) {
                hosting.rootView = pageBuilder(items[index])
            }
        }
    }
    private func pageController(at index: Int) -> UIHostingController<PageContent>? {
        guard items.indices.contains(index), let pageBuilder else { return nil }
        if let cached = pages[index] {
            cached.rootView = pageBuilder(items[index])
            return cached
        }
        let hosting = UIHostingController(rootView: pageBuilder(items[index]))
        hosting.safeAreaRegions = []
        hosting.view.backgroundColor = .clear
        pages[index] = hosting
        return hosting
    }
    private func trimPages() {
        let retained = ZoomyViewerInteractionPolicy.retainedPageIndices(
            pageCount: items.count, selectedIndex: selectedIndex)
        pages = pages.filter { retained.contains($0.key) }
    }
    func pageViewController(_: UIPageViewController, viewControllerBefore viewController: UIViewController)
        -> UIViewController?
    {
        guard let index = pages.first(where: { $0.value === viewController })?.key, index > 0 else { return nil }
        return pageController(at: index - 1)
    }
    func pageViewController(_: UIPageViewController, viewControllerAfter viewController: UIViewController)
        -> UIViewController?
    {
        guard let index = pages.first(where: { $0.value === viewController })?.key, index + 1 < items.count else {
            return nil
        }
        return pageController(at: index + 1)
    }
    func pageViewController(_: UIPageViewController, willTransitionTo _: [UIViewController]) {
        isTransitioning = true
        onPagingStateChanged(true)
    }
    func pageViewController(
        _: UIPageViewController, didFinishAnimating _: Bool, previousViewControllers _: [UIViewController],
        transitionCompleted completed: Bool
    ) {
        isTransitioning = false
        onPagingStateChanged(false)
        if let visible = viewControllers?.first, let index = pages.first(where: { $0.value === visible })?.key {
            selectedIndex = index
            if completed, items.indices.contains(index) { onSelect(items[index].id) }
        }
        trimPages()
    }
}

private struct ZoomyViewerImagePage: View {
    let item: ZoomyImagePreviewItem
    let initialImage: UIImage?
    let targetPixelSize: Int
    let loadsOriginalImage: Bool
    let originalRetryRequestID: Int
    let onOriginalLoadStateChanged: (ZoomyOriginalLoadState) -> Void
    let isSelected, isDismissGestureEnabled: Bool
    @Binding var isPresented: Bool
    let onSingleTap: () -> Void
    let onLongPress: () -> Void
    let onDismissDragChanged: (String, CGPoint) -> Void
    let onDismissDragEnded: (String, CGPoint, CGPoint, Bool) -> Void
    let onMediaUpdated: (String, ZoomyViewerMediaSnapshot) -> Void
    @StateObject private var loader: ZoomyViewerImageLoader
    @State private var retryRequestID = 0
    init(
        item: ZoomyImagePreviewItem, initialImage: UIImage?, targetPixelSize: Int, loadsOriginalImage: Bool,
        originalRetryRequestID: Int, onOriginalLoadStateChanged: @escaping (ZoomyOriginalLoadState) -> Void,
        isSelected: Bool, isDismissGestureEnabled: Bool, isPresented: Binding<Bool>, onSingleTap: @escaping () -> Void,
        onLongPress: @escaping () -> Void, onDismissDragChanged: @escaping (String, CGPoint) -> Void,
        onDismissDragEnded: @escaping (String, CGPoint, CGPoint, Bool) -> Void,
        onMediaUpdated: @escaping (String, ZoomyViewerMediaSnapshot) -> Void
    ) {
        self.item = item
        self.initialImage = initialImage
        self.targetPixelSize = targetPixelSize
        self.loadsOriginalImage = loadsOriginalImage
        self.originalRetryRequestID = originalRetryRequestID
        self.onOriginalLoadStateChanged = onOriginalLoadStateChanged
        self.isSelected = isSelected
        self.isDismissGestureEnabled = isDismissGestureEnabled
        _isPresented = isPresented
        self.onSingleTap = onSingleTap
        self.onLongPress = onLongPress
        self.onDismissDragChanged = onDismissDragChanged
        self.onDismissDragEnded = onDismissDragEnded
        self.onMediaUpdated = onMediaUpdated
        _loader = StateObject(wrappedValue: ZoomyViewerImageLoader(initialImage: initialImage))
    }
    var body: some View {
        ZStack {
            if let livePhoto = loader.snapshot?.livePhoto, let image = loader.snapshot?.image {
                ZoomyLivePhotoView(
                    livePhoto: livePhoto, placeholderImage: image, isDismissGestureEnabled: isDismissGestureEnabled,
                    onTapExit: onSingleTap, onDismissDragChanged: { onDismissDragChanged(item.id, $0) },
                    onDismissDragEnded: { onDismissDragEnded(item.id, $0, $1, $2) }
                ).ignoresSafeArea().onAppear { reportSnapshotIfNeeded() }
            } else if let liveVideoURL = loader.snapshot?.liveVideoFileURL, let image = loader.snapshot?.image {
                ZoomyLiveVideoView(
                    videoURL: liveVideoURL, placeholderImage: image, isDismissGestureEnabled: isDismissGestureEnabled,
                    onTapExit: onSingleTap, onLongPress: onLongPress,
                    onDismissDragChanged: { onDismissDragChanged(item.id, $0) },
                    onDismissDragEnded: { onDismissDragEnded(item.id, $0, $1, $2) }
                ).ignoresSafeArea().onAppear { reportSnapshotIfNeeded() }
            } else if let image = loader.snapshot?.image {
                ZoomyZoomableImageView(
                    image: image, isDismissGestureEnabled: isDismissGestureEnabled, onTapExit: onSingleTap,
                    onLongPress: onLongPress, onDismissDragChanged: { onDismissDragChanged(item.id, $0) },
                    onDismissDragEnded: { onDismissDragEnded(item.id, $0, $1, $2) }
                ).ignoresSafeArea().onAppear { reportSnapshotIfNeeded() }
            } else if loader.loadFailed {
                failureIndicator
            } else {
                GlassEffectContainer(spacing: 8) {
                    ProgressView().progressViewStyle(.circular).controlSize(.large).tint(.white).frame(
                        width: 76, height: 76
                    ).videoCoverBadgeForeground(opacity: 0).videoCoverBadgeBackground(style: .clear, in: Circle())
                        .allowsHitTesting(false).accessibilityLabel(loadsOriginalImage ? "正在加载原图" : "正在加载图片")
                }
            }
            if loader.isLoadingFinalMedia, loader.snapshot?.image != nil, !loadsOriginalImage {
                topTrailingCornerOverlay {
                    ProgressView().progressViewStyle(.circular).tint(.white).frame(width: 38, height: 38)
                        .videoCoverBadgeForeground(opacity: 0).videoCoverBadgeBackground(style: .clear, in: Circle())
                        .allowsHitTesting(false).accessibilityLabel(loadsOriginalImage ? "正在加载原图" : "正在加载图片")
                }
            } else if loader.loadFailed, loader.snapshot?.image != nil, !loadsOriginalImage {
                topTrailingCornerOverlay {
                    Button(action: retryLoading) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold)).frame(
                            width: 38, height: 38)
                    }.buttonStyle(.plain).biliLiquidGlassForeground(shadowOpacity: 0.34).biliGlassEffect(
                        tint: .black.opacity(0.24), interactive: true, in: Circle()
                    ).accessibilityLabel(loadsOriginalImage ? "重新加载原图" : "重新加载图片")
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).task(
            id:
                "\(item.displayURL?.absoluteString ?? item.id)|\(isSelected)|\(loadsOriginalImage)|\(retryRequestID)|\(originalRetryRequestID)"
        ) {
            guard isSelected, isPresented else {
                loader.cancel()
                return
            }
            if loadsOriginalImage { onOriginalLoadStateChanged(.loading) }
            await loader.load(
                item: item, targetPixelSize: effectiveTargetPixelSize, previewTargetPixelSize: targetPixelSize,
                marksOriginalQuality: loadsOriginalImage && !item.needsOriginalMedia)
            guard !Task.isCancelled else { return }
            if loadsOriginalImage { onOriginalLoadStateChanged(loader.loadFailed ? .failed : .idle) }
        }.onAppear { reportSnapshotIfNeeded() }.onChange(of: loader.snapshotVersion) { _, _ in reportSnapshotIfNeeded()
        }.onChange(of: isPresented) { _, presented in if !presented { loader.cancel() } }.onDisappear {
            loader.cancel()
        }
    }
    private func topTrailingCornerOverlay<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack {
            HStack {
                Spacer()
                content()
            }
            Spacer()
        }.padding(.top, 18).padding(.trailing, 16)
    }
    private var effectiveTargetPixelSize: Int {
        let initialAspectRatio = initialImage.flatMap {
            ($0.size.width > 0 && $0.size.height > 0) ? $0.size.width / $0.size.height : nil
        }
        let resolvedAspectRatio = item.resolvedAspectRatio ?? initialAspectRatio
        if loadsOriginalImage, !item.needsOriginalMedia {
            return ZoomyViewerImageSizing.originalTargetPixelSize(widthToHeightAspectRatio: resolvedAspectRatio)
        }
        return item.needsOriginalMedia
            ? ZoomyViewerImageSizing.targetPixelSize(
                baseTargetPixelSize: targetPixelSize, widthToHeightAspectRatio: resolvedAspectRatio) : targetPixelSize
    }
    private func reportSnapshotIfNeeded() {
        guard let snapshot = loader.snapshot, !item.needsOriginalMedia || snapshot.isFinal else { return }
        onMediaUpdated(item.id, snapshot)
    }
    private var failureIndicator: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.badge.exclamationmark").font(.system(size: 30, weight: .medium))
            Text("图片加载失败").font(.subheadline.weight(.semibold))
            Button(action: retryLoading) {
                Label("重新加载", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold)).padding(
                    .horizontal, 14
                ).frame(height: 38)
            }.buttonStyle(.plain).biliLiquidGlassForeground(shadowOpacity: 0.34).biliGlassEffect(
                tint: .black.opacity(0.24), interactive: true, in: Capsule())
        }.foregroundStyle(.primary).accessibilityElement(children: .contain)
    }
    private func retryLoading() {
        loader.prepareForRetry()
        retryRequestID &+= 1
    }
}

@MainActor private final class ZoomyViewerImageLoader: ObservableObject {
    @Published private(set) var snapshot: ZoomyViewerMediaSnapshot?
    @Published private(set) var snapshotVersion = 0
    @Published private(set) var isLoadingFinalMedia = false
    @Published private(set) var loadFailed = false
    private var task: Task<Void, Never>?
    private var loadGeneration = 0
    private var finalLoadIdentity: String?
    init(initialImage: UIImage?) { snapshot = initialImage.map { ZoomyViewerMediaSnapshot(image: $0, isFinal: false) } }
    func load(
        item: ZoomyImagePreviewItem, targetPixelSize: Int, previewTargetPixelSize: Int,
        marksOriginalQuality: Bool = false
    ) async {
        cancel()
        loadGeneration &+= 1
        let generation = loadGeneration
        guard let url = item.loadingURL(targetPixelSize: previewTargetPixelSize, requestsOriginal: marksOriginalQuality)
        else {
            isLoadingFinalMedia = false
            loadFailed = true
            return
        }
        let loadIdentity = "\(url.absoluteString)|\(targetPixelSize)|\(marksOriginalQuality)"
        if finalLoadIdentity == loadIdentity, snapshot?.isFinal == true {
            isLoadingFinalMedia = false
            loadFailed = false
            return
        }
        isLoadingFinalMedia = true
        loadFailed = false
        task = Task(priority: .userInitiated) { [weak self] in
            var loaded: ZoomyViewerMediaSnapshot?
            if item.isLiveImage, let liveVideoURL = item.liveVideoURL {
                loaded = await ZoomyViewerMediaLoader.loadLivePhoto(
                    imageURL: url, videoURL: liveVideoURL, targetPixelSize: targetPixelSize)
            } else if item.isAnimatedGIF {
                loaded = await ZoomyViewerMediaLoader.loadAnimatedGIF(url: url, targetPixelSize: targetPixelSize)
            } else {
                loaded = await ZoomyViewerMediaLoader.loadStaticImage(
                    url: url, targetPixelSize: targetPixelSize, decodePolicy: .highQualityViewer,
                    refinesLongImages: marksOriginalQuality)?.markingOriginalQuality(marksOriginalQuality)
                if url != item.displayURL { loaded = loaded?.replacingSourcePixelSize(item.originalPixelSize) }
            }
            guard !Task.isCancelled else { return }
            if let loaded {
                await MainActor.run {
                    guard self?.loadGeneration == generation else { return }
                    self?.setSnapshot(loaded, loadIdentity: loadIdentity)
                }
                return
            }
            let fallbackImage = await RemoteImageCache.shared.load(
                url: url, scale: 1, targetPixelSize: targetPixelSize, decodePolicy: .highQualityViewer)
            guard !Task.isCancelled else { return }
            guard let fallbackImage else {
                await MainActor.run {
                    guard self?.loadGeneration == generation else { return }
                    self?.isLoadingFinalMedia = false
                    self?.loadFailed = true
                }
                return
            }
            let downloadedSize = await RemoteImageCache.shared.sourcePixelSize(for: url)
            let sourceSize = url == item.displayURL ? downloadedSize : item.originalPixelSize
            await MainActor.run {
                guard self?.loadGeneration == generation else { return }
                self?.setSnapshot(
                    ZoomyViewerMediaSnapshot(
                        image: fallbackImage, isFinal: true, isOriginalQuality: marksOriginalQuality,
                        sourcePixelSize: sourceSize), loadIdentity: loadIdentity)
            }
        }
        await task?.value
    }
    func cancel() {
        task?.cancel()
        task = nil
        isLoadingFinalMedia = false
    }
    func prepareForRetry() {
        cancel()
        loadFailed = false
    }
    private func setSnapshot(_ snapshot: ZoomyViewerMediaSnapshot, loadIdentity: String) {
        let resolved = snapshot.preservingSharperDisplayImage(from: self.snapshot)
        self.snapshot = resolved
        snapshotVersion += 1
        loadFailed = false
        if resolved.isFinal {
            finalLoadIdentity = loadIdentity
            isLoadingFinalMedia = false
        }
    }
}

private struct ZoomyViewerMediaSnapshot {
    var image: UIImage?
    var imageFileURL, liveVideoFileURL: URL?
    var livePhoto: PHLivePhoto?
    var isAnimatedGIF, isLivePhoto, isFinal, isOriginalQuality: Bool
    var sourcePixelSize: CGSize?
    init(
        image: UIImage?, imageFileURL: URL? = nil, liveVideoFileURL: URL? = nil, livePhoto: PHLivePhoto? = nil,
        isAnimatedGIF: Bool = false, isLivePhoto: Bool = false, isFinal: Bool = true, isOriginalQuality: Bool = false,
        sourcePixelSize: CGSize? = nil
    ) {
        self.image = image
        self.imageFileURL = imageFileURL
        self.liveVideoFileURL = liveVideoFileURL
        self.livePhoto = livePhoto
        self.isAnimatedGIF = isAnimatedGIF
        self.isLivePhoto = isLivePhoto || liveVideoFileURL != nil
        self.isFinal = isFinal
        self.isOriginalQuality = isOriginalQuality
        self.sourcePixelSize = sourcePixelSize
    }
    func replacingImageFileURL(_ url: URL) -> Self {
        var copy = self
        copy.imageFileURL = url
        copy.isFinal = true
        return copy
    }
    func replacingSourcePixelSize(_ size: CGSize?) -> Self {
        var copy = self
        copy.sourcePixelSize = size
        return copy
    }
    func markingOriginalQuality(_ flag: Bool) -> Self {
        var copy = self
        copy.isOriginalQuality = flag
        return copy
    }
    func preservingSharperDisplayImage(from current: Self?) -> Self {
        guard !isAnimatedGIF, !isLivePhoto, let currentImage = current?.image, let image,
            ZoomyViewerImageQuality.shouldKeepCurrent(
                currentPixelSize: currentImage.zoomyPixelSize, candidatePixelSize: image.zoomyPixelSize)
        else { return self }
        var copy = self
        copy.image = currentImage
        return copy
    }
}

extension UIImage {
    var zoomyPixelSize: CGSize {
        if let cgImage { return CGSize(width: cgImage.width, height: cgImage.height) }
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

private struct ZoomySharePayload: Identifiable {
    let id = UUID()
    let activityItems: [Any]
}

private struct ZoomyActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]
    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}

private enum ZoomyShareItemBuilder {
    static func activityItems(snapshot: ZoomyViewerMediaSnapshot?, item: ZoomyImagePreviewItem) -> [Any] {
        guard let snapshot else { return item.displayURL.map { [$0] } ?? [] }
        if snapshot.isLivePhoto {
            let resources = [snapshot.imageFileURL, snapshot.liveVideoFileURL].compactMap(\.self)
            if !resources.isEmpty { return resources }
        }
        if let fileURL = snapshot.imageFileURL { return [fileURL] }
        if let image = snapshot.image { return [image] }
        return item.displayURL.map { [$0] } ?? []
    }
}

@MainActor enum ZoomyPhotoLibrarySaver {
    static func saveImage(_ image: UIImage) async -> Bool {
        guard await requestAddAuthorization() else { return false }
        return await performChanges { PHAssetChangeRequest.creationRequestForAsset(from: image) }
    }
    fileprivate static func save(_ snapshot: ZoomyViewerMediaSnapshot) async -> Bool {
        guard await requestAddAuthorization() else { return false }
        if snapshot.isLivePhoto, let imageFileURL = snapshot.imageFileURL, let videoFileURL = snapshot.liveVideoFileURL,
            await performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: imageFileURL, options: nil)
                request.addResource(with: .pairedVideo, fileURL: videoFileURL, options: nil)
            })
        {
            return true
        }
        if let fileURL = snapshot.imageFileURL,
            await performChanges({ PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL) })
        {
            return true
        }
        if let image = snapshot.image {
            return await performChanges { PHAssetChangeRequest.creationRequestForAsset(from: image) }
        }
        return false
    }
    private static func requestAddAuthorization() async -> Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .authorized, .limited: return true
        case .notDetermined:
            let status = await withCheckedContinuation { continuation in
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { continuation.resume(returning: $0) }
            }
            return status == .authorized || status == .limited
        default: return false
        }
    }
    private static func performChanges(_ changes: @escaping () -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges(changes) { success, _ in continuation.resume(returning: success) }
        }
    }
}

struct ZoomyAnimatedImageDecodeBudget: Equatable {
    let maximumFrameCount, maximumPixelSize, maximumDecodedPixels: Int
    static func current(targetPixelSize: Int) -> Self {
        let info = ProcessInfo.processInfo
        let isConstrained = info.isLowPowerModeEnabled || (info.thermalState != .nominal && info.thermalState != .fair)
        return make(targetPixelSize: targetPixelSize, isConstrained: isConstrained)
    }
    static func make(targetPixelSize: Int, isConstrained: Bool) -> Self {
        let target = max(targetPixelSize, 1)
        return isConstrained
            ? Self(maximumFrameCount: 14, maximumPixelSize: min(target, 900), maximumDecodedPixels: 9_000_000)
            : Self(maximumFrameCount: 24, maximumPixelSize: min(target, 1_280), maximumDecodedPixels: 18_000_000)
    }
    func sampledFrameIndices(frameCount: Int, maximumFrameCount: Int? = nil) -> [Int] {
        guard frameCount > 0 else { return [] }
        let selected = min(frameCount, max(maximumFrameCount ?? self.maximumFrameCount, 1))
        guard selected > 1 else { return [0] }
        guard selected < frameCount else { return Array(0..<frameCount) }
        return (0..<selected).map { $0 * (frameCount - 1) / (selected - 1) }
    }
}

nonisolated enum ZoomyTemporaryMediaMaintenance {
    static let temporaryDirectoryName = "ZoomyMedia"
    static let maximumTemporaryFileAge: TimeInterval = 24 * 60 * 60
    static let maximumTemporaryFileCount = 48
    static let maximumTemporaryFileBytes = 160 * 1_024 * 1_024
    static func defaultDirectory() -> URL {
        URL.temporaryDirectory.appending(path: temporaryDirectoryName, directoryHint: .isDirectory)
    }
    @discardableResult static func cleanupTemporaryFiles(
        in directory: URL? = nil, now: Date = Date(), maximumAge: TimeInterval = maximumTemporaryFileAge,
        maximumFileCount: Int = maximumTemporaryFileCount, maximumBytes: Int = maximumTemporaryFileBytes
    ) -> Int {
        let targetDirectory = directory ?? defaultDirectory()
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard
            let fileURLs = try? FileManager.default.contentsOfDirectory(
                at: targetDirectory, includingPropertiesForKeys: Array(keys))
        else { return 0 }
        let expirationDate = now.addingTimeInterval(-max(maximumAge, 0))
        var entries = fileURLs.compactMap { fileURL -> (url: URL, bytes: Int, date: Date)? in
            guard let values = try? fileURL.resourceValues(forKeys: keys), values.isRegularFile == true else {
                return nil
            }
            return (fileURL, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
        var removedCount = 0
        for entry in entries where entry.date < expirationDate {
            if (try? FileManager.default.removeItem(at: entry.url)) != nil { removedCount += 1 }
        }
        entries.removeAll { $0.date < expirationDate }
        entries.sort { $0.date > $1.date }
        var remainingCount = entries.count
        var remainingBytes = entries.reduce(0) { $0 + $1.bytes }
        let protectedCount = min(2, entries.count)
        for entry in entries.reversed() {
            guard remainingCount > protectedCount, remainingCount > maximumFileCount || remainingBytes > maximumBytes
            else { break }
            if (try? FileManager.default.removeItem(at: entry.url)) != nil { removedCount += 1 }
            remainingCount -= 1
            remainingBytes -= entry.bytes
        }
        return removedCount
    }
}

private enum ZoomyViewerMediaLoader {
    static func exportSnapshot(_ snapshot: ZoomyViewerMediaSnapshot?, for item: ZoomyImagePreviewItem) async
        -> ZoomyViewerMediaSnapshot?
    {
        if item.needsOriginalMedia { return snapshot?.isFinal == true ? snapshot : nil }
        if let snapshot, snapshot.isFinal, snapshot.imageFileURL != nil { return snapshot }
        guard let url = item.displayURL else { return snapshot?.isFinal == true ? snapshot : nil }
        do {
            let fileURL = try await downloadTemporaryFile(from: url, acceptsVideo: false, fallbackExtension: "jpg")
            return snapshot?.replacingImageFileURL(fileURL)
                ?? ZoomyViewerMediaSnapshot(image: nil, imageFileURL: fileURL, isFinal: true)
        } catch { return nil }
    }
    static func loadStaticImage(
        url: URL, targetPixelSize: Int, decodePolicy: RemoteImageDecodePolicy = .standard,
        refinesLongImages: Bool = true
    ) async -> ZoomyViewerMediaSnapshot? {
        let initialImage: UIImage
        if let cached = await RemoteImageCache.shared.image(
            for: url, scale: 1, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
        {
            initialImage = cached
        } else {
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard !Task.isCancelled,
                let loaded = await RemoteImageCache.shared.load(
                    url: url, scale: 1, targetPixelSize: targetPixelSize, decodePolicy: decodePolicy)
            else { return nil }
            initialImage = loaded
        }
        let sourcePixelSize = await RemoteImageCache.shared.sourcePixelSize(for: url)
        let aspectRatio =
            (initialImage.size.width > 0 && initialImage.size.height > 0)
            ? initialImage.size.width / initialImage.size.height : nil
        let refinedTarget = ZoomyViewerImageSizing.targetPixelSize(
            baseTargetPixelSize: targetPixelSize, widthToHeightAspectRatio: aspectRatio)
        guard refinesLongImages, refinedTarget > targetPixelSize, !Task.isCancelled,
            let refined = await RemoteImageCache.shared.load(
                url: url, scale: 1, targetPixelSize: refinedTarget, decodePolicy: decodePolicy)
        else { return ZoomyViewerMediaSnapshot(image: initialImage, isFinal: true, sourcePixelSize: sourcePixelSize) }
        return ZoomyViewerMediaSnapshot(image: refined, isFinal: true, sourcePixelSize: sourcePixelSize)
    }
    static func loadAnimatedGIF(url: URL, targetPixelSize: Int) async -> ZoomyViewerMediaSnapshot? {
        var fileURL: URL?
        do {
            let downloaded = try await downloadTemporaryFile(from: url, acceptsVideo: false, fallbackExtension: "gif")
            fileURL = downloaded
            try Task.checkCancellation()
            guard let image = animatedGIFImage(fileURL: downloaded, targetPixelSize: targetPixelSize) else {
                throw URLError(.cannotDecodeContentData)
            }
            try Task.checkCancellation()
            return ZoomyViewerMediaSnapshot(image: image, imageFileURL: downloaded, isAnimatedGIF: true, isFinal: true)
        } catch {
            if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
            return nil
        }
    }
    static func loadLivePhoto(imageURL: URL, videoURL: URL, targetPixelSize: Int) async -> ZoomyViewerMediaSnapshot? {
        var imageFileURL: URL?
        var videoFileURL: URL?
        do {
            async let imageDownload = downloadTemporaryFile(
                from: imageURL, acceptsVideo: false, fallbackExtension: "jpg")
            async let videoDownload = downloadTemporaryFile(
                from: videoURL, acceptsVideo: true, fallbackExtension: "mov")
            imageFileURL = try await imageDownload
            videoFileURL = try await videoDownload
            try Task.checkCancellation()
            guard let imageFileURL, let videoFileURL,
                let image = downsampledImage(fileURL: imageFileURL, targetPixelSize: targetPixelSize)
            else { throw URLError(.cannotDecodeContentData) }
            let livePhoto = await requestLivePhoto(
                imageFileURL: imageFileURL, videoFileURL: videoFileURL, placeholderImage: image)
            try Task.checkCancellation()
            return ZoomyViewerMediaSnapshot(
                image: image, imageFileURL: imageFileURL, liveVideoFileURL: videoFileURL, livePhoto: livePhoto,
                isLivePhoto: true, isFinal: true)
        } catch {
            if let imageFileURL { try? FileManager.default.removeItem(at: imageFileURL) }
            if let videoFileURL { try? FileManager.default.removeItem(at: videoFileURL) }
            guard !Task.isCancelled else { return nil }
            return await loadStaticImage(url: imageURL, targetPixelSize: targetPixelSize)
        }
    }
    private static func downloadTemporaryFile(from url: URL, acceptsVideo: Bool, fallbackExtension: String) async throws
        -> URL
    {
        var request = URLRequest(url: url)
        var headers = BiliURLSessionFactory.imageHeaders()
        if acceptsVideo { headers["Accept"] = "*/*" }
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        let (temporaryURL, response) = try await BiliURLSessionFactory.sharedMediaDownloadSession.download(for: request)
        if let response = response as? HTTPURLResponse, !(200..<300).contains(response.statusCode) {
            throw URLError(.badServerResponse)
        }
        try Task.checkCancellation()
        let directory = ZoomyTemporaryMediaMaintenance.defaultDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ZoomyTemporaryMediaMaintenance.cleanupTemporaryFiles(in: directory)
        let ext =
            ["gif", "jpg", "jpeg", "png", "heic", "heif", "webp", "mov", "mp4"].first {
                url.absoluteString.lowercased().contains(".\($0)")
            } ?? fallbackExtension
        let destination = directory.appending(path: "\(UUID().uuidString).\(ext)")
        try FileManager.default.moveItem(at: temporaryURL, to: destination)
        return destination
    }
    private static func animatedGIFImage(fileURL: URL, targetPixelSize: Int) -> UIImage? {
        guard let source = makeImageSource(fileURL: fileURL) else { return nil }
        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 1 else { return thumbnailImage(from: source, at: 0, maxPixelSize: targetPixelSize) }
        let budget = ZoomyAnimatedImageDecodeBudget.current(targetPixelSize: targetPixelSize)
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let srcW = max((props?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 1, 1)
        let srcH = max((props?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 1, 1)
        let maxDim = max(srcW, srcH, 1)
        let scale = min(1, Double(budget.maximumPixelSize) / maxDim)
        let pixelsPerFrame = max(Int((srcW * scale * srcH * scale).rounded(.up)), 1)
        let maxFrames = max(1, min(budget.maximumFrameCount, max(budget.maximumDecodedPixels / pixelsPerFrame, 1)))
        let selectedFrameIndices = Set(budget.sampledFrameIndices(frameCount: frameCount, maximumFrameCount: maxFrames))
        let maxPixelSize = max(1, min(budget.maximumPixelSize, Int(maxDim)))
        var frames: [UIImage] = []
        var duration: TimeInterval = 0
        for index in 0..<frameCount {
            let gifProps =
                (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])?[
                    kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay =
                (gifProps?[kCGImagePropertyGIFUnclampedDelayTime] as? TimeInterval)
                ?? (gifProps?[kCGImagePropertyGIFDelayTime] as? TimeInterval) ?? 0.08
            duration += max(delay, 0.02)
            guard selectedFrameIndices.contains(index), !Task.isCancelled else { continue }
            if let frame = autoreleasepool(invoking: {
                thumbnailImage(from: source, at: index, maxPixelSize: maxPixelSize)
            }) {
                frames.append(frame)
            }
        }
        guard !Task.isCancelled else { return nil }
        return frames.count > 1
            ? UIImage.animatedImage(with: frames, duration: max(duration, Double(frames.count) * 0.08)) : frames.first
    }
    private static func downsampledImage(fileURL: URL, targetPixelSize: Int) -> UIImage? {
        makeImageSource(fileURL: fileURL).flatMap { thumbnailImage(from: $0, at: 0, maxPixelSize: targetPixelSize) }
    }
    private static func makeImageSource(fileURL: URL) -> CGImageSource? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: false]
        return CGImageSourceCreateWithURL(fileURL as CFURL, opts as CFDictionary)
    }
    private static func thumbnailImage(from source: CGImageSource, at index: Int, maxPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(maxPixelSize, 1),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary).map {
            UIImage(cgImage: $0, scale: 1, orientation: .up)
        }
    }
    private static func requestLivePhoto(imageFileURL: URL, videoFileURL: URL, placeholderImage: UIImage?) async
        -> PHLivePhoto?
    {
        await withCheckedContinuation { continuation in
            var didResume = false
            PHLivePhoto.request(
                withResourceFileURLs: [imageFileURL, videoFileURL], placeholderImage: placeholderImage,
                targetSize: .zero, contentMode: .aspectFit
            ) { livePhoto, info in
                _ = info[PHLivePhotoInfoIsDegradedKey]
                guard !didResume else { return }
                didResume = true
                continuation.resume(returning: livePhoto)
            }
        }
    }
}

private struct ZoomyViewerPageControl: UIViewRepresentable {
    let numberOfPages, currentPage: Int
    func makeUIView(context _: Context) -> UIPageControl {
        let control = UIPageControl()
        control.isUserInteractionEnabled = false
        control.allowsContinuousInteraction = false
        control.backgroundStyle = .minimal
        return control
    }
    func updateUIView(_ control: UIPageControl, context _: Context) {
        control.numberOfPages = numberOfPages
        control.currentPage = min(max(currentPage, 0), max(numberOfPages - 1, 0))
        control.isHidden = numberOfPages <= 1
        control.currentPageIndicatorTintColor = .label
        control.pageIndicatorTintColor = UIColor.label.withAlphaComponent(0.36)
    }
}

private final class ZoomyDismissPanGestureController: NSObject, UIGestureRecognizerDelegate {
    var canBegin: () -> Bool = { false }
    var onChanged: (CGPoint) -> Void = { _ in }
    var onEnded: (CGPoint, CGPoint, Bool) -> Void = { _, _, _ in }
    private lazy var recognizer: UIPanGestureRecognizer = {
        let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        recognizer.maximumNumberOfTouches = 1
        recognizer.cancelsTouchesInView = true
        recognizer.delegate = self
        return recognizer
    }()
    private var prioritizedRecognizers = Set<ObjectIdentifier>()
    func install(on view: UIView) {
        guard recognizer.view !== view else { return }
        recognizer.view?.removeGestureRecognizer(recognizer)
        view.addGestureRecognizer(recognizer)
        if let scrollView = view as? UIScrollView { prioritize(over: scrollView.panGestureRecognizer) }
    }
    func prioritizeAncestorPanGestures(from view: UIView) {
        var ancestor = view.superview
        while let current = ancestor {
            if let scrollView = current as? UIScrollView { prioritize(over: scrollView.panGestureRecognizer) }
            ancestor = current.superview
        }
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === recognizer, canBegin() else { return false }
        let velocity = recognizer.velocity(in: recognizer.view)
        return ZoomyViewerDismissGesturePolicy.isDownwardVerticalPull(CGSize(width: velocity.x, height: velocity.y))
    }
    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
        false
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool { gestureRecognizer === recognizer && otherGestureRecognizer is UIPanGestureRecognizer }
    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let raw = recognizer.translation(in: recognizer.view)
        let translation = CGPoint(x: raw.x, y: max(raw.y, 0))
        switch recognizer.state {
        case .began, .changed: onChanged(translation)
        case .ended: onEnded(translation, recognizer.velocity(in: recognizer.view), false)
        case .cancelled, .failed: onEnded(translation, .zero, true)
        case .possible: break
        @unknown default: onEnded(translation, .zero, true)
        }
    }
    private func prioritize(over other: UIGestureRecognizer) {
        guard other !== recognizer, recognizer.state == .possible, other.state == .possible,
            prioritizedRecognizers.insert(ObjectIdentifier(other)).inserted
        else { return }
        other.require(toFail: recognizer)
    }
}

extension UIScrollView {
    fileprivate func configureZoomyScrollDefaults(delegate: UIScrollViewDelegate) {
        backgroundColor = .clear
        isOpaque = false
        self.delegate = delegate
        minimumZoomScale = 1
        maximumZoomScale = 5
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        topEdgeEffect.isHidden = true
        bottomEdgeEffect.isHidden = true
        leftEdgeEffect.isHidden = true
        rightEdgeEffect.isHidden = true
    }
    fileprivate func toggleZoomyDoubleTapZoom(in targetView: UIView, recognizer: UITapGestureRecognizer) {
        let targetScale =
            zoomScale <= minimumZoomScale + 0.01
            ? min(maximumZoomScale, max(minimumZoomScale * 2.4, 2.4)) : minimumZoomScale
        if targetScale <= minimumZoomScale + 0.01 {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let center = recognizer.location(in: targetView)
            let w = bounds.width / targetScale
            let h = bounds.height / targetScale
            zoom(to: CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h), animated: true)
        }
    }
}

private struct ZoomyLiveVideoView: UIViewRepresentable {
    let videoURL: URL
    let placeholderImage: UIImage
    let isDismissGestureEnabled: Bool
    let onTapExit, onLongPress: () -> Void
    let onDismissDragChanged: (CGPoint) -> Void
    let onDismissDragEnded: (CGPoint, CGPoint, Bool) -> Void
    func makeUIView(context _: Context) -> ZoomyLiveVideoHostView {
        let view = ZoomyLiveVideoHostView()
        updateUIView(view)
        return view
    }
    func updateUIView(_ view: ZoomyLiveVideoHostView, context _: Context) { updateUIView(view) }
    private func updateUIView(_ view: ZoomyLiveVideoHostView) {
        view.isDismissGestureEnabled = isDismissGestureEnabled
        view.onTapExit = onTapExit
        view.onLongPress = onLongPress
        view.onDismissDragChanged = onDismissDragChanged
        view.onDismissDragEnded = onDismissDragEnded
        view.setVideo(url: videoURL, placeholderImage: placeholderImage)
    }
}

private final class ZoomyLiveVideoHostView: UIView, UIGestureRecognizerDelegate {
    var isDismissGestureEnabled = false
    var onTapExit, onLongPress: (() -> Void)?
    var onDismissDragChanged: ((CGPoint) -> Void)?
    var onDismissDragEnded: ((CGPoint, CGPoint, Bool) -> Void)?
    private let playerLayer = AVPlayerLayer()
    private var player: AVPlayer?
    private var currentURL: URL?
    nonisolated(unsafe) private var endObserver: NSObjectProtocol?
    private lazy var dismissPanController: ZoomyDismissPanGestureController = {
        let controller = ZoomyDismissPanGestureController()
        controller.canBegin = { [weak self] in self?.isDismissGestureEnabled == true }
        controller.onChanged = { [weak self] in self?.onDismissDragChanged?($0) }
        controller.onEnded = { [weak self] in self?.onDismissDragEnded?($0, $1, $2) }
        return controller
    }()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = UIColor.clear.cgColor
        layer.addSublayer(playerLayer)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.delegate = self
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.5
        longPress.delegate = self
        tap.require(toFail: longPress)
        addGestureRecognizer(longPress)
        addGestureRecognizer(tap)
        dismissPanController.install(on: self)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        player?.pause()
    }
    func setVideo(url: URL, placeholderImage _: UIImage) {
        guard currentURL != url else {
            if player?.rate == 0 { player?.play() }
            return
        }
        currentURL = url
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        let player = AVPlayer(url: url)
        player.isMuted = true
        player.actionAtItemEnd = .none
        self.player = player
        playerLayer.player = player
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main
        ) { [player] _ in player.seek(to: .zero) { _ in player.play() } }
        player.play()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
        dismissPanController.prioritizeAncestorPanGestures(from: self)
    }
    @objc private func handleTap() { onTapExit?() }
    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began { onLongPress?() }
    }
}

private class ZoomyScrollableHostBaseView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    var isDismissGestureEnabled = false
    var onTapExit: (() -> Void)?
    var onDismissDragChanged: ((CGPoint) -> Void)?
    var onDismissDragEnded: ((CGPoint, CGPoint, Bool) -> Void)?
    let scrollView = UIScrollView()
    var lastLayoutSize: CGSize = .zero
    lazy var dismissPanController: ZoomyDismissPanGestureController = {
        let controller = ZoomyDismissPanGestureController()
        controller.canBegin = { [weak self] in self?.canBeginDismissGesture() ?? false }
        controller.onChanged = { [weak self] in self?.onDismissDragChanged?($0) }
        controller.onEnded = { [weak self] in self?.onDismissDragEnded?($0, $1, $2) }
        return controller
    }()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        scrollView.configureZoomyScrollDefaults(delegate: self)
        addSubview(scrollView)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        tap.delegate = self
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        tap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(doubleTap)
        scrollView.addGestureRecognizer(tap)
        dismissPanController.install(on: scrollView)
    }
    required init?(coder: NSCoder) { fatalError() }
    var zoomTargetView: UIView { self }
    var canDoubleTapZoom: Bool { true }
    var bottomInsetOverride: CGFloat? { nil }
    func canBeginDismissGesture() -> Bool {
        isDismissGestureEnabled && scrollView.zoomScale <= scrollView.minimumZoomScale + 0.01
    }
    func viewForZooming(in _: UIScrollView) -> UIView? { zoomTargetView }
    func scrollViewDidZoom(_: UIScrollView) { centerZoomContent() }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool { gestureRecognizer is UITapGestureRecognizer || otherGestureRecognizer is UITapGestureRecognizer }
    @objc private func handleSingleTap() { onTapExit?() }
    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        if canDoubleTapZoom { scrollView.toggleZoomyDoubleTapZoom(in: zoomTargetView, recognizer: recognizer) }
    }
    func centerZoomContent() {
        let h = max((bounds.width - scrollView.contentSize.width) * 0.5, 0)
        let v = max((bounds.height - scrollView.contentSize.height) * 0.5, 0)
        scrollView.contentInset = UIEdgeInsets(top: v, left: h, bottom: bottomInsetOverride ?? v, right: h)
    }
}

private struct ZoomyLivePhotoView: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    let placeholderImage: UIImage
    let isDismissGestureEnabled: Bool
    let onTapExit: () -> Void
    let onDismissDragChanged: (CGPoint) -> Void
    let onDismissDragEnded: (CGPoint, CGPoint, Bool) -> Void
    func makeUIView(context _: Context) -> ZoomyLivePhotoHostView { ZoomyLivePhotoHostView() }
    func updateUIView(_ view: ZoomyLivePhotoHostView, context _: Context) {
        view.isDismissGestureEnabled = isDismissGestureEnabled
        view.onTapExit = onTapExit
        view.onDismissDragChanged = onDismissDragChanged
        view.onDismissDragEnded = onDismissDragEnded
        view.setLivePhoto(livePhoto, placeholderImage: placeholderImage)
    }
}

private final class ZoomyLivePhotoHostView: ZoomyScrollableHostBaseView {
    private let livePhotoView = PHLivePhotoView()
    private var currentLivePhotoIdentifier: ObjectIdentifier?
    private var placeholderImageSize: CGSize = .zero
    override var zoomTargetView: UIView { livePhotoView }
    override init(frame: CGRect) {
        super.init(frame: frame)
        livePhotoView.backgroundColor = .clear
        livePhotoView.contentMode = .scaleAspectFit
        livePhotoView.isMuted = true
        scrollView.addSubview(livePhotoView)
    }
    required init?(coder: NSCoder) { fatalError() }
    func setLivePhoto(_ livePhoto: PHLivePhoto, placeholderImage: UIImage) {
        let identifier = ObjectIdentifier(livePhoto)
        guard currentLivePhotoIdentifier != identifier else { return }
        currentLivePhotoIdentifier = identifier
        placeholderImageSize = placeholderImage.size
        livePhotoView.livePhoto = livePhoto
        resetZoomLayout()
        livePhotoView.startPlayback(with: .full)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        dismissPanController.prioritizeAncestorPanGestures(from: self)
        scrollView.frame = bounds
        guard bounds.size != lastLayoutSize else {
            centerZoomContent()
            return
        }
        lastLayoutSize = bounds.size
        resetZoomLayout()
    }
    private func resetZoomLayout() {
        guard bounds.width > 1, bounds.height > 1, placeholderImageSize.width > 0, placeholderImageSize.height > 0
        else { return }
        scrollView.zoomScale = 1
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        let scale = min(bounds.width / placeholderImageSize.width, bounds.height / placeholderImageSize.height)
        let fittedSize = CGSize(width: placeholderImageSize.width * scale, height: placeholderImageSize.height * scale)
        livePhotoView.frame = CGRect(origin: .zero, size: fittedSize)
        scrollView.contentSize = fittedSize
        centerZoomContent()
    }
}

private struct ZoomyZoomableImageView: UIViewRepresentable {
    let image: UIImage
    let isDismissGestureEnabled: Bool
    let onTapExit, onLongPress: () -> Void
    let onDismissDragChanged: (CGPoint) -> Void
    let onDismissDragEnded: (CGPoint, CGPoint, Bool) -> Void
    func makeUIView(context _: Context) -> ZoomyZoomableImageHostView { ZoomyZoomableImageHostView() }
    func updateUIView(_ view: ZoomyZoomableImageHostView, context _: Context) {
        view.isDismissGestureEnabled = isDismissGestureEnabled
        view.onTapExit = onTapExit
        view.onLongPress = onLongPress
        view.onDismissDragChanged = onDismissDragChanged
        view.onDismissDragEnded = onDismissDragEnded
        view.setImage(image)
    }
}

private final class ZoomyZoomableImageHostView: ZoomyScrollableHostBaseView {
    var onLongPress: (() -> Void)?
    private let imageView = UIImageView()
    private var currentImageIdentifier: ObjectIdentifier?
    private var usesLongImageScrolling = false
    override var zoomTargetView: UIView { imageView }
    override var canDoubleTapZoom: Bool { imageView.image != nil }
    override var bottomInsetOverride: CGFloat? { usesLongImageScrolling ? 96 : nil }
    override func canBeginDismissGesture() -> Bool {
        isDismissGestureEnabled
            && ZoomyViewerInteractionPolicy.canBeginDismiss(
                usesLongImageScrolling: usesLongImageScrolling, zoomScale: scrollView.zoomScale,
                minimumZoomScale: scrollView.minimumZoomScale, contentOffsetY: scrollView.contentOffset.y,
                topContentInset: scrollView.contentInset.top)
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollView.isDirectionalLockEnabled = true
        imageView.backgroundColor = .clear
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = false
        scrollView.addSubview(imageView)
    }
    required init?(coder: NSCoder) { fatalError() }
    func setImage(_ image: UIImage) {
        let identifier = ObjectIdentifier(image)
        guard currentImageIdentifier != identifier else { return }
        let previousImage = imageView.image
        let viewport = captureViewport(viewportSize: bounds.size)
        currentImageIdentifier = identifier
        imageView.image = image
        if image.images != nil { imageView.startAnimating() }
        resetZoomLayout()
        if let viewport, let previousImage, aspectRatiosAreCompatible(previousImage.size, image.size) {
            restoreViewport(viewport)
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        dismissPanController.prioritizeAncestorPanGestures(from: self)
        let previousLayoutSize = lastLayoutSize
        let viewport =
            previousLayoutSize != .zero && bounds.size != previousLayoutSize
            ? captureViewport(viewportSize: previousLayoutSize) : nil
        scrollView.frame = bounds
        guard bounds.size != lastLayoutSize else {
            centerZoomContent()
            return
        }
        lastLayoutSize = bounds.size
        resetZoomLayout()
        if let viewport { restoreViewport(viewport) }
    }
    private func resetZoomLayout() {
        guard let image = imageView.image, bounds.width > 1, bounds.height > 1, image.size.width > 0,
            image.size.height > 0
        else { return }
        scrollView.zoomScale = 1
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        let layout = ZoomyViewerImageSizing.initialLayout(imageSize: image.size, boundsSize: bounds.size)
        usesLongImageScrolling = layout.usesLongImageScrolling
        scrollView.alwaysBounceVertical = usesLongImageScrolling
        imageView.frame = CGRect(origin: .zero, size: layout.contentSize)
        scrollView.contentSize = layout.contentSize
        centerZoomContent()
        scrollView.setContentOffset(
            CGPoint(x: -scrollView.contentInset.left, y: -scrollView.contentInset.top), animated: false)
    }
    private struct ViewportSnapshot {
        let zoomScale: CGFloat
        let normalizedCenter: CGPoint
    }
    private func captureViewport(viewportSize: CGSize) -> ViewportSnapshot? {
        guard imageView.image != nil, imageView.bounds.width > 0, imageView.bounds.height > 0, viewportSize.width > 0,
            viewportSize.height > 0
        else { return nil }
        let center = imageView.convert(CGPoint(x: viewportSize.width * 0.5, y: viewportSize.height * 0.5), from: self)
        return ViewportSnapshot(
            zoomScale: scrollView.zoomScale,
            normalizedCenter: CGPoint(
                x: min(max(center.x / imageView.bounds.width, 0), 1),
                y: min(max(center.y / imageView.bounds.height, 0), 1)))
    }
    private func restoreViewport(_ viewport: ViewportSnapshot) {
        let targetScale = min(max(viewport.zoomScale, scrollView.minimumZoomScale), scrollView.maximumZoomScale)
        scrollView.setZoomScale(targetScale, animated: false)
        layoutIfNeeded()
        let scrollPoint = imageView.convert(
            CGPoint(
                x: imageView.bounds.width * viewport.normalizedCenter.x,
                y: imageView.bounds.height * viewport.normalizedCenter.y), to: scrollView)
        let proposed = CGPoint(
            x: scrollPoint.x - scrollView.bounds.width * 0.5, y: scrollPoint.y - scrollView.bounds.height * 0.5)
        let minX = -scrollView.contentInset.left
        let minY = -scrollView.contentInset.top
        let maxX = max(minX, scrollView.contentSize.width - scrollView.bounds.width + scrollView.contentInset.right)
        let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
        scrollView.setContentOffset(
            CGPoint(x: min(max(proposed.x, minX), maxX), y: min(max(proposed.y, minY), maxY)), animated: false)
    }
    private func aspectRatiosAreCompatible(_ lhs: CGSize, _ rhs: CGSize) -> Bool {
        guard lhs.width > 0, lhs.height > 0, rhs.width > 0, rhs.height > 0 else { return false }
        let lhsRatio = lhs.width / lhs.height
        let rhsRatio = rhs.width / rhs.height
        return abs(lhsRatio - rhsRatio) / max(lhsRatio, rhsRatio) < 0.04
    }
}

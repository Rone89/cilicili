import Combine
import SwiftUI
import UIKit

// MARK: - Unified Pure UIKit Table View Host for Replies Sheet & Dialog Page

@MainActor
final class VideoDetailCommentThreadTableView: UITableView {
    var onWidthChange: ((CGFloat) -> Void)?
    private var lastWidth: CGFloat = 0
    private var lastDisplayScale: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 10, abs(bounds.width - lastWidth) > 0.5 || traitCollection.displayScale != lastDisplayScale {
            lastWidth = bounds.width
            lastDisplayScale = traitCollection.displayScale
            onWidthChange?(bounds.width)
        }
    }
}

@MainActor
struct VideoDetailCommentThreadTableViewHost: UIViewRepresentable {
    enum ContentMode {
        case replies(
            rootComment: Comment,
            snapshot: VideoDetailCommentThreadRepliesSnapshot,
            totalReplyCount: Int,
            selectedSort: CommentSort,
            isTreeMode: Bool,
            isLoadingAllForTree: Bool,
            treeProgress: Double,
            treeNodes: [CommentReplyTreeNode],
            collapsedNodeIDs: Set<Int>,
            highlightedReplyID: Int?,
            anchorHighlightTrigger: Int,
            focusedNodeID: Int?,
            focusScrollRevision: Int,
            scrollTargetID: Int?,
            scrollRequestToken: Int,
            scrollAnimated: Bool,
            selectSort: (CommentSort) -> Void,
            showDialog: (Comment) -> Void,
            onToggleCollapse: (Int) -> Void,
            onFocusParent: (CommentReplyTreeNode) -> Void,
            reload: () -> Void,
            loadMore: () -> Void,
            loadFolded: () -> Void)
        case dialog(
            rootComment: Comment,
            focusReply: Comment,
            snapshot: VideoDetailCommentThreadDialogSnapshot,
            scrollTargetID: Int?,
            scrollRequestToken: Int,
            scrollAnimated: Bool,
            reload: () -> Void,
            loadMore: () -> Void)
    }

    let mode: ContentMode
    let horizontalPadding: CGFloat
    let cellEnvironment: VideoDetailCommentThreadCellEnvironment
    var accessibilityIdentifier: String? = nil

    func makeCoordinator() -> Coordinator { Coordinator(props: self) }

    func makeUIView(context: Context) -> VideoDetailCommentThreadTableView {
        let tableView = VideoDetailCommentThreadTableView(frame: .zero, style: .plain)
        tableView.accessibilityIdentifier = accessibilityIdentifier
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 96
        tableView.sectionHeaderHeight = 0
        tableView.sectionFooterHeight = 0
        tableView.contentInsetAdjustmentBehavior = .automatic
        tableView.alwaysBounceVertical = true
        tableView.showsVerticalScrollIndicator = true
        tableView.showsHorizontalScrollIndicator = false
        tableView.keyboardDismissMode = .onDrag
        tableView.topEdgeEffect.style = .soft
        tableView.topEdgeEffect.isHidden = false
        tableView.delegate = context.coordinator
        tableView.prefetchDataSource = context.coordinator
        context.coordinator.attach(to: tableView)
        return tableView
    }

    func updateUIView(_ tableView: VideoDetailCommentThreadTableView, context: Context) {
        context.coordinator.update(props: self)
    }

    static func dismantleUIView(_ tableView: VideoDetailCommentThreadTableView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, UITableViewDelegate, UITableViewDataSourcePrefetching {
        nonisolated enum Item: Hashable {
            case rootComment
            case sectionBand
            case repliesHeader
            case dialogHeader
            case treeFlatHint
            case loading
            case empty
            case error(String)
            case reply(Int)
            case treeNode(Int)
            case dialogReply(Int)
            case footerLoading
            case footerError(String)
            case footerExpand(isFolded: Bool)
        }

        private enum ReuseID {
            static let comment = "thread.comment.cell"
            static let band = "thread.band.cell"
            static let header = "thread.header.cell"
            static let hint = "thread.hint.cell"
            static let skeleton = "thread.skeleton.cell"
            static let empty = "thread.empty.cell"
            static let error = "thread.error.cell"
            static let footer = "thread.footer.cell"
        }

        private var props: VideoDetailCommentThreadTableViewHost
        private weak var tableView: VideoDetailCommentThreadTableView?
        private var dataSource: UITableViewDiffableDataSource<Int, Item>?
        private var likeCancellable, translationCancellable: AnyCancellable?
        private let mediaPrefetcher = VideoDetailCommentMediaPrefetcher()
        private var suppressionScopeID = UUID()
        private var lastScrollPhase: ScrollPhase = .idle

        private var rowInputsByItem: [Item: VideoDetailCommentThreadRowInput] = [:]
        private var treeNodesByID: [Int: CommentReplyTreeNode] = [:]
        private var measuredLayouts: [Item: VideoDetailCommentThreadMeasuredLayout] = [:]
        private var measuredHeights: [Item: CGFloat] = [:]
        private var typographyCache: VideoDetailCommentNativeTypographyCache?
        private var lastWidth: CGFloat = 0
        private var cachedLongPressActionsEnabled = false
        private var cachedInteractionAccountScope = "guest"
        private var lastHeaderSignature: VideoDetailCommentThreadHeaderNativeCell.Mode?
        private var lastFooterSignature: String?
        private var lastAppliedScrollToken: Int = -1
        private var pendingScrollTarget: (item: Item, animated: Bool)?
        private var lastAutoLoadMoreReplyCount: Int?
        private var lastAutoLoadFoldedOffset: String?

        init(props: VideoDetailCommentThreadTableViewHost) {
            self.props = props
            super.init()
        }

        func attach(to tableView: VideoDetailCommentThreadTableView) {
            self.tableView = tableView
            tableView.register(VideoDetailCommentThreadItemNativeTableViewCell.self, forCellReuseIdentifier: ReuseID.comment)
            tableView.register(VideoDetailCommentThreadBandNativeCell.self, forCellReuseIdentifier: ReuseID.band)
            tableView.register(VideoDetailCommentThreadHeaderNativeCell.self, forCellReuseIdentifier: ReuseID.header)
            tableView.register(VideoDetailCommentThreadHintNativeCell.self, forCellReuseIdentifier: ReuseID.hint)
            tableView.register(VideoDetailCommentSkeletonNativeTableViewCell.self, forCellReuseIdentifier: ReuseID.skeleton)
            tableView.register(VideoDetailCommentThreadEmptyNativeCell.self, forCellReuseIdentifier: ReuseID.empty)
            tableView.register(VideoDetailCommentThreadErrorNativeCell.self, forCellReuseIdentifier: ReuseID.error)
            tableView.register(VideoDetailCommentThreadFooterNativeCell.self, forCellReuseIdentifier: ReuseID.footer)

            tableView.onWidthChange = { [weak self] width in
                self?.handleWidthChange(width)
            }

            let ds = UITableViewDiffableDataSource<Int, Item>(tableView: tableView) {
                [weak self] tableView, indexPath, item in
                guard let self else { return nil }
                return self.dequeueAndConfigureCell(in: tableView, at: indexPath, for: item)
            }
            self.dataSource = ds

            likeCancellable = CommentLikeStateStore.shared.didChange.sink { [weak self] change in
                self?.handleExternalLikeStateChange(key: change.key, state: change.state)
            }
            translationCancellable = CommentTranslationStore.shared.translationToggledPublisher
                .merge(with: CommentTranslationStore.shared.entryChangedPublisher)
                .sink { [weak self] rpid in
                    self?.invalidateAndReloadTranslation(rpid: rpid)
                }

            refreshInteractionContextCache()
            applySnapshot(reloadData: true)
        }

        func update(props: VideoDetailCommentThreadTableViewHost) {
            let paddingChanged = abs(self.props.horizontalPadding - props.horizontalPadding) > 0.5
            let tintChanged = self.props.cellEnvironment.appTintColor != props.cellEnvironment.appTintColor
            let ownerChanged = self.props.cellEnvironment.ownerMID != props.cellEnvironment.ownerMID
            self.props = props
            if paddingChanged { mediaPrefetcher.cancel() }
            refreshInteractionContextCache()
            if paddingChanged || tintChanged || ownerChanged {
                measuredLayouts.removeAll()
                measuredHeights.removeAll()
                applySnapshot(reloadData: true)
            } else {
                applySnapshot(reloadData: false)
            }
            if paddingChanged, let items = dataSource?.snapshot().itemIdentifiers {
                preheatViewportMedia(items: items)
            }
        }

        func detach() {
            likeCancellable?.cancel()
            likeCancellable = nil
            translationCancellable?.cancel()
            translationCancellable = nil
            mediaPrefetcher.cancel()
            tableView?.onWidthChange = nil
            tableView?.delegate = nil
            tableView?.prefetchDataSource = nil
            let scope = suppressionScopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(false, for: scope) }
        }

        private func refreshInteractionContextCache() {
            cachedLongPressActionsEnabled = UserDefaults.standard.bool(
                forKey: CommentInteractionSettings.longPressActionsEnabledKey)
            let snap = props.cellEnvironment.dependencies.sessionStore.credentialSnapshot(
                for: .interaction, multiAccountEnabled: props.cellEnvironment.libraryStore.multiAccountEnabled)
            cachedInteractionAccountScope = snap.accountMID.map(String.init) ?? "guest"
        }

        private func handleWidthChange(_ width: CGFloat) {
            lastWidth = width
            measuredLayouts.removeAll()
            measuredHeights.removeAll()
            tableView?.reloadData()
            if mediaPrefetcher.needsGeometryUpdate(
                tableWidth: width, horizontalPadding: props.horizontalPadding,
                contentLeadingOffset: CommentRowMetrics.subReplyContentLeadingOffset, displayScale: currentDisplayScale())
            {
                mediaPrefetcher.cancel()
                if let items = dataSource?.snapshot().itemIdentifiers { preheatViewportMedia(items: items) }
            }
            performPendingScrollIfPossible()
        }

        private func currentContentSizeCategory() -> UIContentSizeCategory {
            tableView?.traitCollection.preferredContentSizeCategory
                ?? UIApplication.shared.preferredContentSizeCategory
        }

        private func currentDisplayScale() -> CGFloat {
            let scale = tableView?.traitCollection.displayScale ?? 0
            return scale > 0 ? scale : 3
        }

        private func currentTypographyCache() -> VideoDetailCommentNativeTypographyCache {
            let category = currentContentSizeCategory()
            if let existing = typographyCache, existing.contentSizeCategory == category { return existing }
            let created = VideoDetailCommentNativeTypographyCache(contentSizeCategory: category)
            typographyCache = created
            return created
        }

        private func handleExternalLikeStateChange(key: CommentLikeEntryKey, state: CommentLikeDisplayState) {
            guard let dataSource, let tableView else { return }
            let candidates: [Item] = [.rootComment, .reply(key.rpid), .treeNode(key.rpid), .dialogReply(key.rpid)]
            for item in candidates {
                guard let indexPath = dataSource.indexPath(for: item),
                    let cell = tableView.cellForRow(at: indexPath) as? VideoDetailCommentThreadItemNativeTableViewCell
                else { continue }
                cell.applyExternalLikeStateChange(key: key, state: state)
            }
        }

        private func handleThreadEmotesLoaded(for item: Item) {
            let previousHeight = measuredHeights[item]
            measuredLayouts.removeValue(forKey: item)
            measuredHeights.removeValue(forKey: item)
            guard let tableView, tableView.bounds.width > 10,
                let updated = measureLayoutIfNeeded(for: item, width: tableView.bounds.width)
            else { return }
            if let previousHeight, abs(previousHeight - updated.totalHeight) > 0.5 {
                UIView.performWithoutAnimation {
                    tableView.beginUpdates()
                    tableView.endUpdates()
                }
            }
        }

        private func invalidateAndReloadTranslation(rpid: Int) {
            guard let dataSource, let tableView else { return }
            let candidates: [Item] = [.rootComment, .reply(rpid), .treeNode(rpid), .dialogReply(rpid)]
            var targets: [Item] = []
            for item in candidates {
                guard let input = rowInputsByItem[item], input.comment.rpid == rpid,
                    dataSource.indexPath(for: item) != nil
                else { continue }
                measuredLayouts.removeValue(forKey: item)
                measuredHeights.removeValue(forKey: item)
                targets.append(item)
            }
            guard !targets.isEmpty else { return }
            var snapshot = dataSource.snapshot()
            snapshot.reloadItems(targets)
            dataSource.apply(snapshot, animatingDifferences: false)
            UIView.performWithoutAnimation {
                tableView.beginUpdates()
                tableView.endUpdates()
            }
        }

        private func buildItemsAndInputs() -> (
            items: [Item],
            rowInputs: [Item: VideoDetailCommentThreadRowInput],
            treeNodes: [Int: CommentReplyTreeNode],
            headerMode: VideoDetailCommentThreadHeaderNativeCell.Mode?,
            footerSignature: String?,
            scrollRequest: (targetID: Int, token: Int, animated: Bool)?
        ) {
            var items: [Item] = []
            var inputs: [Item: VideoDetailCommentThreadRowInput] = [:]
            var treeMap: [Int: CommentReplyTreeNode] = [:]
            var headerMode: VideoDetailCommentThreadHeaderNativeCell.Mode?
            var footerSig: String?
            var scrollReq: (Int, Int, Bool)?

            switch props.mode {
            case .replies(
                let rootComment, let snapshot, let totalReplyCount, let selectedSort, let isTreeMode,
                let isLoadingAllForTree, let treeProgress, let treeNodes, let collapsedNodeIDs,
                let highlightedReplyID, let anchorHighlightTrigger, let focusedNodeID, let focusScrollRevision,
                let scrollTargetID, let scrollRequestToken, let scrollAnimated, _, _, _, _, _, _, _):
                let rootDisplay = VideoDetailCommentDisplayModel(comment: rootComment)
                items.append(.rootComment)
                inputs[.rootComment] = VideoDetailCommentThreadRowInput(
                    comment: rootComment, display: rootDisplay,
                    avatarSize: CommentRowMetrics.replyRootAvatarSize, verticalPadding: 12,
                    indentWidth: 0, visualDepth: 0, isTreePlaceholder: false, placeholderReason: nil,
                    hasChildren: false, isCollapsed: false, collapsedChildCount: 0, canFocusParent: false,
                    canShowDialog: false, showsBottomDivider: false, isHighlighted: false, highlightTrigger: 0,
                    steadyHighlightOpacity: 0)

                items.append(.sectionBand)
                items.append(.repliesHeader)
                headerMode = .replies(
                    totalCount: totalReplyCount, selectedSort: selectedSort,
                    isInteractive: !snapshot.state.isLoading, isTreeMode: isTreeMode,
                    isLoadingAllForTree: isLoadingAllForTree, treeProgress: treeProgress)

                if snapshot.replies.isEmpty && snapshot.state.isLoading {
                    items.append(.loading)
                } else if snapshot.replies.isEmpty, case .failed(let message) = snapshot.state {
                    items.append(.error(message))
                } else if snapshot.replies.isEmpty {
                    items.append(.empty)
                } else {
                    if isTreeMode {
                        let displaysByID = Dictionary(
                            snapshot.replyDisplays.lazy.map { ($0.id, $0.display) }, uniquingKeysWith: { first, _ in first })
                        if !treeNodes.isEmpty && treeNodes.allSatisfy({ $0.depth == 0 && !$0.hasChildren }) {
                            items.append(.treeFlatHint)
                        }
                        var seen = Set<Int>()
                        for node in treeNodes where seen.insert(node.id).inserted {
                            treeMap[node.id] = node
                            let display =
                                displaysByID[node.id] ?? VideoDetailCommentDisplayModel(comment: node.comment)
                            let isHighlighted = node.id == highlightedReplyID || node.id == focusedNodeID
                            let trigger = node.id == highlightedReplyID ? anchorHighlightTrigger : focusScrollRevision
                            let item = Item.treeNode(node.id)
                            items.append(item)
                            inputs[item] = VideoDetailCommentThreadRowInput(
                                comment: node.comment, display: display,
                                avatarSize: node.depth > 0
                                    ? CommentRowMetrics.nestedSubReplyAvatarSize : CommentRowMetrics.subReplyAvatarSize,
                                verticalPadding: 10,
                                indentWidth: CommentThreadedLayout.indentWidth(for: node.depth),
                                visualDepth: CommentThreadedLayout.visualDepth(for: node.depth),
                                isTreePlaceholder: node.placeholderReason != nil,
                                placeholderReason: node.placeholderReason,
                                hasChildren: node.hasChildren,
                                isCollapsed: collapsedNodeIDs.contains(node.id),
                                collapsedChildCount: node.collapsedChildCount,
                                canFocusParent: node.parentID != nil,
                                canShowDialog: false,
                                showsBottomDivider: true,
                                isHighlighted: isHighlighted,
                                highlightTrigger: trigger,
                                steadyHighlightOpacity: 0)
                        }
                    } else {
                        var seen = Set<Int>()
                        for replyDisplay in snapshot.replyDisplays where seen.insert(replyDisplay.id).inserted {
                            let isHighlighted = replyDisplay.id == highlightedReplyID
                            let item = Item.reply(replyDisplay.id)
                            items.append(item)
                            inputs[item] = VideoDetailCommentThreadRowInput(
                                comment: replyDisplay.reply, display: replyDisplay.display,
                                avatarSize: CommentRowMetrics.subReplyAvatarSize, verticalPadding: 10,
                                indentWidth: 0, visualDepth: 0, isTreePlaceholder: false, placeholderReason: nil,
                                hasChildren: false, isCollapsed: false, collapsedChildCount: 0, canFocusParent: false,
                                canShowDialog: replyDisplay.canShowDialog,
                                showsBottomDivider: true,
                                isHighlighted: isHighlighted,
                                highlightTrigger: isHighlighted ? anchorHighlightTrigger : 0,
                                steadyHighlightOpacity: 0)
                        }
                    }

                    if snapshot.hasLoadedReplies, snapshot.state.isLoading {
                        items.append(.footerLoading)
                        footerSig = "loading-more"
                    } else if case .failed(let message) = snapshot.state {
                        items.append(.footerError(message))
                        footerSig = "failed:\(message)"
                    } else if snapshot.hasMoreReplies {
                        items.append(.footerExpand(isFolded: false))
                        footerSig = "expand-more"
                    } else if let foldCard = snapshot.foldCard {
                        if snapshot.isLoadingFoldedReplies {
                            items.append(.footerLoading)
                            footerSig = "loading-folded"
                        } else {
                            items.append(.footerExpand(isFolded: true))
                            footerSig = "expand-folded:\(foldCard.bottomText)"
                        }
                    }
                }

                if let scrollTargetID {
                    scrollReq = (scrollTargetID, scrollRequestToken, scrollAnimated)
                }

            case .dialog(
                let rootComment, let focusReply, let snapshot, let scrollTargetID, let scrollRequestToken,
                let scrollAnimated, _, _):
                let rootDisplay = VideoDetailCommentDisplayModel(comment: rootComment)
                items.append(.rootComment)
                inputs[.rootComment] = VideoDetailCommentThreadRowInput(
                    comment: rootComment, display: rootDisplay,
                    avatarSize: CommentRowMetrics.replyRootAvatarSize, verticalPadding: 10,
                    indentWidth: 0, visualDepth: 0, isTreePlaceholder: false, placeholderReason: nil,
                    hasChildren: false, isCollapsed: false, collapsedChildCount: 0, canFocusParent: false,
                    canShowDialog: false, showsBottomDivider: false, isHighlighted: false, highlightTrigger: 0,
                    steadyHighlightOpacity: 0)

                items.append(.sectionBand)
                if !snapshot.items.isEmpty {
                    items.append(.dialogHeader)
                    headerMode = .dialog(count: snapshot.items.count)
                }

                if snapshot.items.isEmpty && snapshot.state.isLoading {
                    items.append(.loading)
                } else if snapshot.items.isEmpty, case .failed(let message) = snapshot.state {
                    items.append(.error(message))
                } else if snapshot.items.isEmpty {
                    items.append(.empty)
                } else {
                    var seen = Set<Int>()
                    for item in snapshot.items where seen.insert(item.id).inserted {
                        let isFocused = item.id == focusReply.id
                        let rowItem = Item.dialogReply(item.id)
                        items.append(rowItem)
                        inputs[rowItem] = VideoDetailCommentThreadRowInput(
                            comment: item.reply, display: item.display,
                            avatarSize: CommentRowMetrics.subReplyAvatarSize, verticalPadding: 10,
                            indentWidth: 0, visualDepth: 0, isTreePlaceholder: false, placeholderReason: nil,
                            hasChildren: false, isCollapsed: false, collapsedChildCount: 0, canFocusParent: false,
                            canShowDialog: false,
                            showsBottomDivider: true,
                            isHighlighted: isFocused,
                            highlightTrigger: isFocused ? 1 : 0,
                            steadyHighlightOpacity: isFocused ? 0.06 : 0)
                    }

                    if case .failed(let message) = snapshot.state {
                        items.append(.footerError(message))
                        footerSig = "failed:\(message)"
                    } else if snapshot.state.isLoading {
                        items.append(.footerLoading)
                        footerSig = "loading-dialog"
                    } else if snapshot.hasMore {
                        items.append(.footerExpand(isFolded: false))
                        footerSig = "expand-dialog"
                    }
                }

                if let scrollTargetID {
                    scrollReq = (scrollTargetID, scrollRequestToken, scrollAnimated)
                }
            }

            return (items, inputs, treeMap, headerMode, footerSig, scrollReq)
        }

        private func applySnapshot(reloadData: Bool) {
            guard let dataSource else { return }
            let built = buildItemsAndInputs()
            let previousInputs = rowInputsByItem
            rowInputsByItem = built.rowInputs
            treeNodesByID = built.treeNodes

            let previousSnapshotIDs = Set(dataSource.snapshot().itemIdentifiers)
            var reconfiguredTargets: [Item] = []
            var needsHeightInvalidation = false

            if reloadData {
                measuredLayouts.removeAll()
                measuredHeights.removeAll()
            } else {
                for item in built.items where previousSnapshotIDs.contains(item) {
                    if let current = built.rowInputs[item], let previous = previousInputs[item], current != previous {
                        reconfiguredTargets.append(item)
                        let oldH = measuredHeights[item]
                        measuredLayouts.removeValue(forKey: item)
                        measuredHeights.removeValue(forKey: item)
                        if let width = tableView?.bounds.width, width > 10 {
                            let newH = measureHeight(for: item, width: width)
                            if oldH == nil || abs((oldH ?? 0) - newH) > 0.5 {
                                needsHeightInvalidation = true
                            }
                        } else {
                            needsHeightInvalidation = true
                        }
                    }
                }
                if let headerMode = built.headerMode, lastHeaderSignature != headerMode {
                    let headerItem: Item = {
                        if case .dialog = headerMode { return .dialogHeader }
                        return .repliesHeader
                    }()
                    if previousSnapshotIDs.contains(headerItem), built.items.contains(headerItem) {
                        reconfiguredTargets.append(headerItem)
                        measuredHeights.removeValue(forKey: headerItem)
                        needsHeightInvalidation = true
                    }
                }
                if lastFooterSignature != built.footerSignature {
                    for footerItem in [Item.footerLoading, Item.footerExpand(isFolded: false), Item.footerExpand(isFolded: true)]
                    where previousSnapshotIDs.contains(footerItem) && built.items.contains(footerItem) {
                        reconfiguredTargets.append(footerItem)
                        measuredHeights.removeValue(forKey: footerItem)
                        needsHeightInvalidation = true
                    }
                }
            }

            if reloadData || lastHeaderSignature != built.headerMode {
                lastAutoLoadMoreReplyCount = nil
                lastAutoLoadFoldedOffset = nil
            }
            if case .replies(_, let snapshot, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _) = props.mode,
                snapshot.foldCard == nil
            {
                lastAutoLoadFoldedOffset = nil
            }
            lastHeaderSignature = built.headerMode
            lastFooterSignature = built.footerSignature

            var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
            snapshot.appendSections([0])
            snapshot.appendItems(built.items)

            if reloadData {
                dataSource.applySnapshotUsingReloadData(snapshot)
            } else {
                if !reconfiguredTargets.isEmpty {
                    snapshot.reconfigureItems(reconfiguredTargets)
                }
                dataSource.apply(snapshot, animatingDifferences: false)
                if needsHeightInvalidation, let tableView {
                    UIView.performWithoutAnimation {
                        tableView.beginUpdates()
                        tableView.endUpdates()
                    }
                }
            }

            preheatViewportMedia(items: built.items)
            requestAutoLoadFoldedRepliesIfVisibleOrShort()

            if let scrollReq = built.scrollRequest, scrollReq.token != lastAppliedScrollToken {
                let candidateItem: Item? = {
                    switch props.mode {
                    case .replies(_, _, _, _, let isTreeMode, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
                        let target: Item = isTreeMode ? .treeNode(scrollReq.targetID) : .reply(scrollReq.targetID)
                        return built.items.contains(target) ? target : nil
                    case .dialog:
                        let target = Item.dialogReply(scrollReq.targetID)
                        return built.items.contains(target) ? target : nil
                    }
                }()
                if let candidateItem {
                    lastAppliedScrollToken = scrollReq.token
                    pendingScrollTarget = (candidateItem, scrollReq.animated)
                    performPendingScrollIfPossible()
                }
            }
        }

        private func performPendingScrollIfPossible() {
            guard let pending = pendingScrollTarget,
                let tableView, tableView.bounds.width > 10, tableView.bounds.height > 10,
                let dataSource, let indexPath = dataSource.indexPath(for: pending.item)
            else { return }
            pendingScrollTarget = nil
            let animated = pending.animated && !props.cellEnvironment.reduceMotion
            DispatchQueue.main.async { [weak self, weak tableView] in
                guard let self, let tableView,
                    let resolvedIndexPath = self.dataSource?.indexPath(for: pending.item)
                else { return }
                tableView.scrollToRow(at: resolvedIndexPath, at: .middle, animated: animated)
                if let cell = tableView.cellForRow(at: resolvedIndexPath) as? VideoDetailCommentThreadItemNativeTableViewCell,
                    let input = self.rowInputsByItem[pending.item]
                {
                    cell.triggerHighlightFlash(
                        tintUIColor: UIColor(self.props.cellEnvironment.appTintColor),
                        steadyOpacity: input.steadyHighlightOpacity,
                        reduceMotion: self.props.cellEnvironment.reduceMotion)
                }
            }
            _ = indexPath
        }

        private func measureLayoutIfNeeded(for item: Item, width: CGFloat) -> VideoDetailCommentThreadMeasuredLayout? {
            if let cached = measuredLayouts[item], abs(cached.tableWidth - width) <= 0.5 {
                return cached
            }
            guard let input = rowInputsByItem[item] else { return nil }
            let layout = VideoDetailCommentThreadLayoutCalculator.measure(
                input: input,
                tableWidth: width,
                horizontalPadding: props.horizontalPadding,
                ownerMID: props.cellEnvironment.ownerMID,
                typography: currentTypographyCache(),
                appTintUIColor: UIColor(props.cellEnvironment.appTintColor),
                videoDurationSeconds: props.cellEnvironment.commentTimestampJumpContext?.videoDurationSeconds,
                displayScale: currentDisplayScale())
            measuredLayouts[item] = layout
            measuredHeights[item] = layout.totalHeight
            return layout
        }

        private func measureHeight(for item: Item, width: CGFloat) -> CGFloat {
            if let cached = measuredHeights[item] { return cached }
            let category = currentContentSizeCategory()
            let scale = currentDisplayScale()
            let height: CGFloat
            switch item {
            case .rootComment, .reply, .treeNode, .dialogReply:
                height = measureLayoutIfNeeded(for: item, width: width)?.totalHeight ?? 64
            case .sectionBand:
                height = VideoDetailCommentThreadBandNativeCell.fixedHeight
            case .repliesHeader:
                if case .replies(
                    _, let snapshot, let totalCount, let sort, let isTree, let isLoadingAll, let progress, _, _, _, _,
                    _, _, _, _, _, _, _, _, _, _, _, _) = props.mode
                {
                    height = VideoDetailCommentThreadHeaderNativeCell.measureHeight(
                        mode: .replies(
                            totalCount: totalCount, selectedSort: sort, isInteractive: !snapshot.state.isLoading,
                            isTreeMode: isTree, isLoadingAllForTree: isLoadingAll, treeProgress: progress),
                        contentSizeCategory: category, displayScale: scale)
                } else {
                    height = 48
                }
            case .dialogHeader:
                if case .dialog(_, _, let snapshot, _, _, _, _, _) = props.mode {
                    height = VideoDetailCommentThreadHeaderNativeCell.measureHeight(
                        mode: .dialog(count: snapshot.items.count), contentSizeCategory: category, displayScale: scale)
                } else {
                    height = 40
                }
            case .treeFlatHint:
                height = VideoDetailCommentThreadHintNativeCell.measureHeight(
                    text: "树状视图（目前均为直接回复主评论）", width: width, horizontalPadding: props.horizontalPadding,
                    contentSizeCategory: category)
            case .loading:
                height = VideoDetailCommentSkeletonNativeTableViewCell.measureHeight(displayScale: scale)
            case .empty:
                let (title, message): (String, String) = {
                    if case .dialog = props.mode { return ("暂无对话", "暂时没有找到这条回复的上下文。") }
                    return ("暂无回复", "还没有回复，来写第一条吧。")
                }()
                height = VideoDetailCommentThreadEmptyNativeCell.measureHeight(
                    title: title, message: message, width: width, horizontalPadding: props.horizontalPadding,
                    contentSizeCategory: category)
            case .error(let message):
                height = VideoDetailCommentThreadErrorNativeCell.measureHeight(
                    message: message, width: width, horizontalPadding: props.horizontalPadding, verticalInset: 16,
                    contentSizeCategory: category)
            case .footerError(let message):
                height = VideoDetailCommentThreadErrorNativeCell.measureHeight(
                    message: message, width: width, horizontalPadding: props.horizontalPadding, verticalInset: 12,
                    contentSizeCategory: category)
            case .footerLoading:
                height = VideoDetailCommentThreadFooterNativeCell.measureHeight(
                    state: .loading(currentFooterLoadingTitle()), contentSizeCategory: category)
            case .footerExpand(let isFolded):
                height = VideoDetailCommentThreadFooterNativeCell.measureHeight(
                    state: .expand(title: currentFooterExpandTitle(isFolded: isFolded), isFolded: isFolded),
                    contentSizeCategory: category)
            }
            measuredHeights[item] = max(height, 1)
            return max(height, 1)
        }

        private func currentFooterLoadingTitle() -> String {
            switch props.mode {
            case .replies(_, let snapshot, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
                return snapshot.isLoadingFoldedReplies ? "正在展开折叠回复" : "加载更多回复"
            case .dialog:
                return "正在加载更多对话"
            }
        }

        private func currentFooterExpandTitle(isFolded: Bool) -> String {
            switch props.mode {
            case .replies(_, let snapshot, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
                if isFolded, let text = snapshot.foldCard?.bottomText, !text.isEmpty { return text }
                return "查看更多回复"
            case .dialog:
                return "查看更多对话"
            }
        }

        private func dequeueAndConfigureCell(
            in tableView: UITableView, at indexPath: IndexPath, for item: Item
        ) -> UITableViewCell {
            let category = currentContentSizeCategory()
            let scale = currentDisplayScale()
            let resolvedWidth = max(tableView.bounds.width > 10 ? tableView.bounds.width : lastWidth, 320)

            switch item {
            case .rootComment, .reply, .treeNode, .dialogReply:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.comment, for: indexPath)
                if let commentCell = cell as? VideoDetailCommentThreadItemNativeTableViewCell,
                    let layout = measureLayoutIfNeeded(for: item, width: resolvedWidth)
                {
                    let onShowDialog: (() -> Void)? = {
                        guard layout.input.canShowDialog,
                            case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let showDialog, _, _, _, _, _) = props.mode
                        else { return nil }
                        let target = layout.input.comment
                        return { showDialog(target) }
                    }()
                    let onToggleCollapse: (() -> Void)? = {
                        guard case .treeNode(let id) = item, layout.input.hasChildren,
                            case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let toggle, _, _, _, _) = props.mode
                        else { return nil }
                        return { toggle(id) }
                    }()
                    let onFocusParent: (() -> Void)? = {
                        guard case .treeNode(let id) = item, let node = treeNodesByID[id], node.parentID != nil,
                            case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let focus, _, _, _) = props.mode
                        else { return nil }
                        return { focus(node) }
                    }()
                    let targetRPID = layout.input.comment.rpid
                    commentCell.configure(
                        layout: layout,
                        typography: currentTypographyCache(),
                        cellEnvironment: props.cellEnvironment,
                        displayScale: scale,
                        longPressActionsEnabled: cachedLongPressActionsEnabled,
                        interactionAccountScope: cachedInteractionAccountScope,
                        onShowDialog: onShowDialog,
                        onToggleCollapse: onToggleCollapse,
                        onFocusParent: onFocusParent,
                        onTranslationStateChanged: { [weak self] in
                            self?.invalidateAndReloadTranslation(rpid: targetRPID)
                        },
                        onEmotesLoaded: { [weak self] in
                            self?.handleThreadEmotesLoaded(for: item)
                        })
                }
                return cell

            case .sectionBand:
                return tableView.dequeueReusableCell(withIdentifier: ReuseID.band, for: indexPath)

            case .repliesHeader:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.header, for: indexPath)
                if let headerCell = cell as? VideoDetailCommentThreadHeaderNativeCell,
                    case .replies(
                        _, let snapshot, let totalCount, let sort, let isTree, let isLoadingAll, let progress, _, _, _,
                        _, _, _, _, _, _, let selectSort, _, _, _, _, _, _) = props.mode
                {
                    headerCell.configure(
                        mode: .replies(
                            totalCount: totalCount, selectedSort: sort, isInteractive: !snapshot.state.isLoading,
                            isTreeMode: isTree, isLoadingAllForTree: isLoadingAll, treeProgress: progress),
                        horizontalPadding: props.horizontalPadding,
                        contentSizeCategory: category,
                        displayScale: scale,
                        selectSort: selectSort)
                }
                return cell

            case .dialogHeader:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.header, for: indexPath)
                if let headerCell = cell as? VideoDetailCommentThreadHeaderNativeCell,
                    case .dialog(_, _, let snapshot, _, _, _, _, _) = props.mode
                {
                    headerCell.configure(
                        mode: .dialog(count: snapshot.items.count),
                        horizontalPadding: props.horizontalPadding,
                        contentSizeCategory: category,
                        displayScale: scale,
                        selectSort: nil)
                }
                return cell

            case .treeFlatHint:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.hint, for: indexPath)
                if let hintCell = cell as? VideoDetailCommentThreadHintNativeCell {
                    hintCell.configure(
                        text: "树状视图（目前均为直接回复主评论）",
                        horizontalPadding: props.horizontalPadding,
                        contentSizeCategory: category)
                }
                return cell

            case .loading:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.skeleton, for: indexPath)
                if let skeletonCell = cell as? VideoDetailCommentSkeletonNativeTableViewCell {
                    skeletonCell.configure(horizontalPadding: props.horizontalPadding, displayScale: scale)
                }
                return cell

            case .empty:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.empty, for: indexPath)
                if let emptyCell = cell as? VideoDetailCommentThreadEmptyNativeCell {
                    if case .dialog = props.mode {
                        emptyCell.configure(
                            title: "暂无对话", iconName: "text.bubble", message: "暂时没有找到这条回复的上下文。",
                            horizontalPadding: props.horizontalPadding, contentSizeCategory: category)
                    } else {
                        emptyCell.configure(
                            title: "暂无回复", iconName: "bubble.left.and.bubble.right", message: "还没有回复，来写第一条吧。",
                            horizontalPadding: props.horizontalPadding, contentSizeCategory: category)
                    }
                }
                return cell

            case .error(let message):
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.error, for: indexPath)
                if let errorCell = cell as? VideoDetailCommentThreadErrorNativeCell {
                    let retryAction: () -> Void = {
                        switch self.props.mode {
                        case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let reload, _, _):
                            reload()
                        case .dialog(_, _, _, _, _, _, let reload, _):
                            reload()
                        }
                    }
                    errorCell.configure(
                        message: message, horizontalPadding: props.horizontalPadding, verticalInset: 16,
                        appTintUIColor: UIColor(props.cellEnvironment.appTintColor), contentSizeCategory: category,
                        retry: retryAction)
                }
                return cell

            case .footerError(let message):
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.error, for: indexPath)
                if let errorCell = cell as? VideoDetailCommentThreadErrorNativeCell {
                    let retryAction: () -> Void = {
                        switch self.props.mode {
                        case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let loadMore, _):
                            loadMore()
                        case .dialog(_, _, _, _, _, _, let reload, _):
                            reload()
                        }
                    }
                    errorCell.configure(
                        message: message, horizontalPadding: props.horizontalPadding, verticalInset: 12,
                        appTintUIColor: UIColor(props.cellEnvironment.appTintColor), contentSizeCategory: category,
                        retry: retryAction)
                }
                return cell

            case .footerLoading:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.footer, for: indexPath)
                if let footerCell = cell as? VideoDetailCommentThreadFooterNativeCell {
                    footerCell.configure(
                        state: .loading(currentFooterLoadingTitle()),
                        horizontalPadding: props.horizontalPadding,
                        contentSizeCategory: category,
                        onTapExpand: nil)
                }
                return cell

            case .footerExpand(let isFolded):
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.footer, for: indexPath)
                if let footerCell = cell as? VideoDetailCommentThreadFooterNativeCell {
                    let action: () -> Void = {
                        switch self.props.mode {
                        case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let loadMore, let loadFolded):
                            if isFolded { loadFolded() } else { loadMore() }
                        case .dialog(_, _, _, _, _, _, _, let loadMore):
                            loadMore()
                        }
                    }
                    footerCell.configure(
                        state: .expand(title: currentFooterExpandTitle(isFolded: isFolded), isFolded: isFolded),
                        horizontalPadding: props.horizontalPadding,
                        contentSizeCategory: category,
                        onTapExpand: action)
                }
                return cell
            }
        }

        // MARK: - UITableViewDelegate

        func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
            guard let item = dataSource?.itemIdentifier(for: indexPath) else { return UITableView.automaticDimension }
            let width = tableView.bounds.width > 10 ? tableView.bounds.width : lastWidth
            guard width > 10 else { return UITableView.automaticDimension }
            return measureHeight(for: item, width: width)
        }

        func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
            guard let item = dataSource?.itemIdentifier(for: indexPath) else { return 96 }
            return measuredHeights[item] ?? 96
        }

        private func requestAutoLoadFoldedRepliesIfVisibleOrShort() {
            guard
                case .replies(
                    _, let snapshot, _, _, _, let isLoadingAllForTree, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _,
                    _, let loadFolded) = props.mode
            else { return }
            let isFailed: Bool = {
                if case .failed = snapshot.state { return true }
                return false
            }()
            guard
                VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandThreadFoldCard(
                    hasMoreReplies: snapshot.hasMoreReplies,
                    foldCard: snapshot.foldCard,
                    isLoading: snapshot.state.isLoading,
                    isLoadingFoldedReplies: snapshot.isLoadingFoldedReplies,
                    isFailed: isFailed,
                    isTreeLoadingAll: isLoadingAllForTree,
                    lastRequestedOffset: lastAutoLoadFoldedOffset),
                let offset = snapshot.foldCard?.offset
            else { return }
            let isShortList =
                snapshot.replies.count < VideoDetailCommentPaginationTriggerPolicy.threadListMinimumRepliesForAutoTrigger
            let isFoldFooterVisible: Bool = {
                guard let tableView, let dataSource, let visible = tableView.indexPathsForVisibleRows else {
                    return false
                }
                return visible.contains { dataSource.itemIdentifier(for: $0) == .footerExpand(isFolded: true) }
            }()
            guard isShortList || isFoldFooterVisible else { return }
            lastAutoLoadFoldedOffset = offset
            loadFolded()
        }

        func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
            let totalRows = tableView.numberOfRows(inSection: indexPath.section)
            let displayedItem = dataSource?.itemIdentifier(for: indexPath)
            switch props.mode {
            case .replies(
                _, let snapshot, _, _, _, let isLoadingAllForTree, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _,
                let loadMore, let loadFolded):
                let isFailed: Bool = {
                    if case .failed = snapshot.state { return true }
                    return false
                }()
                let replyCount = snapshot.replies.count
                if !snapshot.state.isLoading && lastAutoLoadMoreReplyCount != replyCount {
                    if VideoDetailCommentPaginationTriggerPolicy.shouldTriggerThreadAutoLoadMore(
                        rowIndex: indexPath.row, totalRowCount: totalRows, replyCount: replyCount,
                        hasMore: snapshot.hasMoreReplies, isLoading: snapshot.state.isLoading, isFailed: isFailed,
                        isTreeLoadingAll: isLoadingAllForTree)
                    {
                        lastAutoLoadMoreReplyCount = replyCount
                        loadMore()
                    }
                }
                if VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandThreadFoldCard(
                    hasMoreReplies: snapshot.hasMoreReplies,
                    foldCard: snapshot.foldCard,
                    isLoading: snapshot.state.isLoading,
                    isLoadingFoldedReplies: snapshot.isLoadingFoldedReplies,
                    isFailed: isFailed,
                    isTreeLoadingAll: isLoadingAllForTree,
                    lastRequestedOffset: lastAutoLoadFoldedOffset),
                    let offset = snapshot.foldCard?.offset
                {
                    let isFoldFooter = displayedItem == .footerExpand(isFolded: true)
                    let nearEnd =
                        indexPath.row >= max(0, totalRows - 1 - VideoDetailCommentPaginationTriggerPolicy.threadListLeadRows)
                    if isFoldFooter || nearEnd {
                        lastAutoLoadFoldedOffset = offset
                        loadFolded()
                    }
                }
            case .dialog(_, _, let snapshot, _, _, _, _, let loadMore):
                let isFailed: Bool = {
                    if case .failed = snapshot.state { return true }
                    return false
                }()
                let itemCount = snapshot.items.count
                if !snapshot.state.isLoading && lastAutoLoadMoreReplyCount != itemCount {
                    if VideoDetailCommentPaginationTriggerPolicy.shouldTriggerThreadAutoLoadMore(
                        rowIndex: indexPath.row, totalRowCount: totalRows, replyCount: itemCount,
                        hasMore: snapshot.hasMore, isLoading: snapshot.state.isLoading, isFailed: isFailed,
                        isTreeLoadingAll: false)
                    {
                        lastAutoLoadMoreReplyCount = itemCount
                        loadMore()
                    }
                }
            }
        }

        // MARK: - Media Prefetching

        private func preheatViewportMedia(items: [Item]) {
            guard !FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: lastScrollPhase)
            else { return }
            let startIndex = max(0, tableView?.indexPathsForVisibleRows?.map(\.row).min() ?? 0)
            guard startIndex < items.count else {
                mediaPrefetcher.cancel()
                return
            }
            var commentIDs: [Int] = []
            var comments: [Comment] = []
            for item in items[startIndex...] {
                guard comments.count < VideoDetailCommentTablePrefetchPolicy.maxRowsPerBatch else { break }
                guard let input = rowInputsByItem[item], !input.isTreePlaceholder else { continue }
                commentIDs.append(input.comment.id)
                comments.append(input.comment)
            }
            if commentIDs.isEmpty { mediaPrefetcher.cancel() }
            else { scheduleMediaPrefetch(commentIDs: commentIDs, comments: comments) }
        }

        private func scheduleMediaPrefetch(commentIDs: [Int], comments: [Comment]) {
            mediaPrefetcher.schedule(
                commentIDs: commentIDs, comments: comments, tableWidth: tableView?.bounds.width ?? lastWidth,
                horizontalPadding: props.horizontalPadding,
                contentLeadingOffset: CommentRowMetrics.subReplyContentLeadingOffset, displayScale: currentDisplayScale())
        }

        func tableView(_ tableView: UITableView, prefetchRowsAt indexPaths: [IndexPath]) {
            guard !FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: lastScrollPhase), let dataSource
            else { return }
            var commentIDs: [Int] = []
            var comments: [Comment] = []
            for indexPath in indexPaths {
                guard comments.count < VideoDetailCommentTablePrefetchPolicy.maxRowsPerBatch else { break }
                guard let item = dataSource.itemIdentifier(for: indexPath),
                    let input = rowInputsByItem[item], !input.isTreePlaceholder
                else { continue }
                commentIDs.append(input.comment.id)
                comments.append(input.comment)
            }
            scheduleMediaPrefetch(commentIDs: commentIDs, comments: comments)
        }

        // MARK: - Scroll Suppression

        private func updateScrollPhase(_ phase: ScrollPhase) {
            guard phase != lastScrollPhase else { return }
            lastScrollPhase = phase
            if phase == .idle, mediaPrefetcher.lastRequest == nil, let items = dataSource?.snapshot().itemIdentifiers {
                preheatViewportMedia(items: items)
            }
            let suppressed = FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: phase)
            let scope = suppressionScopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(suppressed, for: scope) }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { updateScrollPhase(.tracking) }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            updateScrollPhase(decelerate ? .decelerating : .idle)
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { updateScrollPhase(.idle) }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { updateScrollPhase(.idle) }
    }
}

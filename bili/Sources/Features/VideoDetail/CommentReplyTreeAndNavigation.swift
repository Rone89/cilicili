import Combine
import SwiftUI

struct CommentOwnerProfileRoute: Identifiable {
    let owner: VideoOwner
    var id: Int { owner.mid }
}

struct CommentOwnerProfileNavigationContainer<Content: View>: View {
    @Environment(\.commentSheetToolbarConfiguration) private var toolbarConfiguration
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    @State private var profileRoute: CommentOwnerProfileRoute?
    var title: String = "评论"
    @ViewBuilder let content: () -> Content
    init(title: String = "评论", @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }
    var body: some View {
        NavigationStack {
            let page = commentContent
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        AppSheetCloseButton(action: toolbarConfiguration.onDismiss, accessibilityLabel: "关闭")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("刷新", systemImage: "arrow.clockwise", action: toolbarConfiguration.onRefresh)
                            .tint(.primary)
                            .accessibilityLabel("刷新评论")
                    }
                }
                .toolbarVisibility(.hidden, for: .bottomBar)
                .applyManagedStackedBelowVideoDetents()
            if usesSplitCommentsTopBarChrome {
                page.ignoresSafeArea(.container, edges: .trailing)
            } else {
                page
            }
        }
        .commentOwnerProfileSheet(route: $profileRoute)
    }
    private var commentContent: some View {
        content().commentChildRouteEnvironment(openProfile: openProfile, fallbackOpenURL: openAppURL?.closure)
    }
    private func openProfile(_ owner: VideoOwner) {
        if owner.mid > 0 { profileRoute = CommentOwnerProfileRoute(owner: owner) }
    }
}

struct CommentThreadNavigationContainer<Destination: Hashable, RootContent: View, DestinationContent: View>: View {
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    @Binding var path: [Destination]
    var rootTitle: String = "评论回复"
    var destinationTitle: String = "查看对话"
    let onDismiss: () -> Void
    let onRefreshRoot: () -> Void
    let onRefreshDestination: (Destination) -> Void
    @ViewBuilder let rootContent: () -> RootContent
    @ViewBuilder let destinationContent: (Destination) -> DestinationContent
    @State private var profileRoute: CommentOwnerProfileRoute?
    var body: some View {
        NavigationStack(path: $path) {
            wrappedContent(rootContent())
                .navigationTitle(rootTitle)
                .navigationBarTitleDisplayMode(.inline)
                .softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        AppSheetCloseButton(action: onDismiss, accessibilityLabel: "关闭")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("刷新", systemImage: "arrow.clockwise", action: onRefreshRoot)
                            .tint(.primary)
                            .accessibilityLabel("刷新评论")
                    }
                }
                .toolbarVisibility(.hidden, for: .bottomBar)
                .applyManagedStackedBelowVideoDetents()
                .navigationDestination(for: Destination.self) { destination in
                    wrappedContent(destinationContent(destination))
                        .navigationTitle(destinationTitle)
                        .navigationBarTitleDisplayMode(.inline)
                        .navigationBarBackButtonHidden(true)
                        .softTopScrollEdgeContainer()
                        .nativeBottomScrollEdgeBlur(isEnabled: false)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                AppSheetBackButton {
                                    if !path.isEmpty { _ = path.popLast() }
                                }
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("刷新", systemImage: "arrow.clockwise") {
                                    onRefreshDestination(destination)
                                }
                                .tint(.primary)
                                .accessibilityLabel("刷新对话")
                            }
                        }
                        .toolbarVisibility(.hidden, for: .bottomBar)
                        .applyManagedStackedBelowVideoDetents()
                }
        }
        .commentOwnerProfileSheet(route: $profileRoute)
    }
    @ViewBuilder
    private func wrappedContent<Page: View>(_ page: Page) -> some View {
        let base = page.commentChildRouteEnvironment(openProfile: openProfile, fallbackOpenURL: openAppURL?.closure)
        if usesSplitCommentsTopBarChrome {
            base.ignoresSafeArea(.container, edges: .trailing)
        } else {
            base
        }
    }
    private func openProfile(_ owner: VideoOwner) {
        if owner.mid > 0 { profileRoute = CommentOwnerProfileRoute(owner: owner) }
    }
}

nonisolated enum CommentInlineReplyExpandPolicy {
    static let maximumEmbeddedPreviewCount = 3
    static let supportedThresholds = [1, 2, 3]
    static let defaultThreshold = 2
    struct Resolution: Equatable {
        let visibleReplies: [Comment]
        let isFullyExpandedInline, showsReplyCountAction: Bool
    }
    static func normalizedThreshold(_ value: Int?) -> Int {
        guard let value, supportedThresholds.contains(value) else { return defaultThreshold }
        return value
    }
    static func resolve(embeddedReplies: [Comment], visibleReplyCount: Int, threshold: Int) -> Resolution {
        let previewLimit = normalizedThreshold(threshold)
        let clampedCount = max(visibleReplyCount, 0)
        let visibleReplies = Array(embeddedReplies.prefix(previewLimit))
        let isFullyExpandedInline =
            clampedCount > 0 && clampedCount <= previewLimit && !embeddedReplies.isEmpty
            && embeddedReplies.count >= clampedCount
        return Resolution(
            visibleReplies: visibleReplies, isFullyExpandedInline: isFullyExpandedInline,
            showsReplyCountAction: !isFullyExpandedInline && clampedCount > 0)
    }
    static func needsPreviewHydration(embeddedReplyCount: Int, visibleReplyCount: Int, threshold: Int) -> Bool {
        let targetCount = min(normalizedThreshold(threshold), max(visibleReplyCount, 0))
        return targetCount > 0 && embeddedReplyCount < targetCount
    }
}

@MainActor final class CommentReplyPreviewHydrator {
    let maxConcurrent: Int
    let maxQueuedCount: Int
    let minRequestInterval: Duration
    private var generation: Int = 0
    private var attemptedIDs: Set<Int> = []
    private var pendingQueue: [(id: Int, work: @MainActor () async -> Void)] = []
    private var activeTasks: [Int: Task<Void, Never>] = [:]
    private var lastLaunchInstant: ContinuousClock.Instant?
    init(maxConcurrent: Int = 2, maxQueuedCount: Int = 8, minRequestInterval: Duration = .milliseconds(120)) {
        self.maxConcurrent = max(1, maxConcurrent)
        self.maxQueuedCount = max(1, maxQueuedCount)
        self.minRequestInterval = minRequestInterval
    }
    deinit { for task in activeTasks.values { task.cancel() } }
    func enqueue(rootID: Int, work: @escaping @MainActor () async -> Void) {
        guard rootID > 0, !attemptedIDs.contains(rootID) else { return }
        if pendingQueue.count >= maxQueuedCount {
            let dropped = pendingQueue.removeFirst()
            attemptedIDs.remove(dropped.id)
        }
        attemptedIDs.insert(rootID)
        pendingQueue.append((id: rootID, work: work))
        drainIfNeeded()
    }
    func reset() {
        generation &+= 1
        for task in activeTasks.values { task.cancel() }
        activeTasks.removeAll()
        pendingQueue.removeAll()
        attemptedIDs.removeAll()
        lastLaunchInstant = nil
    }
    private func drainIfNeeded() {
        let clock = ContinuousClock()
        while activeTasks.count < maxConcurrent, !pendingQueue.isEmpty {
            let entry = pendingQueue.removeFirst()
            let currentGeneration = generation
            let now = clock.now
            let delay: Duration
            if let lastLaunchInstant {
                let earliestNext = lastLaunchInstant + minRequestInterval
                delay = earliestNext > now ? (earliestNext - now) : .zero
            } else {
                delay = .zero
            }
            lastLaunchInstant = now + delay
            activeTasks[entry.id] = Task { @MainActor [weak self] in
                defer {
                    if let self, self.generation == currentGeneration {
                        self.activeTasks[entry.id] = nil
                        self.drainIfNeeded()
                    }
                }
                if delay > .zero { try? await Task.sleep(for: delay) }
                guard let self, self.generation == currentGeneration, !Task.isCancelled else { return }
                await entry.work()
            }
        }
    }
}

nonisolated enum CommentReplyPreviewContainerMetrics {
    static let cornerRadius: CGFloat = 12
    static let horizontalPadding: CGFloat = 11
    static let verticalPadding: CGFloat = 8
    static let minimumHitHeight: CGFloat = 44
}

struct CommentReplyPreviewContainer<Content: View>: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let replyCount: Int
    let isUpReplied, showsPreview, showsReplyCountAction: Bool
    let showReplies: (() -> Void)?
    let content: Content
    init(
        replyCount: Int, isUpReplied: Bool = false, showsPreview: Bool, showsReplyCountAction: Bool = true,
        showReplies: (() -> Void)? = nil, @ViewBuilder content: () -> Content
    ) {
        self.replyCount = replyCount
        self.isUpReplied = isUpReplied
        self.showsPreview = showsPreview
        self.showsReplyCountAction = showsReplyCountAction
        self.showReplies = showReplies
        self.content = content()
    }
    var body: some View {
        let shape = RoundedRectangle(
            cornerRadius: CommentReplyPreviewContainerMetrics.cornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: showsPreview && showsReplyCountAction ? 4 : 0) {
            if showsPreview {
                VStack(alignment: .leading, spacing: 4) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if showsReplyCountAction { replyCountAction }
        }
        .padding(.horizontal, CommentReplyPreviewContainerMetrics.horizontalPadding)
        .padding(.top, showsPreview ? CommentReplyPreviewContainerMetrics.verticalPadding : 2)
        .padding(.bottom, showsReplyCountAction ? 3 : CommentReplyPreviewContainerMetrics.verticalPadding)
        .background(Color(uiColor: .secondarySystemFill).opacity(0.62), in: shape)
        .contentShape(shape)
    }
    @ViewBuilder private var replyCountAction: some View {
        let actionColor = isUpReplied ? appTintColor : CommentPalette.replyAction
        let label = CommentInlineActionLabel(
            title: replyCountTitle,
            systemImage: "bubble.left.and.bubble.right",
            showsTrailingChevron: true,
            fillsMaxWidth: true
        ).foregroundStyle(actionColor)
        if let showReplies {
            Button(action: showReplies) { label }.buttonStyle(.plain)
        } else {
            label
        }
    }
    private var replyCountTitle: String { Self.replyCountTitle(replyCount: replyCount, isUpReplied: isUpReplied) }
    nonisolated static func replyCountTitle(replyCount: Int, isUpReplied: Bool) -> String {
        if isUpReplied { return replyCount > 1 ? "UP主等人 · 共 \(replyCount) 条回复" : "UP主 · 共 1 条回复" }
        return "共 \(replyCount) 条回复"
    }
}

struct CommentInlineActionLabel: View {
    static let minimumHitHeight: CGFloat = 44
    let title, systemImage: String
    var showsTrailingChevron = false
    var fillsMaxWidth = false
    var body: some View {
        HStack(spacing: 4) {
            Label(title, systemImage: systemImage)
                .font(.footnote.weight(.medium))
                .monospacedDigit()
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .minimumScaleFactor(0.86)
            if showsTrailingChevron {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            if fillsMaxWidth {
                Spacer(minLength: 4)
            }
        }
        .frame(maxWidth: fillsMaxWidth ? .infinity : nil, minHeight: 34, alignment: .leading)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .padding(.vertical, -5)
    }
}

nonisolated enum CommentTreePlaceholderReason: Equatable, Hashable, Sendable {
    case deleted
    case blocked
    var localizedTitle: String {
        switch self {
        case .deleted: return "原评论已删除"
        case .blocked: return "原评论已屏蔽"
        }
    }
}

nonisolated struct CommentReplyTreeNode: Identifiable, Equatable, Sendable {
    let id: Int
    let comment: Comment
    let depth: Int
    let parentID: Int?
    let placeholderReason: CommentTreePlaceholderReason?
    let hasChildren: Bool
    let collapsedChildCount: Int
}

nonisolated enum CommentReplyTreeBuilder {
    static func buildVisibleNodes(
        replies: [Comment], rootID: Int, collapsedNodeIDs: Set<Int> = [], blockedMIDs: Set<Int> = []
    ) -> [CommentReplyTreeNode] {
        guard !replies.isEmpty else { return [] }
        var byID: [Int: Comment] = [:]
        var orderedUnique: [Comment] = []
        for reply in replies {
            guard reply.rpid > 0, reply.rpid != rootID, byID[reply.rpid] == nil else { continue }
            byID[reply.rpid] = reply
            orderedUnique.append(reply)
        }
        var childrenByParent: [Int: [Comment]] = [:]
        var placeholders: [Int: CommentTreePlaceholderReason] = [:]
        for reply in orderedUnique {
            let directParent: Int = {
                guard let pid = reply.parentID, pid > 0 else { return rootID }
                return pid
            }()
            childrenByParent[directParent, default: []].append(reply)
            if let dialogID = reply.dialogID, dialogID > 0, dialogID != reply.rpid, dialogID != rootID,
                byID[dialogID] == nil, placeholders[dialogID] == nil
            {
                placeholders[dialogID] = .deleted
            }
            if directParent != rootID, byID[directParent] == nil, placeholders[directParent] == nil {
                placeholders[directParent] = .deleted
            }
        }
        for (missingID, reason) in placeholders.sorted(by: { $0.key < $1.key }) {
            let children = childrenByParent[missingID] ?? []
            guard !children.isEmpty else { continue }
            let synthesized = synthesizePlaceholder(id: missingID, rootID: rootID, children: children, byID: byID)
            byID[missingID] = synthesized
            let attachParent = synthesized.parentID ?? rootID
            childrenByParent[attachParent, default: []].append(synthesized)
            if let rawMID = synthesized.member?.mid, let mid = Int(rawMID), blockedMIDs.contains(mid) {
                placeholders[missingID] = .blocked
            } else {
                placeholders[missingID] = reason
            }
        }
        for key in childrenByParent.keys {
            childrenByParent[key]?.sort { lhs, rhs in
                let lhsTime = lhs.ctime ?? 0
                let rhsTime = rhs.ctime ?? 0
                if lhsTime != rhsTime { return lhsTime < rhsTime }
                return lhs.rpid < rhs.rpid
            }
        }
        var result: [CommentReplyTreeNode] = []
        var visited = Set<Int>()
        // Each reply has one parent. Mark hidden descendants in the same traversal
        // so the orphan pass cannot reintroduce them as roots.
        var hidden = [Int]()
        func hideDescendants(of id: Int) -> Int {
            let before = visited.count
            hidden.append(id)
            while let parent = hidden.popLast() {
                for child in childrenByParent[parent] ?? [] where visited.insert(child.rpid).inserted {
                    hidden.append(child.rpid)
                }
            }
            return visited.count - before
        }
        var pending: [(id: Int, depth: Int, parentID: Int?)] = []
        func walk(from id: Int) {
            pending.append((id, 0, nil))
            while let node = pending.popLast() {
                guard visited.insert(node.id).inserted, let comment = byID[node.id] else { continue }
                let children = childrenByParent[node.id] ?? []
                let isCollapsed = !children.isEmpty && collapsedNodeIDs.contains(node.id)
                result.append(
                    CommentReplyTreeNode(
                        id: node.id, comment: comment, depth: node.depth, parentID: node.parentID,
                        placeholderReason: placeholders[node.id], hasChildren: !children.isEmpty,
                        collapsedChildCount: isCollapsed ? hideDescendants(of: node.id) : 0))
                if !isCollapsed {
                    for child in children.reversed() { pending.append((child.rpid, node.depth + 1, node.id)) }
                }
            }
        }
        for child in childrenByParent[rootID] ?? [] { walk(from: child.rpid) }
        for reply in orderedUnique where !visited.contains(reply.rpid) { walk(from: reply.rpid) }
        return result
    }
    static func replyChain(endingAt target: Comment, in replies: [Comment], rootComment: Comment) -> [Comment] {
        guard target.rpid != rootComment.rpid else { return [rootComment] }
        var byID: [Int: Comment] = [rootComment.rpid: rootComment]
        for reply in replies where reply.rpid > 0 { byID[reply.rpid] = reply }
        var chain: [Comment] = [target]
        var seen: Set<Int> = [target.rpid]
        var currentParentID = target.parentID
        var steps = 0
        while let pid = currentParentID, pid > 0, steps < 256 {
            steps += 1
            if pid == rootComment.rpid { break }
            guard seen.insert(pid).inserted, let parent = byID[pid] else { break }
            chain.append(parent)
            currentParentID = parent.parentID
        }
        if !seen.contains(rootComment.rpid) { chain.append(rootComment) }
        return chain.reversed()
    }
    private static func synthesizePlaceholder(id: Int, rootID: Int, children: [Comment], byID: [Int: Comment])
        -> Comment
    {
        let minTime = children.compactMap(\.ctime).min() ?? 0
        var targetName: String?
        var targetMID: Int?
        var anchorID: Int?
        for child in children {
            if let mention = child.content?.mentions.first {
                targetName = mention.name
                targetMID = mention.mid
            } else if let message = child.content?.message, let extracted = extractReplyMentionName(from: message) {
                targetName = extracted
            }
            if let dialogID = child.dialogID, dialogID > 0, dialogID != id, byID[dialogID] != nil {
                anchorID = dialogID
            }
            if targetName != nil, anchorID != nil { break }
        }
        let member = targetName.map { CommentMember(mid: targetMID.map(String.init), uname: $0, avatar: nil) }
        return Comment(
            rpid: id, rootID: rootID, parentID: anchorID ?? rootID, dialogID: anchorID ?? id, member: member,
            content: CommentContent(message: nil), ctime: minTime)
    }
    private static func extractReplyMentionName(from message: String) -> String? {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("回复"), let atIndex = trimmed.firstIndex(of: "@") else { return nil }
        let afterAt = trimmed[trimmed.index(after: atIndex)...]
        guard let end = afterAt.firstIndex(where: { $0 == ":" || $0 == "：" || $0.isWhitespace }) else { return nil }
        let candidate = String(afterAt[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.isEmpty ? nil : candidate
    }
}

@MainActor final class CommentReplyTreeCoordinator: ObservableObject {
    @Published var isTreeMode: Bool
    @Published var collapsedNodeIDs: Set<Int> = []
    @Published var isLoadingAllForTree = false
    @Published var loadProgress: Double = 0
    @Published var showLoadAllConfirmation = false
    @Published var focusedNodeID: Int?
    @Published var focusScrollRevision = 0
    private var loadTask: Task<Void, Never>?
    private struct VisibleNodesCache {
        let rootID: Int
        let replies: [Comment]
        let collapsedNodeIDs: Set<Int>
        let blockedMIDs: Set<Int>
        let nodes: [CommentReplyTreeNode]
    }
    private var visibleNodesCache: VisibleNodesCache?
    private(set) var cachedTreeBuildCount = 0
    init(initialMode: CommentReplySheetViewMode = .linear) { self.isTreeMode = (initialMode == .tree) }
    deinit { loadTask?.cancel() }
    func toggleTreeModeTapped(
        totalCount: Int,
        stateProvider: @escaping @MainActor () -> (loadedCount: Int, hasMore: Bool, hasFoldCard: Bool, isFailed: Bool),
        loadMore: @escaping @MainActor () async -> Void, loadFolded: @escaping @MainActor () async -> Void
    ) {
        if isTreeMode {
            loadTask?.cancel()
            loadTask = nil
            isLoadingAllForTree = false
            isTreeMode = false
            return
        }
        if isLoadingAllForTree { return }
        let state = stateProvider()
        if !state.hasMore && !state.hasFoldCard {
            loadProgress = 1
            isTreeMode = true
            return
        }
        let effectiveTotal = max(totalCount, state.loadedCount)
        let remainingPages = max((effectiveTotal - state.loadedCount + 19) / 20, 1)
        if remainingPages <= 4 {
            startLoadingAllAndEnableTree(
                totalCount: totalCount, stateProvider: stateProvider, loadMore: loadMore, loadFolded: loadFolded)
        } else {
            showLoadAllConfirmation = true
        }
    }
    func enableTreeWithLoadedReplies() {
        loadTask?.cancel()
        loadTask = nil
        isLoadingAllForTree = false
        showLoadAllConfirmation = false
        loadProgress = 1
        isTreeMode = true
    }
    func startLoadingAllAndEnableTree(
        totalCount: Int,
        stateProvider: @escaping @MainActor () -> (loadedCount: Int, hasMore: Bool, hasFoldCard: Bool, isFailed: Bool),
        loadMore: @escaping @MainActor () async -> Void, loadFolded: @escaping @MainActor () async -> Void
    ) {
        guard loadTask == nil else { return }
        showLoadAllConfirmation = false
        isTreeMode = true
        isLoadingAllForTree = true
        loadTask = Task { @MainActor [weak self] in
            defer {
                self?.isLoadingAllForTree = false
                self?.loadTask = nil
            }
            var rounds = 0
            var stagnantRounds = 0
            while !Task.isCancelled && rounds < 50 {
                let state = stateProvider()
                let effectiveTotal = max(totalCount, state.loadedCount, 1)
                self?.loadProgress = min(Double(state.loadedCount) / Double(effectiveTotal), 0.95)
                if !state.hasMore && !state.hasFoldCard { break }
                if state.hasMore { await loadMore() } else if state.hasFoldCard { await loadFolded() }
                let updated = stateProvider()
                if updated.isFailed { break }
                if updated.loadedCount == state.loadedCount && updated.hasMore == state.hasMore
                    && updated.hasFoldCard == state.hasFoldCard
                {
                    stagnantRounds += 1
                    if stagnantRounds >= 2 { break }
                } else {
                    stagnantRounds = 0
                }
                rounds += 1
                try? await Task.sleep(for: .milliseconds(180))
            }
            if !Task.isCancelled { self?.loadProgress = 1 }
        }
    }
    func toggleCollapse(nodeID: Int) {
        if collapsedNodeIDs.contains(nodeID) {
            collapsedNodeIDs.remove(nodeID)
        } else {
            collapsedNodeIDs.insert(nodeID)
        }
    }
    func focusParent(of node: CommentReplyTreeNode) {
        guard let parentID = node.parentID, parentID > 0 else { return }
        focusedNodeID = parentID
        focusScrollRevision &+= 1
    }
    func expandAncestors(of replyID: Int, in replies: [Comment], rootID: Int) {
        guard !collapsedNodeIDs.isEmpty else { return }
        var byID: [Int: Comment] = [:]
        for reply in replies where reply.rpid > 0 { byID[reply.rpid] = reply }
        var current = byID[replyID]?.parentID
        var visited: Set<Int> = [replyID]
        var steps = 0
        while let parentID = current, parentID > 0, parentID != rootID, steps < 256 {
            steps += 1
            guard visited.insert(parentID).inserted else { break }
            collapsedNodeIDs.remove(parentID)
            current = byID[parentID]?.parentID
        }
    }
    func visibleNodes(replies: [Comment], rootID: Int, blockedMIDs: Set<Int>) -> [CommentReplyTreeNode] {
        if let cache = visibleNodesCache,
            cache.rootID == rootID,
            cache.collapsedNodeIDs == collapsedNodeIDs,
            cache.blockedMIDs == blockedMIDs,
            Self.repliesMatch(cache.replies, replies)
        {
            return cache.nodes
        }
        let nodes = CommentReplyTreeBuilder.buildVisibleNodes(
            replies: replies, rootID: rootID, collapsedNodeIDs: collapsedNodeIDs, blockedMIDs: blockedMIDs)
        cachedTreeBuildCount += 1
        visibleNodesCache = VisibleNodesCache(
            rootID: rootID, replies: replies, collapsedNodeIDs: collapsedNodeIDs, blockedMIDs: blockedMIDs,
            nodes: nodes)
        return nodes
    }
    private static func repliesMatch(_ lhs: [Comment], _ rhs: [Comment]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        let sameStorage = lhs.withUnsafeBufferPointer { lhsBuffer in
            rhs.withUnsafeBufferPointer { rhsBuffer in lhsBuffer.baseAddress == rhsBuffer.baseAddress }
        }
        if sameStorage { return true }
        return lhs == rhs
    }
}

nonisolated enum CommentThreadedLayout {
    static let maxVisualDepth = 3
    static func visualDepth(for depth: Int) -> Int { min(max(depth, 0), maxVisualDepth) }
    static func indentWidth(for depth: Int) -> CGFloat {
        let level = visualDepth(for: depth)
        guard level > 0 else { return 0 }
        return 12 + CGFloat(level - 1) * 10
    }
}

@MainActor final class CommentTranslationStore: ObservableObject {
    static let shared = CommentTranslationStore()
    struct Entry: Equatable {
        var translatedContent: CommentContent?
        var showsTranslated, isLoading: Bool
    }
    @Published private var entries: [Int: Entry] = [:]
    let translationToggledPublisher = PassthroughSubject<Int, Never>()
    let entryChangedPublisher = PassthroughSubject<Int, Never>()
    private init() {}
    func entry(for rpid: Int) -> Entry? { entries[rpid] }
    func displayedContent(for comment: Comment) -> CommentContent? {
        guard let entry = entries[comment.rpid], entry.showsTranslated, let translatedContent = entry.translatedContent
        else { return comment.content }
        return translatedContent
    }
    func isShowingTranslation(for rpid: Int) -> Bool { entries[rpid]?.showsTranslated == true }
    func isLoading(for rpid: Int) -> Bool { entries[rpid]?.isLoading == true }
    private func publish(_ entry: Entry, for rpid: Int, toggled: Bool = true) {
        entries[rpid] = entry
        entryChangedPublisher.send(rpid)
        if toggled { translationToggledPublisher.send(rpid) }
    }
    func setCachedTranslation(_ content: CommentContent, for rpid: Int, show: Bool = true) {
        publish(Entry(translatedContent: content, showsTranslated: show, isLoading: false), for: rpid)
    }
    func toggleTranslation(
        for comment: Comment, target: CommentLikeTarget?, api: BiliAPIClient,
        onToast: (@MainActor (String) -> Void)? = nil
    ) async {
        let rpid = comment.rpid
        guard rpid > 0 else { return }
        var existing = entries[rpid] ?? Entry(translatedContent: nil, showsTranslated: false, isLoading: false)
        guard !existing.isLoading else { return }
        if existing.showsTranslated || existing.translatedContent != nil {
            existing.showsTranslated.toggle()
            publish(existing, for: rpid)
            return
        }
        guard let target, !target.oid.isEmpty, target.type > 0 else {
            onToast?("缺少评论上下文，暂无法翻译")
            return
        }
        existing.isLoading = true
        publish(existing, for: rpid, toggled: false)
        do {
            let translated = try await api.translateComment(oid: target.oid, type: target.type, rpid: rpid)
            publish(Entry(translatedContent: translated, showsTranslated: true, isLoading: false), for: rpid)
        } catch {
            entries[rpid]?.isLoading = false
            entryChangedPublisher.send(rpid)
            onToast?("翻译失败：\(error.localizedDescription)")
        }
    }
    func clear() { entries.removeAll() }
}

// MARK: - Shared Comment Thread Host Helpers (Video Detail & Dynamic)

nonisolated enum CommentReplyThreadPresentationPolicy {
    static let repliesLoadedAnchorScrollDelayMs = 180
    static let repliesLoadingAnchorScrollDelayMs = 120
    static let dialogLoadedFocusScrollDelayMs = 140
    static let dialogLoadingFocusScrollDelayMs = 90

    static func blockedMIDs(from rawMIDs: some Sequence<Int64>) -> Set<Int> {
        Set(rawMIDs.compactMap { Int(exactly: $0) })
    }

    static func totalReplyCount(rootReplyCount: Int?, loadedCount: Int) -> Int {
        max(rootReplyCount ?? 0, loadedCount)
    }

    static func anchorScrollDelayMilliseconds(isLoaded: Bool) -> Int {
        isLoaded ? repliesLoadedAnchorScrollDelayMs : repliesLoadingAnchorScrollDelayMs
    }

    static func dialogFocusScrollDelayMilliseconds(isLoaded: Bool) -> Int {
        isLoaded ? dialogLoadedFocusScrollDelayMs : dialogLoadingFocusScrollDelayMs
    }

    static func treeStateSnapshot(
        replyCount: Int,
        hasMoreReplies: Bool,
        hasFoldCard: Bool,
        state: LoadingState
    ) -> (loadedCount: Int, hasMore: Bool, hasFoldCard: Bool, isFailed: Bool) {
        let isFailed = if case .failed = state { true } else { false }
        return (replyCount, hasMoreReplies, hasFoldCard, isFailed)
    }

    static func shouldTriggerDialogFocusScroll(focusReplyID: Int, replyIDs: [Int]) -> Bool {
        replyIDs.contains(focusReplyID)
    }
}

enum CommentReplyComposerSource {
    case explicit((Comment) -> Void)
    case environment
}

struct CommentRepliesThreadTableHostView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.commentContentOwnerMID) private var commentContentOwnerMID
    @Environment(\.commentLikeTarget) private var commentLikeTarget
    @Environment(\.commentTimestampJumpContext) private var commentTimestampJumpContext
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.commentActionCoordinator) private var commentActionCoordinator
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.videoCommentReplyComposerAction) private var environmentReplyToComment
    @Environment(\.commentReplyChainProvider) private var replyChainProvider
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let rootComment: Comment
    let snapshot: VideoDetailCommentThreadRepliesSnapshot
    let selectedSort: CommentSort
    let blockedAuthorMIDs: Set<Int>
    let horizontalPadding: CGFloat
    let highlightedReplyID: Int?
    let isActiveScreen: Bool
    let accessibilityIdentifier: String?
    let replyComposerSource: CommentReplyComposerSource
    let treeStateProvider: @MainActor () -> (loadedCount: Int, hasMore: Bool, hasFoldCard: Bool, isFailed: Bool)
    let selectSort: (CommentSort) -> Void
    let showDialog: (Comment) -> Void
    let reload: () -> Void
    let loadMore: () -> Void
    let loadMoreAsync: @MainActor () async -> Void
    let loadFolded: () -> Void
    let loadFoldedAsync: @MainActor () async -> Void

    @StateObject private var treeCoordinator: CommentReplyTreeCoordinator
    @State private var didCompleteLoadedAnchorScroll = false
    @State private var anchorHighlightTrigger = 0
    @State private var scrollTargetID: Int?
    @State private var scrollRequestToken = 0
    @State private var scrollAnimated = true

    init(
        rootComment: Comment,
        snapshot: VideoDetailCommentThreadRepliesSnapshot,
        selectedSort: CommentSort,
        blockedAuthorMIDs: Set<Int>,
        horizontalPadding: CGFloat,
        highlightedReplyID: Int?,
        isActiveScreen: Bool,
        defaultViewMode: CommentReplySheetViewMode,
        accessibilityIdentifier: String? = nil,
        replyComposerSource: CommentReplyComposerSource = .environment,
        treeStateProvider: @escaping @MainActor () -> (loadedCount: Int, hasMore: Bool, hasFoldCard: Bool, isFailed: Bool),
        selectSort: @escaping (CommentSort) -> Void,
        showDialog: @escaping (Comment) -> Void,
        reload: @escaping () -> Void,
        loadMore: @escaping () -> Void,
        loadMoreAsync: @escaping @MainActor () async -> Void,
        loadFolded: @escaping () -> Void,
        loadFoldedAsync: @escaping @MainActor () async -> Void
    ) {
        self.rootComment = rootComment
        self.snapshot = snapshot
        self.selectedSort = selectedSort
        self.blockedAuthorMIDs = blockedAuthorMIDs
        self.horizontalPadding = horizontalPadding
        self.highlightedReplyID = highlightedReplyID
        self.isActiveScreen = isActiveScreen
        self.accessibilityIdentifier = accessibilityIdentifier
        self.replyComposerSource = replyComposerSource
        self.treeStateProvider = treeStateProvider
        self.selectSort = selectSort
        self.showDialog = showDialog
        self.reload = reload
        self.loadMore = loadMore
        self.loadMoreAsync = loadMoreAsync
        self.loadFolded = loadFolded
        self.loadFoldedAsync = loadFoldedAsync
        _treeCoordinator = StateObject(wrappedValue: CommentReplyTreeCoordinator(initialMode: defaultViewMode))
    }

    var body: some View {
        let totalReplyCount = CommentReplyThreadPresentationPolicy.totalReplyCount(
            rootReplyCount: rootComment.replyCount, loadedCount: snapshot.replies.count)
        let treeNodes: [CommentReplyTreeNode] =
            treeCoordinator.isTreeMode
            ? treeCoordinator.visibleNodes(
                replies: snapshot.replies, rootID: rootComment.rpid, blockedMIDs: blockedAuthorMIDs)
            : []
        let resolvedReplyAction: ((Comment) -> Void)? =
            switch replyComposerSource {
            case .explicit(let action): action
            case .environment: environmentReplyToComment?.closure
            }
        let cellEnvironment = VideoDetailCommentThreadCellEnvironment(
            dependencies: dependencies,
            libraryStore: dependencies.libraryStore,
            appTintColor: appTintColor,
            ownerMID: commentContentOwnerMID,
            commentLikeTarget: commentLikeTarget,
            commentTimestampJumpContext: commentTimestampJumpContext,
            commentModerationContext: moderationContext,
            commentActionCoordinator: commentActionCoordinator,
            openAppURL: openAppURL?.closure,
            openVideoOwnerRoute: openVideoOwnerRoute?.closure,
            replyToComment: resolvedReplyAction,
            replyChainProvider: replyChainProvider?.closure,
            reduceMotion: reduceMotion
        )

        VideoDetailCommentThreadTableViewHost(
            mode: .replies(
                rootComment: rootComment,
                snapshot: snapshot,
                totalReplyCount: totalReplyCount,
                selectedSort: selectedSort,
                isTreeMode: treeCoordinator.isTreeMode,
                isLoadingAllForTree: treeCoordinator.isLoadingAllForTree,
                treeProgress: treeCoordinator.loadProgress,
                treeNodes: treeNodes,
                collapsedNodeIDs: treeCoordinator.collapsedNodeIDs,
                highlightedReplyID: highlightedReplyID,
                anchorHighlightTrigger: anchorHighlightTrigger,
                focusedNodeID: treeCoordinator.focusedNodeID,
                focusScrollRevision: treeCoordinator.focusScrollRevision,
                scrollTargetID: scrollTargetID,
                scrollRequestToken: scrollRequestToken,
                scrollAnimated: scrollAnimated,
                selectSort: selectSort,
                showDialog: showDialog,
                onToggleCollapse: { id in treeCoordinator.toggleCollapse(nodeID: id) },
                onFocusParent: { node in treeCoordinator.focusParent(of: node) },
                reload: reload,
                loadMore: loadMore,
                loadFolded: loadFolded
            ),
            horizontalPadding: horizontalPadding,
            cellEnvironment: cellEnvironment,
            accessibilityIdentifier: accessibilityIdentifier
        )
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .task(id: "\(isActiveScreen)-\(highlightedReplyID ?? -1)-\(snapshot.state)-\(snapshot.replies.count)") {
            guard isActiveScreen, let targetID = highlightedReplyID, !didCompleteLoadedAnchorScroll,
                snapshot.replies.contains(where: { $0.id == targetID })
            else { return }
            let isLoaded = snapshot.state == .loaded
            if treeCoordinator.isTreeMode {
                treeCoordinator.expandAncestors(of: targetID, in: snapshot.replies, rootID: rootComment.rpid)
            }
            let delayMs = CommentReplyThreadPresentationPolicy.anchorScrollDelayMilliseconds(isLoaded: isLoaded)
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled else { return }
            if isLoaded { didCompleteLoadedAnchorScroll = true }
            scrollTargetID = targetID
            scrollAnimated = !reduceMotion
            scrollRequestToken &+= 1
            if isLoaded {
                anchorHighlightTrigger &+= 1
            }
        }
        .onChange(of: treeCoordinator.focusScrollRevision) { _, _ in
            guard let targetID = treeCoordinator.focusedNodeID else { return }
            scrollTargetID = targetID
            scrollAnimated = !reduceMotion
            scrollRequestToken &+= 1
        }
        .commentTreeLoadConfirmation(coordinator: treeCoordinator) {
            treeCoordinator.startLoadingAllAndEnableTree(
                totalCount: totalReplyCount,
                stateProvider: treeStateProvider,
                loadMore: loadMoreAsync,
                loadFolded: loadFoldedAsync
            )
        }
    }
}

struct CommentDialogThreadTableHostView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.commentContentOwnerMID) private var commentContentOwnerMID
    @Environment(\.commentLikeTarget) private var commentLikeTarget
    @Environment(\.commentTimestampJumpContext) private var commentTimestampJumpContext
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.commentActionCoordinator) private var commentActionCoordinator
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.videoCommentReplyComposerAction) private var environmentReplyToComment
    @Environment(\.commentReplyChainProvider) private var replyChainProvider
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let rootComment: Comment
    let focusReply: Comment
    let snapshot: VideoDetailCommentThreadDialogSnapshot
    let horizontalPadding: CGFloat
    var replyComposerSource: CommentReplyComposerSource = .environment
    let reload: () -> Void
    let loadMore: () -> Void

    @State private var didScrollOnLoad = false
    @State private var scrollTargetID: Int?
    @State private var scrollRequestToken = 0
    @State private var scrollAnimated = false

    var body: some View {
        let replyIDs = snapshot.items.map(\.id)
        let resolvedReplyAction: ((Comment) -> Void)? =
            switch replyComposerSource {
            case .explicit(let action): action
            case .environment: environmentReplyToComment?.closure
            }
        let cellEnvironment = VideoDetailCommentThreadCellEnvironment(
            dependencies: dependencies,
            libraryStore: dependencies.libraryStore,
            appTintColor: appTintColor,
            ownerMID: commentContentOwnerMID,
            commentLikeTarget: commentLikeTarget,
            commentTimestampJumpContext: commentTimestampJumpContext,
            commentModerationContext: moderationContext,
            commentActionCoordinator: commentActionCoordinator,
            openAppURL: openAppURL?.closure,
            openVideoOwnerRoute: openVideoOwnerRoute?.closure,
            replyToComment: resolvedReplyAction,
            replyChainProvider: replyChainProvider?.closure,
            reduceMotion: reduceMotion
        )

        VideoDetailCommentThreadTableViewHost(
            mode: .dialog(
                rootComment: rootComment,
                focusReply: focusReply,
                snapshot: snapshot,
                scrollTargetID: scrollTargetID,
                scrollRequestToken: scrollRequestToken,
                scrollAnimated: scrollAnimated,
                reload: reload,
                loadMore: loadMore
            ),
            horizontalPadding: horizontalPadding,
            cellEnvironment: cellEnvironment
        )
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .onAppear {
            requestFocusScrollIfPresent(replyIDs: replyIDs, animated: false)
        }
        .onChange(of: replyIDs) { _, newIDs in
            requestFocusScrollIfPresent(replyIDs: newIDs, animated: true)
        }
        .task(id: "\(focusReply.id)-\(snapshot.state)-\(replyIDs.count)") {
            guard !didScrollOnLoad,
                CommentReplyThreadPresentationPolicy.shouldTriggerDialogFocusScroll(
                    focusReplyID: focusReply.id, replyIDs: replyIDs)
            else { return }
            let isLoaded = snapshot.state == .loaded
            let delayMs = CommentReplyThreadPresentationPolicy.dialogFocusScrollDelayMilliseconds(isLoaded: isLoaded)
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled else { return }
            if isLoaded { didScrollOnLoad = true }
            requestFocusScrollIfPresent(replyIDs: replyIDs, animated: isLoaded)
        }
    }

    private func requestFocusScrollIfPresent(replyIDs: [Int], animated: Bool) {
        guard CommentReplyThreadPresentationPolicy.shouldTriggerDialogFocusScroll(
            focusReplyID: focusReply.id, replyIDs: replyIDs)
        else { return }
        scrollTargetID = focusReply.id
        scrollAnimated = animated
        scrollRequestToken &+= 1
    }
}

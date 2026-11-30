import Combine
import SwiftUI

nonisolated enum CommentTreePlaceholderReason: Equatable, Hashable, Sendable {
    case deleted
    case blocked

    var localizedTitle: String {
        switch self {
        case .deleted:
            return "原评论已删除"
        case .blocked:
            return "原评论已屏蔽"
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
        replies: [Comment],
        rootID: Int,
        collapsedNodeIDs: Set<Int> = [],
        blockedMIDs: Set<Int> = []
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

            if let dialogID = reply.dialogID,
               dialogID > 0,
               dialogID != reply.rpid,
               dialogID != rootID,
               byID[dialogID] == nil,
               placeholders[dialogID] == nil {
                placeholders[dialogID] = .deleted
            }
            if directParent != rootID, byID[directParent] == nil, placeholders[directParent] == nil {
                placeholders[directParent] = .deleted
            }
        }

        // 实体化缺失的父占位节点，保证子树结构不丢失
        for (missingID, reason) in placeholders.sorted(by: { $0.key < $1.key }) {
            let children = childrenByParent[missingID] ?? []
            guard !children.isEmpty else { continue }

            let synthesized = synthesizePlaceholder(
                id: missingID,
                rootID: rootID,
                children: children,
                byID: byID
            )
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
                if lhsTime != rhsTime {
                    return lhsTime < rhsTime
                }
                return lhs.rpid < rhs.rpid
            }
        }

        func countDescendants(of nodeID: Int, visited: inout Set<Int>) -> Int {
            guard let children = childrenByParent[nodeID], !children.isEmpty else { return 0 }
            var total = 0
            for child in children where visited.insert(child.rpid).inserted {
                total += 1 + countDescendants(of: child.rpid, visited: &visited)
            }
            return total
        }

        var result: [CommentReplyTreeNode] = []
        var visited: Set<Int> = []
        var hiddenByCollapse: Set<Int> = []

        func walk(comment: Comment, depth: Int, parentID: Int?) {
            guard visited.insert(comment.rpid).inserted else { return }
            let children = childrenByParent[comment.rpid] ?? []
            let isCollapsed = !children.isEmpty && collapsedNodeIDs.contains(comment.rpid)
            let collapsedCount: Int
            if isCollapsed {
                var descendantVisited = visited
                collapsedCount = countDescendants(of: comment.rpid, visited: &descendantVisited)
                hiddenByCollapse.formUnion(descendantVisited)
            } else {
                collapsedCount = 0
            }

            result.append(
                CommentReplyTreeNode(
                    id: comment.rpid,
                    comment: comment,
                    depth: depth,
                    parentID: parentID,
                    placeholderReason: placeholders[comment.rpid],
                    hasChildren: !children.isEmpty,
                    collapsedChildCount: collapsedCount
                )
            )

            guard !isCollapsed else { return }
            for child in children {
                walk(comment: child, depth: depth + 1, parentID: comment.rpid)
            }
        }

        for rootChild in childrenByParent[rootID] ?? [] {
            walk(comment: rootChild, depth: 0, parentID: nil)
        }

        // 将未挂接到 rootID 树上的孤儿分支兜底挂接在末尾，避免漏展示已拉取回复
        for reply in orderedUnique where !visited.contains(reply.rpid) && !hiddenByCollapse.contains(reply.rpid) {
            walk(comment: reply, depth: 0, parentID: nil)
        }

        return result
    }

    static func replyChain(
        endingAt target: Comment,
        in replies: [Comment],
        rootComment: Comment
    ) -> [Comment] {
        guard target.rpid != rootComment.rpid else { return [rootComment] }

        var byID: [Int: Comment] = [rootComment.rpid: rootComment]
        for reply in replies where reply.rpid > 0 {
            byID[reply.rpid] = reply
        }

        var chain: [Comment] = [target]
        var seen: Set<Int> = [target.rpid]
        var currentParentID = target.parentID
        var steps = 0

        while let pid = currentParentID, pid > 0, steps < 256 {
            steps += 1
            if pid == rootComment.rpid {
                break
            }
            guard seen.insert(pid).inserted, let parent = byID[pid] else {
                break
            }
            chain.append(parent)
            currentParentID = parent.parentID
        }

        if !seen.contains(rootComment.rpid) {
            chain.append(rootComment)
        }
        return chain.reversed()
    }

    private static func synthesizePlaceholder(
        id: Int,
        rootID: Int,
        children: [Comment],
        byID: [Int: Comment]
    ) -> Comment {
        let minTime = children.compactMap(\.ctime).min() ?? 0
        var targetName: String?
        var targetMID: Int?
        var anchorID: Int?

        for child in children {
            if let mention = child.content?.mentions.first {
                targetName = mention.name
                targetMID = mention.mid
            } else if let message = child.content?.message,
                      let extracted = extractReplyMentionName(from: message) {
                targetName = extracted
            }
            if let dialogID = child.dialogID, dialogID > 0, dialogID != id, byID[dialogID] != nil {
                anchorID = dialogID
            }
            if targetName != nil, anchorID != nil {
                break
            }
        }

        let member = targetName.map {
            CommentMember(mid: targetMID.map(String.init), uname: $0, avatar: nil)
        }
        return Comment(
            rpid: id,
            rootID: rootID,
            parentID: anchorID ?? rootID,
            dialogID: anchorID ?? id,
            member: member,
            content: CommentContent(message: nil),
            ctime: minTime
        )
    }

    private static func extractReplyMentionName(from message: String) -> String? {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("回复"),
              let atIndex = trimmed.firstIndex(of: "@")
        else { return nil }
        let afterAt = trimmed[trimmed.index(after: atIndex)...]
        guard let end = afterAt.firstIndex(where: { $0 == ":" || $0 == "：" || $0.isWhitespace }) else {
            return nil
        }
        let candidate = String(afterAt[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.isEmpty ? nil : candidate
    }
}

@MainActor
final class CommentReplyTreeCoordinator: ObservableObject {
    @Published var isTreeMode: Bool
    @Published var collapsedNodeIDs: Set<Int> = []
    @Published var isLoadingAllForTree = false
    @Published var loadProgress: Double = 0
    @Published var showLoadAllConfirmation = false
    @Published var focusedNodeID: Int?
    @Published var focusScrollRevision = 0
    private var loadTask: Task<Void, Never>?

    init(initialMode: CommentReplySheetViewMode = .linear) {
        self.isTreeMode = (initialMode == .tree)
    }

    deinit {
        loadTask?.cancel()
    }

    func toggleTreeModeTapped(
        totalCount: Int,
        stateProvider: @escaping @MainActor () -> (loadedCount: Int, hasMore: Bool, hasFoldCard: Bool, isFailed: Bool),
        loadMore: @escaping @MainActor () async -> Void,
        loadFolded: @escaping @MainActor () async -> Void
    ) {
        if isTreeMode {
            loadTask?.cancel()
            loadTask = nil
            isLoadingAllForTree = false
            isTreeMode = false
            return
        }
        if isLoadingAllForTree {
            return
        }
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
                totalCount: totalCount,
                stateProvider: stateProvider,
                loadMore: loadMore,
                loadFolded: loadFolded
            )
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
        loadMore: @escaping @MainActor () async -> Void,
        loadFolded: @escaping @MainActor () async -> Void
    ) {
        guard loadTask == nil else { return }
        showLoadAllConfirmation = false
        // 立即切换至树状模式，避免弱网或分页较多时界面长时间无响应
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
                if !state.hasMore && !state.hasFoldCard {
                    break
                }
                if state.hasMore {
                    await loadMore()
                } else if state.hasFoldCard {
                    await loadFolded()
                }
                let updated = stateProvider()
                if updated.isFailed {
                    break
                }
                if updated.loadedCount == state.loadedCount
                    && updated.hasMore == state.hasMore
                    && updated.hasFoldCard == state.hasFoldCard {
                    stagnantRounds += 1
                    if stagnantRounds >= 2 {
                        break
                    }
                } else {
                    stagnantRounds = 0
                }
                rounds += 1
                try? await Task.sleep(for: .milliseconds(180))
            }
            if !Task.isCancelled {
                self?.loadProgress = 1
            }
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
}

/// iOS 原生大纲树状布局参数：限制最大缩进 3 层以保护移动端正文可读宽度。
nonisolated enum CommentThreadedLayout {
    static let maxVisualDepth = 3

    static func visualDepth(for depth: Int) -> Int {
        min(max(depth, 0), maxVisualDepth)
    }

    static func indentWidth(for depth: Int) -> CGFloat {
        let level = visualDepth(for: depth)
        guard level > 0 else { return 0 }
        return 12 + CGFloat(level - 1) * 10
    }
}

struct CommentThreadedNodeRow<RowContent: View>: View {
    @Environment(\.appThemeTintColor) private var appTintColor

    let node: CommentReplyTreeNode
    let isCollapsed: Bool
    let isHighlighted: Bool
    let onToggleCollapse: (() -> Void)?
    let onFocusParent: (() -> Void)?
    @ViewBuilder let content: () -> RowContent

    private var visualDepth: Int {
        CommentThreadedLayout.visualDepth(for: node.depth)
    }

    private var indentWidth: CGFloat {
        CommentThreadedLayout.indentWidth(for: node.depth)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reason = node.placeholderReason {
                placeholderBanner(reason: reason)
            } else {
                content()
            }

            if node.hasChildren || (node.depth > 0 && onFocusParent != nil) {
                branchControls
                    .padding(
                        .leading,
                        node.depth > 0
                            ? CommentRowMetrics.nestedSubReplyContentLeadingOffset
                            : CommentRowMetrics.subReplyContentLeadingOffset
                    )
                    .padding(.top, 2)
                    .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, indentWidth)
        .overlay(alignment: .leading) {
            if visualDepth > 0 {
                Capsule()
                    .fill(isHighlighted ? appTintColor.opacity(0.85) : Color(uiColor: .separator).opacity(0.65))
                    .frame(width: 2)
                    .padding(.vertical, 8)
                    .padding(.leading, max(indentWidth - 8, 2))
                    .padding(.trailing, 4)
                    .frame(maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if let onToggleCollapse {
                            onToggleCollapse()
                        } else {
                            onFocusParent?()
                        }
                    }
            }
        }
        .commentHighlightFlash(
            isHighlighted: isHighlighted,
            tintColor: appTintColor,
            steadyOpacity: 0.0
        )
    }

    private var branchControls: some View {
        HStack(spacing: 12) {
            if node.hasChildren, let onToggleCollapse {
                Button(action: onToggleCollapse) {
                    if isCollapsed {
                        Label(
                            "展开 \(max(node.collapsedChildCount, 1)) 条回复",
                            systemImage: "chevron.right"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .frame(minHeight: 24)
                        .background(
                            Color(uiColor: .secondarySystemFill),
                            in: Capsule()
                        )
                    } else {
                        Label("收起", systemImage: "chevron.up")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(CommentPalette.secondaryMeta)
                    }
                }
                .buttonStyle(.plain)
            }

            if node.depth > 0, let onFocusParent {
                Button(action: onFocusParent) {
                    Label("父评论", systemImage: "arrow.turn.left.up")
                        .font(.caption2)
                        .foregroundStyle(CommentPalette.tertiaryMeta)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func placeholderBanner(reason: CommentTreePlaceholderReason) -> some View {
        let authorName = node.comment.member?.uname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return HStack(spacing: 6) {
            Image(systemName: reason == .deleted ? "trash" : "eye.slash")
                .font(.caption2)
            Text(authorName.isEmpty ? reason.localizedTitle : "\(authorName)：\(reason.localizedTitle)")
                .font(.caption)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Color(uiColor: .secondarySystemFill),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .padding(.vertical, 6)
    }
}

extension View {
    func commentTreeLoadConfirmation(
        coordinator: CommentReplyTreeCoordinator,
        onConfirm: @escaping @MainActor () -> Void
    ) -> some View {
        alert(
            "加载全部回复以展示完整树状对话？",
            isPresented: Binding(
                get: { coordinator.showLoadAllConfirmation },
                set: { if !$0 { coordinator.showLoadAllConfirmation = false } }
            )
        ) {
            Button("加载全部并建树", action: onConfirm)
            Button("先看已加载回复") {
                coordinator.enableTreeWithLoadedReplies()
            }
            Button("取消", role: .cancel) {
                coordinator.showLoadAllConfirmation = false
            }
        } message: {
            Text("当前楼中楼页数较多，也可以先按已加载回复立即切换为树状视图。")
        }
    }
}

import Foundation

extension VideoDetailViewModel {
    func dialogReplies(for root: Comment, reply: Comment) -> [Comment] {
        let key = dialogKey(root: root, reply: reply)
        return dialogThreads[key] ?? localDialogReplies(root: root, reply: reply)
    }

    func dialogState(for root: Comment, reply: Comment) -> LoadingState {
        dialogThreadStates[dialogKey(root: root, reply: reply)] ?? .idle
    }

    func loadDialog(for root: Comment, reply: Comment) async {
        let key = dialogKey(root: root, reply: reply)
        guard !(dialogThreadStates[key]?.isLoading ?? false) else { return }
        if dialogThreads[key] != nil, dialogThreadStates[key] == .loaded {
            return
        }
        await loadDialogPage(for: root, reply: reply, reset: true)
    }

    func reloadDialog(for root: Comment, reply: Comment) async {
        await loadDialogPage(for: root, reply: reply, reset: true)
    }

    func loadMoreDialog(for root: Comment, reply: Comment) async {
        let key = dialogKey(root: root, reply: reply)
        guard dialogThreadHasMore[key] == true,
              !(dialogThreadStates[key]?.isLoading ?? false)
        else { return }
        await loadDialogPage(for: root, reply: reply, reset: false)
    }

    func loadDialogPage(for root: Comment, reply: Comment, reset: Bool = true) async {
        guard let target = commentTarget else {
            dialogThreadStates[dialogKey(root: root, reply: reply)] = .failed("没有找到评论对象，无法加载对话")
            return
        }

        let key = dialogKey(root: root, reply: reply)
        let token = beginDialogThreadLoad(for: key)
        defer {
            clearDialogThreadLoadIfCurrent(key: key, token: token)
        }
        if reset {
            dialogThreadOffsets[key] = nil
            dialogThreadHasMore[key] = false
        }
        let fallbackReplies = filteredComments(localDialogReplies(root: root, reply: reply))

        guard let dialogID = reply.dialogID, dialogID > 0 else {
            guard isCurrentDialogThreadLoad(key: key, rootID: root.id, token: token, target: target) else {
                return
            }
            dialogThreads[key] = fallbackReplies
            dialogThreadHasMore[key] = false
            dialogThreadStates[key] = .loaded
            return
        }

        dialogThreadStates[key] = .loading
        do {
            let offset = reset ? nil : dialogThreadOffsets[key]
            let page = try await api.fetchCommentDialog(
                oid: target.oid,
                type: target.type,
                root: root.rpid,
                dialog: dialogID,
                offset: offset
            )
            guard isCurrentDialogThreadLoad(key: key, rootID: root.id, token: token, target: target) else {
                return
            }
            let fetchedReplies = filteredComments(page.replies ?? [])
            let existingCount: Int
            let resolvedReplies: [Comment]
            if reset {
                existingCount = 0
                let merged = uniqueComments(fetchedReplies + fallbackReplies)
                resolvedReplies = merged.isEmpty ? fallbackReplies : merged
            } else {
                let existing = dialogThreads[key] ?? fallbackReplies
                existingCount = existing.count
                resolvedReplies = uniqueComments(existing + fetchedReplies)
            }
            dialogThreads[key] = resolvedReplies
            let nextOffset = page.cursor?.effectiveNext
            let hasMore = CommentThreadPaginationPolicy.hasMoreDialogReplies(
                page: page,
                requestOffset: offset,
                reset: reset,
                existingCount: existingCount,
                mergedCount: resolvedReplies.count
            )
            dialogThreadOffsets[key] = hasMore ? nextOffset : nil
            dialogThreadHasMore[key] = hasMore
            dialogThreadStates[key] = .loaded
        } catch {
            if Self.isCommentLoadCancellation(error) {
                if isCurrentDialogThreadLoad(key: key, rootID: root.id, token: token, target: target),
                   dialogThreadStates[key]?.isLoading == true {
                    dialogThreadStates[key] = .idle
                }
                return
            }
            guard isCurrentDialogThreadLoad(key: key, rootID: root.id, token: token, target: target) else {
                return
            }
            dialogThreads[key] = uniqueComments(filteredComments(dialogThreads[key] ?? []) + fallbackReplies)
            dialogThreadStates[key] = .failed(error.localizedDescription)
        }
    }
}

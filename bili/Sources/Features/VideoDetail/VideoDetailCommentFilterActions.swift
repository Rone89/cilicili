import Foundation
import UIKit

extension VideoDetailViewModel {
    func appendUniqueComments(_ more: [Comment]) {
        var seen = Set(comments.map(\.id))
        comments.append(contentsOf: more.filter { seen.insert($0.id).inserted })
    }

    func filteredComments(_ values: [Comment]) -> [Comment] {
        libraryStore.commentFilterPolicy.filter(values)
    }

    func refilterLoadedComments(policy: BiliCommentFilterPolicy) {
        // @Published sends before LibraryStore stores the new value, so use the emitted policy directly.
        comments = policy.filter(comments)
        replyThreads = replyThreads.mapValues { policy.filter($0) }
        dialogThreads = dialogThreads.mapValues { policy.filter($0) }
        scheduleFilteredCommentsReload()
    }

    func scheduleFilteredCommentsReload() {
        cancelCommentsLoadingTask()
        clearCommentThreadLoads()
        let anchor = commentThreadState.deepLinkAnchor
        clearCommentThreadCaches()
        commentThreadState.deepLinkAnchor = anchor
        commentListState.needsThreadReload = true
        let generation = commentPageLoadGeneration
        let reloadTask = Task { @MainActor [weak self] in
            guard let self, !self.isPlaybackInvalidatedForNavigation,
                  self.commentPageLoadGeneration == generation else { return }
            await self.loadInitialComments()
        }
        trackBackgroundTask(reloadTask)
    }

    func dialogKey(root: Comment, reply: Comment) -> String {
        VideoDetailCommentThreadResolver.dialogKey(root: root, reply: reply)
    }

    func localDialogReplies(root: Comment, reply: Comment) -> [Comment] {
        VideoDetailCommentThreadResolver.localDialogReplies(
            reply, siblings: replies(for: root)
        )
    }

    func uniqueComments(_ comments: [Comment]) -> [Comment] {
        VideoDetailCommentThreadResolver.uniqueComments(comments)
    }

    func removeCommentLocally(rpid: Int) {
        comments = comments.compactMap { comment in
            guard comment.id != rpid else { return nil }
            return comment.removingReplies(matching: rpid)
        }
        var updatedReplies = replyThreads
        updatedReplies[rpid] = nil
        for key in updatedReplies.keys {
            updatedReplies[key] = updatedReplies[key]?.filter { $0.id != rpid }
        }
        replyThreads = updatedReplies
        dialogThreads = dialogThreads.mapValues { $0.filter { $0.id != rpid } }
    }

    func updatePinnedCommentLocally(rpid: Int, pinned: Bool) {
        var updated = comments.map { comment -> Comment in
            if comment.id == rpid {
                return comment.withPinned(pinned)
            }
            return pinned && comment.isPinned ? comment.withPinned(false) : comment
        }
        if pinned, let index = updated.firstIndex(where: { $0.id == rpid }), index > 0 {
            let item = updated.remove(at: index)
            updated.insert(item, at: 0)
        }
        comments = updated
    }

    func removeCommentsByAuthorLocally(mid: Int64) {
        let midText = String(mid)
        func matchesAuthor(_ comment: Comment) -> Bool {
            comment.member?.mid?.trimmingCharacters(in: .whitespacesAndNewlines) == midText
        }
        comments = comments.filter { !matchesAuthor($0) }
        replyThreads = replyThreads.mapValues { $0.filter { !matchesAuthor($0) } }
        dialogThreads = dialogThreads.mapValues { $0.filter { !matchesAuthor($0) } }
    }

    func makeCommentModerationContext() -> CommentModerationContext? {
        guard let commentTarget else { return nil }
        let bvid = detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        let referer = bvid.isEmpty ? "https://www.bilibili.com" : "https://www.bilibili.com/video/\(bvid)"
        guard let likeTarget = CommentLikeTarget(oid: commentTarget.oid, type: commentTarget.type, referer: referer) else {
            return nil
        }
        return CommentModerationContext(
            target: likeTarget,
            api: api,
            contentOwnerMID: detail.owner?.mid,
            onDeleteLocal: { [weak self] comment in
                self?.removeCommentLocally(rpid: comment.rpid)
            },
            onPinLocal: { [weak self] comment, pinned in
                self?.updatePinnedCommentLocally(rpid: comment.rpid, pinned: pinned)
            },
            onBlockAuthorLocal: { [weak self] mid in
                self?.removeCommentsByAuthorLocally(mid: mid)
            },
            onToast: { [weak self] message in
                self?.transientFeedbackToast = VideoDetailTransientToast(message: message)
            }
        )
    }

    func makeRichCommentComposerExtras() -> RichCommentComposerExtras {
        var suggestions = [RichCommentMentionSuggestion]()
        if let owner = detail.owner, owner.mid > 0, !owner.name.isEmpty {
            suggestions.append(
                RichCommentMentionSuggestion(
                    mid: owner.mid,
                    name: owner.name,
                    face: owner.face?.normalizedBiliURL(),
                    roleLabel: "UP 主"
                )
            )
        }
        return RichCommentComposerExtras(
            suggestedMentions: suggestions,
            currentPlaybackSeconds: { [weak self] in
                self?.stablePlayerViewModel?.currentTime
            },
            captureVideoFrameJPEGData: { [weak self] in
                self?.stablePlayerViewModel?.captureVideoFrameImage()?.jpegData(compressionQuality: 0.88)
            }
        )
    }
}

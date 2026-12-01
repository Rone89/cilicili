import SwiftUI
import UIKit

enum CommentInteractionSettings {
    // Keep the persisted key so the user's existing switch choice survives the gesture change.
    static let longPressActionsEnabledKey = "cc.bili.commentTapActionsEnabled.v1"
    nonisolated static let limitsSheetMaxHeightKey = "cc.bili.commentSheetLimitsMaxHeight.v1"
    nonisolated static let defaultLimitsSheetMaxHeight = true
    nonisolated static let limitedSheetDetentFraction: CGFloat = 0.72
    nonisolated static let secondarySheetDetentFraction: CGFloat = 0.80
}

@MainActor
enum CommentCopyAction {
    static func copy(_ text: String) {
        UIPasteboard.general.string = text
    }
}

private struct CommentCopyContextMenu: ViewModifier {
    let text: String?
    let title: String

    func body(content: Content) -> some View {
        if let copyText = text?.commentCopyText {
            content.contextMenu {
                Button {
                    CommentCopyAction.copy(copyText)
                } label: {
                    Label(title, systemImage: "doc.on.doc")
                }
            }
        } else {
            content
        }
    }
}

extension View {
    func commentCopyContextMenu(
        text: String?,
        title: String
    ) -> some View {
        modifier(
            CommentCopyContextMenu(
                text: text,
                title: title
            )
        )
    }

    func commentActionsMenu(
        longPressEnabled: Bool,
        text: String?,
        copyTitle: String,
        replyAction: (() -> Void)?,
        comment: Comment? = nil
    ) -> some View {
        modifier(
            CommentActionsMenu(
                longPressEnabled: longPressEnabled,
                text: text,
                copyTitle: copyTitle,
                replyAction: replyAction,
                comment: comment
            )
        )
    }
}

private struct CommentActionsMenu: ViewModifier {
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.commentActionCoordinator) private var coordinator
    @Environment(\.commentReplyChainProvider) private var replyChainProvider
    let longPressEnabled: Bool
    let text: String?
    let copyTitle: String
    let replyAction: (() -> Void)?
    let comment: Comment?

    func body(content: Content) -> some View {
        let copyText = text?.commentCopyText
        let hasModeration = comment != nil && moderationContext != nil
        if copyText != nil || replyAction != nil || hasModeration || (comment != nil && coordinator != nil) {
            content.contextMenu {
                if let replyAction {
                    Button {
                        replyAction()
                    } label: {
                        Label("回复", systemImage: "arrowshape.turn.up.left")
                    }
                }
                if let copyText {
                    Button {
                        CommentCopyAction.copy(copyText)
                    } label: {
                        Label(copyTitle, systemImage: "doc.on.doc")
                    }
                    if let coordinator {
                        Button {
                            coordinator.presentFreeCopy(text: copyText)
                        } label: {
                            Label("自由选择与过滤", systemImage: "text.viewfinder")
                        }
                    }
                }
                if let comment, let coordinator {
                    Button {
                        coordinator.presentShareCard(
                            CommentShareCardPayload(
                                comments: [comment],
                                target: moderationContext?.target,
                                contentOwnerMID: moderationContext?.contentOwnerMID
                            )
                        )
                    } label: {
                        Label("保存评论图片", systemImage: "photo.on.rectangle")
                    }
                    if let replyChainProvider,
                       (comment.rootID ?? 0) > 0,
                       comment.rootID != comment.rpid {
                        Button {
                            let chain = replyChainProvider(comment)
                            coordinator.presentShareCard(
                                CommentShareCardPayload(
                                    comments: chain.isEmpty ? [comment] : chain,
                                    target: moderationContext?.target,
                                    contentOwnerMID: moderationContext?.contentOwnerMID
                                )
                            )
                        } label: {
                            Label("保存对话链图片", systemImage: "rectangle.stack")
                        }
                    }
                }
                if let comment, let moderationContext {
                    let isDisliked = moderationContext.isDisliked(comment)
                    Button {
                        Task { await moderationContext.toggleDislike(comment) }
                    } label: {
                        Label(
                            isDisliked ? "取消点踩" : "点踩",
                            systemImage: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown"
                        )
                    }

                    if moderationContext.canPin(comment) {
                        Button {
                            Task { await moderationContext.togglePin(comment) }
                        } label: {
                            Label(
                                comment.isPinned ? "取消置顶" : "设为置顶",
                                systemImage: comment.isPinned ? "pin.slash" : "pin"
                            )
                        }
                    }

                    if moderationContext.canDelete(comment) {
                        Button(role: .destructive) {
                            if let coordinator {
                                coordinator.requestDelete(comment, context: moderationContext)
                            } else {
                                Task { await moderationContext.deleteComment(comment) }
                            }
                        } label: {
                            Label("删除评论", systemImage: "trash")
                        }
                    } else if comment.rpid > 0 {
                        if let coordinator {
                            Button {
                                coordinator.requestReport(comment, context: moderationContext)
                            } label: {
                                Label("举报评论", systemImage: "exclamationmark.bubble")
                            }
                        }
                        if moderationContext.canBlockAuthor(comment) {
                            Button(role: .destructive) {
                                if let coordinator {
                                    coordinator.requestBlock(comment, context: moderationContext)
                                } else {
                                    Task { await moderationContext.blockAuthor(of: comment) }
                                }
                            } label: {
                                Label("屏蔽该用户", systemImage: "person.slash")
                            }
                        }
                    }
                }
            }
        } else {
            content
        }
    }
}

private extension String {
    var commentCopyText: String? {
        let value = removingHTMLTags()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

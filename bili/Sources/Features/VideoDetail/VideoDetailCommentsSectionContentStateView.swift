import SwiftUI

private struct VideoDetailCommentsEmptyStateMinimumHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var videoDetailCommentsEmptyStateMinimumHeight: CGFloat {
        get { self[VideoDetailCommentsEmptyStateMinimumHeightKey.self] }
        set { self[VideoDetailCommentsEmptyStateMinimumHeightKey.self] = newValue }
    }
}

struct CommentsSectionContentStateView: View {
    let state: CommentsSectionContentState
    @ObservedObject var store: VideoDetailCommentsRenderStore
    let style: CommentSectionStyle
    let maxVisibleComments: Int?
    let actions: VideoDetailCommentsSectionActions
    @Environment(\.videoDetailCommentsEmptyStateMinimumHeight) private var emptyStateMinimumHeight
    @Environment(\.commentSectionHorizontalPadding) private var configuredHorizontalPadding

    private var horizontalPadding: CGFloat {
        configuredHorizontalPadding ?? style.horizontalPadding
    }

    var body: some View {
        switch state {
        case .loading:
            CommentsSkeletonContent(horizontalPadding: horizontalPadding)
        case .failed(let message):
            CommentUnavailableStateView(
                kind: .failed(
                    message: message,
                    retry: actions.retryCommentsAction
                )
            )
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: emptyStateMinimumHeight, alignment: .center)
        case .empty:
            CommentUnavailableStateView(
                kind: .empty(openCommentComposer: actions.openCommentComposer)
            )
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: emptyStateMinimumHeight, alignment: .center)
        case .reloadPrompt:
            CommentUnavailableStateView(
                kind: .reloadPrompt(retry: actions.retryCommentsAction)
            )
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: emptyStateMinimumHeight, alignment: .center)
        case .spacer:
            Color.clear
                .frame(height: 1)
        case .loaded:
            CommentsSectionLoadedList(
                store: store,
                style: style,
                horizontalPadding: horizontalPadding,
                maxVisibleComments: maxVisibleComments,
                actions: actions
            )
        }
    }
}

private struct CommentsSectionErrorContent: View {
    let message: String
    let horizontalPadding: CGFloat
    let retryComments: () -> Void

    var body: some View {
        CommentErrorView(message: message, retry: retryComments)
        .padding(.horizontal, horizontalPadding)
    }
}

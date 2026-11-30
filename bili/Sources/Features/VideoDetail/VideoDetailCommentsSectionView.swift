import SwiftUI

private struct CommentSectionHorizontalPaddingKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    var commentSectionHorizontalPadding: CGFloat? {
        get { self[CommentSectionHorizontalPaddingKey.self] }
        set { self[CommentSectionHorizontalPaddingKey.self] = newValue }
    }
}

struct CommentsSectionView: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    @ObservedObject var store: VideoDetailCommentsRenderStore
    let style: CommentSectionStyle
    let maxVisibleComments: Int?
    let autoLoads: Bool
    let actions: VideoDetailCommentsSectionActions
    let lifecycleActions: CommentsSectionLifecycleActions
    let verticalPadding: CGFloat

    init(
        store: VideoDetailCommentsRenderStore,
        style: CommentSectionStyle,
        maxVisibleComments: Int?,
        autoLoads: Bool = true,
        actions: VideoDetailCommentsSectionActions,
        verticalPadding: CGFloat = 9
    ) {
        self.store = store
        self.style = style
        self.maxVisibleComments = maxVisibleComments
        self.autoLoads = autoLoads
        self.actions = actions
        self.verticalPadding = verticalPadding
        lifecycleActions = CommentsSectionLifecycleActionsBuilder(
            autoLoads: autoLoads,
            beginInitialCommentsLoad: actions.beginInitialCommentsLoad
        )
        .actions
    }

    private var commentsLoadTaskID: String {
        store.commentsLoadTaskID(autoLoads: autoLoads)
    }

    private var horizontalPadding: CGFloat {
        standardHorizontalInset
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CommentsSectionHeader(
                store: store,
                style: style,
                openCommentComposer: actions.openCommentComposer,
                selectCommentSort: actions.selectCommentSortAction
            )

            CommentsSectionContent(
                store: store,
                style: style,
                maxVisibleComments: maxVisibleComments,
                shouldShowLoadingPlaceholder: shouldShowLoadingPlaceholder,
                actions: actions
            )
        }
        .padding(.vertical, verticalPadding)
        .background(style == .grouped ? VideoDetailTheme.surface : Color.clear)
        .environment(\.commentSectionHorizontalPadding, horizontalPadding)
        .commentsSectionLifecycle(taskID: commentsLoadTaskID, actions: lifecycleActions)
    }

    private var shouldShowLoadingPlaceholder: Bool {
        store.state.isLoading || (autoLoads && store.state == .idle)
    }
}

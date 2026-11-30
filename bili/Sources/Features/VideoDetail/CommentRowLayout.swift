import SwiftUI

private struct VideoCommentReplyComposerActionKey: EnvironmentKey {
    static let defaultValue: ((Comment) -> Void)? = nil
}

extension EnvironmentValues {
    var videoCommentReplyComposerAction: ((Comment) -> Void)? {
        get { self[VideoCommentReplyComposerActionKey.self] }
        set { self[VideoCommentReplyComposerActionKey.self] = newValue }
    }
}

enum CommentRowMetrics {
    static let avatarSize: CGFloat = 34
    static let replyRootAvatarSize: CGFloat = 36
    static let subReplyAvatarSize: CGFloat = 30
    static let nestedSubReplyAvatarSize: CGFloat = 28
    static let avatarSpacing: CGFloat = 10
    static let contentLeadingOffset: CGFloat = avatarSize + avatarSpacing
    static let subReplyContentLeadingOffset: CGFloat = subReplyAvatarSize + avatarSpacing
    static let nestedSubReplyContentLeadingOffset: CGFloat = nestedSubReplyAvatarSize + avatarSpacing
}

struct CommentSheetSectionBand: View {
    var body: some View {
        Rectangle()
            .fill(Color(uiColor: .secondarySystemFill).opacity(0.6))
            .frame(height: 6)
    }
}

struct CommentPinnedBadge: View {
    @Environment(\.appThemeTintColor) private var appTintColor

    var body: some View {
        Text("置顶")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(appTintColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                appTintColor.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
            )
            .accessibilityLabel("置顶评论")
    }
}

struct CommentUpLikedBadge: View {
    @Environment(\.appThemeTintColor) private var appTintColor

    var body: some View {
        Text("UP主觉得很赞")
            .font(.caption2.weight(.medium))
            .foregroundStyle(appTintColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                appTintColor.opacity(0.1),
                in: Capsule()
            )
    }
}

struct CommentRepliesHeaderBar: View {
    let totalCount: Int
    let selectedSort: CommentSort
    var isInteractive: Bool = true
    var showsTreeToggle: Bool = false
    var isTreeMode: Bool = false
    var isLoadingAllForTree: Bool = false
    var treeProgress: Double = 0
    var onToggleTreeMode: (() -> Void)? = nil
    let selectSort: (CommentSort) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text("全部回复 · \(BiliFormatters.compactCount(max(totalCount, 0)))")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CommentPalette.authorName)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Spacer(minLength: 6)

                HStack(spacing: 6) {
                    if showsTreeToggle, let onToggleTreeMode {
                        if isLoadingAllForTree {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Picker(
                            "回复查看方式",
                            selection: Binding(
                                get: { isTreeMode ? CommentReplySheetViewMode.tree : .linear },
                                set: { nextMode in
                                    let wantsTree = (nextMode == .tree)
                                    guard wantsTree != isTreeMode else { return }
                                    onToggleTreeMode()
                                }
                            )
                        ) {
                            Text(CommentReplySheetViewMode.linear.title)
                                .tag(CommentReplySheetViewMode.linear)
                            Text(CommentReplySheetViewMode.tree.title)
                                .tag(CommentReplySheetViewMode.tree)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                        .fixedSize()
                        .accessibilityIdentifier("comments.replies.mode.picker")
                        .accessibilityLabel(isTreeMode ? "当前为树状对话视图，可切换为线性" : "当前为线性平铺视图，可切换为树状")
                    }

                    CommentSortControl(
                        selectedSort: selectedSort,
                        isInteractive: isInteractive && !isTreeMode,
                        style: .compact,
                        selectSort: selectSort
                    )
                    .fixedSize()
                }
            }

            if isLoadingAllForTree {
                ProgressView(value: min(max(treeProgress, 0.05), 1))
                    .tint(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comments.replies.header")
    }
}

struct CommentRowLayout<Avatar: View, Header: View, BodyContent: View, Media: View, Reply: View>: View {
    let avatar: Avatar
    let header: Header
    let bodyContent: BodyContent
    let media: Media
    let reply: Reply
    let showsUpLikedBadge: Bool
    let fullRowReplyAction: (() -> Void)?
    let fullRowReplyAccessibilityLabel: String

    init(
        showsUpLikedBadge: Bool = false,
        fullRowReplyAction: (() -> Void)? = nil,
        fullRowReplyAccessibilityLabel: String = "回复评论",
        @ViewBuilder avatar: () -> Avatar,
        @ViewBuilder header: () -> Header,
        @ViewBuilder bodyContent: () -> BodyContent,
        @ViewBuilder media: () -> Media,
        @ViewBuilder reply: () -> Reply
    ) {
        self.avatar = avatar()
        self.header = header()
        self.bodyContent = bodyContent()
        self.media = media()
        self.reply = reply()
        self.showsUpLikedBadge = showsUpLikedBadge
        self.fullRowReplyAction = fullRowReplyAction
        self.fullRowReplyAccessibilityLabel = fullRowReplyAccessibilityLabel
    }

    var body: some View {
        DynamicCommentFullRowReplyTarget(
            action: fullRowReplyAction,
            accessibilityLabel: fullRowReplyAccessibilityLabel
        ) {
            HStack(alignment: .top, spacing: CommentRowMetrics.avatarSpacing) {
                avatar

                VStack(alignment: .leading, spacing: 0) {
                    header
                    bodyContent.padding(.top, 4)
                    if showsUpLikedBadge {
                        CommentUpLikedBadge()
                            .padding(.top, 6)
                    }
                    media.padding(.top, 8)
                    reply.padding(.top, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            }
            .padding(.vertical, 12)
        }
    }
}

struct DynamicCommentFullRowReplyTarget<Content: View>: View {
    let action: (() -> Void)?
    let accessibilityLabel: String
    @ViewBuilder let content: () -> Content

    init(
        action: (() -> Void)?,
        accessibilityLabel: String,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.action = action
        self.accessibilityLabel = accessibilityLabel
        self.content = content
    }

    var body: some View {
        // 注意：按钮占位 `maxHeight: .infinity` 会随提议高度伸缩——ZStack 高度
        // = max(提议, 内容)。因此离屏测高必须提议高度 0（弹性部分收敛到 0，
        // ZStack 恰好等于内容理想高度）；提议无限会得到被撑爆的假高度。
        ZStack(alignment: .topLeading) {
            if let action {
                Button(action: action) {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityHint("轻点以回复")
                .accessibilityIdentifier("dynamic.comment.reply.fullRow")
            }

            content()
                .zIndex(1)
        }
        .frame(
            maxWidth: .infinity,
            minHeight: action == nil ? nil : 44,
            alignment: .topLeading
        )
        .dynamicCommentHitArea(.reply)
    }
}

private struct CommentHighlightFlashModifier: ViewModifier {
    let isHighlighted: Bool
    let tintColor: Color
    let steadyOpacity: Double
    @State private var flashOpacity: Double = 0

    func body(content: Content) -> some View {
        content
            .background(tintColor.opacity(flashOpacity))
            .onAppear {
                triggerFlashIfNeeded()
            }
            .onChange(of: isHighlighted) { _, _ in
                triggerFlashIfNeeded()
            }
    }

    private func triggerFlashIfNeeded() {
        guard isHighlighted else {
            flashOpacity = 0
            return
        }
        flashOpacity = max(0.18, steadyOpacity)
        withAnimation(.easeOut(duration: 0.95).delay(0.15)) {
            flashOpacity = steadyOpacity
        }
    }
}

extension View {
    func commentHighlightFlash(
        isHighlighted: Bool,
        tintColor: Color,
        steadyOpacity: Double = 0
    ) -> some View {
        modifier(
            CommentHighlightFlashModifier(
                isHighlighted: isHighlighted,
                tintColor: tintColor,
                steadyOpacity: steadyOpacity
            )
        )
    }
}

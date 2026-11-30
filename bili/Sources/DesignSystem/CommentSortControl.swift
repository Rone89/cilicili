import SwiftUI

/// 评论区顶栏左右控件共享尺寸规范，保证任意 Dynamic Type 字号与系统版本下左右严格等高齐平。
enum CommentHeaderMetrics {
    static let controlMinHeight: CGFloat = 40
    static let controlVerticalPadding: CGFloat = 9
    static let composerHorizontalPadding: CGFloat = 14
    static let sortHorizontalPadding: CGFloat = 13
    static let spacing: CGFloat = 10
}

/// 评论区顶部普通样式输入触发框：显示「加入评论大军……」，点击唤起评论输入弹窗。
struct CommentComposerTriggerButton: View {
    static let placeholder = "加入评论大军……"
    static let minHeight: CGFloat = CommentHeaderMetrics.controlMinHeight

    var isInteractive: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(Self.placeholder)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, CommentHeaderMetrics.composerHorizontalPadding)
                .padding(.vertical, CommentHeaderMetrics.controlVerticalPadding)
                .frame(maxWidth: .infinity, minHeight: Self.minHeight, alignment: .leading)
                .background(
                    Color(uiColor: .secondarySystemFill),
                    in: Capsule()
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isInteractive)
        .accessibilityIdentifier("comments.header")
        .accessibilityLabel(Self.placeholder)
        .accessibilityHint("点击打开评论输入弹窗")
    }
}

/// 评论区统一顶栏：左侧普通样式评论输入框 + 右侧原生排序切换按钮。
struct CommentHeaderBar: View {
    let selectedSort: CommentSort
    var isInteractive: Bool = true
    var canCompose: Bool = true
    let onOpenCommentComposer: (() -> Void)?
    let selectSort: (CommentSort) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: CommentHeaderMetrics.spacing) {
            CommentComposerTriggerButton(
                isInteractive: isInteractive && canCompose && onOpenCommentComposer != nil,
                action: { onOpenCommentComposer?() }
            )

            CommentSortControl(
                selectedSort: selectedSort,
                isInteractive: isInteractive,
                selectSort: selectSort
            )
        }
    }
}

/// 原生 iOS 评论排序切换控件：
/// - 轻点（`primaryAction`）：一键在「热度」与「时间」之间切换，单步直达；
/// - 长按：弹出原生 iOS 菜单（内嵌 `Picker` 带原生勾选标记与 SF Symbol）。
///
/// 与左侧 `CommentComposerTriggerButton` 共用 `CommentHeaderMetrics`（最小高度 40pt、
/// 同款垂直内边距与胶囊底色），避免不同系统字号或系统版本 `.bordered` 内边距差异造成左右不等高。
struct CommentSortControl: View {
    enum Style {
        case standard
        case compact
    }

    let selectedSort: CommentSort
    var isInteractive: Bool = true
    var style: Style = .standard
    let selectSort: (CommentSort) -> Void

    var body: some View {
        Menu {
            Picker(
                "评论排序",
                selection: Binding(
                    get: { selectedSort },
                    set: { nextSort in
                        guard nextSort != selectedSort else { return }
                        selectSort(nextSort)
                    }
                )
            ) {
                ForEach(CommentSort.allCases) { sort in
                    Label(sort.menuItemTitle, systemImage: sort.symbolName)
                        .tag(sort)
                }
            }
        } label: {
            Label {
                Text(selectedSort.shortSortLabel)
                    .contentTransition(.numericText())
            } icon: {
                Image(systemName: "arrow.up.arrow.down")
                    .imageScale(.small)
            }
            .font(style == .compact ? .caption.weight(.medium) : .subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .fixedSize()
            .padding(
                .horizontal,
                style == .compact ? 10 : CommentHeaderMetrics.sortHorizontalPadding
            )
            .padding(
                .vertical,
                style == .compact ? 5 : CommentHeaderMetrics.controlVerticalPadding
            )
            .frame(minHeight: style == .compact ? 28 : CommentHeaderMetrics.controlMinHeight)
            .background(
                Color(uiColor: .secondarySystemFill),
                in: Capsule()
            )
            .contentShape(Capsule())
            .animation(.snappy(duration: 0.22), value: selectedSort)
        } primaryAction: {
            selectSort(selectedSort.toggled)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(!isInteractive)
        .sensoryFeedback(.selection, trigger: selectedSort)
        .accessibilityIdentifier("comments.sort")
        .accessibilityLabel("评论排序")
        .accessibilityValue(selectedSort.title)
        .accessibilityHint("轻点切换最热或最新评论，长按打开排序菜单")
    }
}

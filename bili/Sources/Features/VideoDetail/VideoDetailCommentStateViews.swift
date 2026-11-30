import SwiftUI

struct CommentUnavailableStateView: View {
    enum Kind {
        case empty(openCommentComposer: (() -> Void)?)
        case reloadPrompt(retry: () -> Void)
        case failed(message: String, retry: () -> Void)
    }

    @Environment(\.appThemeTintColor) private var appTintColor
    let kind: Kind

    var body: some View {
        switch kind {
        case .empty(let openCommentComposer):
            ContentUnavailableView {
                Label("还没有评论", systemImage: "bubble.left.and.bubble.right")
            } description: {
                Text("还没有人留下看法，来发表第一条评论吧。")
            } actions: {
                if let openCommentComposer {
                    Button(action: openCommentComposer) {
                        Label("写评论", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(appTintColor)
                }
            }
        case .reloadPrompt(let retry):
            ContentUnavailableView {
                Label("暂无可显示的评论", systemImage: "text.bubble")
            } description: {
                Text("评论可能被 UP 主隐藏、筛选，或暂未返回内容。")
            } actions: {
                Button(action: retry) {
                    Label("重新加载", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(appTintColor)
            }
        case .failed(let message, let retry):
            ContentUnavailableView {
                Label("评论加载失败", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button(action: retry) {
                    Label("重试", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(appTintColor)
            }
        }
    }
}

struct CommentErrorView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(.orange)
                Text("评论加载失败")
                    .font(.subheadline.weight(.semibold))
            }

            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Button(action: retry) {
                Label("重试", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(appTintColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(VideoDetailTheme.secondarySurface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color(.separator).opacity(0.08), lineWidth: 0.6)
        }
    }
}

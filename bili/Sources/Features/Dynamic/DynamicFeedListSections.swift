import SwiftUI

struct DynamicFeedItemsList: View {
    let api: BiliAPIClient
    @ObservedObject var viewModel: DynamicViewModel
    let cells: [DynamicFeedCellModel]
    let contentWidth: CGFloat

    private var lastItemID: String? {
        cells.last?.id
    }

    var body: some View {
        ForEach(cells) { cell in
            VStack(spacing: 0) {
                DynamicFeedCard(
                    item: cell.item,
                    display: cell.display,
                    api: api,
                    contentWidth: contentWidth
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .dynamicLoadMoreTask(if: cell.id == lastItemID, id: cell.id) {
                    await viewModel.loadMoreIfNeeded(current: cell.item)
                }

                if cell.id != lastItemID {
                    Divider()
                        .padding(.leading, 66)
                }
            }
        }
    }
}

struct DynamicFeedFooter: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var viewModel: DynamicViewModel

    var body: some View {
        Group {
            if viewModel.state.isLoading {
                InlineLoadingStateView(title: "正在加载更多")
                    .padding(.vertical, 10)
                    .allowsHitTesting(false)
            } else if viewModel.hasMoreItems {
                Button {
                    Task { await viewModel.loadMore() }
                } label: {
                    Label("加载更多", systemImage: "chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(appTintColor)
                .padding(.top, 10)
            } else {
                Text("没有更多动态了")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
        }
    }
}

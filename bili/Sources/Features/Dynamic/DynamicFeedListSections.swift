import SwiftUI

struct DynamicFeedItemsList: View {
    let api: BiliAPIClient
    let viewModel: DynamicViewModel
    let cells: [DynamicFeedCellModel]
    let contentWidth: CGFloat

    private var lastItemID: String? {
        cells.last?.id
    }

    private var prefetchTriggerID: String? {
        DynamicFeedPaginationSentinel.triggerID(in: cells)
    }

    var body: some View {
        let lastID = lastItemID
        let triggerID = prefetchTriggerID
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
                .dynamicLoadMoreTask(if: cell.id == triggerID || cell.id == lastID, id: cell.id) {
                    await viewModel.loadMoreIfNeeded(current: cell.item)
                }

                if cell.id != lastID {
                    Divider()
                        .padding(.leading, 66)
                }
            }
        }
    }
}

enum DynamicFeedPaginationSentinel {
    static func triggerID(in cells: [DynamicFeedCellModel], window: Int = 4) -> String? {
        guard !cells.isEmpty else { return nil }
        let index = max(0, cells.count - max(1, window))
        return cells[index].id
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

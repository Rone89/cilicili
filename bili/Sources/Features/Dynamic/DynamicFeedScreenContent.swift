import SwiftUI

struct DynamicInitialFeedContent: View {
    let isLoggedIn: Bool

    var body: some View {
        Group {
            if isLoggedIn {
                DynamicFeedSkeletonScrollContent()
            } else {
                DynamicLoginEmptyState()
            }
        }
        .rootFloatingTabBarContentPadding()
        .background(Color(.systemBackground))
    }
}

struct DynamicFeedScreenContent: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var libraryStore: LibraryStore
    let api: BiliAPIClient
    @ObservedObject var viewModel: DynamicViewModel
    let topUploaderStripViewModel: DynamicViewModel
    let isLoggedIn: Bool
    var selectedUP: VideoOwner? = nil
    var onChooseUP: (() -> Void)? = nil
    var titleState: FeedChromeTitleState? = nil

    var body: some View {
        GeometryReader { proxy in
            let layoutMode = libraryStore.dynamicFeedLayoutMode
            let horizontalInset: CGFloat = {
                if layoutMode.usesMultiColumnFeed {
                    switch proxy.size.width {
                    case ..<560:
                        return 10
                    case 560..<840:
                        return 14
                    default:
                        return 20
                    }
                }
                return AdaptiveLayoutPolicy.horizontalInset(
                    for: proxy.size.width,
                    horizontalSizeClass: horizontalSizeClass,
                    containerHeight: proxy.size.height,
                    adaptiveEnabled: true
                )
            }()
            let contentWidth: CGFloat = {
                if layoutMode.usesMultiColumnFeed {
                    return AdaptiveLayoutPolicy.centeredContentWidth(
                        containerWidth: proxy.size.width,
                        maxContentWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                        horizontalInset: horizontalInset
                    )
                }
                return AdaptiveLayoutPolicy.centeredContentWidth(
                    containerWidth: proxy.size.width,
                    maxContentWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth,
                    horizontalInset: horizontalInset
                )
            }()
            let waterfallColumnCount = AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(
                containerWidth: proxy.size.width,
                containerHeight: proxy.size.height,
                horizontalSizeClass: horizontalSizeClass,
                horizontalInset: horizontalInset,
                columnSpacing: 12
            )

            DynamicFeedScrollContent(
                api: api,
                viewModel: viewModel,
                topUploaderStripViewModel: topUploaderStripViewModel,
                isLoggedIn: isLoggedIn,
                contentWidth: contentWidth,
                horizontalInset: horizontalInset,
                layoutMode: layoutMode,
                waterfallColumnCount: waterfallColumnCount,
                selectedUP: selectedUP, onChooseUP: onChooseUP,
                titleState: titleState
            )
        }
        .background(Color(.systemBackground))
    }
}

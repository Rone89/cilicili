import Combine
import SwiftUI

@MainActor
final class RootHomeViewModelHolder: ObservableObject {
    @Published var viewModel: HomeViewModel?

    func configure(
        api: BiliAPIClient,
        libraryStore: LibraryStore,
        sessionStore: SessionStore,
        initialMode: HomeFeedMode
    ) {
        if viewModel == nil {
            let viewModel = HomeViewModel(
                api: api,
                libraryStore: libraryStore,
                sessionStore: sessionStore,
                initialMode: initialMode
            )
            self.viewModel = viewModel
        }
    }
}

extension View {
    func videoDestinations(
        usesTransparentNavigationBar: Bool = false,
        navigationBarColorScheme: ColorScheme? = nil
    ) -> some View {
        navigationDestination(for: VideoItem.self) { video in
            VideoDetailView(
                seedVideo: video
            )
            .id(video.id)
            .environment(\.videoDetailUsesTransparentNavigationBar, usesTransparentNavigationBar)
        }
        .navigationDestination(for: VideoCommentRoute.self) { route in
            VideoDetailView(
                seedVideo: route.video,
                initialCommentAnchor: route.anchor
            )
            .id(route)
            .environment(\.videoDetailUsesTransparentNavigationBar, usesTransparentNavigationBar)
        }
        .navigationDestination(for: PgcSeasonRoute.self) { route in
            DuoInnerFullscreenDestinationWrapper {
                PgcSeasonPlaybackRouteView(route: route)
                    .navigationHistoryTitle(route.title)
            }
        }
        .navigationDestination(for: VideoOwner.self) { owner in
            DuoInnerFullscreenDestinationWrapper {
                UploaderView(owner: owner)
                    .navigationHistoryTitle(owner.name)
                    .toolbar(.visible, for: .navigationBar)
                    .toolbarColorScheme(navigationBarColorScheme, for: .navigationBar)
            }
        }
        .navigationDestination(for: LiveRoom.self) { room in
            LiveRoomDetailView(seedRoom: room, usesTransparentNavigationBar: usesTransparentNavigationBar)
                .id(room.id)
                .navigationHistoryTitle(room.title)
        }
        .navigationDestination(for: ArticleRoute.self) { route in
            DuoInnerFullscreenDestinationWrapper {
                ArticleDetailDestination(route: route)
                    .navigationHistoryTitle(route.title)
                    .toolbar(.visible, for: .navigationBar)
                    .toolbarColorScheme(navigationBarColorScheme, for: .navigationBar)
            }
        }
    }
}

private struct DuoInnerFullscreenDestinationWrapper<Content: View>: View {
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoInnerDisplay
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .adaptiveDuoFullscreenChrome(isHidden: isDuoInnerDisplay)
    }
}

enum RootTab: String, Hashable {
    case home
    case search
    case dynamic
    case live
    case mine

    init?(argumentValue: String) {
        guard let tab = RootTab(rawValue: argumentValue.lowercased()) else {
            return nil
        }
        self = tab
    }

    var appTab: AppTab {
        switch self {
        case .home:
            return .home
        case .search:
            return .search
        case .dynamic:
            return .dynamic
        case .live:
            return .live
        case .mine:
            return .mine
        }
    }

    var title: String {
        appTab.title
    }

    var systemImage: String {
        appTab.systemImage
    }
}

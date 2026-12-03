import Combine
import SwiftUI
import UIKit

@MainActor
final class LiveRoomViewModelHolder: ObservableObject {
    @Published var viewModel: LiveRoomViewModel?

    private var cancellable: AnyCancellable?
    private var cleanupPlayback: (@Sendable () -> Void)?
    private var lastSnapshot: LiveRoomToolbarSnapshot?

    private(set) var transferredToMiniPlayer = false
    var requestInAppMiniPlayerOnExit = false
    var surfacePlacementProvider: (() -> (frameInWindow: CGRect?, window: UIWindow?))?
    var surfaceTransferPrepareHandler: (() -> Void)?

    func configure(room: LiveRoom, api: BiliAPIClient, libraryStore: LibraryStore) {
        guard viewModel == nil else { return }
        let retainedSession = SystemMiniPlayerCoordinator.shared.claimLiveSessionIfMatching(roomID: room.roomID)
        let viewModel = LiveRoomViewModel(seedRoom: room, api: api, libraryStore: libraryStore)
        if let retainedSession {
            viewModel.adoptRetainedPlayerViewModel(
                retainedSession.playerViewModel,
                isRestoringUserInterface: retainedSession.isRestoringUserInterface
            )
        }
        self.viewModel = viewModel
        cleanupPlayback = { [weak self, viewModel] in
            Task { @MainActor [weak self, viewModel] in
                guard self?.transferredToMiniPlayer != true else { return }
                viewModel.stopPlaybackForNavigation()
            }
        }
        lastSnapshot = LiveRoomToolbarSnapshot(viewModel)
        cancellable = viewModel.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self, weak viewModel] in
                guard let self, let viewModel else { return }
                let snapshot = LiveRoomToolbarSnapshot(viewModel)
                guard snapshot != self.lastSnapshot else { return }
                self.lastSnapshot = snapshot
                self.objectWillChange.send()
            }
        }
    }

    func transferToMiniPlayerIfPossible(
        room: LiveRoom,
        api: BiliAPIClient,
        libraryStore: LibraryStore,
        force: Bool = false,
        preferredFrameInWindow: CGRect? = nil,
        preferredWindow: UIWindow? = nil
    ) -> Bool {
        guard !transferredToMiniPlayer,
              (force || requestInAppMiniPlayerOnExit || libraryStore.autoPictureInPictureOnExitEnabled),
              let viewModel,
              let playerViewModel = viewModel.playerViewModel
        else { return false }

        if force,
           playerViewModel.playbackContentMode == .video,
           !playerViewModel.isPlaying {
            playerViewModel.play()
        }

        guard SystemMiniPlayerCoordinator.shared.canStartMiniPlayer(for: playerViewModel) else {
            return false
        }

        let placeholderVideo = VideoItem(
            bvid: "LIVE-\(room.roomID)",
            aid: nil,
            title: viewModel.title.isEmpty ? room.title : viewModel.title,
            pic: room.cover,
            desc: nil,
            duration: nil,
            pubdate: nil,
            owner: viewModel.anchorOwner,
            stat: nil,
            cid: nil,
            pages: nil,
            dimension: nil,
            isChargingExclusive: false
        )
        let session = SystemMiniPlayerCoordinator.RetainedSession(
            video: placeholderVideo,
            selectedCID: nil,
            playVariants: [],
            selectedPlayVariant: nil,
            currentPlayURLData: nil,
            isDanmakuEnabled: viewModel.isDanmakuEnabled,
            hasResolvedDetailMetadata: true,
            stablePlayerIdentity: "live-\(room.roomID)",
            playerViewModel: playerViewModel,
            recordsPlaybackHistory: false,
            api: api,
            libraryStore: libraryStore,
            liveRoom: room
        )
        let placement = (preferredFrameInWindow == nil && preferredWindow == nil)
            ? (surfacePlacementProvider?() ?? viewModel.surfaceWindowPlacementProvider?())
            : nil
        let resolvedFrame = preferredFrameInWindow ?? placement?.frameInWindow
        let resolvedWindow = preferredWindow ?? placement?.window

        // Tear down and lock the live room surface host BEFORE starting the mini-player,
        // so the outgoing detail surface cannot re-attach and hijack AVPictureInPictureController.
        surfaceTransferPrepareHandler?()
        viewModel.prepareForSystemMiniPlayerTransfer()

        guard SystemMiniPlayerCoordinator.shared.beginMiniPlayer(
            with: session,
            preferredFrameInWindow: resolvedFrame,
            preferredWindow: resolvedWindow
        ) else {
            viewModel.didTransferToSystemMiniPlayer = false
            return false
        }
        if force,
           playerViewModel.playbackContentMode == .video,
           !playerViewModel.isPlaying {
            playerViewModel.play()
        }
        transferredToMiniPlayer = true
        surfacePlacementProvider = nil
        surfaceTransferPrepareHandler = nil
        viewModel.detachPlaybackForMiniPlayerTransfer()
        return true
    }

    deinit {
        cleanupPlayback?()
    }
}

private struct LiveRoomToolbarSnapshot: Equatable {
    let roomID: Int
    let title: String
    let anchorOwner: VideoOwner
    let liveTimeText: String?
    let isLive: Bool
    let isFollowingAnchor: Bool
    let isMutatingAnchorFollow: Bool
    let anchorUIDForFollow: Int?
    let isShowingPortraitPlaybackSettings: Bool

    init(_ viewModel: LiveRoomViewModel) {
        roomID = viewModel.roomID
        title = viewModel.title
        anchorOwner = viewModel.anchorOwner
        liveTimeText = viewModel.liveTimeText
        isLive = viewModel.isLive
        isFollowingAnchor = viewModel.isFollowingAnchor
        isMutatingAnchorFollow = viewModel.isMutatingAnchorFollow
        anchorUIDForFollow = viewModel.anchorUIDForFollow
        isShowingPortraitPlaybackSettings = viewModel.isShowingPortraitPlaybackSettings
    }
}

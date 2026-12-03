import Combine
import XCTest
@testable import bili

@MainActor
final class LiveRoomPlaybackLifecycleTests: XCTestCase {
    func testNavigationStopTerminatesAndUnregistersLivePlayer() {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        defer { coordinator.stopActivePlayback() }

        let defaultsName = "LiveRoomPlaybackLifecycleTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let viewModel = makeViewModel(defaults: defaults, keychainService: defaultsName)
        let player = PlayerStateViewModel(
            videoURL: nil,
            audioURL: nil,
            title: "直播生命周期测试",
            referer: "https://live.bilibili.com/1"
        )
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        player.play()
        viewModel.playerViewModel = player

        XCTAssertTrue(coordinator.isActive(player))

        viewModel.stopPlaybackForNavigation()

        XCTAssertNil(viewModel.playerViewModel)
        XCTAssertTrue(player.isTerminated)
        XCTAssertFalse(coordinator.isActive(player))
    }

    func testFormalPlaybackSessionFollowsLivePlayerReplacement() {
        let defaultsName = "LiveRoomPlaybackSessionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let viewModel = makeViewModel(defaults: defaults, keychainService: defaultsName)
        let initialPlayer = PlayerStateViewModel(
            videoURL: nil,
            audioURL: nil,
            title: "直播会话初始播放器",
            referer: "https://live.bilibili.com/1"
        )
        let replacementPlayer = PlayerStateViewModel(
            videoURL: nil,
            audioURL: nil,
            title: "直播会话替换播放器",
            referer: "https://live.bilibili.com/1"
        )

        viewModel.playerViewModel = initialPlayer

        XCTAssertTrue(viewModel.playbackSession.activePlayer === initialPlayer)

        viewModel.playerViewModel = replacementPlayer

        XCTAssertTrue(viewModel.playbackSession.activePlayer === replacementPlayer)

        viewModel.playbackSession.detach()
        initialPlayer.stop(reason: .navigation)
        replacementPlayer.stop(reason: .navigation)
    }

    func testPlaybackDiagnosticsPresentationResetsWithNavigation() {
        let defaultsName = "LiveRoomPlaybackDiagnosticsPresentationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let viewModel = makeViewModel(defaults: defaults, keychainService: defaultsName)

        XCTAssertFalse(viewModel.isShowingLivePlaybackDiagnostics)

        viewModel.showLivePlaybackDiagnostics()

        XCTAssertTrue(viewModel.isShowingLivePlaybackDiagnostics)

        viewModel.stopPlaybackForNavigation()

        XCTAssertFalse(viewModel.isShowingLivePlaybackDiagnostics)
    }

    func testDanmakuSettingsPresentationAndUpdatesResetWithNavigation() {
        let defaultsName = "LiveRoomDanmakuSettingsPresentationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let viewModel = makeViewModel(defaults: defaults, keychainService: defaultsName)

        XCTAssertFalse(viewModel.isShowingLiveDanmakuSettings)

        viewModel.showLiveDanmakuSettings()

        XCTAssertTrue(viewModel.isShowingLiveDanmakuSettings)

        var settings = viewModel.danmakuSettings
        settings.danmakuKit.fontScale = 1.2
        settings.hidesInPortrait = false
        viewModel.updateDanmakuSettings(settings)

        XCTAssertEqual(viewModel.danmakuSettings.danmakuKit.fontScale, 1.2, accuracy: 0.001)
        XCTAssertFalse(viewModel.danmakuSettings.hidesInPortrait)
        XCTAssertEqual(viewModel.liveDanmakuRenderStore.settings.danmakuKit.fontScale, 1.2, accuracy: 0.001)
        XCTAssertFalse(viewModel.liveDanmakuRenderStore.settings.hidesInPortrait)

        viewModel.stopPlaybackForNavigation()

        XCTAssertFalse(viewModel.isShowingLiveDanmakuSettings)
    }

    func testDanmakuToggleKeepsPreferenceVideoOverlayAndChatInSync() {
        let defaultsName = "LiveRoomDanmakuToggleTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let viewModel = makeViewModel(defaults: defaults, keychainService: defaultsName)
        XCTAssertTrue(viewModel.isDanmakuEnabled)
        viewModel.libraryStore.setDanmakuEnabled(false)
        let chat = LiveRoomChatTimelineState(
            store: viewModel.liveDanmakuRenderStore,
            rotationState: viewModel.liveRotationSurfaceAlignmentState
        )

        for expected in [true, false] {
            chat.setUpdatesDeferred(true)
            viewModel.toggleDanmaku()
            chat.setUpdatesDeferred(false)

            XCTAssertEqual(viewModel.libraryStore.danmakuEnabled, expected)
            XCTAssertEqual(viewModel.isDanmakuEnabled, expected)
            XCTAssertEqual(viewModel.liveDanmakuRenderStore.isEnabled, expected)
            XCTAssertEqual(chat.snapshot.isEnabled, expected)
        }

        chat.setUpdatesDeferred(true)
        viewModel.setDanmakuEnabled(true)
        viewModel.setDanmakuEnabled(true)
        chat.setUpdatesDeferred(false)

        XCTAssertTrue(chat.snapshot.isEnabled)
        XCTAssertTrue(makeViewModel(defaults: defaults, keychainService: defaultsName).isDanmakuEnabled)
    }

    func testLiveRoomViewModelHolderPublishesPortraitPlaybackSettingsPresentationChanges() async {
        let defaultsName = "LiveRoomHolderSettingsSheetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: defaultsName))
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral),
            sessionStore: sessionStore,
            libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared
        )
        let room = LiveRoom(
            roomID: 99,
            title: "直播未全屏设置弹窗测试",
            uname: "测试主播",
            uid: 1,
            face: nil,
            cover: nil,
            keyframe: nil,
            online: nil,
            areaName: nil,
            parentAreaName: nil,
            liveStatus: 1
        )
        let holder = LiveRoomViewModelHolder()
        holder.configure(room: room, api: api, libraryStore: libraryStore)
        let viewModel = try? XCTUnwrap(holder.viewModel)
        XCTAssertNotNil(viewModel)
        guard let viewModel else { return }

        var changeCount = 0
        let cancellable = holder.objectWillChange.sink { _ in
            changeCount += 1
        }
        defer { cancellable.cancel() }

        viewModel.isShowingPortraitPlaybackSettings = true
        await Task.yield()
        await Task.yield()
        XCTAssertEqual(changeCount, 1)
        XCTAssertTrue(holder.viewModel?.isShowingPortraitPlaybackSettings == true)

        viewModel.isShowingPortraitPlaybackSettings = false
        await Task.yield()
        await Task.yield()
        XCTAssertEqual(changeCount, 2)
        XCTAssertTrue(holder.viewModel?.isShowingPortraitPlaybackSettings == false)
    }

    private func makeViewModel(defaults: UserDefaults, keychainService: String) -> LiveRoomViewModel {
        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: keychainService))
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral),
            sessionStore: sessionStore,
            libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared
        )
        return LiveRoomViewModel(
            seedRoom: LiveRoom(
                roomID: 1,
                title: "测试直播间",
                uname: "测试主播",
                uid: 1,
                face: nil,
                cover: nil,
                keyframe: nil,
                online: nil,
                areaName: nil,
                parentAreaName: nil,
                liveStatus: 1
            ),
            api: api,
            libraryStore: libraryStore
        )
    }
}

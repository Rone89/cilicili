import Combine
import XCTest

@testable import bili

@MainActor final class LiveRoomPlaybackLifecycleTests: XCTestCase {
    func testNavigationStopTerminatesAndUnregistersLivePlayer() {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        defer { coordinator.stopActivePlayback() }
        let defaultsName = "LiveRoomPlaybackLifecycleTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let viewModel = makeViewModel(defaults: defaults, keychainService: defaultsName)
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "直播生命周期测试", referer: "https://live.bilibili.com/1")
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
            videoURL: nil, audioURL: nil, title: "直播会话初始播放器", referer: "https://live.bilibili.com/1")
        let replacementPlayer = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "直播会话替换播放器", referer: "https://live.bilibili.com/1")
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
        XCTAssertFalse(viewModel.danmakuSettings.hidesInPortrait)
        var settings = viewModel.danmakuSettings
        settings.danmakuKit.fontScale = 1.2
        settings.hidesInPortrait = true
        viewModel.updateDanmakuSettings(settings)
        XCTAssertEqual(viewModel.danmakuSettings.danmakuKit.fontScale, 1.2, accuracy: 0.001)
        XCTAssertTrue(viewModel.danmakuSettings.hidesInPortrait)
        XCTAssertEqual(viewModel.liveDanmakuRenderStore.settings.danmakuKit.fontScale, 1.2, accuracy: 0.001)
        XCTAssertTrue(viewModel.liveDanmakuRenderStore.settings.hidesInPortrait)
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
            store: viewModel.liveDanmakuRenderStore, rotationState: viewModel.liveRotationSurfaceAlignmentState)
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
    func testLiveListenModeToggleRequestsOnlyAudioSwitchesModeAndResetsOnExit() async throws {
        let defaultsName = "LiveRoomListenModeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let lock = NSLock()
        var capturedQueries: [[String: String]] = []
        LiveRoomListenModeStubURLProtocol.requestHandler = { request in
            let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
            let query = Dictionary(
                (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, new in new })
            lock.withLock { capturedQueries.append(query) }
            let isAudioOnly = query["only_audio"] == "1"
            let streamURL =
                isAudioOnly ? "https://example.com/live-audio-only.m3u8" : "https://example.com/live-video.m3u8"
            let body = """
                {"code":0,"data":{"playurl_info":{"playurl":{"g_qn_desc":[{"qn":400,"desc":"蓝光"}],"stream":[{"protocol_name":"http_hls","format":[{"format_name":"ts","codec":[{"codec_name":"avc","current_qn":400,"accept_qn":[400],"base_url":"/live.m3u8","url_info":[{"host":"https://example.com","extra":"?mode=\(isAudioOnly ? "audio" : "video")"}]}]}]}]}}}}
                """
            let url = URL(string: streamURL)!
            let response = HTTPURLResponse(
                url: request.url ?? url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(body.utf8))
        }
        defer { LiveRoomListenModeStubURLProtocol.requestHandler = nil }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LiveRoomListenModeStubURLProtocol.self]
        let session = URLSession(configuration: config)
        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: defaultsName))
        let api = BiliAPIClient(
            session: session, sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        let room = LiveRoom(
            roomID: 7788, title: "听直播测试间", uname: "主播甲", uid: 88, face: nil, cover: "https://example.com/cover.jpg",
            keyframe: nil, online: 500, areaName: "电台", parentAreaName: "娱乐", liveStatus: 1)
        let viewModel = LiveRoomViewModel(seedRoom: room, api: api, libraryStore: libraryStore)
        let initialPlayer = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/initial.m3u8"), audioURL: nil, title: room.title,
            referer: "https://live.bilibili.com/7788", isLiveStream: true, isLiveHLS: true)
        viewModel.playerViewModel = initialPlayer
        var exitFullscreenCallCount = 0
        viewModel.onRequestExitFullscreenForListenMode = { exitFullscreenCallCount += 1 }
        viewModel.toggleLiveListenMode()
        XCTAssertTrue(viewModel.isLiveListenModeEnabled)
        XCTAssertEqual(exitFullscreenCallCount, 1)
        let audioDeadline = Date().addingTimeInterval(3)
        while (viewModel.isSwitchingLiveListenMode || viewModel.playerViewModel === initialPlayer)
            && Date() < audioDeadline
        { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(initialPlayer.isTerminated)
        let audioPlayer = try XCTUnwrap(viewModel.playerViewModel)
        XCTAssertEqual(audioPlayer.playbackContentMode, .audioOnly)
        XCTAssertTrue(audioPlayer.isAudioOnlyPlayback)
        XCTAssertNil(audioPlayer.videoStreamURL)
        XCTAssertNotNil(audioPlayer.audioStreamURL)
        XCTAssertTrue(audioPlayer.audioStreamURL?.absoluteString.contains("mode=audio") == true)
        XCTAssertTrue(audioPlayer.shouldContinuePlaybackInBackgroundForLifecycle)
        XCTAssertFalse(audioPlayer.isEligibleForExitPictureInPicture)
        XCTAssertTrue(lock.withLock { capturedQueries.contains(where: { $0["only_audio"] == "1" }) })
        viewModel.toggleLiveListenMode()
        XCTAssertFalse(viewModel.isLiveListenModeEnabled)
        let videoDeadline = Date().addingTimeInterval(3)
        while (viewModel.isSwitchingLiveListenMode || viewModel.playerViewModel === audioPlayer)
            && Date() < videoDeadline
        { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(audioPlayer.isTerminated)
        let videoPlayer = try XCTUnwrap(viewModel.playerViewModel)
        XCTAssertEqual(videoPlayer.playbackContentMode, .video)
        XCTAssertFalse(videoPlayer.isAudioOnlyPlayback)
        XCTAssertNotNil(videoPlayer.videoStreamURL)
        XCTAssertNil(videoPlayer.audioStreamURL)
        XCTAssertTrue(videoPlayer.videoStreamURL?.absoluteString.contains("mode=video") == true)
        viewModel.stopPlaybackForNavigation()
        XCTAssertFalse(viewModel.isLiveListenModeEnabled)
        XCTAssertFalse(viewModel.isSwitchingLiveListenMode)
    }
    func testLiveRoomViewModelHolderPublishesPortraitPlaybackSettingsPresentationChanges() async {
        let defaultsName = "LiveRoomHolderSettingsSheetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: defaultsName))
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        let room = LiveRoom(
            roomID: 99, title: "直播未全屏设置弹窗测试", uname: "测试主播", uid: 1, face: nil, cover: nil, keyframe: nil, online: nil,
            areaName: nil, parentAreaName: nil, liveStatus: 1)
        let holder = LiveRoomViewModelHolder()
        holder.configure(room: room, api: api, libraryStore: libraryStore)
        let viewModel = try? XCTUnwrap(holder.viewModel)
        XCTAssertNotNil(viewModel)
        guard let viewModel else { return }
        var changeCount = 0
        let cancellable = holder.objectWillChange.sink { _ in changeCount += 1 }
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
    func testAnchorFollowStatusUsesViewerRelationAndUpdatesOnToggleAndLogout() async throws {
        let defaultsName = "LiveRoomAnchorFollowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let lock = NSLock()
        var stubbedRelationAttribute = 2
        var capturedModifyActions: [String] = []
        LiveRoomListenModeStubURLProtocol.requestHandler = { request in
            let url = try XCTUnwrap(request.url)
            let path = url.path
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if path == "/x/relation" {
                let attribute = lock.withLock { stubbedRelationAttribute }
                let body = #"{"code":0,"data":{"mid":88,"attribute":\#(attribute),"special":0}}"#
                return (response, Data(body.utf8))
            }
            if path == "/x/relation/modify" {
                let rawBody = Self.requestBodyString(from: request)
                let form = Self.parseFormFields(rawBody)
                if let act = form["act"] { lock.withLock { capturedModifyActions.append(act) } }
                return (response, Data(#"{"code":0,"message":"0","data":{}}"#.utf8))
            }
            if path == "/live_user/v1/UserInfo/get_anchor_in_room" {
                let body = #"{"code":0,"data":{"info":{"uid":88,"uname":"主播甲"},"relation_info":{"attention":98765}}}"#
                return (response, Data(body.utf8))
            }
            return (response, Data(#"{"code":0,"data":{}}"#.utf8))
        }
        defer { LiveRoomListenModeStubURLProtocol.requestHandler = nil }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LiveRoomListenModeStubURLProtocol.self]
        let session = URLSession(configuration: config)
        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: defaultsName))
        try sessionStore.saveLoginCookies(["SESSDATA": "live-session", "DedeUserID": "1001", "bili_jct": "live-csrf"])
        let api = BiliAPIClient(
            session: session, sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        let room = LiveRoom(
            roomID: 7788, title: "关注状态测试间", uname: "主播甲", uid: 88, face: nil, cover: nil, keyframe: nil,
            online: 120, areaName: "生活", parentAreaName: "娱乐", liveStatus: 1)
        let viewModel = LiveRoomViewModel(seedRoom: room, api: api, libraryStore: libraryStore)

        XCTAssertFalse(viewModel.isFollowingAnchor)
        await viewModel.refreshAnchorFollowStatus(force: true)
        XCTAssertTrue(viewModel.isFollowingAnchor)

        await viewModel.toggleFollowAnchor()
        XCTAssertFalse(viewModel.isFollowingAnchor)
        XCTAssertEqual(viewModel.interactionMessage, "已取消关注")
        XCTAssertEqual(lock.withLock { capturedModifyActions }, ["2"])

        await viewModel.toggleFollowAnchor()
        XCTAssertTrue(viewModel.isFollowingAnchor)
        XCTAssertEqual(viewModel.interactionMessage, "已关注主播")
        XCTAssertEqual(lock.withLock { capturedModifyActions }, ["2", "1"])

        // Even when anchorInfo.relationInfo.attention (follower count) is large, viewer relation attribute 0 means unfollowed.
        lock.withLock { stubbedRelationAttribute = 0 }
        _ = try await api.fetchLiveAnchorInfo(roomID: 7788)
        await viewModel.refreshAnchorFollowStatus(force: true)
        XCTAssertFalse(viewModel.isFollowingAnchor)

        // Restore followed state, then verify logout resets isFollowingAnchor immediately.
        lock.withLock { stubbedRelationAttribute = 2 }
        await viewModel.refreshAnchorFollowStatus(force: true)
        XCTAssertTrue(viewModel.isFollowingAnchor)
        try sessionStore.logout()
        await Task.yield()
        XCTAssertFalse(viewModel.isFollowingAnchor)
    }
    private static func requestBodyString(from request: URLRequest) -> String {
        if let body = request.httpBody, !body.isEmpty { return String(decoding: body, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return String(decoding: data, as: UTF8.self)
    }
    private static func parseFormFields(_ body: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            result[String(parts[0])] = String(parts[1])
        }
        return result
    }
    func testFeedbackNoticePublishesOnStreamFallbackAndOfflineStateIsConfirmedOnlyWhenNotLive() async {
        let defaultsName = "LiveRoomFeedbackNoticeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let viewModel = makeViewModel(defaults: defaults, keychainService: defaultsName)

        XCTAssertNil(viewModel.feedbackNotice)
        XCTAssertFalse(viewModel.isConfirmedOffline)

        viewModel.streamFallbackMessage = "首帧较慢，正在切换到备用直播线路"
        let firstNotice = viewModel.feedbackNotice
        XCTAssertEqual(firstNotice?.message, "首帧较慢，正在切换到备用直播线路")
        XCTAssertEqual(firstNotice?.systemImage, "bolt.horizontal.circle")

        await viewModel.toggleFollowAnchor()
        let secondNotice = viewModel.feedbackNotice
        XCTAssertEqual(secondNotice?.message, "请先登录后再关注主播")
        XCTAssertNotEqual(firstNotice?.id, secondNotice?.id)

        let offlineLibraryStore = LibraryStore(userDefaults: defaults)
        let offlineSessionStore = SessionStore(keychain: KeychainStore.inMemory(service: defaultsName + ".off"))
        let offlineAPI = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: offlineSessionStore,
            libraryStore: offlineLibraryStore, homeRecommendDiagnosticsStore: .shared)
        let offlineViewModel = LiveRoomViewModel(
            seedRoom: LiveRoom(
                roomID: 2, title: "离线房间", uname: "离线主播", uid: 2, face: nil, cover: nil, keyframe: nil, online: nil,
                areaName: nil, parentAreaName: nil, liveStatus: 0), api: offlineAPI, libraryStore: offlineLibraryStore)
        XCTAssertFalse(offlineViewModel.isConfirmedOffline, "Initial loading seed state should not preemptively show offline screen")
        offlineViewModel.state = .failed("这个直播间当前未开播")
        XCTAssertTrue(offlineViewModel.isConfirmedOffline)
    }
    func testSendLiveDanmakuPostsFormEnforcesCooldownHandlesSoftRejectAndEchoesOffline() async throws {
        let request = LiveDanmakuPostRequest(
            roomID: 7_734_200, message: "测试直播弹幕", mode: .top, fontSize: .small, colorRGB: 0xFF7204)
        let fields = request.formFields(csrf: "csrf_token_xyz", rndSeconds: 1_765_000_000)
        XCTAssertEqual(fields["roomid"], "7734200")
        XCTAssertEqual(fields["msg"], "测试直播弹幕")
        XCTAssertEqual(fields["rnd"], "1765000000")
        XCTAssertEqual(fields["fontsize"], "18")
        XCTAssertEqual(fields["color"], String(0xFF7204))
        XCTAssertEqual(fields["mode"], "5")
        XCTAssertEqual(fields["bubble"], "0")
        XCTAssertEqual(fields["csrf"], "csrf_token_xyz")
        XCTAssertEqual(fields["csrf_token"], "csrf_token_xyz")

        XCTAssertEqual(BiliAPIClient.liveDanmakuSoftRejectMessage(for: "f"), "弹幕触发风控，暂无法发送")
        XCTAssertEqual(BiliAPIClient.liveDanmakuSoftRejectMessage(for: "k"), "弹幕包含房间屏蔽词，无法发送")
        XCTAssertEqual(BiliAPIClient.liveDanmakuSoftRejectMessage(for: "msg in 1s"), "发送过于频繁，请稍后再试")
        XCTAssertEqual(BiliAPIClient.liveDanmakuPostErrorMessage(code: 10_031, fallback: ""), "发送弹幕过于频繁，请稍后再试")
        XCTAssertEqual(BiliAPIClient.liveDanmakuPostErrorMessage(code: 1_003_212, fallback: ""), "弹幕字数超出当前直播间限制")

        let defaultsName = "LiveRoomSendDanmakuTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer {
            LiveRoomListenModeStubURLProtocol.requestHandler = nil
            defaults.removePersistentDomain(forName: defaultsName)
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LiveRoomListenModeStubURLProtocol.self]
        let session = URLSession(configuration: config)
        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: defaultsName))
        try sessionStore.saveLoginCookies([
            "SESSDATA": "test-sessdata",
            "bili_jct": "test-csrf-123",
            "DedeUserID": "42",
        ])
        let api = BiliAPIClient(
            session: session, sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        let viewModel = LiveRoomViewModel(
            seedRoom: LiveRoom(
                roomID: 777, title: "测试直播间", uname: "测试主播", uid: 99, face: nil, cover: nil, keyframe: nil,
                online: 100, areaName: nil, parentAreaName: nil, liveStatus: 1),
            api: api, libraryStore: libraryStore)

        let lock = NSLock()
        var capturedPath: String?
        var capturedBody = [String: String]()
        LiveRoomListenModeStubURLProtocol.requestHandler = { req in
            let rawBody = Self.requestBodyString(from: req)
            let parsed = Self.parseFormFields(rawBody)
            lock.withLock {
                capturedPath = req.url?.path
                capturedBody = parsed
            }
            let response = HTTPURLResponse(
                url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (response, Data(#"{"code":0,"message":"","msg":"","data":{}}"#.utf8))
        }

        viewModel.liveDanmakuDraft = "第一条直播弹幕"
        try await viewModel.sendLiveDanmaku(message: "第一条直播弹幕", style: .default)
        let recordedPath = lock.withLock { capturedPath }
        let recordedBody = lock.withLock { capturedBody }
        XCTAssertEqual(recordedPath, "/msg/send")
        XCTAssertEqual(recordedBody["roomid"], "777")
        XCTAssertEqual(recordedBody["msg"]?.removingPercentEncoding, "第一条直播弹幕")
        XCTAssertEqual(recordedBody["csrf"], "test-csrf-123")
        XCTAssertEqual(recordedBody["csrf_token"], "test-csrf-123")
        XCTAssertEqual(viewModel.liveDanmakuDraft, "")
        XCTAssertEqual(viewModel.feedbackNotice?.message, "弹幕已发送")
        viewModel.liveDanmakuRenderStore.flushPendingLiveItems()
        XCTAssertEqual(viewModel.liveDanmakuRenderStore.chatItems.last?.text, "第一条直播弹幕")
        XCTAssertEqual(viewModel.liveDanmakuRenderStore.chatItems.last?.senderName, "我")

        do {
            try await viewModel.sendLiveDanmaku(message: "连点第二条", style: .default)
            XCTFail("Expected cooldown rejection")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("频繁"))
        }

        LiveRoomListenModeStubURLProtocol.requestHandler = { req in
            let response = HTTPURLResponse(
                url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (response, Data(#"{"code":0,"message":"f","msg":"f","data":{}}"#.utf8))
        }
        do {
            try await api.sendLiveDanmaku(LiveDanmakuPostRequest(roomID: 777, message: "敏感测试"))
            XCTFail("Expected soft reject error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("风控"))
        }
    }
    func testLiveDefaultQualityPreferencesSeparateWifiAndCellularPersistAndDriveViewModel() {
        let defaultsName = "LiveDefaultQualityPreferenceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.preferredLiveQuality, LiveStreamQuality.defaultPreferredQN)
        XCTAssertEqual(store.cellularPreferredLiveQuality, LiveStreamQuality.defaultCellularPreferredQN)
        XCTAssertEqual(store.effectivePreferredLiveQuality(for: .wifi), 400)
        XCTAssertEqual(store.effectivePreferredLiveQuality(for: .unknown), 400)
        XCTAssertEqual(store.effectivePreferredLiveQuality(for: .cellular), 250)
        XCTAssertEqual(store.effectivePreferredLiveQuality(for: .constrained), 250)
        XCTAssertEqual(LibraryStore.liveQualityTitle(nil), "自动（最高画质）")
        XCTAssertEqual(LibraryStore.liveQualityTitle(10000), "原画")
        XCTAssertEqual(LibraryStore.liveQualityTitle(150), "高清")

        store.setPreferredLiveQuality(10000)
        store.setCellularPreferredLiveQuality(150)
        XCTAssertEqual(store.effectivePreferredLiveQuality(for: .wifi), 10000)
        XCTAssertEqual(store.effectivePreferredLiveQuality(for: .cellular), 150)

        let reloaded = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(reloaded.preferredLiveQuality, 10000)
        XCTAssertEqual(reloaded.cellularPreferredLiveQuality, 150)

        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: defaultsName))
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: sessionStore, libraryStore: reloaded,
            homeRecommendDiagnosticsStore: .shared)
        let viewModel = LiveRoomViewModel(
            seedRoom: LiveRoom(
                roomID: 101, title: "画质测试", uname: "主播", uid: 10, face: nil, cover: nil, keyframe: nil, online: 10,
                areaName: nil, parentAreaName: nil, liveStatus: 1),
            api: api, libraryStore: reloaded)
        XCTAssertEqual(viewModel.selectedQualityQN, reloaded.effectivePreferredLiveQuality)

        reloaded.setPreferredLiveQuality(nil)
        reloaded.setCellularPreferredLiveQuality(nil)
        let reloadedAuto = LibraryStore(userDefaults: defaults)
        XCTAssertNil(reloadedAuto.preferredLiveQuality)
        XCTAssertNil(reloadedAuto.cellularPreferredLiveQuality)
        XCTAssertNil(reloadedAuto.effectivePreferredLiveQuality(for: .wifi))
        XCTAssertNil(reloadedAuto.effectivePreferredLiveQuality(for: .cellular))

        reloadedAuto.setPreferredLiveQuality(999_999)
        XCTAssertNil(reloadedAuto.preferredLiveQuality)

        XCTAssertTrue(
            MineSearchCatalog.search("视频默认画质").contains(where: { $0.route == .playbackSettings }),
            "Mine search should surface playback settings for video default quality queries")
        XCTAssertTrue(
            MineSearchCatalog.search("直播默认画质").contains(where: { $0.route == .playbackSettings }),
            "Mine search should surface playback settings for live default quality queries")
        XCTAssertEqual(MinePlaybackQualityNetworkKind.wifi.symbolName, "wifi")
        XCTAssertEqual(MinePlaybackQualityNetworkKind.cellular.symbolName, "cellularbars")
        XCTAssertEqual(
            MinePlaybackQualityNetworkKind.wifi.accessibilityLabel(for: "视频默认画质"),
            "视频默认画质（Wi-Fi）")
        XCTAssertEqual(
            MinePlaybackQualityNetworkKind.cellular.accessibilityLabel(for: "视频默认画质"),
            "视频默认画质（蜂窝网络）")
        XCTAssertEqual(
            MinePlaybackQualityNetworkKind.wifi.accessibilityLabel(for: "直播默认画质"),
            "直播默认画质（Wi-Fi）")
        XCTAssertEqual(
            MinePlaybackQualityNetworkKind.cellular.accessibilityLabel(for: "直播默认画质"),
            "直播默认画质（蜂窝网络）")
    }
    private func makeViewModel(defaults: UserDefaults, keychainService: String) -> LiveRoomViewModel {
        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: keychainService))
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral), sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        return LiveRoomViewModel(
            seedRoom: LiveRoom(
                roomID: 1, title: "测试直播间", uname: "测试主播", uid: 1, face: nil, cover: nil, keyframe: nil, online: nil,
                areaName: nil, parentAreaName: nil, liveStatus: 1), api: api, libraryStore: libraryStore)
    }
}

private final class LiveRoomListenModeStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

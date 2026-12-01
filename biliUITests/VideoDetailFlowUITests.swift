import XCTest

final class VideoDetailFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func openCommentsTab(in app: XCUIApplication) -> XCUIElement {
        let list = app.tables["comments.list"].firstMatch
        let toolbar = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(toolbar.waitForExistence(timeout: 15))
        // 点按可能被播放器转场浮层吞掉：确认列表出现，未出现则重按一次。
        toolbar.buttons["评论"].tap()
        if !list.waitForExistence(timeout: 4) {
            toolbar.buttons["评论"].tap()
        }
        XCTAssertTrue(list.waitForExistence(timeout: 10), app.debugDescription)
        return list
    }

    @MainActor
    func testCommentsUIKitListRendersAndScrollsRows() {
        let app = launchVideoDetail(waitForDetailMarker: false)
        let toolbar = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(toolbar.waitForExistence(timeout: 15))
        toolbar.buttons["评论"].tap()

        let list = openCommentsTab(in: app)
        // 首屏可见行渲染断言（离屏复用 cell 的 hosting 内容 frame 为 0，会被
        // XCUITest 查询剪掉，因此只断言可见元素；整体视觉以截图为准）。
        XCTAssertTrue(
            list.buttons["详情评论 1"].firstMatch.waitForExistence(timeout: 10),
            app.debugDescription
        )

        // 夹具第 4 行是 470pt 的长评论：两屏滑动到第 5 行附近。
        list.swipeUp()
        list.swipeUp()
        XCTAssertTrue(
            list.buttons["详情评论 5"].firstMatch.waitForExistence(timeout: 10),
            app.debugDescription
        )

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Comments UIKit list"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testCommentsUIKitListLoadsNextPageOnScroll() {
        let app = launchVideoDetail(
            waitForDetailMarker: false,
            extraArguments: ["--ui-test-comment-pagination"]
        )
        let toolbar = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(toolbar.waitForExistence(timeout: 15))
        toolbar.buttons["评论"].tap()

        let list = openCommentsTab(in: app)
        XCTAssertTrue(
            list.buttons["详情评论 1"].firstMatch.waitForExistence(timeout: 10),
            app.debugDescription
        )

        // 持续下滑应自动续载；只有 60 条全部加载完才会出现“没有更多评论了”。
        let endLabel = list.staticTexts["没有更多评论了"].firstMatch
        var reachedEnd = endLabel.exists
        for _ in 0..<30 where !reachedEnd {
            list.swipeUp()
            reachedEnd = endLabel.exists
        }
        XCTAssertTrue(
            reachedEnd || endLabel.waitForExistence(timeout: 10),
            app.debugDescription
        )

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Comments UIKit list paginated"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testCommentsUIKitListTouchStopsDeceleration() {
        let app = launchVideoDetail(
            waitForDetailMarker: false,
            extraArguments: ["--ui-test-comment-pagination"]
        )
        let toolbar = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(toolbar.waitForExistence(timeout: 15))
        toolbar.buttons["评论"].tap()

        let list = openCommentsTab(in: app)
        XCTAssertTrue(
            element("详情评论 1", in: app).firstMatch.waitForExistence(timeout: 10),
            app.debugDescription
        )

        list.swipeUp()
        // 减速途中按下手指（0.4s 长按避免触发整行回复按钮），列表应立即停止滚动。
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            .press(forDuration: 0.4)

        let marker = list.cells.element(boundBy: 2)
        XCTAssertTrue(marker.waitForExistence(timeout: 5), app.debugDescription)
        let marker2 = list.cells.element(boundBy: 5)
        XCTAssertTrue(marker2.waitForExistence(timeout: 5), app.debugDescription)
        Thread.sleep(forTimeInterval: 0.15)
        let firstFrame = marker.frame
        let secondMarkerFirstFrame = marker2.frame
        Thread.sleep(forTimeInterval: 0.8)
        let secondFrame = marker.frame
        let secondMarkerSecondFrame = marker2.frame
        XCTAssertEqual(
            secondFrame.minY,
            firstFrame.minY,
            accuracy: 2,
            "touch during deceleration must stop the comment list"
        )
        // 行间相对距离必须不变——行高在滚动中反复修正会让评论互相挤动。
        let firstDistance = secondMarkerFirstFrame.minY - firstFrame.minY
        let secondDistance = secondMarkerSecondFrame.minY - secondFrame.minY
        XCTAssertEqual(
            secondDistance,
            firstDistance,
            accuracy: 2,
            "relative positions between comments must not change after scrolling"
        )
    }

    @MainActor
    func testCommentsUIKitListRowsStableAfterRoundTrip() {
        let app = launchVideoDetail(
            waitForDetailMarker: false,
            extraArguments: ["--ui-test-comment-pagination"]
        )
        let toolbar = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(toolbar.waitForExistence(timeout: 15))
        toolbar.buttons["评论"].tap()

        let list = openCommentsTab(in: app)
        XCTAssertTrue(
            list.buttons["详情评论 1"].firstMatch.waitForExistence(timeout: 10),
            app.debugDescription
        )

        // 行间距与滚动偏移无关：下滑两屏再滑回，同两条评论的间距必须不变
        // （行高冻结则间距恒定；行高被重新计算则会变化）。只在两条评论同时
        // 可见时取 frame（列表作用域查询），避免离屏/隐藏元素污染测量。
        func visibleDistance() -> CGFloat? {
            let itemA = list.buttons["详情评论 1"].firstMatch
            let itemB = list.buttons["详情评论 3"].firstMatch
            guard itemA.exists, itemA.isHittable, itemB.exists, itemB.isHittable else {
                return nil
            }
            return itemB.frame.minY - itemA.frame.minY
        }

        XCTAssertTrue(
            list.buttons["详情评论 1"].firstMatch.waitForExistence(timeout: 10),
            app.debugDescription
        )
        guard let initialDistance = visibleDistance() else {
            XCTFail("markers 1 and 3 must be initially visible")
            return
        }

        list.swipeUp()
        list.swipeUp()
        var returnedDistance: CGFloat?
        for _ in 0..<8 where returnedDistance == nil {
            list.swipeDown()
            returnedDistance = visibleDistance()
        }
        let distance = returnedDistance ?? visibleDistance()
        XCTAssertNotNil(distance, "markers must be visible again after scrolling back")
        if let distance {
            XCTAssertEqual(
                distance, initialDistance, accuracy: 2,
                "distance between comments must not change after scrolling away and back"
            )
        }
    }


    @MainActor
    func testCommentsUIKitListLikesCommentInline() {
        let app = launchVideoDetail(waitForDetailMarker: false)
        let toolbar = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(toolbar.waitForExistence(timeout: 15))
        toolbar.buttons["评论"].tap()

        XCTAssertTrue(
            element("评论用户", in: app).firstMatch.waitForExistence(timeout: 10),
            app.debugDescription
        )
        // 点赞按钮依赖 `commentLikeTarget` 环境；缺失时会退化成不可点的角标。
        let likeButton = app.buttons["点赞评论"].firstMatch
        XCTAssertTrue(likeButton.waitForExistence(timeout: 10), app.debugDescription)
        // 未登录时点击应弹出提示而不是崩溃——同时验证 cell 里注入的
        // `dependencies` / `libraryStore` 环境对象可用。
        likeButton.tap()
        let alert = app.alerts["评论点赞"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
        alert.buttons["好"].tap()
    }

    @MainActor
    func testVideoDetailCommentSortUsesNativeMenuToggleButton() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-reset-state", "--start-tab", "home",
            "--ui-test-video-detail-network", "--ui-test-player-controls-persistent",
            "--start-bvid", "BV1xx411c7mD",
        ]
        app.launch()
        let toolbar = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(toolbar.waitForExistence(timeout: 15))
        toolbar.buttons["评论"].tap()
        let sort = app.buttons["comments.sort"].firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(sort.value as? String, "最热")

        func waitForSortValue(_ expected: String) -> Bool {
            let predicate = NSPredicate(format: "value == %@", expected)
            let expectation = XCTNSPredicateExpectation(predicate: predicate, object: sort)
            return XCTWaiter().wait(for: [expectation], timeout: 5) == .completed
        }

        // 轻点直接一键切换最热 ↔ 最新
        sort.tap()
        XCTAssertTrue(waitForSortValue("最新"), app.debugDescription)
        sort.tap()
        XCTAssertTrue(waitForSortValue("最热"), app.debugDescription)

        // 长按呼出原生菜单并选择「按时间排序」
        sort.press(forDuration: 0.9)
        let latestMenuItem = app.buttons["按时间排序"].firstMatch
        XCTAssertTrue(latestMenuItem.waitForExistence(timeout: 5), app.debugDescription)
        latestMenuItem.tap()
        XCTAssertTrue(waitForSortValue("最新"), app.debugDescription)

        // 顶部评论输入框显示「加入评论大军……」，高度达到标准输入栏尺寸并与排序按钮协调对齐，点击唤起评论输入弹窗
        let composerTrigger = app.buttons["comments.header"].firstMatch
        XCTAssertTrue(composerTrigger.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(composerTrigger.label, "加入评论大军……")
        XCTAssertGreaterThanOrEqual(
            composerTrigger.frame.height,
            39,
            "composer height=\(composerTrigger.frame.height), sort height=\(sort.frame.height)"
        )
        XCTAssertLessThanOrEqual(
            abs(composerTrigger.frame.height - sort.frame.height),
            1,
            "composer height=\(composerTrigger.frame.height), sort height=\(sort.frame.height)"
        )
        composerTrigger.tap()
        let composerEditor = app.descendants(matching: .any)["dynamic.comment.composer.editor"].firstMatch
        XCTAssertTrue(composerEditor.waitForExistence(timeout: 5), app.debugDescription)
    }


    @MainActor
    func testDisconnectedNoticeVisibleInPausedRealPlayerHost() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-reset-state",
            "-cc.bili.videoDetail.autoplayEnabled.v1", "NO",
            "--start-tab", "home",
            "--ui-test-video-detail-network", "--ui-test-player-controls-persistent",
            "--ui-test-player-offline",
            "--start-bvid", "BV1xx411c7mD",
        ]
        app.launch()
        let frame = app.descendants(matching: .any)["ui.videoDetail.playerFrame"].firstMatch
        XCTAssertTrue(frame.waitForExistence(timeout: 15))
        let notice = app.descendants(matching: .any)["player.network.disconnected"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(notice.label.contains("网络已断开"))
        XCTAssertGreaterThan(notice.frame.width, 0)
        XCTAssertGreaterThan(notice.frame.height, 0)
        XCTAssertTrue(frame.frame.intersects(notice.frame))
        let progress = app.descendants(matching: .any)["ui.player.progress"].firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(notice.frame.maxY, progress.frame.minY - 4)
        XCTAssertTrue(frame.frame.contains(notice.frame))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Disconnected notice in paused player"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testDanmakuSettingsSheetPresentsAndDismisses() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", "danmaku"]
        app.launch()
        XCTAssertTrue(element("ui.videoDetail.ready", in: app).waitForExistence(timeout: 5))

        let showSettings = app.buttons["ui.videoDetail.danmakuSettings"]
        XCTAssertTrue(showSettings.waitForExistence(timeout: 2))
        showSettings.tap()

        let sheet = element("ui.videoDetail.sheet.danmakuSettings", in: app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 2))

        let done = app.buttons["ui.videoDetail.sheet.danmakuSettings.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 2))
        done.tap()
        XCTAssertFalse(sheet.waitForExistence(timeout: 2))
    }

    @MainActor
    func testPortraitMoreControlsOpensDanmakuSettings() {
        let app = launchVideoDetail(
            waitForDetailMarker: false,
            extraArguments: ["-cc.bili.videoDetail.autoplayEnabled.v1", "NO"]
        )
        tapPlayerControl(app.buttons["ui.player.more"], in: app)

        let playbackSettings = app.navigationBars["播放设置"]
        XCTAssertTrue(playbackSettings.waitForExistence(timeout: 5))
        let entry = app.buttons["弹幕设置"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()

        let danmakuSettings = app.navigationBars["弹幕设置"]
        XCTAssertTrue(danmakuSettings.waitForExistence(timeout: 5))
        let portraitVisibility = app.switches["ui.videoDetail.sheet.danmakuSettings.hidesInPortrait"]
        XCTAssertTrue(portraitVisibility.waitForExistence(timeout: 5))
        XCTAssertTrue(app.sliders["DanmakuKit 弹幕显示区域"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Portrait danmaku settings from playback settings"
        attachment.lifetime = .keepAlways
        add(attachment)
        danmakuSettings.buttons.firstMatch.tap()
        XCTAssertTrue(playbackSettings.waitForExistence(timeout: 5))
    }

    @MainActor
    func testDanmakuDisplayAreaPersistsAcrossRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-fixture", "danmaku",
            "--ui-test-reset-state",
        ]
        app.launch()
        XCTAssertTrue(element("ui.videoDetail.ready", in: app).waitForExistence(timeout: 5))

        let initialValue = element("ui.videoDetail.danmakuSettings.persistedValue", in: app).label
        app.buttons["ui.videoDetail.danmakuSettings"].tap()
        let areaSlider = app.sliders["DanmakuKit 弹幕显示区域"]
        XCTAssertTrue(areaSlider.waitForExistence(timeout: 2))
        areaSlider.adjust(toNormalizedSliderPosition: 1.0)
        app.buttons["ui.videoDetail.sheet.danmakuSettings.done"].tap()

        let persisted = element("ui.videoDetail.danmakuSettings.persistedValue", in: app)
        XCTAssertTrue(persisted.waitForExistence(timeout: 2))
        let selectedValue = persisted.label
        XCTAssertNotEqual(selectedValue, initialValue, "Slider must actually change the saved setting")

        app.terminate()
        app.launchArguments = ["--ui-test-fixture", "danmaku"]
        app.launch()
        let restored = element("ui.videoDetail.danmakuSettings.persistedValue", in: app)
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertEqual(restored.label, selectedValue)
    }

    @MainActor
    func testVideoDetailUsesLayeredPagesAndToolbarPicker() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-reset-state",
            "--start-tab", "home",
            "--ui-test-video-detail-network", "--ui-test-player-controls-persistent",
            "--start-bvid", "BV1xx411c7mD",
        ]
        app.launch()

        let picker = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        XCTAssertEqual(picker.buttons.count, 2)
        XCTAssertEqual(picker.frame.width, 180, accuracy: 2)
        // Native segmented controls use their intrinsic height on the active iOS.
        for button in picker.buttons.allElementsBoundByIndex {
            XCTAssertGreaterThan(button.frame.height, 0)
            XCTAssertGreaterThanOrEqual(button.frame.minY, picker.frame.minY - 1)
            XCTAssertLessThanOrEqual(button.frame.maxY, picker.frame.maxY + 1)
        }
        let appFrame = app.windows.firstMatch.frame
        let pickerFrame = picker.frame
        XCTAssertGreaterThanOrEqual(pickerFrame.minX, appFrame.minX)
        XCTAssertGreaterThanOrEqual(pickerFrame.minY, appFrame.minY)
        XCTAssertLessThanOrEqual(pickerFrame.maxX, appFrame.maxX)
        XCTAssertLessThanOrEqual(pickerFrame.maxY, appFrame.maxY)
        XCTAssertGreaterThan(appFrame.maxY - pickerFrame.maxY, 0)
        XCTAssertTrue(picker.isHittable)
        let detailButton = picker.buttons["简介"]
        let commentsButton = picker.buttons["评论"]

        let detailMarker = app.staticTexts["相关推荐"].firstMatch
        XCTAssertTrue(detailMarker.waitForExistence(timeout: 10))
        let summary = app.descendants(matching: .any)["video.detail.summary"].firstMatch
        XCTAssertTrue(summary.exists)
        XCTAssertGreaterThanOrEqual(picker.frame.minY, summary.frame.maxY - 1)
        XCTAssertGreaterThan(picker.frame.minY, appFrame.midY)
        let initialDetailMarkerY = detailMarker.frame.minY
        let detailScroll = app.scrollViews.containing(.staticText, identifier: "相关推荐").firstMatch
        XCTAssertTrue(detailScroll.waitForExistence(timeout: 5))
        let contentStart = app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: detailScroll.frame.midX, dy: picker.frame.minY - 40)
        )
        let contentEnd = contentStart.withOffset(CGVector(dx: 0, dy: -180))
        contentStart.press(forDuration: 0.1, thenDragTo: contentEnd)
        let contentMoved = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in detailMarker.frame.minY < initialDetailMarkerY - 4 },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [contentMoved], timeout: 5), .completed)
        let scrolledDetailMarkerY = detailMarker.frame.minY
        XCTAssertLessThan(scrolledDetailMarkerY, initialDetailMarkerY)
        XCTAssertTrue(picker.isHittable)
        let scrolledAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        scrolledAttachment.name = "Portrait floating bottom toolbar after scrolling"
        scrolledAttachment.lifetime = .keepAlways
        add(scrolledAttachment)
        XCTAssertEqual(picker.frame.minY, pickerFrame.minY, accuracy: 2)

        commentsButton.tap()
        let commentHeader = element("comments.header", in: app).firstMatch
        XCTAssertTrue(commentHeader.waitForExistence(timeout: 5))
        XCTAssertTrue(commentHeader.isHittable)
        let hiddenSummary = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                let summary = app.descendants(matching: .any)["video.detail.summary"].firstMatch
                return (!summary.exists || !summary.isHittable)
                    && (!detailMarker.exists || !detailMarker.isHittable)
            }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [hiddenSummary], timeout: 5), .completed, app.debugDescription)
        detailButton.tap()
        XCTAssertTrue(detailMarker.waitForExistence(timeout: 5))
        XCTAssertEqual(detailMarker.frame.minY, scrolledDetailMarkerY, accuracy: 8)

        app.swipeRight()
        let homeTab = app.buttons["首页"].firstMatch
        XCTAssertTrue(homeTab.waitForExistence(timeout: 5))
        XCTAssertTrue(homeTab.isHittable)
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5), app.debugDescription)
    }

    @MainActor
    func testVideoDetailToolbarCommentComposerIsAvailableByDefault() throws {
        let app = launchVideoDetail()
        let danmakuButton = app.buttons["video.detail.toolbar-danmaku"].firstMatch
        XCTAssertTrue(danmakuButton.waitForExistence(timeout: 10), app.debugDescription)

        guard app.staticTexts["正在加载"].firstMatch.waitForNonExistence(timeout: 15) else {
            throw XCTSkip("在线详情尚未加载；隔离数据的弹幕输入浮层另有回归测试。")
        }

        let hittable = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: danmakuButton)
        wait(for: [hittable], timeout: 5)
        danmakuButton.tap()

        XCTAssertTrue(
            app.textViews["video.detail.danmakuComposer.editor"].waitForExistence(timeout: 5),
            app.debugDescription
        )
    }

    @MainActor
    func testVideoDetailDanmakuComposerToolbarAndPlayerIconEntries() {
        let app = launchVideoDetail(waitForDetailMarker: true)

        // 1. 竖屏右下角按钮已替换为纯图标「发弹幕」（不再是发表评论）
        XCTAssertFalse(app.buttons["video.detail.toolbar-comment"].exists)
        let toolbarDanmaku = app.buttons["video.detail.toolbar-danmaku"].firstMatch
        XCTAssertTrue(toolbarDanmaku.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(toolbarDanmaku.label, "发弹幕")

        // 2. 点击右下角按钮弹出贴键盘弹幕输入浮层：验证多行自动折行增高、清空回缩与样式面板切换
        toolbarDanmaku.tap()
        let editor = app.textViews["video.detail.danmakuComposer.editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5), app.debugDescription)

        let singleLineHeight = editor.frame.height
        XCTAssertGreaterThanOrEqual(singleLineHeight, 36)
        XCTAssertLessThanOrEqual(singleLineHeight, 44)
        editor.tap()
        editor.typeText("这是一条用来验证自动软折行多行增高体验的较长视频点播测试弹幕内容，确保完整展示")
        let multiLineExpectation = expectation(
            for: NSPredicate { object, _ in
                guard let el = object as? XCUIElement else { return false }
                return el.frame.height > singleLineHeight + 12
            },
            evaluatedWith: editor
        )
        wait(for: [multiLineExpectation], timeout: 5)

        let portraitMultilineScreenshot = XCTAttachment(screenshot: app.screenshot())
        portraitMultilineScreenshot.name = "Portrait danmaku composer multiline wrap"
        portraitMultilineScreenshot.lifetime = .keepAlways
        add(portraitMultilineScreenshot)

        let clearButton = app.buttons["清空弹幕内容"].firstMatch
        XCTAssertTrue(clearButton.waitForExistence(timeout: 5), app.debugDescription)
        clearButton.tap()
        let collapsedExpectation = expectation(
            for: NSPredicate { object, _ in
                guard let el = object as? XCUIElement else { return false }
                return el.frame.height <= singleLineHeight + 2
            },
            evaluatedWith: editor
        )
        wait(for: [collapsedExpectation], timeout: 5)

        let styleToggle = app.buttons["video.detail.danmakuComposer.styleToggle"].firstMatch
        XCTAssertTrue(styleToggle.waitForExistence(timeout: 5), app.debugDescription)
        styleToggle.tap()

        XCTAssertTrue(app.buttons["顶部"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["小"].firstMatch.exists, app.debugDescription)
        app.buttons["顶部"].firstMatch.tap()

        // 3. 点击浮层外空白关闭
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5), app.debugDescription)

        // 4. 竖屏播放器内必须直接挂载纯图标发弹幕按钮，位于清晰度与设置之间，且可拉起弹幕输入浮层
        let surface = app.buttons["ui.player.surface"].firstMatch
        let qualityButton = app.buttons["ui.player.quality.quick"].firstMatch
        let playerDanmakuButton = app.buttons["ui.player.danmaku.send"].firstMatch
        let moreButton = app.buttons["ui.player.more"].firstMatch
        if !playerDanmakuButton.waitForExistence(timeout: 2) {
            XCTAssertTrue(surface.waitForExistence(timeout: 5), app.debugDescription)
            surface.tap()
        }
        XCTAssertTrue(qualityButton.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(playerDanmakuButton.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(moreButton.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(playerDanmakuButton.label, "发弹幕")
        // 按钮带 biliPlayerExpandedHitTarget 负内边距扩展热区，用中心 X 验证视觉顺序：[清晰度] < [发弹幕] < [设置]
        XCTAssertGreaterThan(playerDanmakuButton.frame.midX, qualityButton.frame.midX)
        XCTAssertLessThan(playerDanmakuButton.frame.midX, moreButton.frame.midX)

        let portraitControlsScreenshot = XCTAttachment(screenshot: app.screenshot())
        portraitControlsScreenshot.name = "Portrait controls and toolbar with DanmakuCompose icon"
        portraitControlsScreenshot.lifetime = .keepAlways
        add(portraitControlsScreenshot)

        playerDanmakuButton.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5), app.debugDescription)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5), app.debugDescription)

        // 5. 进入横屏全屏：发弹幕图标按钮同样显示在清晰度与设置之间，点击后在横屏下弹出输入浮层不退全屏
        let fullscreenToggle = app.buttons["ui.player.fullscreen.toggle"].firstMatch
        if !fullscreenToggle.waitForExistence(timeout: 3) {
            surface.tap()
        }
        XCTAssertTrue(fullscreenToggle.waitForExistence(timeout: 5), app.debugDescription)
        fullscreenToggle.tap()
        Thread.sleep(forTimeInterval: 2.0)

        if !playerDanmakuButton.waitForExistence(timeout: 3) {
            surface.tap()
        }
        XCTAssertGreaterThan(
            app.windows.firstMatch.frame.width,
            app.windows.firstMatch.frame.height,
            "entering fullscreen must transition into landscape"
        )
        XCTAssertTrue(qualityButton.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(playerDanmakuButton.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(moreButton.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(playerDanmakuButton.label, "发弹幕")
        XCTAssertGreaterThan(playerDanmakuButton.frame.midX, qualityButton.frame.midX)
        XCTAssertLessThan(playerDanmakuButton.frame.midX, moreButton.frame.midX)

        let landscapeControlsScreenshot = XCTAttachment(screenshot: app.screenshot())
        landscapeControlsScreenshot.name = "Landscape player controls with send-danmaku button"
        landscapeControlsScreenshot.lifetime = .keepAlways
        add(landscapeControlsScreenshot)

        playerDanmakuButton.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertGreaterThan(
            app.windows.firstMatch.frame.width,
            app.windows.firstMatch.frame.height,
            "opening danmaku composer in landscape must keep landscape orientation"
        )

        let landscapeStyleToggle = app.buttons["video.detail.danmakuComposer.styleToggle"].firstMatch
        XCTAssertTrue(landscapeStyleToggle.waitForExistence(timeout: 5), app.debugDescription)
        landscapeStyleToggle.tap()
        XCTAssertTrue(app.buttons["顶部"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)

        let landscapeComposerScreenshot = XCTAttachment(screenshot: app.screenshot())
        landscapeComposerScreenshot.name = "Landscape danmaku composer"
        landscapeComposerScreenshot.lifetime = .keepAlways
        add(landscapeComposerScreenshot)

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5), app.debugDescription)

        // 退出全屏并恢复竖屏，避免污染后续用例
        for _ in 0..<3 {
            if fullscreenToggle.waitForExistence(timeout: 3) {
                fullscreenToggle.tap()
                break
            }
            surface.tap()
        }
        Thread.sleep(forTimeInterval: 1.5)
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    func testVideoDetailInteractiveScrollCollapseDoesNotResizeLandscapeVideo() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-reset-state",
            "--start-tab", "home",
            "--ui-test-video-detail-network", "--ui-test-player-controls-persistent",
            "--start-bvid", "BV1xx411c7mD",
        ]
        app.launch()

        let playerFrame = app.descendants(matching: .any)["ui.videoDetail.playerFrame"].firstMatch
        XCTAssertTrue(playerFrame.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["相关推荐"].waitForExistence(timeout: 10))
        let initialFrame = playerFrame.frame

        app.swipeUp()

        let playerStayedAtStandardHeight = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                abs(playerFrame.frame.height - initialFrame.height) < 1
            },
            object: nil
        )
        let result = XCTWaiter.wait(for: [playerStayedAtStandardHeight], timeout: 3)
        XCTAssertEqual(
            result,
            .completed,
            "landscape video should keep its standard player frame; initial=\(initialFrame) final=\(playerFrame.frame)"
        )
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Landscape video remains at standard height after scroll"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testVideoDetailInteractiveCollapseMovesContentWithPlayerBeforeContentScroll() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-reset-state",
            "-cc.bili.videoDetail.autoplayEnabled.v1", "NO",
            "-cc.bili.videoDetail.swipeTabSwitchEnabled.v1", "YES",
            "--start-tab", "home",
            "--ui-test-video-detail-network", "--ui-test-player-controls-persistent",
            "--start-bvid", "BV1xx411c7mD",
        ]
        app.launch()

        let playerFrame = app.descendants(matching: .any)["ui.videoDetail.playerFrame"].firstMatch
        let contentCoverFrame = app.descendants(matching: .any)["ui.videoDetail.contentCoverFrame"].firstMatch
        let detailMarker = app.staticTexts["相关推荐"].firstMatch
        XCTAssertTrue(playerFrame.waitForExistence(timeout: 10))
        XCTAssertTrue(contentCoverFrame.waitForExistence(timeout: 10))
        XCTAssertTrue(detailMarker.waitForExistence(timeout: 10))

        let playerSurface = app.descendants(matching: .any)["ui.player.surface"].firstMatch
        XCTAssertTrue(playerSurface.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        let pauseButton = app.buttons["暂停"].firstMatch
        if pauseButton.waitForExistence(timeout: 2) {
            pauseButton.tap()
        }

        let initialPlayerFrame = playerFrame.frame
        let initialCoverFrame = contentCoverFrame.frame
        let initialDetailMarkerFrame = detailMarker.frame
        XCTAssertEqual(
            initialCoverFrame.minY,
            initialPlayerFrame.maxY,
            accuracy: 2,
            "pausing must not auto-cover the video window"
        )
        let scrollView = app.scrollViews.firstMatch
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5))
        let dragStart = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68))
        let dragEnd = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.58))
        dragStart.press(
            forDuration: 0.05,
            thenDragTo: dragEnd,
            withVelocity: .slow,
            thenHoldForDuration: 0.2
        )

        let partialCover = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                contentCoverFrame.frame.minY < initialCoverFrame.minY - 8
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [partialCover], timeout: 3), .completed)
        XCTAssertEqual(
            playerFrame.frame.height,
            initialPlayerFrame.height,
            accuracy: 1,
            "paused video frame must stay fixed instead of shrinking"
        )
        let coverMoveDistance = initialCoverFrame.minY - contentCoverFrame.frame.minY
        let contentMoveDistance = initialDetailMarkerFrame.minY - detailMarker.frame.minY
        XCTAssertEqual(
            contentMoveDistance,
            coverMoveDistance,
            accuracy: 4,
            "detail sheet edge should move 1:1 with the dragged content while covering"
        )

        scrollView.swipeUp()
        let collapsedMinTopY = initialPlayerFrame.minY + 42
        let collapsedMaxTopY = initialPlayerFrame.minY + 60
        let fullCover = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                contentCoverFrame.frame.minY >= collapsedMinTopY
                    && contentCoverFrame.frame.minY <= collapsedMaxTopY
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [fullCover], timeout: 3), .completed)
        XCTAssertEqual(playerFrame.frame.height, initialPlayerFrame.height, accuracy: 1)

        let collapsedResumeButton = app.buttons["video.detail.collapsedBar.resume"].firstMatch
        let collapsedTitle = app.staticTexts["video.detail.collapsedBar.title"].firstMatch
        let collapsedExpandButton = app.buttons["video.detail.collapsedBar.expand"].firstMatch
        XCTAssertTrue(collapsedResumeButton.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(collapsedTitle.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(collapsedExpandButton.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.buttons["video.detail.collapsedBar.back"].exists)
        XCTAssertFalse(collapsedTitle.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertLessThan(
            collapsedResumeButton.frame.midX,
            collapsedTitle.frame.midX,
            "resume play button must sit on the leading edge left of the centered video title"
        )
        XCTAssertLessThan(
            collapsedTitle.frame.midX,
            collapsedExpandButton.frame.midX,
            "video title must sit centered between leading resume button and trailing expand button"
        )
        XCTAssertTrue(
            collapsedResumeButton.isHittable,
            "collapsedResumeButton must be hittable (frame=\(collapsedResumeButton.frame))\n\(app.debugDescription)"
        )
        XCTAssertTrue(
            collapsedExpandButton.isHittable,
            "collapsedExpandButton must be hittable (frame=\(collapsedExpandButton.frame))\n\(app.debugDescription)"
        )

        let fullAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        fullAttachment.name = "Paused detail slides player out to system hard toolbar"
        fullAttachment.lifetime = .keepAlways
        add(fullAttachment)

        // Swiping horizontally while paused & collapsed must reveal the incoming comments tab
        // (never occluded by an opaque front outerScrollView) and allow swiping cleanly back to detail.
        let swipeY = min(app.windows.firstMatch.frame.height * 0.55, app.windows.firstMatch.frame.height - 180)
        let swipeLeftStart = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.windows.firstMatch.frame.width * 0.86, dy: swipeY))
        let swipeLeftEnd = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.windows.firstMatch.frame.width * 0.14, dy: swipeY))
        swipeLeftStart.press(forDuration: 0.02, thenDragTo: swipeLeftEnd, withVelocity: .fast, thenHoldForDuration: 0)
        let commentsListAfterSwipe = app.tables["comments.list"].firstMatch
        let commentsHeaderAfterSwipe = element("comments.header", in: app).firstMatch
        let landedOnComments = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                commentsListAfterSwipe.exists && commentsListAfterSwipe.isHittable
                    && commentsHeaderAfterSwipe.exists
            },
            object: nil
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [landedOnComments], timeout: 5),
            .completed,
            "swiping left while paused & collapsed must switch cleanly to comments\n\(app.debugDescription)"
        )
        XCTAssertGreaterThanOrEqual(
            commentsHeaderAfterSwipe.frame.minY,
            collapsedMinTopY - 2,
            "swiped-in comments header must stay below the collapsed navigation bar (topInset preserved)"
        )
        let swipedToCommentsAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        swipedToCommentsAttachment.name = "Paused collapsed horizontal swipe landed on comments"
        swipedToCommentsAttachment.lifetime = .keepAlways
        add(swipedToCommentsAttachment)

        // Swipe right back to detail before testing the rigid downward drag from the top navigation bar.
        let swipeRightStart = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.windows.firstMatch.frame.width * 0.16, dy: swipeY))
        let swipeRightEnd = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.windows.firstMatch.frame.width * 0.86, dy: swipeY))
        swipeRightStart.press(forDuration: 0.02, thenDragTo: swipeRightEnd, withVelocity: .fast, thenHoldForDuration: 0)
        let returnedToDetail = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                detailMarker.exists && detailMarker.isHittable
            },
            object: nil
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [returnedToDetail], timeout: 5),
            .completed,
            "swiping right from collapsed comments must return cleanly to detail without popping\n\(app.debugDescription)"
        )
        let returnedDetailAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        returnedDetailAttachment.name = "Paused collapsed horizontal swipe returned to detail"
        returnedDetailAttachment.lifetime = .keepAlways
        add(returnedDetailAttachment)

        // Pulling down from the top navigation bar moves the entire detail content and player rigidly 1:1 without scrolling inner content.
        let beforeRigidDownCoverY = contentCoverFrame.frame.minY
        let beforeRigidDownMarkerY = detailMarker.frame.minY
        let barFrame = collapsedTitle.frame
        let rigidDownStart = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: barFrame.midX, dy: barFrame.midY))
        let rigidDownEnd = rigidDownStart.withOffset(CGVector(dx: 0, dy: 75))
        rigidDownStart.press(
            forDuration: 0.05,
            thenDragTo: rigidDownEnd,
            withVelocity: .slow,
            thenHoldForDuration: 0.25
        )
        let revealedFromBar = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                contentCoverFrame.frame.minY > beforeRigidDownCoverY + 15
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [revealedFromBar], timeout: 3), .completed)
        let rigidDownAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        rigidDownAttachment.name = "Paused detail rigid 44pt bar downward drag"
        rigidDownAttachment.lifetime = .keepAlways
        add(rigidDownAttachment)
        let rigidCoverDownDelta = contentCoverFrame.frame.minY - beforeRigidDownCoverY
        let rigidMarkerDownDelta = detailMarker.frame.minY - beforeRigidDownMarkerY
        XCTAssertGreaterThan(rigidCoverDownDelta, 15)
        XCTAssertEqual(
            rigidMarkerDownDelta,
            rigidCoverDownDelta,
            accuracy: 2.5,
            "44pt bar downward drag must move detail content rigidly 1:1 with sheet top edge (zero relative sliding); coverDelta=\(rigidCoverDownDelta) markerDelta=\(rigidMarkerDownDelta)"
        )

        // Return to collapsed state so the native toolbar buttons reappear, then tap expand to restore full video smoothly.
        scrollView.swipeUp()
        XCTAssertTrue(collapsedExpandButton.waitForExistence(timeout: 3), app.debugDescription)
        collapsedExpandButton.tap()
        let revealed = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                contentCoverFrame.frame.minY >= initialPlayerFrame.maxY - 2
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [revealed], timeout: 3), .completed)
        XCTAssertEqual(playerFrame.frame.height, initialPlayerFrame.height, accuracy: 1)
    }

    @MainActor
    func testVideoDetailInteractiveCollapseMovesCommentSectionWithPlayerBeforeCommentScroll() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-reset-state",
            "-cc.bili.videoDetail.autoplayEnabled.v1", "NO",
            "-cc.bili.videoDetail.swipeTabSwitchEnabled.v1", "YES",
            "--start-tab", "home",
            "--ui-test-video-detail-network", "--ui-test-player-controls-persistent",
            "--start-bvid", "BV1xx411c7mD",
        ]
        app.launch()

        let picker = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        let commentsButton = picker.buttons["评论"]
        XCTAssertTrue(commentsButton.waitForExistence(timeout: 5))
        commentsButton.tap()

        let playerFrame = app.descendants(matching: .any)["ui.videoDetail.playerFrame"].firstMatch
        let contentCoverFrame = app.descendants(matching: .any)["ui.videoDetail.contentCoverFrame"].firstMatch
        let commentHeader = element("comments.header", in: app).firstMatch
        XCTAssertTrue(playerFrame.waitForExistence(timeout: 5))
        XCTAssertTrue(contentCoverFrame.waitForExistence(timeout: 5))
        XCTAssertTrue(commentHeader.waitForExistence(timeout: 10))

        let initialPlayerFrame = playerFrame.frame
        let initialCoverFrame = contentCoverFrame.frame
        let initialCommentHeaderFrame = commentHeader.frame
        XCTAssertGreaterThanOrEqual(
            initialCommentHeaderFrame.minY,
            initialPlayerFrame.maxY - 1,
            "pausing at the scroll origin must not place the comment header under the player"
        )
        XCTAssertEqual(
            initialCoverFrame.minY,
            initialPlayerFrame.maxY,
            accuracy: 2,
            "paused comment tab must remain uncovered until user drags up"
        )
        let initialAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        initialAttachment.name = "Paused comment section begins below player"
        initialAttachment.lifetime = .keepAlways
        add(initialAttachment)
        let scrollView = app.tables["comments.list"].firstMatch
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5), app.debugDescription)

        func dragHeader(up distance: CGFloat) {
            let frame = commentHeader.frame
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                withVelocity: .slow,
                thenHoldForDuration: 0.3
            )
        }
        dragHeader(up: 80)

        let partialCover = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                contentCoverFrame.frame.minY < initialCoverFrame.minY - 8
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [partialCover], timeout: 3), .completed)
        XCTAssertEqual(
            playerFrame.frame.height,
            initialPlayerFrame.height,
            accuracy: 1,
            "paused video frame must stay fixed while comments cover it"
        )

        let coverMoveDistance = initialCoverFrame.minY - contentCoverFrame.frame.minY
        let commentMoveDistance = initialCommentHeaderFrame.minY - commentHeader.frame.minY
        let partialAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        partialAttachment.name = "Comment section covers paused video"
        partialAttachment.lifetime = .keepAlways
        add(partialAttachment)
        XCTAssertEqual(
            commentMoveDistance,
            coverMoveDistance,
            accuracy: 4,
            "comment sheet edge should move 1:1 with comment header while covering"
        )

        scrollView.swipeUp()
        let collapsedMinTopY = initialPlayerFrame.minY + 42
        let collapsedMaxTopY = initialPlayerFrame.minY + 60
        let fullCover = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                contentCoverFrame.frame.minY >= collapsedMinTopY
                    && contentCoverFrame.frame.minY <= collapsedMaxTopY
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [fullCover], timeout: 3), .completed)
        XCTAssertEqual(playerFrame.frame.height, initialPlayerFrame.height, accuracy: 1)

        let collapsedResumeButton = app.buttons["video.detail.collapsedBar.resume"].firstMatch
        let collapsedTitle = app.staticTexts["video.detail.collapsedBar.title"].firstMatch
        let collapsedExpandButton = app.buttons["video.detail.collapsedBar.expand"].firstMatch
        XCTAssertTrue(collapsedResumeButton.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(collapsedTitle.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(collapsedExpandButton.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.buttons["video.detail.collapsedBar.back"].exists)
        XCTAssertLessThan(collapsedResumeButton.frame.midX, collapsedTitle.frame.midX)
        XCTAssertLessThan(collapsedTitle.frame.midX, collapsedExpandButton.frame.midX)
        XCTAssertTrue(collapsedResumeButton.isHittable)

        let fullCoverAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        fullCoverAttachment.name = "Comment section slides paused player to system hard toolbar"
        fullCoverAttachment.lifetime = .keepAlways
        add(fullCoverAttachment)

        // Scroll comments behind the collapsed system navigation bar to verify the `.hard` top edge effect.
        let innerScrollStart = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        let innerScrollEnd = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        innerScrollStart.press(forDuration: 0.05, thenDragTo: innerScrollEnd, withVelocity: .slow, thenHoldForDuration: 0.2)
        let scrolledBehindBarAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        scrolledBehindBarAttachment.name = "Comment section scrolled under system hard toolbar"
        scrolledBehindBarAttachment.lifetime = .keepAlways
        add(scrolledBehindBarAttachment)

        // Pulling down from the top navigation bar moves the entire comment list rigidly 1:1 while preserving mid-list scroll position.
        let actualCollapsedTopY = contentCoverFrame.frame.minY
        let anchorCell = scrollView.cells.allElementsBoundByIndex.first { cell in
            cell.exists && cell.frame.height > 20 && cell.frame.minY >= actualCollapsedTopY + 24 && cell.frame.maxY <= app.windows.firstMatch.frame.height - 160
        }
        let beforeCommentDownCoverY = contentCoverFrame.frame.minY
        let beforeAnchorCellY = anchorCell?.frame.minY
        let barFrame = collapsedTitle.frame
        let commentDownStart = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: barFrame.midX, dy: barFrame.midY))
        let commentDownEnd = commentDownStart.withOffset(CGVector(dx: 0, dy: 75))
        commentDownStart.press(
            forDuration: 0.05,
            thenDragTo: commentDownEnd,
            withVelocity: .slow,
            thenHoldForDuration: 0.25
        )
        let partialCommentReveal = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                contentCoverFrame.frame.minY > beforeCommentDownCoverY + 15
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [partialCommentReveal], timeout: 3), .completed)
        let commentRigidDownAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        commentRigidDownAttachment.name = "Comment section rigid 44pt bar downward drag"
        commentRigidDownAttachment.lifetime = .keepAlways
        add(commentRigidDownAttachment)
        let commentCoverDownDelta = contentCoverFrame.frame.minY - beforeCommentDownCoverY
        XCTAssertGreaterThan(commentCoverDownDelta, 15)
        if let anchorCell, let beforeAnchorCellY, anchorCell.exists {
            let commentCellDownDelta = anchorCell.frame.minY - beforeAnchorCellY
            XCTAssertEqual(
                commentCellDownDelta,
                commentCoverDownDelta,
                accuracy: 2.5,
                "44pt bar downward drag on collapsed comments must move comment rows rigidly 1:1 with sheet top edge (zero relative sliding); coverDelta=\(commentCoverDownDelta) cellDelta=\(commentCellDownDelta)"
            )
        }

        // Return to collapsed state so the native toolbar resume button reappears, then tap it to restore full video smoothly.
        scrollView.swipeUp()
        XCTAssertTrue(collapsedResumeButton.waitForExistence(timeout: 3), app.debugDescription)
        collapsedResumeButton.tap()
        let revealed = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                contentCoverFrame.frame.minY >= initialPlayerFrame.maxY - 2
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [revealed], timeout: 3), .completed)
        XCTAssertEqual(playerFrame.frame.height, initialPlayerFrame.height, accuracy: 1)
    }

    @MainActor
    func testVideoDetailPlayerFullscreenRoundTripKeepsDetailShellMounted() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-reset-state",
            "--start-tab", "home",
            "--ui-test-video-detail-network", "--ui-test-player-controls-persistent",
            "--start-bvid", "BV1xx411c7mD",
        ]
        app.launch()

        let picker = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10))

        revealPlayerControls(in: app)
        let fullscreen = fullscreenControl(in: app)
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForVisiblePlayerControl(in: app, { fullscreenControl(in: app) }, timeout: 5))
        XCTAssertFalse(app.buttons["ui.player.back"].exists)
        let portraitAttachment = XCTAttachment(screenshot: app.screenshot())
        portraitAttachment.name = "Geometry portrait before fullscreen"
        portraitAttachment.lifetime = .keepAlways
        add(portraitAttachment)
        let portraitPlayerFrame = app.descendants(matching: .any)["ui.videoDetail.playerFrame"].firstMatch
        XCTAssertTrue(portraitPlayerFrame.waitForExistence(timeout: 5))
        let initialPortraitPlayerMinY = portraitPlayerFrame.frame.minY
        XCTAssertGreaterThanOrEqual(initialPortraitPlayerMinY, 40)
        tapPlayerControl(fullscreen, in: app)

        XCUIDevice.shared.orientation = .landscapeLeft
        let landscapeWindow = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                let frame = app.windows.firstMatch.frame
                return frame.width > frame.height
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [landscapeWindow], timeout: 10), .completed)
        let diagnostics = app.descendants(matching: .any)["ui.videoDetail.rotationDiagnostics"].firstMatch
        let completedRotation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                (diagnostics.value as? String ?? "").contains("landscape")
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [completedRotation], timeout: 10), .completed)
        XCTAssertFalse(picker.waitForExistence(timeout: 2))
        if !waitForVisiblePlayerControl(in: app, { fullscreenControl(in: app) }, timeout: 2) {
            let surface = app.buttons["ui.player.surface"]
            XCTAssertTrue(surface.waitForExistence(timeout: 5))
            surface.tap()
        }
        XCTAssertTrue(waitForVisiblePlayerControl(in: app, { fullscreenControl(in: app) }, timeout: 5))
        let fullscreenTime = app.descendants(matching: .any)
            .matching(identifier: "video.fullscreen.status.time")
            .firstMatch
        let fullscreenBattery = app.descendants(matching: .any)
            .matching(identifier: "video.fullscreen.status.battery")
            .firstMatch
        let fullscreenProgress = app.descendants(matching: .any)
            .matching(identifier: "ui.player.progress")
            .firstMatch
        XCTAssertTrue(fullscreenTime.waitForExistence(timeout: 5))
        XCTAssertTrue(fullscreenBattery.waitForExistence(timeout: 5))
        XCTAssertTrue(fullscreenProgress.waitForExistence(timeout: 5))
        let landscapeFrame = app.windows.firstMatch.frame
        XCTAssertLessThan(fullscreenTime.frame.midX, landscapeFrame.midX)
        XCTAssertGreaterThan(fullscreenBattery.frame.midX, landscapeFrame.midX)
        XCTAssertLessThan(fullscreenTime.frame.minY, landscapeFrame.minY + landscapeFrame.height * 0.25)
        XCTAssertLessThan(fullscreenBattery.frame.minY, landscapeFrame.minY + landscapeFrame.height * 0.25)
        XCTAssertEqual(fullscreenTime.frame.midY, fullscreenBattery.frame.midY, accuracy: 2)
        XCTAssertEqual(fullscreenTime.frame.minX, fullscreenProgress.frame.minX, accuracy: 2)
        XCTAssertEqual(fullscreenBattery.frame.maxX, fullscreenProgress.frame.maxX, accuracy: 2)
        let landscapeAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscapeAttachment.name = "Geometry landscape after fullscreen"
        landscapeAttachment.lifetime = .keepAlways
        add(landscapeAttachment)
        XCTAssertFalse(app.buttons["ui.player.back"].exists)
        let landscapeExit = fullscreenControl(in: app)
        tapPlayerControl(landscapeExit, in: app)
        XCUIDevice.shared.orientation = .portrait

        let portraitWindow = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                let frame = app.windows.firstMatch.frame
                return frame.height > frame.width
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [portraitWindow], timeout: 10), .completed)
        XCTAssertEqual(
            portraitPlayerFrame.frame.minY,
            initialPortraitPlayerMinY,
            accuracy: 2,
            "Exiting landscape back to portrait must keep the player below the top safe area immediately."
        )
        let statusControlsHidden = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                !fullscreenTime.exists && !fullscreenBattery.exists
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [statusControlsHidden], timeout: 5), .completed)
        let detailMarker = app.staticTexts["相关推荐"].firstMatch
        XCTAssertTrue(detailMarker.waitForExistence(timeout: 5))
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
    }


    @MainActor
    func testCoinSheetExplainsAutomaticLikeBeforeSubmission() {
        let app = launchVideoDetail()
        let coin = app.buttons.matching(NSPredicate(format: "label == %@", "投币")).firstMatch
        XCTAssertTrue(coin.waitForExistence(timeout: 10), app.debugDescription)
        let owner = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "UP 主菜单")).firstMatch
        let like = app.buttons["点赞"].firstMatch
        let favorite = app.buttons["收藏"].firstMatch
        let more = app.buttons["更多视频操作"].firstMatch
        XCTAssertTrue(owner.exists && like.exists && favorite.exists && more.exists)
        let actionSpacing = coin.frame.midX - like.frame.midX
        XCTAssertGreaterThan(like.frame.midX - owner.frame.midX, actionSpacing)
        XCTAssertEqual(favorite.frame.midX - coin.frame.midX, actionSpacing, accuracy: 1)
        XCTAssertEqual(more.frame.midX - favorite.frame.midX, actionSpacing, accuracy: 1)
        XCTAssertLessThan(more.frame.maxX, app.windows.firstMatch.frame.maxX - 70)
        let actionStrip = XCTAttachment(screenshot: app.screenshot())
        actionStrip.name = "Compact video action strip"
        actionStrip.lifetime = .keepAlways
        add(actionStrip)
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: coin.frame.midX, dy: coin.frame.midY))
            .tap()
        let notice = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "投币时同时点赞")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["投 1 枚"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["投 1 枚"].isHittable)
    }

    @MainActor
    func testAutomaticRecoveryTestBlocksShortVideo() {
        let app = launchVideoDetail(waitForDetailMarker: false, extraArguments: ["-cc.bili.playback.showsRecoveryTestEntry.v1", "YES"])
        openAutomaticRecoveryTest(in: app)
        let start = app.buttons["recovery.test.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertFalse(start.isEnabled)
        XCTAssertFalse(app.buttons["recovery.test.startBoundary"].isEnabled)
        XCTAssertTrue(app.staticTexts["请选择至少5分钟的普通视频。"].exists)
    }

    @MainActor
    func testAutomaticRecoveryEntryHiddenWhenDisabled() {
        let app = launchVideoDetail(waitForDetailMarker: false,
                                    extraArguments: ["-cc.bili.playback.showsRecoveryTestEntry.v1", "NO"])
        revealPlayerControls(in: app)
        let more = app.buttons["ui.player.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        tapPlayerControl(more, in: app)
        XCTAssertTrue(app.navigationBars["播放设置"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["recovery.test.open"].exists)
    }

    @MainActor
    func testRecoveryEntrySettingPersistsAndControlsPlayerMenu() {
        let app = XCUIApplication()
        app.launchArguments = ["-cc.bili.display.visibleRootTabs.v1", "(home,mine)", "--start-tab", "mine"]
        app.launch()
        let diagnostics = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "开发者与诊断")).firstMatch
        for _ in 0..<8 where !diagnostics.isHittable { app.swipeUp() }
        XCTAssertTrue(diagnostics.isHittable, app.debugDescription)
        diagnostics.tap()
        let setting = app.switches["mine.diagnostics.recoveryTestEntry"]
        XCTAssertTrue(setting.waitForExistence(timeout: 5), app.debugDescription)
        if setting.value as? String != "1" {
            setting.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        XCTAssertEqual(setting.value as? String, "1")
        app.terminate()

        app.launchArguments = ["--start-tab", "home", "--ui-test-video-detail-network",
                               "--ui-test-player-controls-persistent", "--start-bvid", "BV1xx411c7mD"]
        app.launch()
        XCTAssertTrue(element("video.detail.toolbar-picker", in: app).firstMatch.waitForExistence(timeout: 15))
        revealPlayerControls(in: app)
        tapPlayerControl(app.buttons["ui.player.more"], in: app)
        XCTAssertTrue(app.buttons["recovery.test.open"].waitForExistence(timeout: 5))
        app.terminate()

        app.launchArguments = ["-cc.bili.display.visibleRootTabs.v1", "(home,mine)", "--start-tab", "mine"]
        app.launch()
        for _ in 0..<8 where !diagnostics.isHittable { app.swipeUp() }
        XCTAssertTrue(diagnostics.isHittable)
        diagnostics.tap()
        XCTAssertTrue(setting.waitForExistence(timeout: 5))
        XCTAssertEqual(setting.value as? String, "1")
        setting.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(setting.value as? String, "0")
    }

    @MainActor
    func testAutomaticRecoveryTestStopsAndCopiesPartialReport() {
        let app = launchVideoDetail(waitForDetailMarker: false,
                                    extraArguments: ["--ui-test-recovery-long-video", "-cc.bili.playback.showsRecoveryTestEntry.v1", "YES"])
        openAutomaticRecoveryTest(in: app)
        let start = app.buttons["recovery.test.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertTrue(start.isEnabled, app.debugDescription)
        start.tap()
        let stop = app.buttons["recovery.test.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        stop.tap()
        let result = app.staticTexts["recovery.test.result"]
        if !result.exists { app.swipeUp() }
        XCTAssertTrue(result.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(result.label.contains("中断"))
        let copy = app.buttons["recovery.test.copy"]
        if !copy.isHittable { app.swipeUp() }
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        XCTAssertTrue(app.buttons["已复制测试报告"].waitForExistence(timeout: 5))
        XCTAssertFalse(stop.exists)
    }

    @MainActor
    func testAutomaticRecoveryBoundaryShortTestStopsAndCopiesReport() {
        let app = launchVideoDetail(waitForDetailMarker: false,
                                    extraArguments: ["--ui-test-recovery-long-video", "-cc.bili.playback.showsRecoveryTestEntry.v1", "YES"])
        openAutomaticRecoveryTest(in: app)
        let start = app.buttons["recovery.test.startBoundary"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertTrue(start.isEnabled, app.debugDescription)
        start.tap()
        let stop = app.buttons["recovery.test.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        stop.tap()
        let result = app.staticTexts["recovery.test.result"]
        if !result.exists { app.swipeUp() }
        XCTAssertTrue(result.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(result.label.contains("中断"))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "/3 项")).firstMatch.exists)
        let copy = app.buttons["recovery.test.copy"]
        if !copy.isHittable { app.swipeUp() }
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        XCTAssertTrue(app.buttons["已复制测试报告"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openAutomaticRecoveryTest(in app: XCUIApplication) {
        revealPlayerControls(in: app)
        let more = app.buttons["ui.player.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        tapPlayerControl(more, in: app)
        let entry = app.buttons["recovery.test.open"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        for _ in 0..<4 where !entry.isHittable { app.swipeUp() }
        XCTAssertTrue(entry.isHittable, app.debugDescription)
        entry.tap()
    }

    @MainActor
    func testVideoDetailQualitySwitchKeepsPlayerSurfaceMounted() {
        let app = launchVideoDetail(waitForDetailMarker: false)
        revealPlayerControls(in: app)
        let more = app.buttons["ui.player.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        tapPlayerControl(more, in: app)

        let quality = app.descendants(matching: .any)["ui.player.quality"].firstMatch
        XCTAssertTrue(quality.waitForExistence(timeout: 5))
        quality.tap()

        let qualityTitle = app.navigationBars["清晰度"]
        XCTAssertTrue(qualityTitle.waitForExistence(timeout: 5))
        let choice = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "720P")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()

        revealPlayerControls(in: app)
        XCTAssertTrue(fullscreenControl(in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["相关推荐"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testVideoDetailQuickQualitySheetShowsSelectionAndLocksUnavailableChoice() {
        let app = launchVideoDetail()
        revealPlayerControls(in: app)

        let quality = app.buttons["ui.player.quality.quick"]
        XCTAssertTrue(quality.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(quality.value as? String, "1080P+")
        tapPlayerControl(quality, in: app)

        let modalTitle = app.navigationBars["清晰度"]
        let inlineTitle = app.staticTexts["ui.player.quality.quick.title"]
        let sheetTitleVisible = XCTWaiter.wait(
            for: [
                XCTNSPredicateExpectation(
                    predicate: NSPredicate { _, _ in
                        modalTitle.exists || inlineTitle.exists
                    },
                    object: nil
                )
            ],
            timeout: 5
        )
        XCTAssertEqual(sheetTitleVisible, .completed, app.debugDescription)

        let selectedChoice = app.buttons["ui.player.quality.quick.option.112"]
        let unavailableChoice = app.buttons["ui.player.quality.quick.option.64"]
        XCTAssertTrue(selectedChoice.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(selectedChoice.isSelected)
        XCTAssertTrue(unavailableChoice.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(unavailableChoice.isEnabled)

        let menuScreenshot = XCTAttachment(screenshot: app.screenshot())
        menuScreenshot.name = "Portrait quick quality sheet"
        menuScreenshot.lifetime = .keepAlways
        add(menuScreenshot)

        let done = app.buttons["完成"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), app.debugDescription)
        done.tap()
        let sheetDismissal = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                !modalTitle.exists && !inlineTitle.exists
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [sheetDismissal], timeout: 5), .completed)

        revealPlayerControls(in: app)
        XCTAssertTrue(waitForVisiblePlayerControl(in: app, { quality }, timeout: 5))
        tapPlayerControl(quality, in: app)
        let reopened = XCTWaiter.wait(
            for: [
                XCTNSPredicateExpectation(
                    predicate: NSPredicate { _, _ in
                        modalTitle.exists || inlineTitle.exists
                    },
                    object: nil
                )
            ],
            timeout: 5
        )
        XCTAssertEqual(reopened, .completed, app.debugDescription)
    }

    @MainActor
    func testVideoDetailQuickQualityLandscapeUsesNativeMenu() {
        let app = launchVideoDetail(waitForDetailMarker: false)
        revealPlayerControls(in: app)

        let fullscreen = fullscreenControl(in: app)
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 5))
        tapPlayerControl(fullscreen, in: app)
        XCUIDevice.shared.orientation = .landscapeLeft

        let landscapeWindow = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                let frame = app.windows.firstMatch.frame
                return frame.width > frame.height
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [landscapeWindow], timeout: 10), .completed)
        revealPlayerControls(in: app)

        let quality = app.buttons["ui.player.quality.quick"]
        XCTAssertTrue(quality.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(quality.value as? String, "1080P+")
        tapPlayerControl(quality, in: app)

        let selectedChoice = app.buttons["1080P 高码率"]
        let unavailableChoice = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "720P")
        ).firstMatch
        XCTAssertTrue(selectedChoice.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(unavailableChoice.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(unavailableChoice.isEnabled)
    }

    @MainActor
    func testVideoDetailMoreControlsToggleBackgroundPlayback() {
        let app = launchVideoDetail(
            waitForDetailMarker: false,
            extraArguments: ["-cc.bili.playback.backgroundPlaybackEnabled.v1", "NO"]
        )
        revealPlayerControls(in: app)
        let more = app.buttons["ui.player.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        tapPlayerControl(more, in: app)

        let playbackSettings = app.navigationBars["播放设置"]
        XCTAssertTrue(playbackSettings.waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["ui.player.pictureInPicture"].exists)
        XCTAssertFalse(app.switches["ui.player.autoPictureInPictureOnExit"].exists)
        XCTAssertFalse(app.switches["ui.player.backgroundPlayback"].exists)

        let pipMenu = app.buttons["ui.player.pipAndBackgroundMenu"]
        XCTAssertTrue(pipMenu.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(pipMenu.label.contains("画中画&后台播放"))
        pipMenu.tap()

        let pipPage = app.navigationBars["画中画&后台播放"]
        XCTAssertTrue(pipPage.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["应用外画中画播放"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["应用内画中画播放"].exists)
        XCTAssertTrue(app.staticTexts["后台播放"].exists)
        XCTAssertTrue(app.switches["ui.player.pictureInPicture"].exists)
        XCTAssertTrue(app.switches["ui.player.autoPictureInPictureOnExit"].exists)

        let backgroundPlayback = app.switches["ui.player.backgroundPlayback"]
        XCTAssertTrue(backgroundPlayback.waitForExistence(timeout: 5))
        XCTAssertEqual(backgroundPlayback.value as? String, "0")

        backgroundPlayback.coordinate(
            withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)
        ).tap()
        let backgroundPlaybackEnabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "1"),
            object: backgroundPlayback
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [backgroundPlaybackEnabled], timeout: 3),
            .completed
        )
    }

    @MainActor
    func testVideoDetailMoreControlsToggleAutoPictureInPictureOnExit() {
        let app = launchVideoDetail(
            waitForDetailMarker: false,
            extraArguments: ["-cc.bili.playback.autoPictureInPictureOnExitEnabled.v1", "NO"]
        )
        revealPlayerControls(in: app)
        let more = app.buttons["ui.player.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        tapPlayerControl(more, in: app)

        let pipMenu = app.buttons["ui.player.pipAndBackgroundMenu"]
        XCTAssertTrue(pipMenu.waitForExistence(timeout: 5), app.debugDescription)
        pipMenu.tap()

        XCTAssertTrue(app.navigationBars["画中画&后台播放"].waitForExistence(timeout: 5))

        let autoMiniPlayer = app.switches["ui.player.autoPictureInPictureOnExit"]
        XCTAssertTrue(autoMiniPlayer.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(autoMiniPlayer.value as? String, "0")

        autoMiniPlayer.coordinate(
            withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)
        ).tap()
        let autoMiniPlayerEnabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "1"),
            object: autoMiniPlayer
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [autoMiniPlayerEnabled], timeout: 3),
            .completed
        )

        // 收起设置面板后右滑退出详情页，确认导航回首页且不崩溃或卡死
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(app.navigationBars["画中画&后台播放"].waitForNonExistence(timeout: 5))

        app.swipeRight()
        let homeTab = app.buttons["首页"].firstMatch
        XCTAssertTrue(homeTab.waitForExistence(timeout: 5))
        XCTAssertTrue(homeTab.isHittable)
        let picker = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5), app.debugDescription)
    }

    @MainActor
    func testVideoDetailDanmakuInteractionKeepsPlayerSurfaceMounted() {
        let app = launchVideoDetail(waitForDetailMarker: false)
        revealPlayerControls(in: app)
        let more = app.buttons["ui.player.more"]
        XCTAssertTrue(waitForVisiblePlayerControl(in: app, { app.buttons["ui.player.more"] }, timeout: 5))
        tapPlayerControl(more, in: app)
        let settings = app.buttons["弹幕设置"]
        if !settings.waitForExistence(timeout: 3) {
            revealPlayerControls(in: app)
            XCTAssertTrue(waitForVisiblePlayerControl(in: app, { app.buttons["ui.player.more"] }, timeout: 5))
            tapPlayerControl(app.buttons["ui.player.more"], in: app)
        }
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()

        XCTAssertTrue(app.staticTexts["相关推荐"].waitForExistence(timeout: 5))
        revealPlayerControls(in: app)
        XCTAssertTrue(fullscreenControl(in: app).exists)
    }

    @MainActor
    func testVideoDetailRapidRotationPublishesStableIdentityDiagnostics() {
        let app = launchVideoDetail(waitForDetailMarker: false)
        revealPlayerControls(in: app)
        let fullscreen = fullscreenControl(in: app)
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 5))

        tapPlayerControl(fullscreen, in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.orientation = .landscapeRight
        XCUIDevice.shared.orientation = .portrait

        let diagnostics = app.descendants(matching: .any)["ui.videoDetail.rotationDiagnostics"].firstMatch
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 15))
        let value = diagnostics.value as? String ?? ""
        print("rotationDiagnostics=\(value)")
        XCTAssertTrue(value.contains("playerViewModelIdentity"))
        XCTAssertTrue(value.contains("surfaceIdentity"))
        XCTAssertTrue(value.contains("surfaceAttachCount"))
        XCTAssertTrue(value.contains("surfaceDetachCount"))
        XCTAssertTrue(value.contains("playbackState"))
        XCTAssertTrue(value.contains("isBuffering"))
        XCTAssertTrue(app.staticTexts["相关推荐"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testVideoDetailRotationDuringInitialBufferingRecoversPlaybackSurface() {
        let app = launchVideoDetail(waitForDetailMarker: false)
        revealPlayerControls(in: app)
        let fullscreen = fullscreenControl(in: app)
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 5))

        tapPlayerControl(fullscreen, in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCUIDevice.shared.orientation = .portrait

        XCTAssertTrue(app.staticTexts["相关推荐"].waitForExistence(timeout: 15))
        if !fullscreenControl(in: app).exists {
            app.buttons["ui.player.surface"].tap()
        }
        revealPlayerControls(in: app)
        XCTAssertTrue(fullscreenControl(in: app).waitForExistence(timeout: 5))
    }

    @MainActor
    func testVideoDetailBackgroundRecoveryKeepsPlayerSurfaceMounted() {
        let app = launchVideoDetail(waitForDetailMarker: false)
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(app.staticTexts["相关推荐"].waitForExistence(timeout: 10))
        let surface = app.buttons["ui.player.surface"]
        XCTAssertTrue(surface.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(surface.frame.width, 0)
        XCTAssertGreaterThan(surface.frame.height, 0)

        let fullscreen = fullscreenControl(in: app)
        if fullscreen.exists {
            XCTAssertTrue(waitForVisiblePlayerControl(in: app, { fullscreenControl(in: app) }, timeout: 5))
        }
    }

    @MainActor
    func testVideoDetailExitDuringRotationReturnsToHomeWithoutRebuildingPlayer() {
        let app = launchVideoDetail(waitForDetailMarker: false)
        revealPlayerControls(in: app)
        let fullscreen = fullscreenControl(in: app)
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 5))

        tapPlayerControl(fullscreen, in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCUIDevice.shared.orientation = .portrait

        XCTAssertTrue(app.staticTexts["相关推荐"].waitForExistence(timeout: 10))
        let portraitWindow = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                let frame = app.windows.firstMatch.frame
                return frame.height > frame.width
            }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [portraitWindow], timeout: 10), .completed)
        let homeTab = app.buttons["首页"].firstMatch
        for _ in 0..<2 where !homeTab.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
                .press(
                    forDuration: 0.3,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
                )
        }
        XCTAssertTrue(homeTab.waitForExistence(timeout: 10))
        XCTAssertTrue(homeTab.isHittable)
    }

    @MainActor
    func testVideoDetailPausingAutoplayKeepsCommentOriginBelowPlayer() {
        verifyAutoplayCommentOrigin()
    }

    @MainActor
    func testVideoDetailStartingPausedKeepsCommentOrigin() {
        verifyAutoplayCommentOrigin(autoplayEnabled: false)
    }

    @MainActor
    func testVideoDetailBottomPlayStartsManualPlayback() {
        verifyAutoplayCommentOrigin(autoplayEnabled: false, manualStartIdentifier: "ui.player.playback.toggle")
    }

    @MainActor
    private func verifyAutoplayCommentOrigin(
        autoplayEnabled: Bool = true,
        manualStartIdentifier: String = "ui.player.playback.start"
    ) {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-reset-state",
            "-cc.bili.videoDetail.autoplayEnabled.v1", autoplayEnabled ? "YES" : "NO",
            "--start-tab", "home",
            "--ui-test-video-detail-network", "--ui-test-player-controls-persistent",
            "--start-bvid", "BV1xx411c7mD",
        ]
        app.launch()

        let picker = element("video.detail.toolbar-picker", in: app).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        picker.buttons["评论"].tap()

        let playerFrame = app.descendants(matching: .any)["ui.videoDetail.playerFrame"].firstMatch
        let commentHeader = element("comments.header", in: app).firstMatch
        XCTAssertTrue(playerFrame.waitForExistence(timeout: 10))
        XCTAssertTrue(commentHeader.waitForExistence(timeout: 10))
        let playingPlayerFrame = playerFrame.frame
        let playingHeaderFrame = commentHeader.frame

        revealPlayerControls(in: app)
        if !autoplayEnabled {
            let initialPlayButton = app.buttons[manualStartIdentifier]
            XCTAssertTrue(initialPlayButton.waitForExistence(timeout: 5))
            tapPlayerControl(initialPlayButton, in: app)
            revealPlayerControls(in: app)
            XCTAssertEqual(commentHeader.frame.minY, playingHeaderFrame.minY, accuracy: 1)
        }
        let pauseButton = app.buttons.matching(identifier: "ui.player.playback.toggle")
            .matching(NSPredicate(format: "label == %@", "暂停")).firstMatch
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 10))
        tapPlayerControl(pauseButton, in: app)

        let playButton = app.buttons["播放"].firstMatch
        XCTAssertTrue(playButton.waitForExistence(timeout: 5))
        let pausedPlayerFrame = playerFrame.frame
        let pausedHeaderFrame = commentHeader.frame
        print(
            "autoplay pause origin playingPlayer=\(playingPlayerFrame) "
                + "playingHeader=\(playingHeaderFrame) pausedPlayer=\(pausedPlayerFrame) "
                + "pausedHeader=\(pausedHeaderFrame)"
        )
        let pausedAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        pausedAttachment.name = "Autoplay pause keeps comment origin below player"
        pausedAttachment.lifetime = .keepAlways
        add(pausedAttachment)
        XCTAssertGreaterThanOrEqual(playingHeaderFrame.minY, playingPlayerFrame.maxY + 8)
        XCTAssertGreaterThanOrEqual(pausedHeaderFrame.minY, pausedPlayerFrame.maxY + 8)
        XCTAssertEqual(pausedPlayerFrame.minY, playingPlayerFrame.minY, accuracy: 1)
        XCTAssertEqual(pausedPlayerFrame.height, playingPlayerFrame.height, accuracy: 1)
        XCTAssertEqual(pausedHeaderFrame.minY, playingHeaderFrame.minY, accuracy: 1)

        revealPlayerControls(in: app)
        XCTAssertTrue(playButton.waitForExistence(timeout: 5))
        tapPlayerControl(playButton, in: app)
        revealPlayerControls(in: app)
        XCTAssertTrue(app.buttons["暂停"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(commentHeader.frame.minY, playingHeaderFrame.minY, accuracy: 1)
        XCTAssertEqual(playerFrame.frame.height, playingPlayerFrame.height, accuracy: 1)
    }

    @MainActor
    private func fullscreenControl(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label IN %@",
            "ui.player.fullscreen.toggle", ["全屏", "退出全屏"]
        )).firstMatch
    }

    @MainActor
    private func revealPlayerControls(in app: XCUIApplication) {
        let surface = app.buttons["ui.player.surface"].firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 5))
        for _ in 0..<3 {
            if waitForVisiblePlayerControl(in: app, { fullscreenControl(in: app) }, timeout: 1) { return }
            surface.tap()
        }
        XCTAssertTrue(waitForVisiblePlayerControl(in: app, { fullscreenControl(in: app) }, timeout: 5), app.debugDescription)
    }

    // XCUI may reject the activation point of a visible SwiftUI glass button.
    // Check its enabled state and full on-screen bounds, then perform an actual
    // coordinate tap; each caller still verifies the resulting UI action.
    @MainActor
    private func waitForVisiblePlayerControl(
        in app: XCUIApplication,
        _ query: () -> XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let element = query()
            if element.exists,
               element.frame.width > 1,
               element.frame.height > 1,
               element.isEnabled,
               app.windows.firstMatch.frame.contains(element.frame) {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        let element = query()
        return element.exists
            && element.frame.width > 1
            && element.frame.height > 1
            && element.isEnabled
            && app.windows.firstMatch.frame.contains(element.frame)
    }

    @MainActor
    private func tapPlayerControl(_ control: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        let frame = control.frame
        XCTAssertGreaterThan(frame.width, 1)
        XCTAssertGreaterThan(frame.height, 1)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(frame))
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// 旋转往返后评论区不得错位：内容区在全屏布局下冻结尺寸，评论表
    /// 宽度全程不变；回到竖屏后滚动位置与评论间距都必须复原。
    /// 出现"header 与首条评论之间大段空洞"即本用例失败。
    @MainActor
    func testCommentsUIKitListStableAfterFullscreenRoundTrip() {
        let app = launchVideoDetail(
            waitForDetailMarker: false,
            extraArguments: ["--ui-test-comment-pagination"]
        )
        let list = openCommentsTab(in: app)
        let sortControl = app.buttons["comments.sort"].firstMatch
        XCTAssertTrue(sortControl.waitForExistence(timeout: 10), app.debugDescription)
        let comment1 = list.buttons["详情评论 1"].firstMatch
        let comment3 = list.buttons["详情评论 3"].firstMatch
        XCTAssertTrue(comment1.waitForExistence(timeout: 10), app.debugDescription)

        func markerDistance() -> CGFloat? {
            guard comment1.exists, comment1.isHittable,
                  comment3.exists, comment3.isHittable else { return nil }
            return comment3.frame.minY - comment1.frame.minY
        }

        guard let initialMarkerDistance = markerDistance() else {
            XCTFail("comments 1 and 3 must be initially visible")
            return
        }

        // 下滑两屏（加载第二页、播放器收起）再进入横屏，模拟真实使用路径。
        list.swipeUp()
        list.swipeUp()
        let markerBeforeRotation = list.buttons["详情评论 5"].firstMatch
        XCTAssertTrue(
            markerBeforeRotation.waitForExistence(timeout: 10),
            "deeper comments must be loaded before rotation"
        )

        let playerToggle = app.buttons["ui.player.fullscreen.toggle"].firstMatch
        if !playerToggle.waitForExistence(timeout: 3) {
            // 控件浮层被隐藏时先点播放器画面唤起。
            app.buttons["ui.player.surface"].firstMatch.tap()
        }
        XCTAssertTrue(playerToggle.waitForExistence(timeout: 5), app.debugDescription)
        playerToggle.tap()
        // 等待系统转场、全屏布局与恢复稳定。
        Thread.sleep(forTimeInterval: 2.5)

        // 退出全屏：转场后控件浮层可能已隐藏，先点播放器画面唤起再点退出，
        // 最多重试三次。
        var exited = false
        let surface = app.buttons["ui.player.surface"].firstMatch
        for _ in 0..<3 where !exited {
            let exitToggle = app.buttons["ui.player.fullscreen.toggle"].firstMatch
            if exitToggle.waitForExistence(timeout: 3) {
                exitToggle.tap()
                exited = true
            } else {
                surface.tap()
            }
        }
        XCTAssertTrue(exited, "fullscreen exit control must be reachable in landscape")
        Thread.sleep(forTimeInterval: 2.0)
        XCUIDevice.shared.orientation = .portrait

        // 旋转后滚动位置必须保留：旋转前可见的评论仍应存在。
        XCTAssertTrue(
            markerBeforeRotation.waitForExistence(timeout: 10),
            "comment visible before rotation must still exist after round trip"
        )
        // 滑回顶部直到 1/3 两条评论重新同时可见，间距必须与旋转前一致。
        var restoredDistance: CGFloat?
        for _ in 0..<8 where restoredDistance == nil {
            list.swipeDown()
            restoredDistance = markerDistance()
        }
        guard let finalMarkerDistance = restoredDistance ?? markerDistance() else {
            XCTFail("comments 1 and 3 must be simultaneously visible after round trip")
            return
        }
        XCTAssertEqual(
            finalMarkerDistance, initialMarkerDistance, accuracy: 2,
            "distance between comments must not change after fullscreen round trip"
        )
    }

    /// 切换排序 = 内容整体替换：走 reloadData 语义后评论行间距与切换前
    /// 一致，且头部到首条评论不得出现大段空洞；最热↔最新往返均成立。
    @MainActor
    func testCommentsUIKitListStableAfterSortSwitches() {
        let app = launchVideoDetail(
            waitForDetailMarker: false,
            extraArguments: [
                "--ui-test-comment-pagination",
                "--ui-test-comment-sort-sentinel",
            ]
        )
        let list = openCommentsTab(in: app)
        let sortControl = app.buttons["comments.sort"].firstMatch
        XCTAssertTrue(sortControl.waitForExistence(timeout: 10), app.debugDescription)
        let hotFirstComment = list.buttons["回复 排序标记甲 的评论"].firstMatch
        let latestFirstComment = list.buttons["回复 排序标记乙 的评论"].firstMatch
        let comment3 = list.buttons["详情评论 3"].firstMatch
        XCTAssertTrue(hotFirstComment.waitForExistence(timeout: 10), app.debugDescription)

        func headerDistance(to firstComment: XCUIElement) -> CGFloat? {
            guard sortControl.exists, sortControl.isHittable,
                  firstComment.exists, firstComment.isHittable else { return nil }
            return firstComment.frame.minY - sortControl.frame.minY
        }
        func markerDistance(from firstComment: XCUIElement) -> CGFloat? {
            guard firstComment.exists, firstComment.isHittable,
                  comment3.exists, comment3.isHittable else { return nil }
            return comment3.frame.minY - firstComment.frame.minY
        }

        let initialHeaderY = sortControl.frame.minY
        guard let initialHeaderDistance = headerDistance(to: hotFirstComment),
              let initialMarkerDistance = markerDistance(from: hotFirstComment) else {
            XCTFail("header, first hot comment, and third comment must be initially visible")
            return
        }
        // The full-row reply button begins at the comment row top; with the current
        // header padding its gap from the sort button origin is about 35–65pt.
        XCTAssertGreaterThanOrEqual(initialHeaderDistance, 35)
        XCTAssertLessThan(initialHeaderDistance, 65)

        sortControl.tap()
        XCTAssertTrue(
            sortControl.waitForExistence(timeout: 5) && sortControl.isHittable,
            "sort control must remain hittable immediately after switching to latest"
        )
        XCTAssertEqual(sortControl.frame.minY, initialHeaderY, accuracy: 2)
        XCTAssertTrue(
            hotFirstComment.waitForNonExistence(timeout: 2),
            "hot first comment must leave while the delayed latest response is loading"
        )
        XCTAssertFalse(latestFirstComment.exists, "latest result must still be loading")
        let skeleton = list.descendants(matching: .any)["comments.loading"].firstMatch
        XCTAssertTrue(skeleton.waitForExistence(timeout: 2))
        XCTAssertGreaterThanOrEqual(skeleton.frame.minY, sortControl.frame.maxY - 1)
        XCTAssertGreaterThan(skeleton.frame.height, 300)
        XCTAssertTrue(sortControl.isHittable, "sort control must stay hittable during latest loading")
        XCTAssertEqual(sortControl.frame.minY, initialHeaderY, accuracy: 2)
        XCTAssertTrue(
            latestFirstComment.waitForExistence(timeout: 10),
            "latest first comment must appear after the latest-sort request finishes"
        )
        XCTAssertTrue(sortControl.isHittable, "sort control must stay hittable after latest loads")
        XCTAssertEqual(sortControl.frame.minY, initialHeaderY, accuracy: 2)
        guard let latestHeaderDistance = headerDistance(to: latestFirstComment),
              let latestMarkerDistance = markerDistance(from: latestFirstComment) else {
            XCTFail("latest header and first comments must be visible without scrolling")
            return
        }
        XCTAssertEqual(latestHeaderDistance, initialHeaderDistance, accuracy: 4)
        XCTAssertLessThan(latestHeaderDistance, 70)
        XCTAssertEqual(latestMarkerDistance, initialMarkerDistance, accuracy: 2)

        sortControl.tap()
        XCTAssertTrue(
            sortControl.waitForExistence(timeout: 5) && sortControl.isHittable,
            "sort control must remain hittable immediately after switching back to hot"
        )
        XCTAssertEqual(sortControl.frame.minY, initialHeaderY, accuracy: 2)
        XCTAssertTrue(
            hotFirstComment.waitForExistence(timeout: 10),
            "hot first comment must reappear after the hot-sort request finishes"
        )
        XCTAssertTrue(sortControl.isHittable, "sort control must stay hittable after hot loads")
        XCTAssertEqual(sortControl.frame.minY, initialHeaderY, accuracy: 2)
        guard let hotHeaderDistance = headerDistance(to: hotFirstComment),
              let hotMarkerDistance = markerDistance(from: hotFirstComment) else {
            XCTFail("hot header and first comments must be visible without scrolling")
            return
        }
        XCTAssertEqual(hotHeaderDistance, initialHeaderDistance, accuracy: 4)
        XCTAssertLessThan(hotHeaderDistance, 70)
        XCTAssertEqual(hotMarkerDistance, initialMarkerDistance, accuracy: 2)
    }

    @MainActor
    private func launchVideoDetail(waitForDetailMarker: Bool = true, extraArguments: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-reset-state",
            "--start-tab", "home",
            "--ui-test-video-detail-network", "--ui-test-player-controls-persistent",
            "--start-bvid", "BV1xx411c7mD",
        ]
        app.launchArguments += extraArguments
        app.launch()
        XCTAssertTrue(
            element("video.detail.toolbar-picker", in: app).firstMatch.waitForExistence(timeout: 10)
        )
        if waitForDetailMarker {
            XCTAssertTrue(app.staticTexts["相关推荐"].waitForExistence(timeout: 10))
        }
        return app
    }
}

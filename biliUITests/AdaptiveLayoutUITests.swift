import XCTest

@MainActor final class AdaptiveLayoutUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    func testDuoRealFeedVideoTapStaysPresentedAndRestoresTabBar() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-enable-animations"]
        app.launch()
        addTeardownBlock { app.terminate() }

        let playerFrame = element("ui.videoDetail.playerFrame", in: app).firstMatch
        let backButton = app.buttons["video.detail.history-back"].firstMatch
        let homeTab = app.buttons["首页"].firstMatch
        let dynamicTab = app.buttons["动态"].firstMatch

        // 1) Home tab: scroll down then tap a real visible video card
        let homeModeMenu = app.buttons["home.feed.modeMenu"].firstMatch
        XCTAssertTrue(homeModeMenu.waitForExistence(timeout: 20), app.debugDescription)
        let feedScroll = app.scrollViews.firstMatch
        XCTAssertTrue(feedScroll.waitForExistence(timeout: 15), app.debugDescription)
        let hasHomeCard = waitForCondition(timeout: 20) {
            feedScroll.buttons.allElementsBoundByIndex.contains {
                $0.exists && $0.frame.width > 120 && $0.frame.height > 100 && $0.frame.minY >= 120 && $0.frame.maxY <= 620
            }
        }
        XCTAssertTrue(hasHomeCard, "Home feed cards did not load:\n\(app.debugDescription)")
        feedScroll.swipeUp(velocity: .slow)
        Thread.sleep(forTimeInterval: 0.8)
        let candidate = feedScroll.buttons.allElementsBoundByIndex.first {
            $0.exists && $0.frame.width > 120 && $0.frame.height > 100
                && $0.frame.minY >= 140 && $0.frame.maxY <= 580 && $0.frame.maxX <= 860
        }
        XCTAssertNotNil(candidate, "No visible Home video card after scroll:\n\(app.debugDescription)")
        candidate?.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let homeAppeared = playerFrame.waitForExistence(timeout: 5)
        Thread.sleep(forTimeInterval: 2.0)
        let homeStillPresented = playerFrame.exists
        XCTAssertTrue(
            homeAppeared && homeStillPresented,
            "[Step1 Home scrolled] 进入视频详情页自动退回 (appeared=\(homeAppeared), stillPresented=\(homeStillPresented))\n\(app.debugDescription)"
        )
        XCTAssertTrue(backButton.waitForExistence(timeout: 5), app.debugDescription)
        backButton.tap()
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertTrue(
            dynamicTab.waitForExistence(timeout: 5),
            "[Step1 Home back] 返回首页后右侧 TabBar 消失\n\(app.debugDescription)"
        )

        // 2) Switch to Dynamic tab -> scroll down twice -> tap video card
        dynamicTab.tap()
        let dynamicTitle = app.staticTexts["dynamic.feed.title"].firstMatch
        XCTAssertTrue(dynamicTitle.waitForExistence(timeout: 15), app.debugDescription)
        let dynamicCardQuery = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ OR identifier BEGINSWITH %@",
                "dynamic.uniformGrid.card.", "dynamic.waterfall.card."
            )
        )
        XCTAssertTrue(dynamicCardQuery.firstMatch.waitForExistence(timeout: 25), app.debugDescription)

        let dynScroll = app.scrollViews.firstMatch
        if dynScroll.exists {
            dynScroll.swipeUp(velocity: .slow)
            Thread.sleep(forTimeInterval: 0.5)
            dynScroll.swipeUp(velocity: .slow)
            Thread.sleep(forTimeInterval: 0.8)
        }
        let tappableDynButton = dynamicCardQuery.allElementsBoundByIndex
            .compactMap { card -> XCUIElement? in
                let button = card.buttons.firstMatch
                return (button.exists && button.frame.height > 80 && button.frame.minY >= 120 && button.frame.maxY <= 580 && button.frame.maxX <= 860) ? button : nil
            }
            .first
        XCTAssertNotNil(tappableDynButton, "No visible dynamic card button after scroll:\n\(app.debugDescription)")
        tappableDynButton?.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let dynAppeared = playerFrame.waitForExistence(timeout: 5)
        Thread.sleep(forTimeInterval: 2.0)
        let dynStillPresented = playerFrame.exists
        XCTAssertTrue(
            dynAppeared && dynStillPresented,
            "[Step2 Dynamic scrolled #1] 点击动态视频后自动退回 (appeared=\(dynAppeared), stillPresented=\(dynStillPresented))\n\(app.debugDescription)"
        )
        XCTAssertTrue(backButton.waitForExistence(timeout: 5), app.debugDescription)
        backButton.tap()
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertTrue(
            homeTab.waitForExistence(timeout: 5),
            "[Step2 Dynamic back #1] 返回动态页后右侧 TabBar 消失\n\(app.debugDescription)"
        )

        // 3) Tap a 2nd dynamic video card in the same session
        let secondDynButton = dynamicCardQuery.allElementsBoundByIndex
            .compactMap { card -> XCUIElement? in
                let button = card.buttons.firstMatch
                return (button.exists && button.frame.height > 80 && button.frame.minY >= 120 && button.frame.maxY <= 580 && button.frame.maxX <= 860) ? button : nil
            }
            .dropFirst()
            .first ?? tappableDynButton
        secondDynButton?.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let dyn2Appeared = playerFrame.waitForExistence(timeout: 5)
        Thread.sleep(forTimeInterval: 2.0)
        let dyn2StillPresented = playerFrame.exists
        XCTAssertTrue(
            dyn2Appeared && dyn2StillPresented,
            "[Step3 Dynamic #2] 第二次进入视频详情页自动退回 (appeared=\(dyn2Appeared), stillPresented=\(dyn2StillPresented))\n\(app.debugDescription)"
        )
        XCTAssertTrue(backButton.waitForExistence(timeout: 5), app.debugDescription)
        backButton.tap()
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertTrue(
            homeTab.waitForExistence(timeout: 5),
            "[Step3 Dynamic back #2] 第二次返回动态页后右侧 TabBar 消失\n\(app.debugDescription)"
        )

        // 4) Rotate to portrait and back to landscape, then enter video detail again
        XCUIDevice.shared.orientation = .portrait
        _ = waitForCondition(timeout: 4) { app.windows.firstMatch.frame.height > app.windows.firstMatch.frame.width }
        Thread.sleep(forTimeInterval: 0.6)
        XCUIDevice.shared.orientation = .landscapeLeft
        _ = waitForCondition(timeout: 4) { app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height }
        Thread.sleep(forTimeInterval: 0.8)

        let postRotateButton = dynamicCardQuery.allElementsBoundByIndex
            .compactMap { card -> XCUIElement? in
                let button = card.buttons.firstMatch
                return (button.exists && button.frame.height > 80 && button.frame.minY >= 120 && button.frame.maxY <= 580 && button.frame.maxX <= 860) ? button : nil
            }
            .first
        XCTAssertNotNil(postRotateButton, app.debugDescription)
        postRotateButton?.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let postRotAppeared = playerFrame.waitForExistence(timeout: 5)
        Thread.sleep(forTimeInterval: 2.0)
        let postRotStillPresented = playerFrame.exists
        XCTAssertTrue(
            postRotAppeared && postRotStillPresented,
            "[Step4 Post-rotation] 旋转后再进入视频详情页自动退回 (appeared=\(postRotAppeared), stillPresented=\(postRotStillPresented))\n\(app.debugDescription)"
        )
        XCTAssertTrue(backButton.waitForExistence(timeout: 5), app.debugDescription)
        backButton.tap()
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertTrue(
            homeTab.waitForExistence(timeout: 5),
            "[Step4 Post-rotation back] 旋转后返回右侧 TabBar 消失\n\(app.debugDescription)"
        )
    }
    func testAdaptiveVideoDetailSplitAndFullscreenAcrossOrientations() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-reset-state", "--start-tab", "home", "--ui-test-video-detail-network",
            "--ui-test-player-controls-persistent", "--start-bvid", "BV1xx411c7mD",
        ]
        app.launch()
        addTeardownBlock {
            XCUIDevice.shared.orientation = .portrait
            _ = self.waitForCondition(timeout: 2) {
                app.windows.firstMatch.frame.height >= app.windows.firstMatch.frame.width
            }
            app.terminate()
        }
        let toolbar = element("video.detail.toolbar-picker", in: app).firstMatch
        let verticalDetailTab = app.buttons["video.detail.toolbar-picker.detail"].firstMatch
        let verticalCommentsTab = app.buttons["video.detail.toolbar-picker.comments"].firstMatch
        XCTAssertTrue(
            waitForCondition(timeout: 15) {
                toolbar.exists || (verticalDetailTab.exists && verticalCommentsTab.exists)
            }, app.debugDescription)
        XCTAssertTrue(app.staticTexts["相关推荐"].waitForExistence(timeout: 10), app.debugDescription)
        let playerFrameElement = element("ui.videoDetail.playerFrame", in: app).firstMatch
        XCTAssertTrue(playerFrameElement.waitForExistence(timeout: 10), app.debugDescription)
        let portraitWindowFrame = app.windows.firstMatch.frame
        let portraitWindowWidth = portraitWindowFrame.width
        let portraitPlayerFrame = playerFrameElement.frame
        attachScreenshot(app.screenshot(), name: "adaptive-video-detail-portrait")
        if verticalDetailTab.exists && verticalCommentsTab.exists {
            // Duo outer cover display: vertical right-rail icon switcher (info.circle above text.bubble)
            XCTAssertGreaterThan(
                verticalDetailTab.frame.minX, portraitWindowWidth * 0.72,
                "Vertical detail tab should sit in the right rail: \(verticalDetailTab.frame)")
            XCTAssertLessThan(
                verticalDetailTab.frame.midY, verticalCommentsTab.frame.midY,
                "Detail icon (info.circle) should sit above comments icon (text.bubble)")
            XCTAssertEqual(
                verticalDetailTab.frame.midX, verticalCommentsTab.frame.midX, accuracy: 4,
                "Vertical switcher icons should align on the same vertical axis")
            verticalCommentsTab.tap()
            let commentsList = app.tables["comments.list"].firstMatch
            XCTAssertTrue(commentsList.waitForExistence(timeout: 10), app.debugDescription)
            attachScreenshot(app.screenshot(), name: "adaptive-video-detail-duo-comments")
            verticalDetailTab.tap()
        }
        let startsInLargeLandscapeSplit =
            portraitWindowFrame.width > portraitWindowFrame.height && portraitWindowFrame.width >= 700
            && portraitWindowFrame.height >= 460
        if startsInLargeLandscapeSplit {
            XCTAssertLessThan(
                portraitPlayerFrame.width, portraitWindowWidth * 0.75,
                "Large landscape split should use two-column layout, got playerFrame=\(portraitPlayerFrame) window=\(portraitWindowFrame)"
            )
        } else {
            XCTAssertEqual(
                portraitPlayerFrame.width, portraitWindowWidth, accuracy: 2,
                "Portrait screen (iPhone / Duo / iPad) should use full-width stacked player")
        }
        // Rotate to landscape
        XCUIDevice.shared.orientation = .landscapeLeft
        let landscapeWindow = app.windows.firstMatch
        let didRotateByDeviceOrientation = waitForCondition(timeout: 4) {
            landscapeWindow.frame.width > landscapeWindow.frame.height
        }
        let isLargeLandscapeSplit =
            didRotateByDeviceOrientation && landscapeWindow.frame.width >= 700 && landscapeWindow.frame.height >= 460
        if isLargeLandscapeSplit {
            // Large screen landscape (iPad / Duo inner) must enter fullscreen two-column split
            // with phone-style horizontal bottom toolbar inside the right detail/comments column.
            XCTAssertTrue(
                toolbar.waitForExistence(timeout: 5),
                "Phone-style horizontal picker should sit at the bottom of the right column in landscape split")
            let backButton = app.buttons["video.detail.history-back"].firstMatch
            let danmakuButton = app.buttons["video.detail.toolbar-danmaku"].firstMatch
            XCTAssertTrue(backButton.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(danmakuButton.waitForExistence(timeout: 5), app.debugDescription)
            let landscapeSplitPlayerFrame = playerFrameElement.frame
            XCTAssertLessThan(
                landscapeSplitPlayerFrame.width, landscapeWindow.frame.width * 0.75,
                "Large screen landscape must remain in two-column split until fullscreen is tapped, got \(landscapeSplitPlayerFrame)"
            )
            XCTAssertGreaterThanOrEqual(
                backButton.frame.minX, landscapeSplitPlayerFrame.maxX - 4,
                "Back button must sit inside the right column, not over the video: back=\(backButton.frame) player=\(landscapeSplitPlayerFrame)"
            )
            XCTAssertGreaterThanOrEqual(
                toolbar.frame.minX, landscapeSplitPlayerFrame.maxX - 4,
                "Detail/comments picker must sit inside the right column, not over the video: picker=\(toolbar.frame) player=\(landscapeSplitPlayerFrame)"
            )
            XCTAssertLessThanOrEqual(
                danmakuButton.frame.maxX, landscapeWindow.frame.maxX + 4,
                "Danmaku button must stay inside right column bounds: danmaku=\(danmakuButton.frame) window=\(landscapeWindow.frame)"
            )
            // Switch to comments tab and verify it renders in the right column
            toolbar.buttons["评论"].tap()
            let commentsList = app.tables["comments.list"].firstMatch
            XCTAssertTrue(commentsList.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertGreaterThanOrEqual(
                commentsList.frame.minX, landscapeSplitPlayerFrame.maxX - 10,
                "Comments column must sit to the right of the player column")
            attachScreenshot(app.screenshot(), name: "adaptive-video-detail-landscape-split")
            // Tap fullscreen -> enters in-place pure-video fullscreen
            let fullscreenButton = fullscreenControl(in: app)
            if !fullscreenButton.exists {
                let surface = app.buttons["ui.player.surface"].firstMatch
                if surface.exists { surface.tap() }
            }
            XCTAssertTrue(fullscreenButton.waitForExistence(timeout: 5), app.debugDescription)
            fullscreenButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(
                waitForCondition(timeout: 5) { playerFrameElement.frame.width >= landscapeWindow.frame.width - 4 },
                "Tapping fullscreen in split mode must expand player to full window width, got \(playerFrameElement.frame)"
            )
            attachScreenshot(app.screenshot(), name: "adaptive-video-detail-ipad-fullscreen")
            // Exit fullscreen -> returns to two-column split with right-column toolbar
            let exitButton = fullscreenControl(in: app)
            if !exitButton.exists {
                let surface = app.buttons["ui.player.surface"].firstMatch
                if surface.exists { surface.tap() }
            }
            XCTAssertTrue(exitButton.waitForExistence(timeout: 5), app.debugDescription)
            exitButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(
                waitForCondition(timeout: 5) { playerFrameElement.frame.width < landscapeWindow.frame.width * 0.75 },
                "Exiting fullscreen must return to two-column split, got \(playerFrameElement.frame)")
            XCTAssertTrue(commentsList.waitForExistence(timeout: 5))
            XCTAssertTrue(toolbar.waitForExistence(timeout: 5))
            // Verify tapping the right-column back button actually pops back to Home
            let splitBackButton = app.buttons["video.detail.history-back"].firstMatch
            XCTAssertTrue(splitBackButton.waitForExistence(timeout: 5), app.debugDescription)
            splitBackButton.tap()
            let homeModeMenu = app.buttons["home.feed.modeMenu"].firstMatch
            XCTAssertTrue(
                waitForCondition(timeout: 8) { !playerFrameElement.exists || homeModeMenu.exists },
                "Tapping back button in landscape split must pop back from video detail: \(app.debugDescription)")
        } else {
            if !didRotateByDeviceOrientation {
                let fullscreenButton = fullscreenControl(in: app)
                if !fullscreenButton.exists {
                    let surface = app.buttons["ui.player.surface"].firstMatch
                    if surface.exists { surface.tap() }
                }
                if fullscreenButton.waitForExistence(timeout: 5) {
                    fullscreenButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                }
                XCTAssertTrue(
                    waitForCondition(timeout: 5) {
                        landscapeWindow.frame.width > landscapeWindow.frame.height
                            || playerFrameElement.frame.height >= landscapeWindow.frame.height - 40
                    },
                    "Compact screen did not enter landscape or fullscreen after tapping fullscreen: window=\(landscapeWindow.frame) player=\(playerFrameElement.frame)"
                )
            }
            attachScreenshot(app.screenshot(), name: "adaptive-video-detail-iphone-landscape")
        }
    }
    func testAdaptiveRootTabsAndDeveloperToggle() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-reset-state", "--start-tab", "home"]
        app.launch()
        addTeardownBlock {
            XCUIDevice.shared.orientation = .portrait
            _ = self.waitForCondition(timeout: 2) {
                app.windows.firstMatch.frame.height >= app.windows.firstMatch.frame.width
            }
            app.terminate()
        }
        let modeMenu = app.buttons["home.feed.modeMenu"].firstMatch
        let profileButton = app.buttons["home.account.avatar"].firstMatch
        XCTAssertTrue(modeMenu.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(profileButton.waitForExistence(timeout: 5), app.debugDescription)
        let rootWindow = app.windows.firstMatch
        XCTAssertLessThanOrEqual(
            modeMenu.frame.maxX, rootWindow.frame.maxX + 1,
            "Home mode menu clipped past window trailing edge: \(modeMenu.frame) window=\(rootWindow.frame)")
        XCTAssertLessThanOrEqual(
            profileButton.frame.maxX, rootWindow.frame.maxX + 1,
            "Home profile button clipped past window trailing edge: \(profileButton.frame) window=\(rootWindow.frame)")
        attachScreenshot(app.screenshot(), name: "adaptive-root-home-portrait")
        if rootWindow.frame.width >= 700 {
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(
                waitForCondition(timeout: 5) {
                    app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height
                }, "iPad root view must support landscape rotation")
            attachScreenshot(app.screenshot(), name: "adaptive-root-home-landscape")
        }
        // Navigate across tabs on iPad / iPhone and verify adaptive pages render cleanly
        tapRootTab(named: "动态", in: app)
        attachScreenshot(app.screenshot(), name: "adaptive-root-dynamic")
        tapRootTab(named: "搜索", aliases: ["Search"], in: app)
        let searchField = app.searchFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 5), app.debugDescription)
        if rootWindow.frame.width < 700 {
            XCTAssertGreaterThan(
                searchField.frame.minY, rootWindow.frame.midY,
                "Search field should morph into the bottom TabBar on iPhone: field=\(searchField.frame) window=\(rootWindow.frame)"
            )
        }
        attachScreenshot(app.screenshot(), name: "adaptive-root-search")
        let closeSearchButton = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Close", "Cancel", "关闭", "取消"])
        ).firstMatch
        if closeSearchButton.exists && closeSearchButton.isHittable { closeSearchButton.tap() }
        tapRootTab(named: "我的", in: app)
        let mineSearchField = app.textFields["mine.search.field"].firstMatch
        XCTAssertTrue(mineSearchField.waitForExistence(timeout: 5), app.debugDescription)
        let settingsHeader = app.staticTexts["设置"]
        let interfaceRow = app.buttons["mine.settings.interface"]
        for _ in 0..<4 where !settingsHeader.exists && !interfaceRow.exists { app.swipeUp() }
        XCTAssertTrue(
            settingsHeader.waitForExistence(timeout: 5) || interfaceRow.waitForExistence(timeout: 5),
            app.debugDescription)
        attachScreenshot(app.screenshot(), name: "adaptive-root-mine")
    }
    func testSoftTopScrollEdgeAllowsToolbarInteractionWhenScrolled() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--start-tab", "home"]
        app.launch()
        addTeardownBlock { app.terminate() }
        let modeMenu = app.buttons["home.feed.modeMenu"].firstMatch
        let profileButton = app.buttons["home.account.avatar"].firstMatch
        XCTAssertTrue(modeMenu.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(profileButton.waitForExistence(timeout: 5), app.debugDescription)
        // Allow remote thumbnails to settle before taking rest and scrolled captures.
        RunLoop.current.run(until: Date().addingTimeInterval(3.5))
        attachScreenshot(app.screenshot(), name: "soft-top-edge-home-rest")
        let scrollView = app.scrollViews.firstMatch
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5), app.debugDescription)
        scrollView.swipeUp(velocity: .slow)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        attachScreenshot(app.screenshot(), name: "soft-top-edge-home-scrolled")
        // Verify the lightweight progressive blur overlay never blocks toolbar taps.
        XCTAssertTrue(modeMenu.exists && modeMenu.isHittable, app.debugDescription)
        XCTAssertTrue(profileButton.exists && profileButton.isHittable, app.debugDescription)
        profileButton.tap()
        XCTAssertTrue(app.buttons["个人空间"].waitForExistence(timeout: 5), app.debugDescription)
        // Dismiss profile menu via empty top-leading chrome area (not a feed card),
        // then navigate to Mine -> Interface Settings to verify Form pages.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.08)).tap()
        XCTAssertTrue(modeMenu.waitForExistence(timeout: 5), app.debugDescription)
        if app.tabBars.buttons["我的"].exists && app.tabBars.buttons["我的"].isHittable {
            app.tabBars.buttons["我的"].tap()
        } else if app.tabBars.buttons.firstMatch.exists && app.tabBars.buttons.firstMatch.isHittable {
            // Scrolling down minimizes the iOS 26/27 Liquid Glass TabBar into a compact capsule;
            // tap the minimized tab button to expand it before selecting Mine.
            app.tabBars.buttons.firstMatch.tap()
            let mineTab = app.tabBars.buttons["我的"].firstMatch
            XCTAssertTrue(mineTab.waitForExistence(timeout: 5), app.debugDescription)
            mineTab.tap()
        } else {
            modeMenu.tap()
            let mineEntry = app.buttons["我的"].firstMatch
            XCTAssertTrue(mineEntry.waitForExistence(timeout: 5), app.debugDescription)
            mineEntry.tap()
        }
        let interfaceRow = app.buttons["mine.settings.interface"].firstMatch
        for _ in 0..<5 where !interfaceRow.isHittable { app.swipeUp() }
        XCTAssertTrue(interfaceRow.waitForExistence(timeout: 5), app.debugDescription)
        interfaceRow.tap()
        let settingsScroll =
            app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.tables.firstMatch
        XCTAssertTrue(settingsScroll.waitForExistence(timeout: 5), app.debugDescription)
        settingsScroll.swipeUp(velocity: .slow)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        attachScreenshot(app.screenshot(), name: "soft-top-edge-settings-scrolled")
        let backButton = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(backButton.exists && backButton.isHittable, app.debugDescription)
        backButton.tap()
    }
    func testVideoDetailSwipeTabSwitchAndDetailOnlyGlobalBack() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-reset-state", "--ui-test-enable-animations", "--start-tab", "home",
            "--ui-test-video-detail-network", "--start-bvid", "BV1xx411c7mD",
            "-cc.bili.videoDetail.swipeTabSwitchEnabled.v1", "YES",
        ]
        app.launch()
        addTeardownBlock { app.terminate() }
        let relatedHeading = app.staticTexts["相关推荐"].firstMatch
        XCTAssertTrue(relatedHeading.waitForExistence(timeout: 15), app.debugDescription)
        let window = app.windows.firstMatch
        // 1. On Detail (`简介`), swipe LEFT across content area -> switches to Comments (`评论`).
        let detailStart = window.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.65))
        let detailEnd = window.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.65))
        detailStart.press(forDuration: 0.02, thenDragTo: detailEnd, withVelocity: .fast, thenHoldForDuration: 0)
        let commentsList = app.tables["comments.list"].firstMatch
        XCTAssertTrue(
            waitForCondition(timeout: 8) { commentsList.exists && commentsList.isHittable },
            "Swiping left on detail tab must switch to comments: \(app.debugDescription)")
        // 2. On Comments (`评论`), swipe RIGHT (global right swipe) -> returns to Detail (`简介`) and MUST NOT pop the video page!
        let commentsStart = window.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.65))
        let commentsEnd = window.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.65))
        commentsStart.press(forDuration: 0.02, thenDragTo: commentsEnd, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(
            waitForCondition(timeout: 8) { relatedHeading.exists && relatedHeading.isHittable },
            "Swiping right on comments tab must return to detail without popping video detail: \(app.debugDescription)")
        let homeModeMenu = app.buttons["home.feed.modeMenu"].firstMatch
        XCTAssertFalse(
            homeModeMenu.exists && homeModeMenu.isHittable, "Swiping right on comments tab must never pop back to Home")
        // 2b. Back on Detail (`简介`), a short right drag (~26pt, exceeds 10pt tap-cancel guard
        //     without committing a pop) and a steeper diagonal right-down drag (`|dy| > |dx|`,
        //     rejected by system back gesture) directly over the related videos area must NOT
        //     accidentally tap/open a related video.
        let initialSummaryTitle = app.descendants(matching: .any).matching(identifier: "video.detail.summary")
            .firstMatch.label
        let shortRightStart = window.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.70))
        let shortRightEnd = window.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.70))
        shortRightStart.press(forDuration: 0.02, thenDragTo: shortRightEnd, withVelocity: .slow, thenHoldForDuration: 0)
        let diagonalRightStart = window.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.68))
        let diagonalRightEnd = window.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.76))
        diagonalRightStart.press(
            forDuration: 0.02, thenDragTo: diagonalRightEnd, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(
            waitForCondition(timeout: 3) { relatedHeading.exists && relatedHeading.isHittable },
            "Short or diagonal right swipe on detail must remain on the same detail page: \(app.debugDescription)")
        let afterSwipeSummaryTitle = app.descendants(matching: .any).matching(identifier: "video.detail.summary")
            .firstMatch.label
        XCTAssertEqual(
            afterSwipeSummaryTitle, initialSummaryTitle,
            "Short/diagonal right swipe over related recommendations must never navigate into a related video")
        // 3. Back on Detail (`简介`), global swipe RIGHT from inside the content area (well away
        //    from the left screen edge so it exercises `interactiveContentPopGestureRecognizer`,
        //    with >60% travel so UIKit commits deterministically even under XCUITest end-ease)
        //    -> pops back to Home!
        let globalBackStart = window.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.65))
        let globalBackEnd = window.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.65))
        globalBackStart.press(forDuration: 0.02, thenDragTo: globalBackEnd, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(
            homeModeMenu.waitForExistence(timeout: 8),
            "Global right swipe on detail tab must pop back to Home: \(app.debugDescription)")
    }
    private func tapRootTab(named title: String, aliases: [String] = [], in app: XCUIApplication) {
        let candidates = [title] + aliases
        for name in candidates {
            let tabBarButton = app.tabBars.buttons[name].firstMatch
            if tabBarButton.exists && tabBarButton.isHittable {
                tabBarButton.tap()
                return
            }
        }
        for name in candidates {
            let button = app.buttons[name].firstMatch
            if button.waitForExistence(timeout: 2) && button.isHittable {
                button.tap()
                return
            }
        }
        for name in candidates {
            let staticText = app.staticTexts[name].firstMatch
            if staticText.waitForExistence(timeout: 2) {
                staticText.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                return
            }
        }
    }
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: identifier)
    }
    private func fullscreenControl(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label IN %@", "ui.player.fullscreen.toggle", ["全屏", "退出全屏"])
        ).firstMatch
    }
    private func attachScreenshot(_ screenshot: XCUIScreenshot, name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    private func waitForCondition(timeout: TimeInterval, condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return condition()
    }
}

import XCTest

@MainActor
final class DynamicFeedTabsUITests: XCTestCase {

    /// First fixture launches on a cold simulator can take well over ten
    /// seconds before the first element appears; every test therefore waits on
    /// a stable landmark before interacting.
    private let launchTimeout: TimeInterval = 25

    private func launchFixture(_ scenario: String, visibleTabs: [String]? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-fixture", scenario]
        if let visibleTabs {
            app.launchArguments += [
                "-cc.bili.display.visibleDynamicFeedKinds.v1",
                "(" + visibleTabs.joined(separator: ",") + ")",
            ]
        }
        app.launch()
        let probe = app.staticTexts["fixture.dynamicTabs.config"]
        XCTAssertTrue(probe.waitForExistence(timeout: launchTimeout), app.debugDescription)
        return app
    }

    private func probeText(_ app: XCUIApplication) -> String? {
        app.staticTexts["fixture.dynamicTabs.config"].label
    }

    private func scrollToEntry(_ app: XCUIApplication) -> XCUIElement {
        // Form rows below the fold are not materialized in the accessibility
        // tree yet, so existence is checked between swipes.
        let entry = app.buttons["settings.dynamicFeedTabs.entry"]
        for _ in 0..<12 {
            if entry.exists && entry.isHittable { return entry }
            app.swipeUp()
        }
        XCTAssertTrue(entry.exists && entry.isHittable, app.debugDescription)
        return entry
    }

    private func scrollTo(_ app: XCUIApplication, _ element: XCUIElement) {
        for _ in 0..<8 where !element.isHittable {
            app.swipeUp()
        }
    }

    /// SwiftUI Form rows only flip the switch when the control itself is
    /// tapped; the row center is inert.
    private func tapSwitch(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    private func waitToggleValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval = 5) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (element.value as? String) == value },
            object: nil
        )
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        XCTAssertEqual(result, .completed, element.debugDescription)
    }

    func testDefaultConfigurationShowsAllKindsInMenu() {
        // Seed explicitly: earlier settings tests persist their toggles in the
        // simulator container, and the launch-argument domain keeps this test
        // independent of that state.
        let app = launchFixture(
            "dynamicFeedTabs",
            visibleTabs: ["all", "video", "pgc", "article", "up"]
        )
        let picker = app.buttons["dynamic.feedPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10), app.debugDescription)
        let topBarShot = XCTAttachment(screenshot: app.screenshot())
        topBarShot.name = "dynamic-feed-tabs-topbar"
        topBarShot.lifetime = .keepAlways
        add(topBarShot)
        picker.tap()
        for title in ["全部", "投稿", "番剧", "专栏", "UP"] {
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 3), "缺少选项 \(title)：\(app.debugDescription)")
        }
        XCTAssertEqual(probeText(app), "all,video,pgc,article,up")
    }

    func testCustomConfigurationHidesKindsAndFollowsStoredOrder() {
        let app = launchFixture("dynamicFeedTabs", visibleTabs: ["up", "article"])
        let picker = app.buttons["dynamic.feedPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10), app.debugDescription)
        picker.tap()
        XCTAssertTrue(app.buttons["UP"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["专栏"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["全部"].exists)
        XCTAssertFalse(app.buttons["投稿"].exists)
        XCTAssertFalse(app.buttons["番剧"].exists)
        XCTAssertEqual(probeText(app), "up,article")
    }

    func testSingleKindHidesNavigationBarSoContentMovesUp() {
        let app = launchFixture("dynamicFeedTabs", visibleTabs: ["video"])
        XCTAssertFalse(app.segmentedControls["dynamic.feedPicker"].exists)
        XCTAssertFalse(app.otherElements["dynamic.feedPicker"].exists)
        XCTAssertFalse(app.buttons["dynamic.feedPicker"].exists)
        XCTAssertFalse(app.buttons["投稿"].exists)
        // 单个选项时不显示顶部导航栏/选项按钮，内容上移。
        XCTAssertEqual(app.navigationBars.count, 0, app.debugDescription)
        XCTAssertEqual(probeText(app), "video")
    }

    func testSingleKindPushStillShowsDestinationNavigationBar() {
        let app = launchFixture("dynamicFeedTabs", visibleTabs: ["video"])
        XCTAssertEqual(app.navigationBars.count, 0)
        let pushButton = app.buttons["fixture.pushDetail"]
        XCTAssertTrue(pushButton.waitForExistence(timeout: 5), app.debugDescription)
        pushButton.tap()
        XCTAssertTrue(app.navigationBars["二级"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["二级页面"].exists)
    }

    func testSettingsEntryTogglesVisibilityAndProtectsLastKind() {
        let app = launchFixture("dynamicFeedTabSettings", visibleTabs: ["video"])
        scrollToEntry(app).tap()

        let videoToggle = app.switches["settings.dynamicFeedTabs.toggle.video"]
        XCTAssertTrue(videoToggle.waitForExistence(timeout: 10), app.debugDescription)
        waitToggleValue(videoToggle, "1")
        // 至少保留一个显示：唯一可见选项的开关应被禁用。
        XCTAssertFalse(videoToggle.isEnabled, app.debugDescription)

        // 重新显示一个隐藏选项，按默认顺序插到投稿之前。
        let allToggle = app.switches["settings.dynamicFeedTabs.toggle.all"]
        XCTAssertTrue(allToggle.waitForExistence(timeout: 5))
        scrollTo(app, allToggle)
        tapSwitch(allToggle)
        waitToggleValue(allToggle, "1")
        XCTAssertEqual(probeText(app), "all,video")

        // 关闭后回到仅显示投稿；此时投稿仍可见，allToggle 回到已隐藏分组。
        scrollTo(app, allToggle)
        tapSwitch(allToggle)
        waitToggleValue(allToggle, "0")
        XCTAssertEqual(probeText(app), "video")
    }

    func testSettingsPageProvidesNativeEditModeForReordering() {
        let app = launchFixture("dynamicFeedTabSettings", visibleTabs: ["video", "up"])
        scrollToEntry(app).tap()

        let videoRow = app.switches["settings.dynamicFeedTabs.toggle.video"]
        XCTAssertTrue(videoRow.waitForExistence(timeout: 10), app.debugDescription)

        let editButton = app.buttons["settings.dynamicFeedTabs.edit"]
        XCTAssertTrue(editButton.waitForExistence(timeout: 5))
        editButton.tap()

        // 编辑模式下行改为纯文本并显示拖动排序控件（Toggle 暂避让）。
        let videoTextRow = app.staticTexts["settings.dynamicFeedTabs.row.video"]
        XCTAssertTrue(videoTextRow.waitForExistence(timeout: 8), app.debugDescription)

        editButton.tap()
        XCTAssertTrue(videoRow.waitForExistence(timeout: 8), app.debugDescription)
    }

    func testDynamicDefaultLayoutSettingUpdatesAndSyncsWithTabSettings() {
        let app = launchFixture("dynamicFeedTabSettings", visibleTabs: ["all", "video"])

        let defaultLayoutControl = scrollToElement(
            app,
            query: {
                let byID = app.buttons["settings.display.dynamicDefaultLayoutMode"].firstMatch
                if byID.exists { return byID }
                return app.buttons.matching(
                    NSPredicate(format: "label CONTAINS %@", "动态页默认样式")
                ).firstMatch
            }
        )
        defaultLayoutControl.tap()

        let waterfallOption = app.buttons["瀑布流"].firstMatch
        XCTAssertTrue(waterfallOption.waitForExistence(timeout: 5), app.debugDescription)
        waterfallOption.tap()
        XCTAssertTrue(
            waitForText(in: app, containing: "瀑布流"),
            app.debugDescription
        )

        defaultLayoutControl.tap()
        let gridOption = app.buttons["等高网格"].firstMatch
        XCTAssertTrue(gridOption.waitForExistence(timeout: 5), app.debugDescription)
        gridOption.tap()
        XCTAssertTrue(
            waitForText(in: app, containing: "等高网格"),
            app.debugDescription
        )

        // Entering "动态页顶部选项" shows the synchronized default style and allows switching back.
        scrollToEntry(app).tap()
        let tabLayoutControl = app.buttons["settings.dynamicFeedTabs.layoutMode"].firstMatch
        XCTAssertTrue(tabLayoutControl.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(
            waitForText(in: app, containing: "等高网格"),
            app.debugDescription
        )

        tabLayoutControl.tap()
        let listOption = app.buttons["经典列表"].firstMatch
        XCTAssertTrue(listOption.waitForExistence(timeout: 5), app.debugDescription)
        listOption.tap()
        XCTAssertTrue(
            waitForText(in: app, containing: "经典列表"),
            app.debugDescription
        )
    }

    private func scrollToElement(
        _ app: XCUIApplication,
        query: () -> XCUIElement
    ) -> XCUIElement {
        for _ in 0..<12 {
            let candidate = query()
            if candidate.exists && candidate.isHittable {
                return candidate
            }
            app.swipeUp()
        }
        let finalCandidate = query()
        XCTAssertTrue(finalCandidate.exists && finalCandidate.isHittable, app.debugDescription)
        return finalCandidate
    }

    private func waitForText(
        in app: XCUIApplication,
        containing text: String,
        timeout: TimeInterval = 5
    ) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)
        let matching = app.descendants(matching: .any).matching(predicate).firstMatch
        return matching.waitForExistence(timeout: timeout)
    }
}

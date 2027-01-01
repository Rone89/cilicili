import Combine
import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartTwoNavigationAndGlassTests: XCTestCase {
    func testHomeFeedEmptyAndFailedStatesAreMutuallyExclusive() {
        XCTAssertEqual(HomeFeedEmptyStatePresentation.resolve(videoCount: 0, state: .idle), .content)
        XCTAssertEqual(HomeFeedEmptyStatePresentation.resolve(videoCount: 0, state: .loading), .content)
        XCTAssertEqual(HomeFeedEmptyStatePresentation.resolve(videoCount: 0, state: .loaded), .empty)
        XCTAssertEqual(
            HomeFeedEmptyStatePresentation.resolve(videoCount: 0, state: .failed("网络不可用")),
            .failed("网络不可用"))
        XCTAssertEqual(
            HomeFeedEmptyStatePresentation.resolve(videoCount: 4, state: .failed("刷新失败")),
            .content)
        XCTAssertEqual(
            HomeFeedEmptyStatePresentation.resolve(videoCount: 4, state: .loaded),
            .content)
    }

    func testAdaptiveGlassPolicyFallsBackForReduceTransparencyAndIncreaseContrast() {
        XCTAssertEqual(
            BiliAdaptiveGlassPolicy.resolve(reduceTransparency: false, colorSchemeContrast: .standard),
            .liquidGlass)
        XCTAssertEqual(
            BiliAdaptiveGlassPolicy.resolve(reduceTransparency: true, colorSchemeContrast: .standard),
            .opaqueHighContrast)
        XCTAssertEqual(
            BiliAdaptiveGlassPolicy.resolve(reduceTransparency: false, colorSchemeContrast: .increased),
            .opaqueHighContrast)
        XCTAssertEqual(
            BiliAdaptiveGlassPolicy.resolve(reduceTransparency: true, colorSchemeContrast: .increased),
            .opaqueHighContrast)
    }

    func testAppTabSymbolsAreValidAndPairOutlineUnselectedWithFilledSelected() {
        for tab in AppTab.allCases {
            XCTAssertNotNil(
                UIImage(systemName: tab.unselectedSystemImage),
                "AppTab.\(tab.rawValue) unselected symbol '\(tab.unselectedSystemImage)' must exist in SF Symbols")
            XCTAssertNotNil(
                UIImage(systemName: tab.selectedSystemImage),
                "AppTab.\(tab.rawValue) selected symbol '\(tab.selectedSystemImage)' must exist in SF Symbols")
            XCTAssertEqual(tab.systemImage, tab.unselectedSystemImage)
            XCTAssertEqual(tab.tabBarSystemImage(isSelected: false), tab.unselectedSystemImage)
            XCTAssertEqual(tab.tabBarSystemImage(isSelected: true), tab.selectedSystemImage)
            XCTAssertFalse(
                tab.unselectedSystemImage.hasSuffix(".fill"),
                "AppTab.\(tab.rawValue) unselected symbol must be outline, got '\(tab.unselectedSystemImage)'")
        }
        let pairedTabs = AppTab.allCases.filter { $0 != .search }
        for tab in pairedTabs {
            XCTAssertTrue(
                tab.selectedSystemImage.hasSuffix(".fill"),
                "AppTab.\(tab.rawValue) selected symbol must use .fill variant, got '\(tab.selectedSystemImage)'")
            XCTAssertNotEqual(tab.unselectedSystemImage, tab.selectedSystemImage)
        }
        XCTAssertEqual(AppTab.home.unselectedSystemImage, "house")
        XCTAssertEqual(AppTab.home.selectedSystemImage, "house.fill")
        XCTAssertEqual(AppTab.dynamic.unselectedSystemImage, "safari")
        XCTAssertEqual(AppTab.dynamic.selectedSystemImage, "safari.fill")
        XCTAssertEqual(AppTab.mine.unselectedSystemImage, "person")
        XCTAssertEqual(AppTab.mine.selectedSystemImage, "person.fill")
        XCTAssertEqual(AppTab.history.unselectedSystemImage, "clock")
        XCTAssertEqual(AppTab.history.selectedSystemImage, "clock.fill")
    }

    @MainActor func testLiveTabViewUsesMonochromePrimaryTintAndDistinctOutlineVsFillImages() async throws {
        func opaquePixelCount(of image: UIImage) throws -> Int {
            let cgImage = try XCTUnwrap(image.cgImage)
            let width = cgImage.width
            let height = cgImage.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let context = try XCTUnwrap(CGContext(
                data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            var count = 0
            for idx in stride(from: 3, to: pixels.count, by: 4) where pixels[idx] > 32 {
                count += 1
            }
            return count
        }

        // Verify template bitmaps are non-symbol (.alwaysTemplate) and filled variants have distinctly more inked pixels.
        for tab in [AppTab.home, .dynamic, .mine, .favorites, .messages, .watchLater, .history, .live] {
            let outline = tab.tabBarIconImage(isSelected: false)
            let filled = tab.tabBarIconImage(isSelected: true)
            XCTAssertFalse(outline.isSymbolImage, "Outline icon for \(tab) must not be a raw SF Symbol")
            XCTAssertFalse(filled.isSymbolImage, "Filled icon for \(tab) must not be a raw SF Symbol")
            XCTAssertEqual(outline.renderingMode, .alwaysTemplate)
            XCTAssertEqual(filled.renderingMode, .alwaysTemplate)
            XCTAssertEqual(outline.size, AppTabBarIconRenderer.canvasSize)
            XCTAssertEqual(filled.size, AppTabBarIconRenderer.canvasSize)
            let outlinePixels = try opaquePixelCount(of: outline)
            let filledPixels = try opaquePixelCount(of: filled)
            XCTAssertGreaterThan(outlinePixels, 100)
            XCTAssertGreaterThan(
                Double(filledPixels), Double(outlinePixels) * 1.2,
                "Filled \(tab.selectedSystemImage) (\(filledPixels)px) must be clearly fuller than outline \(tab.unselectedSystemImage) (\(outlinePixels)px)")
        }

        final class Driver: ObservableObject {
            @Published var selected: AppTab = .home
        }
        struct Harness: View {
            @ObservedObject var driver: Driver
            var body: some View {
                TabView(selection: $driver.selected) {
                    ForEach([AppTab.home, .dynamic, .mine]) { tab in
                        Tab(value: tab) {
                            NavigationStack {
                                Color.clear
                            }.tint(.pink).coordinatesRootTabBarTransitions(
                                isDetailPresented: false, hidesRootTabBar: false, tabBarColorScheme: nil)
                        } label: {
                            Label {
                                Text(tab.title)
                            } icon: {
                                Image(uiImage: tab.tabBarIconImage(isSelected: driver.selected == tab))
                            }
                        }
                    }
                }.tint(Color(uiColor: .label))
            }
        }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let driver = Driver()
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: Harness(driver: driver))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func findTabBarController(from vc: UIViewController?) -> UITabBarController? {
            if let tbc = vc as? UITabBarController { return tbc }
            for child in vc?.children ?? [] {
                if let found = findTabBarController(from: child) { return found }
            }
            return nil
        }

        for _ in 0..<20 where findTabBarController(from: host) == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        let tabBarController = try XCTUnwrap(findTabBarController(from: host))
        try await Task.sleep(for: .milliseconds(200))

        let tabs = tabBarController.tabs
        if !tabs.isEmpty {
            XCTAssertEqual(tabs.count, 3)

            // Verify UIKit UITabBar keeps distinct outline image and filled selectedImage without auto-filling unselected tabs.
            let homeUnselected = try XCTUnwrap(tabs[0].image)
            let dynamicUnselected = try XCTUnwrap(tabs[1].image)
            let mineUnselected = try XCTUnwrap(tabs[2].image)
            XCTAssertFalse(homeUnselected.isSymbolImage)
            XCTAssertFalse(dynamicUnselected.isSymbolImage)
            XCTAssertFalse(mineUnselected.isSymbolImage)
            #if compiler(>=6.4)
                let homeSelected = try XCTUnwrap(tabs[0].selectedImage)
                let dynamicSelected = try XCTUnwrap(tabs[1].selectedImage)
                let mineSelected = try XCTUnwrap(tabs[2].selectedImage)
                XCTAssertGreaterThan(try opaquePixelCount(of: homeSelected), try opaquePixelCount(of: homeUnselected))
                XCTAssertGreaterThan(
                    try opaquePixelCount(of: dynamicSelected), try opaquePixelCount(of: dynamicUnselected))
                XCTAssertGreaterThan(try opaquePixelCount(of: mineSelected), try opaquePixelCount(of: mineUnselected))
            #endif
        } else {
            let items = try XCTUnwrap(tabBarController.tabBar.items)
            XCTAssertEqual(items.count, 3)
            for idx in 0..<3 {
                let unselected = try XCTUnwrap(items[idx].image)
                let selected = try XCTUnwrap(items[idx].selectedImage)
                XCTAssertFalse(unselected.isSymbolImage)
                XCTAssertGreaterThan(try opaquePixelCount(of: selected), try opaquePixelCount(of: unselected))
            }
        }

        if let items = tabBarController.tabBar.items, items.count >= 3 {
            let dynamicItemImg = try XCTUnwrap(items[1].image)
            let dynamicItemSelImg = try XCTUnwrap(items[1].selectedImage)
            XCTAssertFalse(dynamicItemImg.isSymbolImage, "UITabBarItem.image must not be mutated to SF Symbol .fill")
            XCTAssertGreaterThan(
                try opaquePixelCount(of: dynamicItemSelImg), try opaquePixelCount(of: dynamicItemImg),
                "UITabBarItem must preserve distinct outline image vs filled selectedImage")
        }

        // Verify dynamic monochrome UIColor.label resolves to black in Light Mode and white in Dark Mode.
        let lightTint = tabBarController.tabBar.tintColor.resolvedColor(
            with: UITraitCollection(userInterfaceStyle: .light))
        let darkTint = tabBarController.tabBar.tintColor.resolvedColor(
            with: UITraitCollection(userInterfaceStyle: .dark))
        var lr: CGFloat = 0, lg: CGFloat = 0, lb: CGFloat = 0, la: CGFloat = 0
        var dr: CGFloat = 0, dg: CGFloat = 0, db: CGFloat = 0, da: CGFloat = 0
        lightTint.getRed(&lr, green: &lg, blue: &lb, alpha: &la)
        darkTint.getRed(&dr, green: &dg, blue: &db, alpha: &da)
        XCTAssertLessThan(max(abs(lr - lg), abs(lg - lb)), 0.05, "Light tabBar tint must be neutral monochrome")
        XCTAssertLessThan(max(abs(dr - dg), abs(dg - db)), 0.05, "Dark tabBar tint must be neutral monochrome")
        XCTAssertLessThan(lr, 0.2, "Light tabBar tint should be near black, got \(lr)")
        XCTAssertGreaterThan(dr, 0.85, "Dark tabBar tint should be near white, got \(dr)")

        // Verify unselectedItemTintColor uses high-contrast monochrome (matching WeChat crisp ink, not muddy 50% gray).
        let unselectedTint = try XCTUnwrap(tabBarController.tabBar.unselectedItemTintColor)
        let lightUnselected = unselectedTint.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let darkUnselected = unselectedTint.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var ulr: CGFloat = 0, ulg: CGFloat = 0, ulb: CGFloat = 0, ula: CGFloat = 0
        var udr: CGFloat = 0, udg: CGFloat = 0, udb: CGFloat = 0, uda: CGFloat = 0
        lightUnselected.getRed(&ulr, green: &ulg, blue: &ulb, alpha: &ula)
        darkUnselected.getRed(&udr, green: &udg, blue: &udb, alpha: &uda)
        XCTAssertLessThan(ulr, 0.15)
        XCTAssertGreaterThanOrEqual(ula, 0.84)
        XCTAssertGreaterThan(udr, 0.90)
        XCTAssertGreaterThanOrEqual(uda, 0.84)
        XCTAssertEqual(AppTabBarIconRenderer.symbolPointSize, 22)
        XCTAssertEqual(AppTabBarIconRenderer.canvasSize, CGSize(width: 27, height: 24))
    }

    @MainActor
    func testRootTabBarHidesLabelsByDefaultAndTogglesLiveWithPersistenceAndBackup() async throws {
        // 1. Default OFF (icon-only), UserDefaults persistence, RootRuntimeSettingsSnapshot, and backup round-trip.
        XCTAssertFalse(LibraryStore.defaultShowsTabBarLabels)
        let suiteName = "cc.bili.tests.tabBarLabels.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.showsTabBarLabels)
        XCTAssertFalse(RootRuntimeSettingsSnapshot(libraryStore: store).showsTabBarLabels)

        store.setShowsTabBarLabels(true)
        XCTAssertTrue(store.showsTabBarLabels)
        XCTAssertTrue(RootRuntimeSettingsSnapshot(libraryStore: store).showsTabBarLabels)

        let reloaded = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(reloaded.showsTabBarLabels)

        let archive = SettingsBackupService.exportArchive(from: defaults)
        let importSuiteName = "cc.bili.tests.tabBarLabels.import.\(UUID().uuidString)"
        let importDefaults = try XCTUnwrap(UserDefaults(suiteName: importSuiteName))
        importDefaults.removePersistentDomain(forName: importSuiteName)
        defer { importDefaults.removePersistentDomain(forName: importSuiteName) }
        try SettingsBackupService.importArchive(archive, into: importDefaults)
        let restored = LibraryStore(userDefaults: importDefaults)
        XCTAssertTrue(restored.showsTabBarLabels)

        // 2. Live TabView / UITabBarController icon-only rendering & in-place toggle without rebuilding controller.
        @MainActor final class Driver: ObservableObject {
            @Published var selected: AppTab = .home
            @Published var showsLabels = LibraryStore.defaultShowsTabBarLabels
        }
        struct Harness: View {
            @ObservedObject var driver: Driver
            let tabs: [AppTab] = [.home, .dynamic, .mine]
            var body: some View {
                TabView(selection: $driver.selected) {
                    ForEach(tabs) { tab in
                        let icon = tab.tabBarIconImage(
                            isSelected: driver.selected == tab, showsLabel: driver.showsLabels)
                        Tab(value: tab) {
                            NavigationStack {
                                Color.clear
                            }.tint(.pink).coordinatesRootTabBarTransitions(
                                isDetailPresented: false, hidesRootTabBar: false, tabBarColorScheme: nil,
                                displayedTabs: tabs, showsTabBarLabels: driver.showsLabels)
                        } label: {
                            if driver.showsLabels {
                                Label {
                                    Text(tab.title)
                                } icon: {
                                    Image(uiImage: icon)
                                }
                            } else {
                                Image(uiImage: icon)
                                    .accessibilityLabel(tab.title)
                            }
                        }
                    }
                }.tint(Color(uiColor: .label))
            }
        }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let driver = Driver()
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: Harness(driver: driver))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func findTabBarController(from vc: UIViewController?) -> UITabBarController? {
            if let tbc = vc as? UITabBarController { return tbc }
            for child in vc?.children ?? [] {
                if let found = findTabBarController(from: child) { return found }
            }
            return nil
        }

        for _ in 0..<20 where findTabBarController(from: host) == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        let tabBarController = try XCTUnwrap(findTabBarController(from: host))
        try await Task.sleep(for: .milliseconds(200))

        struct TabSlotSnapshot {
            let title: String
            let accessibilityLabel: String?
            let image: UIImage?
            let selectedImage: UIImage?
        }
        func currentTabSnapshots() -> [TabSlotSnapshot] {
            if !tabBarController.tabs.isEmpty {
                return tabBarController.tabs.enumerated().map { idx, uiTab in
                    let selImg: UIImage?
                    #if compiler(>=6.4)
                        selImg = uiTab.selectedImage
                    #else
                        selImg =
                            uiTab.viewController?.tabBarItem.selectedImage
                            ?? (tabBarController.tabBar.items.flatMap { idx < $0.count ? $0[idx].selectedImage : nil })
                    #endif
                    return TabSlotSnapshot(
                        title: uiTab.title,
                        accessibilityLabel: uiTab.accessibilityLabel,
                        image: uiTab.image,
                        selectedImage: selImg)
                }
            }
            let items = tabBarController.tabBar.items ?? tabBarController.viewControllers?.compactMap(\.tabBarItem) ?? []
            return items.map { item in
                TabSlotSnapshot(
                    title: item.title ?? "",
                    accessibilityLabel: item.accessibilityLabel,
                    image: item.image,
                    selectedImage: item.selectedImage)
            }
        }

        // Icon-only default state: titles empty, accessibility labels preserved, enlarged 31x28 template bitmaps synced.
        XCTAssertEqual(AppTabBarIconRenderer.iconOnlySymbolPointSize, 25)
        XCTAssertEqual(AppTabBarIconRenderer.iconOnlyCanvasSize, CGSize(width: 31, height: 28))
        let initialSnapshots = currentTabSnapshots()
        XCTAssertEqual(initialSnapshots.count, 3)
        let expectedTitles = [AppTab.home.title, AppTab.dynamic.title, AppTab.mine.title]
        for (idx, slot) in initialSnapshots.enumerated() {
            XCTAssertEqual(slot.title, "", "Icon-only mode must hide visible title for tab \(idx)")
            XCTAssertEqual(
                slot.accessibilityLabel, expectedTitles[idx],
                "Icon-only mode must preserve VoiceOver accessibilityLabel for tab \(idx)")
            let img = try XCTUnwrap(slot.image)
            let selImg = try XCTUnwrap(slot.selectedImage)
            XCTAssertFalse(img.isSymbolImage)
            XCTAssertFalse(selImg.isSymbolImage)
            XCTAssertTrue(img !== selImg)
            XCTAssertEqual(img.size, AppTabBarIconRenderer.iconOnlyCanvasSize)
            XCTAssertEqual(selImg.size, AppTabBarIconRenderer.iconOnlyCanvasSize)
        }

        // Toggle ON in-place: same UITabBarController instance, visible titles appear and icons restore to 27x24.
        driver.showsLabels = true
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(findTabBarController(from: host) === tabBarController)
        for (idx, slot) in currentTabSnapshots().enumerated() {
            XCTAssertEqual(slot.title, expectedTitles[idx])
            XCTAssertEqual(slot.accessibilityLabel, expectedTitles[idx])
            XCTAssertEqual(try XCTUnwrap(slot.image).size, AppTabBarIconRenderer.canvasSize)
            XCTAssertEqual(try XCTUnwrap(slot.selectedImage).size, AppTabBarIconRenderer.canvasSize)
        }

        // Toggle back OFF in-place: titles hidden again, accessibility labels preserved, icons enlarge back to 31x28.
        driver.showsLabels = false
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(findTabBarController(from: host) === tabBarController)
        for (idx, slot) in currentTabSnapshots().enumerated() {
            XCTAssertEqual(slot.title, "")
            XCTAssertEqual(slot.accessibilityLabel, expectedTitles[idx])
            XCTAssertEqual(try XCTUnwrap(slot.image).size, AppTabBarIconRenderer.iconOnlyCanvasSize)
            XCTAssertEqual(try XCTUnwrap(slot.selectedImage).size, AppTabBarIconRenderer.iconOnlyCanvasSize)
        }
    }

    @MainActor
    func testBottomScrollEdgeBlurDefaultsOffAndEnablesSoftAcrossRootAndVideoDetailWithBackup() throws {
        XCTAssertFalse(BottomScrollEdgeBlurPolicy.defaultIsEnabled)

        XCTAssertFalse(BottomScrollEdgeBlurPolicy.usesSoftBottomEdgeEffect(settingEnabled: false, isPageEnabled: true))
        XCTAssertFalse(BottomScrollEdgeBlurPolicy.usesSoftBottomEdgeEffect(settingEnabled: false, isPageEnabled: false))
        XCTAssertTrue(BottomScrollEdgeBlurPolicy.usesSoftBottomEdgeEffect(settingEnabled: true, isPageEnabled: true))
        XCTAssertFalse(BottomScrollEdgeBlurPolicy.usesSoftBottomEdgeEffect(settingEnabled: true, isPageEnabled: false))

        XCTAssertTrue(BottomScrollEdgeBlurPolicy.isBottomEdgeEffectHidden(settingEnabled: false, isPageEnabled: true))
        XCTAssertFalse(BottomScrollEdgeBlurPolicy.isBottomEdgeEffectHidden(settingEnabled: false, isPageEnabled: false))
        XCTAssertFalse(BottomScrollEdgeBlurPolicy.isBottomEdgeEffectHidden(settingEnabled: true, isPageEnabled: true))
        XCTAssertTrue(
            BottomScrollEdgeBlurPolicy.isBottomEdgeEffectHidden(
                settingEnabled: true, isPageEnabled: true, explicitlyHidden: true))

        let suiteName = "cc.bili.tests.bottomScrollEdge.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.bottomScrollEdgeBlurEnabled)
        XCTAssertFalse(RootRuntimeSettingsSnapshot(libraryStore: store).bottomScrollEdgeBlurEnabled)
        let videoStore = VideoDetailRuntimeSettingsStore()
        videoStore.bind(store)
        XCTAssertFalse(videoStore.bottomScrollEdgeBlurEnabled)

        store.setBottomScrollEdgeBlurEnabled(true)
        XCTAssertTrue(store.bottomScrollEdgeBlurEnabled)
        XCTAssertTrue(RootRuntimeSettingsSnapshot(libraryStore: store).bottomScrollEdgeBlurEnabled)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).bottomScrollEdgeBlurEnabled)

        let archive = SettingsBackupService.exportArchive(from: defaults)
        let importSuiteName = "cc.bili.tests.bottomScrollEdge.import.\(UUID().uuidString)"
        let importDefaults = try XCTUnwrap(UserDefaults(suiteName: importSuiteName))
        importDefaults.removePersistentDomain(forName: importSuiteName)
        defer { importDefaults.removePersistentDomain(forName: importSuiteName) }
        try SettingsBackupService.importArchive(archive, into: importDefaults)
        XCTAssertTrue(LibraryStore(userDefaults: importDefaults).bottomScrollEdgeBlurEnabled)
    }
}

import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class NativePullRefreshSensitivityTests: XCTestCase {
    func testTriggerStateRespectsSensitivityThresholdsAndSingleTriggerPerDrag() {
        var state = NativePullRefreshTriggerState()

        // System default never triggers early regardless of pull distance.
        XCTAssertFalse(
            state.evaluate(pullDistance: 120, isDragging: true, isRefreshing: false, sensitivity: .systemDefault))
        XCTAssertFalse(state.hasTriggeredInCurrentDrag)

        // Sensitive triggers at 72pt and not below.
        XCTAssertFalse(
            state.evaluate(pullDistance: 71.5, isDragging: true, isRefreshing: false, sensitivity: .sensitive))
        XCTAssertTrue(
            state.evaluate(pullDistance: 72, isDragging: true, isRefreshing: false, sensitivity: .sensitive))
        XCTAssertTrue(state.hasTriggeredInCurrentDrag)

        // Continuing the same drag past native threshold must not double-trigger.
        XCTAssertFalse(
            state.evaluate(pullDistance: 130, isDragging: true, isRefreshing: false, sensitivity: .sensitive))

        // Lifting the finger resets the per-drag latch.
        XCTAssertFalse(
            state.evaluate(pullDistance: 80, isDragging: false, isRefreshing: false, sensitivity: .sensitive))
        XCTAssertFalse(state.hasTriggeredInCurrentDrag)

        // Ultra-sensitive triggers at 52pt.
        XCTAssertFalse(
            state.evaluate(pullDistance: 51.9, isDragging: true, isRefreshing: false, sensitivity: .ultraSensitive))
        XCTAssertTrue(
            state.evaluate(pullDistance: 52, isDragging: true, isRefreshing: false, sensitivity: .ultraSensitive))
    }

    func testTriggerStateIgnoresDecelerationBounceAndActiveRefresh() {
        var state = NativePullRefreshTriggerState()

        // Fast scroll-to-top overshoot (not dragging) must never trigger refresh.
        XCTAssertFalse(
            state.evaluate(pullDistance: 90, isDragging: false, isRefreshing: false, sensitivity: .ultraSensitive))

        // Already refreshing must never re-trigger.
        XCTAssertFalse(
            state.evaluate(pullDistance: 90, isDragging: true, isRefreshing: true, sensitivity: .ultraSensitive))

        // Returning to resting top resets latch even if dragging continues.
        XCTAssertTrue(
            state.evaluate(pullDistance: 60, isDragging: true, isRefreshing: false, sensitivity: .ultraSensitive))
        XCTAssertFalse(
            state.evaluate(pullDistance: 2, isDragging: true, isRefreshing: false, sensitivity: .ultraSensitive))
        XCTAssertFalse(state.hasTriggeredInCurrentDrag)
        XCTAssertTrue(
            state.evaluate(pullDistance: 60, isDragging: true, isRefreshing: false, sensitivity: .ultraSensitive))
    }

    func testLibraryStorePersistsAndBacksUpNativePullRefreshSensitivity() throws {
        let suiteName = "NativePullRefreshSensitivityTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Expected isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.nativePullRefreshSensitivity, .systemDefault)

        store.setNativePullRefreshSensitivity(.sensitive)
        XCTAssertEqual(store.nativePullRefreshSensitivity, .sensitive)
        XCTAssertEqual(
            defaults.string(forKey: LibraryStore.nativePullRefreshSensitivityKey),
            NativePullRefreshSensitivity.sensitive.rawValue)

        let reloaded = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(reloaded.nativePullRefreshSensitivity, .sensitive)

        let archive = SettingsBackupService.exportArchive(from: defaults)
        XCTAssertEqual(
            archive.entries[LibraryStore.nativePullRefreshSensitivityKey],
            .string(NativePullRefreshSensitivity.sensitive.rawValue))

        let restoreSuiteName = "NativePullRefreshSensitivityRestoreTests.\(UUID().uuidString)"
        guard let restoreDefaults = UserDefaults(suiteName: restoreSuiteName) else {
            XCTFail("Expected isolated restore UserDefaults suite")
            return
        }
        defer { restoreDefaults.removePersistentDomain(forName: restoreSuiteName) }

        try SettingsBackupService.importArchive(archive, into: restoreDefaults)
        let restoredStore = LibraryStore(userDefaults: restoreDefaults)
        XCTAssertEqual(restoredStore.nativePullRefreshSensitivity, .sensitive)
    }

    func testSwiftUIRefreshableScrollViewTriggersEarlyAtConfiguredSensitivity() async throws {
        let counter = RefreshCounter()
        let rootView = TestRefreshableHostView(sensitivity: .ultraSensitive) {
            await counter.recordRefresh()
        }
        let host = UIHostingController(rootView: rootView)
        let window = makeTestWindow(rootViewController: host)
        host.view.layoutIfNeeded()

        var refreshableScrollView: UIScrollView?
        for _ in 0..<20 {
            if let found = findFirstRefreshableScrollView(in: host.view) {
                refreshableScrollView = found
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        let scrollView = try XCTUnwrap(refreshableScrollView, "Expected SwiftUI ScrollView with UIRefreshControl")
        let refreshControl = try XCTUnwrap(scrollView.refreshControl)

        // Allow observer KVO attachment task to settle.
        try await Task.sleep(for: .milliseconds(150))

        // Directly verify SwiftUI's attached UIRefreshControl invokes the `.refreshable` closure when triggered.
        refreshControl.beginRefreshing()
        refreshControl.sendActions(for: .valueChanged)

        for _ in 0..<20 {
            if await counter.count >= 1 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let countAfterTrigger = await counter.count
        XCTAssertEqual(countAfterTrigger, 1, "Expected SwiftUI .refreshable action to run once on early trigger")

        // Verify observer finds the exact same refreshable UIScrollView from a descendant anchor.
        let anchor = UIView(frame: .zero)
        scrollView.addSubview(anchor)
        let located = NativePullRefreshScrollObserver.findRefreshableScrollView(from: anchor)
        XCTAssertTrue(located === scrollView)

        window.isHidden = true
    }

    func testScrollObserverTriggersEarlyRefreshOnlyWhenDraggingPastThreshold() {
        let hostController = UIViewController()
        let window = makeTestWindow(rootViewController: hostController)
        defer { window.isHidden = true }

        let scrollView = DraggingStubScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        scrollView.contentSize = CGSize(width: 390, height: 2000)
        hostController.view.addSubview(scrollView)
        hostController.view.layoutIfNeeded()
        let refreshControl = UIRefreshControl()
        var valueChangedCount = 0
        refreshControl.addAction(UIAction { _ in valueChangedCount += 1 }, for: .valueChanged)
        scrollView.refreshControl = refreshControl

        let anchor = UIView(frame: .zero)
        scrollView.addSubview(anchor)

        let observer = NativePullRefreshScrollObserver()
        observer.update(anchorView: anchor, sensitivity: .sensitive)

        // Not dragging -> bounce overshoot must not trigger.
        scrollView.stubbedIsDragging = false
        scrollView.contentOffset = CGPoint(x: 0, y: -90)
        XCTAssertEqual(valueChangedCount, 0)
        XCTAssertFalse(refreshControl.isRefreshing)

        // Dragging below 72pt -> must not trigger.
        scrollView.stubbedIsDragging = true
        scrollView.contentOffset = CGPoint(x: 0, y: -60)
        XCTAssertEqual(valueChangedCount, 0)
        XCTAssertFalse(refreshControl.isRefreshing)

        // Dragging to 74pt -> triggers once.
        scrollView.contentOffset = CGPoint(x: 0, y: -74)
        XCTAssertEqual(valueChangedCount, 1)
        XCTAssertTrue(refreshControl.isRefreshing)

        // Dragging further to 130pt during same gesture -> must not trigger again.
        scrollView.contentOffset = CGPoint(x: 0, y: -130)
        XCTAssertEqual(valueChangedCount, 1)

        // Detaching on systemDefault stops observing.
        refreshControl.endRefreshing()
        scrollView.stubbedIsDragging = false
        scrollView.contentOffset = .zero
        observer.update(anchorView: anchor, sensitivity: .systemDefault)
        scrollView.stubbedIsDragging = true
        scrollView.contentOffset = CGPoint(x: 0, y: -95)
        XCTAssertEqual(valueChangedCount, 1)

        observer.detach()
    }

    private func makeTestWindow(rootViewController: UIViewController) -> UIWindow {
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        }
        window.rootViewController = rootViewController
        window.makeKeyAndVisible()
        return window
    }

    private func findFirstRefreshableScrollView(in root: UIView) -> UIScrollView? {
        if let scrollView = root as? UIScrollView, scrollView.refreshControl != nil {
            return scrollView
        }
        for child in root.subviews {
            if let found = findFirstRefreshableScrollView(in: child) {
                return found
            }
        }
        return nil
    }
}

private actor RefreshCounter {
    private(set) var count = 0

    func recordRefresh() async {
        count += 1
        try? await Task.sleep(for: .milliseconds(30))
    }
}

private struct TestRefreshableHostView: View {
    let sensitivity: NativePullRefreshSensitivity
    let onRefresh: @Sendable () async -> Void

    var body: some View {
        ScrollView {
            LazyVStack {
                ForEach(0..<20, id: \.self) { index in
                    Text("Row \(index)").frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
        .refreshable {
            await onRefresh()
        }
        .nativePullRefreshSensitivity()
        .environment(\.nativePullRefreshSensitivity, sensitivity)
    }
}

private final class DraggingStubScrollView: UIScrollView {
    var stubbedIsDragging = false
    override var isDragging: Bool { stubbedIsDragging }
}

import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class NativePullRefreshSensitivityTests: XCTestCase {
    func testTriggerStateArmsDuringDragAndConsumesOnceOnRelease() {
        var state = NativePullRefreshTriggerState()

        // System default never arms regardless of pull distance.
        XCTAssertEqual(
            state.evaluateDrag(pullDistance: 120, isDragging: true, isRefreshing: false, sensitivity: .systemDefault),
            .none)
        XCTAssertFalse(state.isArmedForRelease)
        XCTAssertFalse(state.consumeReleaseTrigger(pullDistance: 120, isRefreshing: false, sensitivity: .systemDefault))

        // Sensitive arms once at 80pt and not below.
        XCTAssertEqual(
            state.evaluateDrag(pullDistance: 79.5, isDragging: true, isRefreshing: false, sensitivity: .sensitive),
            .none)
        XCTAssertEqual(
            state.evaluateDrag(pullDistance: 80, isDragging: true, isRefreshing: false, sensitivity: .sensitive),
            .armed)
        XCTAssertTrue(state.isArmedForRelease)

        // Continuing the same drag past native threshold does not re-arm.
        XCTAssertEqual(
            state.evaluateDrag(pullDistance: 130, isDragging: true, isRefreshing: false, sensitivity: .sensitive),
            .none)

        // Releasing while armed triggers once and disarms.
        XCTAssertTrue(state.consumeReleaseTrigger(pullDistance: 82, isRefreshing: false, sensitivity: .sensitive))
        XCTAssertFalse(state.isArmedForRelease)
        XCTAssertFalse(state.consumeReleaseTrigger(pullDistance: 82, isRefreshing: false, sensitivity: .sensitive))

        // Ultra-sensitive arms at 64pt (above UIRefreshControl's 60pt resting height).
        XCTAssertEqual(
            state.evaluateDrag(pullDistance: 63.5, isDragging: true, isRefreshing: false, sensitivity: .ultraSensitive),
            .none)
        XCTAssertEqual(
            state.evaluateDrag(pullDistance: 64, isDragging: true, isRefreshing: false, sensitivity: .ultraSensitive),
            .armed)
    }

    func testTriggerStateSupportsPushBackCancelAndIgnoresBounceOrActiveRefresh() {
        var state = NativePullRefreshTriggerState()

        // Fast scroll-to-top overshoot (not dragging) must never arm.
        XCTAssertEqual(
            state.evaluateDrag(pullDistance: 90, isDragging: false, isRefreshing: false, sensitivity: .ultraSensitive),
            .none)
        XCTAssertFalse(state.isArmedForRelease)

        // Arming and pushing back up below 60pt cancels before release.
        XCTAssertEqual(
            state.evaluateDrag(pullDistance: 66, isDragging: true, isRefreshing: false, sensitivity: .ultraSensitive),
            .armed)
        XCTAssertEqual(
            state.evaluateDrag(pullDistance: 40, isDragging: true, isRefreshing: false, sensitivity: .ultraSensitive),
            .none)
        XCTAssertFalse(state.isArmedForRelease)
        XCTAssertFalse(state.consumeReleaseTrigger(pullDistance: 40, isRefreshing: false, sensitivity: .ultraSensitive))

        // If UIKit natively begins refreshing during a deep drag, release must not double-trigger.
        XCTAssertEqual(
            state.evaluateDrag(pullDistance: 66, isDragging: true, isRefreshing: false, sensitivity: .ultraSensitive),
            .armed)
        XCTAssertEqual(
            state.evaluateDrag(pullDistance: 120, isDragging: true, isRefreshing: true, sensitivity: .ultraSensitive),
            .none)
        XCTAssertFalse(state.isArmedForRelease)
        XCTAssertFalse(state.consumeReleaseTrigger(pullDistance: 120, isRefreshing: true, sensitivity: .ultraSensitive))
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

        try await Task.sleep(for: .milliseconds(150))

        // Verify release trigger begins refreshing and fires SwiftUI's `.refreshable` closure once.
        refreshControl.beginRefreshing()
        refreshControl.sendActions(for: .valueChanged)

        for _ in 0..<20 {
            if await counter.count >= 1 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let countAfterTrigger = await counter.count
        XCTAssertEqual(countAfterTrigger, 1, "Expected SwiftUI .refreshable action to run once on release trigger")

        // Verify observer finds the exact same refreshable UIScrollView from a descendant anchor.
        let anchor = UIView(frame: .zero)
        scrollView.addSubview(anchor)
        let located = NativePullRefreshScrollObserver.findRefreshableScrollView(from: anchor)
        XCTAssertTrue(located === scrollView)

        window.isHidden = true
    }

    func testScrollObserverDoesNotBeginRefreshingMidDragAndTriggersCleanlyOnRelease() {
        let hostController = UIViewController()
        let window = makeTestWindow(rootViewController: hostController)
        defer { window.isHidden = true }

        let scrollView = DraggingStubScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        scrollView.contentInsetAdjustmentBehavior = .never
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

        // Not dragging -> bounce overshoot must not arm or trigger.
        scrollView.stubbedIsDragging = false
        scrollView.contentOffset = CGPoint(x: 0, y: -90)
        observer.handleDragEnded()
        XCTAssertEqual(valueChangedCount, 0)
        XCTAssertFalse(refreshControl.isRefreshing)

        // Dragging below 80pt -> must not arm or trigger on release.
        scrollView.stubbedIsDragging = true
        scrollView.contentOffset = CGPoint(x: 0, y: -70)
        scrollView.stubbedIsDragging = false
        observer.handleDragEnded()
        XCTAssertEqual(valueChangedCount, 0)
        XCTAssertFalse(refreshControl.isRefreshing)

        // Dragging to 84pt -> arms, but MUST NOT call beginRefreshing() mid-drag (avoids inset jump!).
        scrollView.stubbedIsDragging = true
        scrollView.contentOffset = CGPoint(x: 0, y: -84)
        XCTAssertEqual(valueChangedCount, 0)
        XCTAssertFalse(refreshControl.isRefreshing)

        // Finger lifts -> triggers cleanly once without shifting contentOffset synchronously!
        scrollView.stubbedIsDragging = false
        observer.handleDragEnded()
        XCTAssertEqual(valueChangedCount, 1)
        XCTAssertTrue(refreshControl.isRefreshing)
        XCTAssertEqual(scrollView.contentOffset.y, -84, accuracy: 0.5)

        // Releasing again while already refreshing does not double-trigger.
        observer.handleDragEnded()
        XCTAssertEqual(valueChangedCount, 1)

        // Detaching on systemDefault stops observing.
        refreshControl.endRefreshing()
        scrollView.contentOffset = .zero
        observer.update(anchorView: anchor, sensitivity: .systemDefault)
        scrollView.stubbedIsDragging = true
        scrollView.contentOffset = CGPoint(x: 0, y: -95)
        scrollView.stubbedIsDragging = false
        observer.handleDragEnded()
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

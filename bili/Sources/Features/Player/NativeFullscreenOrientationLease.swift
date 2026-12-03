import UIKit

/// 原生播放器控件实验的系统全屏方向租约（借鉴 ibili `PlayerFullscreenOrientationPolicy` 的
/// 单播放页简化版）。AVKit 系统全屏按钮触发全屏展示，租约只在转场期间持有方向掩码：
/// - 进入期：按视频内容方向与当前设备/界面朝向决定目标（横屏视频支持双侧横屏，竖屏视频 → `portrait`）；
/// - 全屏期：放开为自由旋转；
/// - 退出期：回正到进入前方向，转场结束后补发方向请求并重试，到位后释放并恢复自由旋转。
@MainActor
final class NativeFullscreenOrientationLease {
    static let shared = NativeFullscreenOrientationLease()

    enum Phase: Equatable {
        case entering(target: UIInterfaceOrientation)
        case fullscreen
        case restoring(target: UIInterfaceOrientation)
    }

    private(set) var phase: Phase?
    private var entryOrientation: UIInterfaceOrientation = .portrait
    private var entryTargetOrientation: UIInterfaceOrientation = .landscapeRight
    private weak var scene: UIWindowScene?
    private weak var orientationController: UIViewController?
    private var geometryObservation: NSKeyValueObservation?
    private var pendingRequestMask: UIInterfaceOrientationMask?
    private var retryTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    /// 租约正常释放（全屏退出回正到位）后的回调；`cancel()` 静默取消时不调用。
    var onRelease: (@MainActor () -> Void)?

    func beginEntry(
        target: UIInterfaceOrientation,
        entry: UIInterfaceOrientation,
        scene: UIWindowScene?,
        orientationController: UIViewController? = nil
    ) {
        cancel()
        entryOrientation = entry
        entryTargetOrientation = target
        self.scene = scene
        self.orientationController = orientationController
        phase = .entering(target: target)
        print("[NativeFullscreen] lease beginEntry target=\(target) entry=\(entry) scene=\(scene != nil)")
        observeGeometry()
        orientationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        apply(target: target, allowsAnyLandscapeLock: true)
        scheduleTimeout()
    }

    func beginFullscreenRotation() {
        guard phase != nil else { return }
        cancelTasks()
        let desiredTarget = entryTargetOrientation
        let currentOrientation = scene?.effectiveGeometry.interfaceOrientation
        phase = .fullscreen
        pendingRequestMask = nil
        print("[NativeFullscreen] lease beginFullscreenRotation current=\(String(describing: currentOrientation)) desired=\(desiredTarget)")
        AppOrientationLock.update(to: .allButUpsideDown, in: scene)
        orientationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        if !Self.isOrientationSatisfied(currentOrientation, for: desiredTarget, allowsAnyLandscape: true),
           let mask = Self.mask(for: desiredTarget) {
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
    }

    func beginRestore() {
        guard phase != nil else { return }
        let fullscreenOrientation = scene?.effectiveGeometry.interfaceOrientation
        let target = Self.exitOrientation(
            entry: entryOrientation,
            fullscreen: fullscreenOrientation
        )
        phase = .restoring(target: target)
        print("[NativeFullscreen] lease beginRestore fullscreen=\(String(describing: fullscreenOrientation)) target=\(target)")
        apply(target: target, allowsAnyLandscapeLock: false)
        scheduleTimeout()
    }

    /// AVKit 收起转场期间提交的方向请求可能不生效，转场结束后再补一次并继续重试。
    func finishRestoreIfNeeded() {
        guard case .restoring(let target) = phase else { return }
        let current = scene?.effectiveGeometry.interfaceOrientation
        print("[NativeFullscreen] lease finishRestoreIfNeeded current=\(String(describing: current)) target=\(target)")
        if current == target {
            release()
            return
        }
        apply(target: target, allowsAnyLandscapeLock: false)
        scheduleRetry()
    }

    /// 详情页离开导航层级等场景下静默取消，不触发 `onRelease`，方向由调用方接管。
    func cancel() {
        if phase != nil {
            print("[NativeFullscreen] lease cancel phase=\(String(describing: phase))")
        }
        cancelTasks()
        geometryObservation?.invalidate()
        geometryObservation = nil
        pendingRequestMask = nil
        scene = nil
        orientationController = nil
        phase = nil
    }

    private func release() {
        print("[NativeFullscreen] lease release")
        cancel()
        onRelease?()
        onRelease = nil
    }

    private func apply(target: UIInterfaceOrientation, allowsAnyLandscapeLock: Bool) {
        guard let requestMask = Self.mask(for: target),
              let lockMask = allowsAnyLandscapeLock ? Self.entryLockMask(for: target) : Self.mask(for: target)
        else { return }
        guard pendingRequestMask != requestMask else { return }
        print("[NativeFullscreen] lease apply lockMask=\(lockMask.rawValue) requestMask=\(requestMask.rawValue)")
        pendingRequestMask = requestMask
        AppOrientationLock.update(to: lockMask, in: scene)
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: requestMask)) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.pendingRequestMask == requestMask else { return }
                self.pendingRequestMask = nil
            }
        }
    }

    private func handleGeometryChange() {
        let current = scene?.effectiveGeometry.interfaceOrientation
        switch phase {
        case .entering(let target):
            if Self.isOrientationSatisfied(current, for: target, allowsAnyLandscape: true) {
                return
            }
            apply(target: target, allowsAnyLandscapeLock: true)
        case .restoring(let target):
            if Self.isOrientationSatisfied(current, for: target, allowsAnyLandscape: false) {
                release()
                return
            }
            apply(target: target, allowsAnyLandscapeLock: false)
        case .fullscreen, nil:
            break
        }
    }

    private func observeGeometry() {
        guard geometryObservation == nil, let scene else { return }
        geometryObservation = scene.observe(
            \.effectiveGeometry,
            options: [.new]
        ) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.handleGeometryChange()
            }
        }
    }

    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self, !Task.isCancelled else { return }
            self.finishRestoreIfNeeded()
        }
    }

    private func scheduleTimeout() {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.release()
        }
    }

    private func cancelTasks() {
        retryTask?.cancel()
        retryTask = nil
        timeoutTask?.cancel()
        timeoutTask = nil
    }

    /// 全屏目标方向：横屏视频优先保持当前横屏侧或按设备朝向进入对应横屏侧，竖屏视频保持竖屏；未知尺寸按横屏处理。
    static func fullscreenTargetOrientation(
        presentationSize: CGSize,
        currentInterfaceOrientation: UIInterfaceOrientation? = nil,
        deviceOrientation: UIDeviceOrientation = .unknown
    ) -> UIInterfaceOrientation {
        let width = abs(presentationSize.width)
        let height = abs(presentationSize.height)
        if width > 0, height > 0, width.isFinite, height.isFinite, height >= width {
            return .portrait
        }
        return preferredLandscapeOrientation(
            currentInterfaceOrientation: currentInterfaceOrientation,
            deviceOrientation: deviceOrientation
        )
    }

    static func preferredLandscapeOrientation(
        currentInterfaceOrientation: UIInterfaceOrientation?,
        deviceOrientation: UIDeviceOrientation
    ) -> UIInterfaceOrientation {
        if currentInterfaceOrientation == .landscapeLeft {
            return .landscapeLeft
        }
        if currentInterfaceOrientation == .landscapeRight {
            return .landscapeRight
        }
        switch deviceOrientation {
        case .landscapeLeft:
            return .landscapeRight
        case .landscapeRight:
            return .landscapeLeft
        default:
            return .landscapeRight
        }
    }

    static func entryLockMask(for target: UIInterfaceOrientation) -> UIInterfaceOrientationMask? {
        switch target {
        case .landscapeLeft, .landscapeRight:
            return .landscape
        case .portrait:
            return .portrait
        case .portraitUpsideDown:
            return .portraitUpsideDown
        case .unknown:
            return nil
        @unknown default:
            return nil
        }
    }

    static func isOrientationSatisfied(
        _ current: UIInterfaceOrientation?,
        for target: UIInterfaceOrientation,
        allowsAnyLandscape: Bool
    ) -> Bool {
        if allowsAnyLandscape && target.isLandscape {
            return current?.isLandscape == true
        }
        return current == target
    }

    static func mask(for orientation: UIInterfaceOrientation) -> UIInterfaceOrientationMask? {
        switch orientation {
        case .portrait:
            return .portrait
        case .portraitUpsideDown:
            return .portraitUpsideDown
        case .landscapeLeft:
            return .landscapeLeft
        case .landscapeRight:
            return .landscapeRight
        case .unknown:
            return nil
        @unknown default:
            return nil
        }
    }

    /// 退出方向：竖屏进入回竖屏；横屏进入则回到全屏时所在（或进入时）的横屏方向。
    static func exitOrientation(
        entry: UIInterfaceOrientation,
        fullscreen: UIInterfaceOrientation?
    ) -> UIInterfaceOrientation {
        if entry.isPortrait {
            return .portrait
        }
        if entry.isLandscape,
           let fullscreen,
           fullscreen != .unknown,
           fullscreen != .portraitUpsideDown {
            return fullscreen
        }
        return entry.isLandscape ? entry : .portrait
    }
}

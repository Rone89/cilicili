import Combine
import SwiftUI
import UIKit

struct VideoDetailSplitSelectionSheetPayload: Identifiable {
    let id = UUID()
    let sectionTitle: String
    let items: [VideoDetailCompactSelectionItem]
    var sections: [VideoDetailSelectionSection] = []
    let selectItem: (VideoDetailCompactSelectionItem) -> Void
}

struct VideoDetailSplitCommentDialogPayload: Identifiable {
    let id = UUID()
    let rootComment, focusReply: Comment
    let store: VideoDetailCommentThreadRenderStore
    let loadDialog: (Comment, Comment) async -> Void
    let reloadDialog: (Comment, Comment) async -> Void
    let loadMoreDialog: (Comment, Comment) async -> Void
    var composerExtras: RichCommentComposerExtras? = nil
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    var submitReplyWithMetadata:
        (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )? = nil
}

struct VideoDetailSplitInlineComposerPayload {
    let ownerID: ObjectIdentifier
    let targetID: String
    let content: AnyView
    let onDismiss: () -> Void
}

struct VideoDetailSplitUtilitySheetPayload: Identifiable {
    let id: UUID
    let content: AnyView
    let onDismiss: () -> Void
    init(id: UUID = UUID(), content: AnyView, onDismiss: @escaping () -> Void) {
        self.id = id
        self.content = content
        self.onDismiss = onDismiss
    }
}

@MainActor final class VideoDetailSplitColumnOverlayController: ObservableObject {
    @Published var isSplitColumnMode = false
    @Published var selectionSheet: VideoDetailSplitSelectionSheetPayload? {
        willSet { if newValue != nil { flushPendingVideoSheetContextIfNeeded() } }
    }
    @Published var commentDialogSheet: VideoDetailSplitCommentDialogPayload? {
        willSet { if newValue != nil { flushPendingVideoSheetContextIfNeeded() } }
    }
    @Published var utilitySheet: VideoDetailSplitUtilitySheetPayload? {
        willSet { if newValue != nil { flushPendingVideoSheetContextIfNeeded() } }
    }
    @Published var inlineComposer: VideoDetailSplitInlineComposerPayload?
    @Published private(set) var hasActiveModalCommentComposer = false
    private var activeModalComposerOwnerIDs: Set<ObjectIdentifier> = []
    @Published private(set) var videoSheetContext: AppVideoSheetContext = .defaultCompact
    weak var splitCommentsAnchorView: UIView?
    private(set) var stackedBelowPlayerSheetMaxHeight: CGFloat?
    private(set) var defersVideoSheetContextBroadcast = false
    var resolveLatestVideoSheetContext: (() -> AppVideoSheetContext?)?
    private var pendingVideoSheetContext: AppVideoSheetContext?
    private var isVideoSheetContextUpdateScheduled = false
    private var pendingSplitColumnMode: Bool?
    private var isSplitColumnModeUpdateScheduled = false
    var hasActiveOverlay: Bool {
        selectionSheet != nil || commentDialogSheet != nil || utilitySheet != nil || inlineComposer != nil
            || hasActiveModalCommentComposer
    }
    func updateStackedBelowPlayerSheetMaxHeight(_ height: CGFloat?) { stackedBelowPlayerSheetMaxHeight = height }
    func setVideoSheetContextBroadcastDeferred(_ deferred: Bool, flushOnEnd: Bool = true) {
        guard defersVideoSheetContextBroadcast != deferred else {
            if !deferred, flushOnEnd { flushPendingVideoSheetContextIfNeeded() }
            return
        }
        defersVideoSheetContextBroadcast = deferred
        if !deferred, flushOnEnd {
            flushPendingVideoSheetContextIfNeeded()
        }
    }
    func updateVideoSheetContext(_ context: AppVideoSheetContext, immediate: Bool = false) {
        let current = pendingVideoSheetContext ?? videoSheetContext
        let modeChanged =
            current.adaptiveMode != context.adaptiveMode
            || current.horizontalSizeClassIsRegular != context.horizontalSizeClassIsRegular
            || current.usesDuoFoldedHorizontalBounds != context.usesDuoFoldedHorizontalBounds
            || current.usesFullscreenLayout != context.usesFullscreenLayout
            || current.isPortraitVideo != context.isPortraitVideo
            || current.isDuoDisplay != context.isDuoDisplay
            || current.isPortraitFeedPresentationActive != context.isPortraitFeedPresentationActive
        let geometryChanged =
            abs((current.belowVideoDetentHeight ?? -1) - (context.belowVideoDetentHeight ?? -1)) > 1
            || abs(current.containerWidth - context.containerWidth) > 1
            || abs(current.containerHeight - context.containerHeight) > 1
            || abs(current.playerBottomY - context.playerBottomY) > 1
            || abs(current.splitCommentsWidth - context.splitCommentsWidth) > 1
            || abs(current.splitPlayerColumnWidth - context.splitPlayerColumnWidth) > 1
        guard modeChanged || geometryChanged else {
            if immediate { flushPendingVideoSheetContextIfNeeded() }
            return
        }
        if immediate {
            pendingVideoSheetContext = nil
            isVideoSheetContextUpdateScheduled = false
            if videoSheetContext != context {
                videoSheetContext = context
            }
            return
        }
        pendingVideoSheetContext = context
        if defersVideoSheetContextBroadcast, !modeChanged {
            return
        }
        guard !isVideoSheetContextUpdateScheduled else { return }
        isVideoSheetContextUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.flushPendingVideoSheetContextIfNeeded()
        }
    }
    func flushPendingVideoSheetContextIfNeeded() {
        isVideoSheetContextUpdateScheduled = false
        let resolvedLive = resolveLatestVideoSheetContext?()
        let latest = resolvedLive ?? pendingVideoSheetContext
        pendingVideoSheetContext = nil
        guard let latest else { return }
        if videoSheetContext != latest {
            videoSheetContext = latest
        }
    }
    func setSplitColumnMode(_ active: Bool) {
        pendingSplitColumnMode = nil
        guard isSplitColumnMode != active else { return }
        isSplitColumnMode = active
        if !active { dismissAll() }
    }
    func scheduleSplitColumnMode(_ active: Bool) {
        let current = pendingSplitColumnMode ?? isSplitColumnMode
        guard current != active else { return }
        pendingSplitColumnMode = active
        guard !isSplitColumnModeUpdateScheduled else { return }
        isSplitColumnModeUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isSplitColumnModeUpdateScheduled = false
            guard let latest = self.pendingSplitColumnMode else { return }
            self.setSplitColumnMode(latest)
        }
    }
    func presentInlineComposer(
        ownerID: ObjectIdentifier, targetID: String, content: AnyView, onDismiss: @escaping () -> Void
    ) {
        inlineComposer = VideoDetailSplitInlineComposerPayload(
            ownerID: ownerID, targetID: targetID, content: content, onDismiss: onDismiss)
    }
    func dismissInlineComposerIfOwned(by ownerID: ObjectIdentifier) {
        guard inlineComposer?.ownerID == ownerID else { return }
        inlineComposer = nil
    }
    func setModalCommentComposerActive(_ active: Bool, ownerID: ObjectIdentifier) {
        if active {
            activeModalComposerOwnerIDs.insert(ownerID)
        } else {
            activeModalComposerOwnerIDs.remove(ownerID)
        }
        let next = !activeModalComposerOwnerIDs.isEmpty
        if hasActiveModalCommentComposer != next {
            hasActiveModalCommentComposer = next
        }
    }
    func dismissAll() {
        selectionSheet = nil
        commentDialogSheet = nil
        if !activeModalComposerOwnerIDs.isEmpty {
            activeModalComposerOwnerIDs.removeAll()
            hasActiveModalCommentComposer = false
        }
        if let utility = utilitySheet {
            utilitySheet = nil
            utility.onDismiss()
        }
        if let composer = inlineComposer {
            inlineComposer = nil
            composer.onDismiss()
        }
    }
}

extension EnvironmentValues {
    @Entry var videoDetailSplitColumnOverlay: VideoDetailSplitColumnOverlayController? = nil
    @Entry var videoDetailSplitSheetDismiss: EnvironmentVoidAction? = nil
}

@MainActor final class VideoDetailSplitColumnSheetContainerController: UIViewController {
    private let overlay: VideoDetailSplitColumnOverlayController
    private let viewModel: VideoDetailViewModel
    private let dependencies: AppDependencies
    private let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    private let onDismissCommentThreadRoute: () -> Void
    private var cancellables = Set<AnyCancellable>()
    private var inlineComposerHost: UIHostingController<AnyView>?
    private var activeInlineComposerTargetID: String?
    private var currentCommentThreadPresentation: VideoDetailCommentThreadSheetPresentation?
    private var lastReportedOverlayVisible = false
    var onOverlayVisibilityChange: ((Bool) -> Void)?
    var hasVisibleOverlay: Bool { inlineComposerHost != nil }
    private var shouldHideUnderlyingBottomToolbar: Bool {
        inlineComposerHost != nil
            || overlay.hasActiveModalCommentComposer
            || currentCommentThreadPresentation != nil
            || overlay.commentDialogSheet != nil
    }
    private func notifyOverlayVisibilityIfNeeded() {
        viewIfLoaded?.isUserInteractionEnabled = (inlineComposerHost != nil)
        let hidesToolbar = shouldHideUnderlyingBottomToolbar
        guard hidesToolbar != lastReportedOverlayVisible else { return }
        lastReportedOverlayVisible = hidesToolbar
        onOverlayVisibilityChange?(hidesToolbar)
    }
    init(
        overlay: VideoDetailSplitColumnOverlayController, viewModel: VideoDetailViewModel,
        dependencies: AppDependencies,
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
        onDismissCommentThreadRoute: @escaping () -> Void
    ) {
        self.overlay = overlay
        self.viewModel = viewModel
        self.dependencies = dependencies
        self.submitReply = submitReply
        self.onDismissCommentThreadRoute = onDismissCommentThreadRoute
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func loadView() {
        let passthroughView = PassthroughSplitOverlayView()
        passthroughView.backgroundColor = .clear
        passthroughView.clipsToBounds = true
        passthroughView.isUserInteractionEnabled = false
        view = passthroughView
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        overlay.splitCommentsAnchorView = view
        bindOverlayState()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        inlineComposerHost?.view.frame = view.bounds
    }
    func updateGeometry(frame: CGRect, isSplitActive: Bool, sheetHeightFraction _: CGFloat = 0.94) {
        if view.frame != frame {
            view.frame = frame
            view.setNeedsLayout()
        }
        view.isHidden = !isSplitActive
        overlay.scheduleSplitColumnMode(isSplitActive)
    }
    func updateCommentThreadPresentation(_ presentation: VideoDetailCommentThreadSheetPresentation?) {
        currentCommentThreadPresentation = presentation
        notifyOverlayVisibilityIfNeeded()
    }
    private func bindOverlayState() {
        overlay.$inlineComposer.receive(on: RunLoop.main).sink { [weak self] in self?.syncInlineComposer($0) }.store(
            in: &cancellables)
        overlay.$commentDialogSheet.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.notifyOverlayVisibilityIfNeeded()
        }.store(in: &cancellables)
        overlay.$hasActiveModalCommentComposer.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.notifyOverlayVisibilityIfNeeded()
        }.store(in: &cancellables)
    }
    private var videoReferer: String {
        let bvid = viewModel.detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        return bvid.isEmpty ? "https://www.bilibili.com" : "https://www.bilibili.com/video/\(bvid)"
    }
    private func wrappedEnvironment<V: View>(_ content: V, onDismiss: @escaping () -> Void) -> AnyView {
        AnyView(
            content.environmentObject(dependencies).environmentObject(dependencies.libraryStore).environment(dependencies.libraryStore).environmentObject(
                dependencies.sessionStore
            ).environment(\.appThemeTintColor, dependencies.libraryStore.appTintColor).environment(
                \.commentBodyCollapseLineLimit, dependencies.libraryStore.commentBodyCollapseLineLimit
            ).environment(
                \.commentInlineReplyExpandThreshold, dependencies.libraryStore.commentInlineReplyExpandThreshold
            ).environment(\.videoDetailSplitColumnOverlay, overlay).environment(
                \.appVideoSheetContext, overlay.videoSheetContext
            ).environment(
                \.videoDetailSplitSheetDismiss, .init(onDismiss)
            ).environment(\.videoDetailStandardHorizontalInset, dependencies.libraryStore.standardPageHorizontalInset)
                .environment(\.videoCoverAspectRatio, dependencies.libraryStore.videoCoverAspectRatio)
                .environment(\.commentContentOwnerMID, viewModel.detail.owner?.mid).commentLikeTarget(
                    oid: viewModel.commentTarget?.oid, type: viewModel.commentTarget?.type, referer: videoReferer
                ).environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext).environment(
                    \.commentModerationContext, viewModel.makeCommentModerationContext()
                ).softTopScrollEdgeContainer())
    }
    private func syncInlineComposer(_ payload: VideoDetailSplitInlineComposerPayload?) {
        guard overlay.isSplitColumnMode, let payload else {
            activeInlineComposerTargetID = nil
            removeInlineComposerHost()
            return
        }
        let wrapped = wrappedEnvironment(payload.content, onDismiss: payload.onDismiss)
        if let existing = inlineComposerHost, activeInlineComposerTargetID == payload.targetID {
            existing.rootView = wrapped
            reorderOverlayLayers()
            return
        }
        removeInlineComposerHost()
        activeInlineComposerTargetID = payload.targetID
        let host = UIHostingController(rootView: wrapped)
        host.view.backgroundColor = .clear
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        inlineComposerHost = host
        reorderOverlayLayers()
    }
    private func removeInlineComposerHost() {
        guard let host = inlineComposerHost else { return }
        inlineComposerHost = nil
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
        notifyOverlayVisibilityIfNeeded()
    }
    private func reorderOverlayLayers() {
        if let composerView = inlineComposerHost?.view { view.bringSubviewToFront(composerView) }
        notifyOverlayVisibilityIfNeeded()
    }
}

private final class PassthroughSplitOverlayView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, !subviews.isEmpty else { return nil }
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

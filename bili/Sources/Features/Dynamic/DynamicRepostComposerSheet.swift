import SwiftUI
import UIKit

nonisolated enum RepostTextEditingHelper {
    /// Deletes the `[emote]` token immediately preceding `cursorOffset` if present; otherwise deletes one character.
    static func deleteBackward(in text: String, selectedRange: NSRange) -> (text: String, nextRange: NSRange) {
        let nsText = text as NSString
        let safeLocation = min(max(selectedRange.location, 0), nsText.length)
        let safeLength = min(max(selectedRange.length, 0), nsText.length - safeLocation)
        if safeLength > 0 {
            let updated = nsText.replacingCharacters(
                in: NSRange(location: safeLocation, length: safeLength), with: "")
            return (updated, NSRange(location: safeLocation, length: 0))
        }
        guard safeLocation > 0 else { return (text, NSRange(location: 0, length: 0)) }
        let prefix = nsText.substring(to: safeLocation)
        if prefix.hasSuffix("]"), let openBracket = prefix.lastIndex(of: "[") {
            let token = String(prefix[openBracket...])
            let utf16Count = token.utf16.count
            if utf16Count >= 3, utf16Count <= 24, !token.dropFirst().dropLast().contains("["),
                !token.contains("\n")
            {
                let start = safeLocation - utf16Count
                let updated = nsText.replacingCharacters(
                    in: NSRange(location: start, length: utf16Count), with: "")
                return (updated, NSRange(location: start, length: 0))
            }
        }
        let composedRange = nsText.rangeOfComposedCharacterSequence(at: safeLocation - 1)
        let updated = nsText.replacingCharacters(in: composedRange, with: "")
        return (updated, NSRange(location: composedRange.location, length: 0))
    }

    static func insertToken(_ token: String, in text: String, selectedRange: NSRange) -> (text: String, nextRange: NSRange) {
        let nsText = text as NSString
        let safeLocation = min(max(selectedRange.location, 0), nsText.length)
        let safeLength = min(max(selectedRange.length, 0), nsText.length - safeLocation)
        let updated = nsText.replacingCharacters(
            in: NSRange(location: safeLocation, length: safeLength), with: token)
        let nextLocation = safeLocation + (token as NSString).length
        return (updated, NSRange(location: nextLocation, length: 0))
    }
}

// MARK: - Presenter (Matches RichCommentComposerPresenter Overlay Height & Chrome)

struct DynamicRepostComposerPresenter: UIViewControllerRepresentable {
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    @Environment(\.appVideoSheetContext) private var envVideoSheetContext
    @EnvironmentObject private var dependencies: AppDependencies

    @Binding var target: BiliRepostTarget?
    var horizontalPadding: CGFloat? = nil
    var onCompleted: ((DynamicRepostExecutionResult) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> PresenterViewController {
        let controller = PresenterViewController()
        controller.view.backgroundColor = .clear
        controller.view.isOpaque = false
        return controller
    }

    func updateUIViewController(_ controller: PresenterViewController, context: Context) {
        let sheetContext = splitColumnOverlay?.videoSheetContext ?? envVideoSheetContext
        let minimumTopY: CGFloat =
            (sheetContext.adaptiveMode == .compactStacked
                && !sheetContext.usesFullscreenLayout
                && !sheetContext.isPortraitVideo
                && sheetContext.playerBottomY > 0)
            ? (sheetContext.playerBottomY + 8) : 0
        context.coordinator.update(
            target: target,
            colorScheme: appContentColorScheme ?? inheritedColorScheme,
            dependencies: dependencies,
            horizontalPadding: horizontalPadding,
            onCompleted: onCompleted,
            presenter: controller,
            targetBinding: $target,
            splitColumnOverlay: splitColumnOverlay,
            minimumTopY: minimumTopY
        )
    }

    static func dismantleUIViewController(_ uiViewController: PresenterViewController, coordinator: Coordinator) {
        coordinator.dismantle()
    }

    final class PresenterViewController: UIViewController {}

    private final class OverlayHostingController: UIHostingController<AnyView> {
        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            neutralizeDuoSoftwareTrailingSafeAreaIfNeeded()
        }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            neutralizeDuoSoftwareTrailingSafeAreaIfNeeded()
        }
        private func neutralizeDuoSoftwareTrailingSafeAreaIfNeeded() {
            let referenceSize = view.window?.bounds.size ?? view.bounds.size
            let idiom = view.window?.traitCollection.userInterfaceIdiom ?? traitCollection.userInterfaceIdiom
            let isDuo =
                AdaptiveLayoutPolicy.isDuoDisplay(containerSize: referenceSize, userInterfaceIdiom: idiom)
                || AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(for: view.window)
            guard isDuo else {
                if abs(additionalSafeAreaInsets.right) > 0.5 {
                    additionalSafeAreaInsets.right = 0
                }
                return
            }
            let baseRight = view.safeAreaInsets.right - additionalSafeAreaInsets.right
            let desiredAdditionalRight = baseRight > 0.5 ? -baseRight : 0
            if abs(additionalSafeAreaInsets.right - desiredAdditionalRight) > 0.5 {
                additionalSafeAreaInsets.right = desiredAdditionalRight
            }
        }
    }

    private struct AdaptiveOverlayRoot<ComposerBody: View>: View {
        let minimumTopY: CGFloat
        let onBackdropTap: () -> Void
        let composerBody: (RichCommentComposerLayoutMetrics) -> ComposerBody

        var body: some View {
            GeometryReader { proxy in
                let windowSize = UIApplication.shared.playbackDetailForegroundKeyWindow?.bounds.size ?? proxy.size
                let idiom =
                    UIApplication.shared.playbackDetailForegroundKeyWindow?.traitCollection.userInterfaceIdiom
                    ?? UIDevice.current.userInterfaceIdiom
                let fullReferenceSize = CGSize(
                    width: max(proxy.size.width, windowSize.width),
                    height: max(proxy.size.height, windowSize.height)
                )
                let isDuo = AdaptiveLayoutPolicy.isDuoDisplay(
                    containerSize: fullReferenceSize,
                    userInterfaceIdiom: idiom
                )
                let effectiveWidth = isDuo ? fullReferenceSize.width : proxy.size.width
                let metrics = RichCommentComposerLayoutPolicy.resolve(
                    containerSize: CGSize(width: effectiveWidth, height: fullReferenceSize.height),
                    safeAreaInsets: proxy.safeAreaInsets,
                    isDuoDisplay: isDuo,
                    availableAboveKeyboardHeight: proxy.size.height,
                    minimumTopY: minimumTopY
                )
                ZStack(alignment: .bottom) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onBackdropTap)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    composerBody(metrics)
                }
                .frame(width: effectiveWidth, height: proxy.size.height, alignment: .bottom)
            }
            .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
        }
    }

    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        private weak var presentedController: UIHostingController<AnyView>?
        private var presentedTargetID: String?
        private var pendingPresentationTask: Task<Void, Never>?
        private weak var activeSplitOverlay: VideoDetailSplitColumnOverlayController?

        func dismantle() {
            let ownerID = ObjectIdentifier(self)
            activeSplitOverlay?.dismissInlineComposerIfOwned(by: ownerID)
            activeSplitOverlay?.setModalCommentComposerActive(false, ownerID: ownerID)
            activeSplitOverlay = nil
            pendingPresentationTask?.cancel()
            pendingPresentationTask = nil
        }

        func update(
            target: BiliRepostTarget?,
            colorScheme: ColorScheme,
            dependencies: AppDependencies,
            horizontalPadding: CGFloat?,
            onCompleted: ((DynamicRepostExecutionResult) -> Void)?,
            presenter: UIViewController,
            targetBinding: Binding<BiliRepostTarget?>,
            splitColumnOverlay: VideoDetailSplitColumnOverlayController?,
            minimumTopY: CGFloat = 0
        ) {
            let ownerID = ObjectIdentifier(self)
            guard let target else {
                pendingPresentationTask?.cancel()
                pendingPresentationTask = nil
                if let overlay = splitColumnOverlay ?? activeSplitOverlay {
                    DispatchQueue.main.async {
                        overlay.dismissInlineComposerIfOwned(by: ownerID)
                        overlay.setModalCommentComposerActive(false, ownerID: ownerID)
                    }
                }
                activeSplitOverlay = nil
                guard let presentedController else { return }
                self.presentedController = nil
                presentedTargetID = nil
                if presentedController.presentingViewController != nil || presentedController.isBeingPresented {
                    presentedController.dismiss(animated: true)
                }
                return
            }

            if let splitColumnOverlay {
                activeSplitOverlay = splitColumnOverlay
                DispatchQueue.main.async {
                    splitColumnOverlay.dismissInlineComposerIfOwned(by: ownerID)
                    splitColumnOverlay.setModalCommentComposerActive(true, ownerID: ownerID)
                }
            }

            let rootView = AnyView(
                AdaptiveOverlayRoot(
                    minimumTopY: minimumTopY,
                    onBackdropTap: { targetBinding.wrappedValue = nil }
                ) { metrics in
                    DynamicRepostComposerSheet(
                        target: target,
                        horizontalPadding: horizontalPadding ?? metrics.leadingMargin,
                        layoutMetrics: metrics,
                        onCompleted: onCompleted,
                        onDismiss: { targetBinding.wrappedValue = nil }
                    )
                    .id(target.id)
                }
                .environmentObject(dependencies)
                .environmentObject(dependencies.sessionStore)
                .environment(dependencies.libraryStore)
                .environment(\.colorScheme, colorScheme)
                .environment(\.appContentColorScheme, colorScheme)
                .preferredColorScheme(colorScheme)
            )

            if let presentedController {
                presentedTargetID = target.id
                presentedController.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
                presentedController.rootView = rootView
                return
            }

            let host = OverlayHostingController(rootView: rootView)
            host.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
            host.view.backgroundColor = .clear
            host.view.isOpaque = false
            host.view.alpha = 0
            host.modalPresentationStyle = .overFullScreen
            host.modalTransitionStyle = .crossDissolve
            host.presentationController?.delegate = self
            presentedController = host
            presentedTargetID = target.id
            presentWhenAvailable(host, from: presenter)
        }

        private func presentWhenAvailable(_ host: UIHostingController<AnyView>, from presenter: UIViewController) {
            pendingPresentationTask?.cancel()
            pendingPresentationTask = Task { @MainActor [weak self, weak presenter] in
                guard let self else { return }
                while !Task.isCancelled {
                    guard let presenter, self.presentedController === host else { return }
                    var root = presenter
                    while let parent = root.parent { root = parent }
                    while let existingPresented = root.presentedViewController,
                          existingPresented !== host,
                          !existingPresented.isBeingDismissed,
                          !existingPresented.isBeingPresented
                    {
                        root = existingPresented
                    }
                    if root.viewIfLoaded?.window != nil, root.presentedViewController == nil,
                        root.transitionCoordinator == nil, !root.isBeingPresented, !root.isBeingDismissed
                    {
                        root.present(host, animated: false) {
                            UIView.animate(
                                withDuration: 0.16, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]
                            ) { host.view.alpha = 1 }
                        }
                        self.pendingPresentationTask = nil
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            let ownerID = ObjectIdentifier(self)
            activeSplitOverlay?.setModalCommentComposerActive(false, ownerID: ownerID)
            activeSplitOverlay = nil
            pendingPresentationTask?.cancel()
            pendingPresentationTask = nil
            presentedController = nil
            presentedTargetID = nil
        }
    }
}

// MARK: - UIKit Text Editor (Reuses RichCommentEmoteInputView In-Place)

private final class RepostComposerUIKitTextView: UITextView {
    var onTap: (() -> Void)?
    private var emoteInputView: RichCommentEmoteInputView?
    private var inputMode: RichCommentInputMode = .keyboard
    private var wantsFocus = false
    private var lastInputViewHeight: CGFloat = 0
    private var reportedHeight: CGFloat = 0
    private var measuredKeyboardHeight: CGFloat = 0

    deinit { NotificationCenter.default.removeObserver(self) }

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        backgroundColor = .clear
        font = .preferredFont(forTextStyle: .body)
        textColor = .label
        tintColor = .label
        adjustsFontForContentSizeCategory = true
        textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        textContainer?.lineFragmentPadding = 0
        isScrollEnabled = true
        showsVerticalScrollIndicator = false
        accessibilityLabel = "转发配文"
        accessibilityIdentifier = "dynamic.repost.editor"
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportHeightIfNeeded()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if window != nil {
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyboardFrameChanged(_:)),
                name: UIResponder.keyboardDidChangeFrameNotification, object: nil)
        }
        setFocused(wantsFocus)
    }

    @objc private func keyboardFrameChanged(_ notification: Notification) {
        guard let window, let value = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue else {
            return
        }
        let keyboardFrame = window.coordinateSpace.convert(value.cgRectValue, from: window.screen.coordinateSpace)
        let height = max(0, window.bounds.maxY - keyboardFrame.minY)
        if height > 0 { measuredKeyboardHeight = max(measuredKeyboardHeight, height) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        wantsFocus = true
        let needsSwitchBackToKeyboard = (inputMode != .keyboard)
        let needsFirstResponder = !isFirstResponder
        guard needsSwitchBackToKeyboard || needsFirstResponder else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if needsSwitchBackToKeyboard { self.onTap?() }
            if !self.isFirstResponder { self.becomeFirstResponder() }
        }
    }

    func setFocused(_ isFocused: Bool) {
        wantsFocus = isFocused
        guard window != nil else { return }
        if isFocused, !isFirstResponder {
            becomeFirstResponder()
        } else if !isFocused, isFirstResponder {
            resignFirstResponder()
        }
    }

    func configureInputView(
        mode: RichCommentInputMode,
        height: CGFloat,
        packages: [CommentEmotePackageModel],
        deleteButtonTrailingInset: CGFloat,
        onInsertToken: @escaping (String) -> Void,
        onDeleteBackward: @escaping () -> Void
    ) {
        let resolvedHeight = max(height, max(measuredKeyboardHeight, 216))
        var shouldReload = inputMode != mode
        if mode == .emotes {
            let inputView =
                emoteInputView
                ?? RichCommentEmoteInputView(
                    frame: CGRect(x: 0, y: 0, width: max(bounds.width, 320), height: resolvedHeight),
                    inputViewStyle: .keyboard)
            inputView.configure(
                height: resolvedHeight,
                packages: packages,
                deleteButtonTrailingInset: deleteButtonTrailingInset,
                insertEmote: { emote, _ in
                    Haptics.light()
                    onInsertToken(emote.token)
                },
                deleteBackward: {
                    Haptics.light()
                    onDeleteBackward()
                })
            emoteInputView = inputView
            self.inputView = inputView
            shouldReload = shouldReload || abs(lastInputViewHeight - resolvedHeight) > 0.5
            lastInputViewHeight = resolvedHeight
        } else {
            self.inputView = nil
        }
        inputMode = mode
        if shouldReload, isFirstResponder { reloadInputViews() }
    }

    func reportHeightIfNeeded() {
        let fittingSize = sizeThatFits(CGSize(width: max(bounds.width, 1), height: .greatestFiniteMagnitude))
        let height = min(max(fittingSize.height, 44), 132)
        guard abs(height - reportedHeight) > 0.5 else { return }
        reportedHeight = height
        DispatchQueue.main.async { [weak self] in
            guard let self, let coordinator = self.delegate as? RepostComposerTextView.Coordinator else { return }
            coordinator.reportHeight(height)
        }
    }
}

private struct RepostComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let inputMode: RichCommentInputMode
    let inputViewHeight: CGFloat
    let emotePackages: [CommentEmotePackageModel]
    let placesCursorAtStartOnInitialFocus: Bool
    let deleteButtonTrailingInset: CGFloat
    let onFocusChange: (Bool) -> Void
    let onMarkedTextChange: (Bool) -> Void
    let onEditorTap: () -> Void
    let onHeightChange: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            text: $text,
            placesCursorAtStartOnInitialFocus: placesCursorAtStartOnInitialFocus,
            onFocusChange: onFocusChange,
            onMarkedTextChange: onMarkedTextChange,
            onHeightChange: onHeightChange
        )
    }

    func makeUIView(context: Context) -> RepostComposerUIKitTextView {
        let textView = RepostComposerUIKitTextView()
        textView.delegate = context.coordinator
        textView.onTap = onEditorTap
        textView.text = text
        if placesCursorAtStartOnInitialFocus, !text.isEmpty {
            textView.selectedRange = NSRange(location: 0, length: 0)
        }
        textView.configureInputView(
            mode: inputMode,
            height: inputViewHeight,
            packages: emotePackages,
            deleteButtonTrailingInset: deleteButtonTrailingInset,
            onInsertToken: { [weak textView, weak coordinator = context.coordinator] token in
                guard let textView, let coordinator else { return }
                coordinator.insertToken(token, into: textView)
            },
            onDeleteBackward: { [weak textView, weak coordinator = context.coordinator] in
                guard let textView, let coordinator else { return }
                coordinator.deleteBackward(in: textView)
            })
        textView.setFocused(isFocused)
        return textView
    }

    func updateUIView(_ textView: RepostComposerUIKitTextView, context: Context) {
        context.coordinator.updateTextBinding($text)
        context.coordinator.onFocusChange = onFocusChange
        context.coordinator.onMarkedTextChange = onMarkedTextChange
        context.coordinator.onHeightChange = onHeightChange
        textView.onTap = onEditorTap
        textView.font = .preferredFont(forTextStyle: .body)

        if textView.markedTextRange == nil, textView.text != text {
            let previousRange = textView.selectedRange
            textView.text = text
            let maxLoc = (text as NSString).length
            textView.selectedRange = NSRange(location: min(previousRange.location, maxLoc), length: 0)
        }

        textView.configureInputView(
            mode: inputMode,
            height: inputViewHeight,
            packages: emotePackages,
            deleteButtonTrailingInset: deleteButtonTrailingInset,
            onInsertToken: { [weak textView, weak coordinator = context.coordinator] token in
                guard let textView, let coordinator else { return }
                coordinator.insertToken(token, into: textView)
            },
            onDeleteBackward: { [weak textView, weak coordinator = context.coordinator] in
                guard let textView, let coordinator else { return }
                coordinator.deleteBackward(in: textView)
            })
        textView.setFocused(isFocused)
        textView.reportHeightIfNeeded()
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var text: String
        let placesCursorAtStartOnInitialFocus: Bool
        var onFocusChange: (Bool) -> Void
        var onMarkedTextChange: (Bool) -> Void
        var onHeightChange: (CGFloat) -> Void
        private var didApplyInitialCursor = false
        private var lastHasMarkedText = false

        init(
            text: Binding<String>,
            placesCursorAtStartOnInitialFocus: Bool,
            onFocusChange: @escaping (Bool) -> Void,
            onMarkedTextChange: @escaping (Bool) -> Void,
            onHeightChange: @escaping (CGFloat) -> Void
        ) {
            _text = text
            self.placesCursorAtStartOnInitialFocus = placesCursorAtStartOnInitialFocus
            self.onFocusChange = onFocusChange
            self.onMarkedTextChange = onMarkedTextChange
            self.onHeightChange = onHeightChange
        }

        func updateTextBinding(_ binding: Binding<String>) { _text = binding }

        func textViewDidChange(_ textView: UITextView) {
            let hasMarked = textView.markedTextRange != nil
            if hasMarked != lastHasMarkedText {
                lastHasMarkedText = hasMarked
                onMarkedTextChange(hasMarked)
            }
            guard !hasMarked else { return }
            let updated = textView.text ?? ""
            if text != updated { text = updated }
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if placesCursorAtStartOnInitialFocus, !didApplyInitialCursor {
                didApplyInitialCursor = true
                textView.selectedRange = NSRange(location: 0, length: 0)
            }
            DispatchQueue.main.async { [weak self] in self?.onFocusChange(true) }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            DispatchQueue.main.async { [weak self] in self?.onFocusChange(false) }
        }

        func insertToken(_ token: String, into textView: RepostComposerUIKitTextView) {
            let result = RepostTextEditingHelper.insertToken(
                token, in: textView.text ?? "", selectedRange: textView.selectedRange)
            textView.text = result.text
            textView.selectedRange = result.nextRange
            if text != result.text { text = result.text }
            textView.reportHeightIfNeeded()
            if !textView.isFirstResponder { textView.becomeFirstResponder() }
        }

        func deleteBackward(in textView: RepostComposerUIKitTextView) {
            let result = RepostTextEditingHelper.deleteBackward(
                in: textView.text ?? "", selectedRange: textView.selectedRange)
            textView.text = result.text
            textView.selectedRange = result.nextRange
            if text != result.text { text = result.text }
            textView.reportHeightIfNeeded()
            if !textView.isFirstResponder { textView.becomeFirstResponder() }
        }

        func reportHeight(_ height: CGFloat) { onHeightChange(height) }
    }
}

// MARK: - Composer Card View (Style & Height Aligned With RichCommentComposerView)

struct DynamicRepostComposerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var dependencies: AppDependencies

    let target: BiliRepostTarget
    let horizontalPadding: CGFloat
    let layoutMetrics: RichCommentComposerLayoutMetrics?
    var onCompleted: ((DynamicRepostExecutionResult) -> Void)?
    var onDismiss: (() -> Void)?

    @State private var draftText: String
    @State private var alsoComment = false
    @State private var inputMode: RichCommentInputMode = .keyboard
    @State private var isEditorFocused = false
    @State private var hasMarkedText = false
    @State private var editorHeight: CGFloat = 72
    @State private var emotePackages: [CommentEmotePackageModel] = []
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var submitTask: Task<Void, Never>?

    private let placesCursorAtStart: Bool
    private static let controlSize: CGFloat = RichCommentComposerLayoutPolicy.toolbarIconDimension

    init(
        target: BiliRepostTarget,
        horizontalPadding: CGFloat = 20,
        layoutMetrics: RichCommentComposerLayoutMetrics? = nil,
        onCompleted: ((DynamicRepostExecutionResult) -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.target = target
        self.horizontalPadding = horizontalPadding
        self.layoutMetrics = layoutMetrics
        self.onCompleted = onCompleted
        self.onDismiss = onDismiss
        let prefill = DynamicRepostComposerPolicy.initialPrefillText(for: target)
        _draftText = State(initialValue: prefill)
        placesCursorAtStart = DynamicRepostComposerPolicy.shouldPlaceCursorAtStart(for: prefill)
    }

    private var canToggleAlsoComment: Bool {
        DynamicRepostComposerPolicy.canEnableAlsoComment(target: target, rawText: draftText)
    }

    private var isOverLimit: Bool {
        !DynamicRepostComposerPolicy.isWithinCharacterLimit(draftText)
    }

    private var canSubmit: Bool {
        !isSubmitting && !isOverLimit
    }

    private var showsPlaceholder: Bool {
        draftText.isEmpty && !hasMarkedText
    }

    private func closeComposer() {
        isEditorFocused = false
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    var body: some View {
        let cardInnerPadding = layoutMetrics?.cardInnerPadding ?? 14
        let cardCornerRadius = layoutMetrics?.cardCornerRadius ?? 24
        let minEditorHeight = layoutMetrics?.restingEditorMinHeight ?? 72
        let maxEditorHeight = layoutMetrics?.maxEditorHeight ?? 144
        let resolvedDeleteButtonTrailingInset =
            layoutMetrics?.deleteButtonTrailingInset ?? (horizontalPadding + cardInnerPadding)
        let cardShape = RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: 10) {
            composerContextHeader

            ZStack(alignment: .topLeading) {
                if showsPlaceholder {
                    Text("说说分享心得…（留空也可直接转发）")
                        .font(.body)
                        .foregroundStyle(Color(uiColor: .placeholderText))
                        .lineLimit(2)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                RepostComposerTextView(
                    text: $draftText,
                    isFocused: $isEditorFocused,
                    inputMode: inputMode,
                    inputViewHeight: 216,
                    emotePackages: emotePackages,
                    placesCursorAtStartOnInitialFocus: placesCursorAtStart,
                    deleteButtonTrailingInset: resolvedDeleteButtonTrailingInset,
                    onFocusChange: { isEditorFocused = $0 },
                    onMarkedTextChange: { hasMarkedText = $0 },
                    onEditorTap: focusEditor,
                    onHeightChange: { editorHeight = $0 }
                )
                .frame(maxWidth: .infinity)
                .frame(height: min(max(editorHeight, minEditorHeight), maxEditorHeight))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 2)
            .background(
                Color(uiColor: .tertiarySystemFill).opacity(0.65),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )

            compactPreviewRow

            if isOverLimit {
                Text("超出 \(draftText.count - DynamicRepostComposerPolicy.maxCharacterCount) 字，请精简后再转发")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.red)
            } else if alsoComment && canToggleAlsoComment {
                Label("将同步发表为一条评论", systemImage: "bubble.left.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            toolbarControls
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { focusEditor() }
        }
        .padding(cardInnerPadding)
        .frame(width: layoutMetrics?.cardWidth)
        .frame(maxWidth: layoutMetrics == nil ? .infinity : nil)
        .biliGlassEffect(
            interactive: true, in: .rect(cornerRadius: cardCornerRadius, style: .continuous)
        )
        .contentShape(cardShape)
        .padding(.leading, layoutMetrics?.leadingMargin ?? horizontalPadding)
        .padding(.trailing, layoutMetrics?.trailingMargin ?? horizontalPadding)
        .padding(.vertical, layoutMetrics?.verticalOuterPadding ?? 10)
        .onChange(of: draftText) { _, newValue in
            if !DynamicRepostComposerPolicy.canEnableAlsoComment(target: target, rawText: newValue), alsoComment {
                alsoComment = false
            }
        }
        .task {
            isEditorFocused = true
            let packages = (try? await dependencies.api.fetchCommentEmotePackages()) ?? []
            emotePackages = packages
        }
        .onDisappear {
            submitTask?.cancel()
            isEditorFocused = false
        }
        .alert(
            "转发失败",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "请稍后重试")
        }
    }

    private var composerContextHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.2.squarepath")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("转发到动态")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .layoutPriority(1)
            if !draftText.isEmpty || isOverLimit {
                Text("·")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("\(draftText.count)/\(DynamicRepostComposerPolicy.maxCharacterCount)")
                    .font(.caption.monospacedDigit().weight(isOverLimit ? .semibold : .regular))
                    .foregroundStyle(isOverLimit ? Color.red : Color.secondary)
            }
            Spacer(minLength: 6)
            Button(action: closeComposer) {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Color(uiColor: .tertiarySystemFill).opacity(0.85), in: Circle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: RichCommentComposerTouchPolicy.minimumCloseButtonHeight)
            .contentShape(Rectangle())
            .disabled(isSubmitting)
            .keyboardShortcut(.escape, modifiers: [])
            .accessibilityLabel("收起转发输入框")
            .accessibilityIdentifier("dynamic.repost.cancel")
        }
        .frame(minHeight: RichCommentComposerTouchPolicy.minimumCloseButtonHeight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dynamic.repost.header")
    }

    private var compactPreviewRow: some View {
        HStack(spacing: 8) {
            if let thumbnailURL = target.previewThumbnailURL {
                CachedRemoteImage(url: thumbnailURL, targetPixelSize: 120) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    previewFallbackThumbnail
                }
                .frame(width: 48, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else {
                previewFallbackThumbnail
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(target.kindBadge)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule(style: .continuous))
                    Text(target.previewAuthorLine)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(target.previewSummary)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            Color(uiColor: .tertiarySystemFill).opacity(0.45),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dynamic.repost.preview")
    }

    private var previewFallbackThumbnail: some View {
        ZStack {
            Color(uiColor: .tertiarySystemFill)
            Image(systemName: target.kindBadge.contains("视频") ? "play.rectangle.fill" : "text.quote")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private func composerToolButton(
        systemImage: String,
        label: String,
        identifier: String,
        disabled: Bool = false,
        value: String? = nil,
        transitionsSymbol: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let side = max(Self.controlSize, RichCommentComposerTouchPolicy.minimumToolControlSide)
        let base = Button(action: action) {
            let icon = Image(systemName: systemImage).font(.system(size: 16, weight: .medium))
            Group {
                if transitionsSymbol {
                    icon.contentTransition(.symbolEffect(.replace)).foregroundStyle(.primary)
                } else {
                    icon.foregroundStyle(.primary)
                }
            }
            .frame(width: side, height: side)
            .background(Color(uiColor: .tertiarySystemFill), in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.42 : 1)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        return Group { if let value { base.accessibilityValue(value) } else { base } }
    }

    private var toolbarControls: some View {
        let side = max(Self.controlSize, RichCommentComposerTouchPolicy.minimumToolControlSide)
        return HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    composerToolButton(
                        systemImage: inputMode == .emotes ? "keyboard" : "face.smiling",
                        label: inputMode == .emotes ? "切换至系统键盘" : "选择表情",
                        identifier: "dynamic.repost.emoteToggle",
                        disabled: isSubmitting,
                        transitionsSymbol: true,
                        action: toggleEmotes
                    )

                    if target.canComment {
                        composerToolButton(
                            systemImage: alsoComment ? "bubble.left.fill" : "bubble.left",
                            label: "同时评论",
                            identifier: "dynamic.repost.alsoComment",
                            disabled: isSubmitting,
                            value: alsoComment ? "已开启" : "已关闭"
                        ) {
                            guard canToggleAlsoComment else {
                                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                errorMessage = "输入配文后才能勾选「同时评论」"
                                return
                            }
                            Haptics.light()
                            alsoComment.toggle()
                        }
                        .opacity(canToggleAlsoComment ? 1 : 0.48)
                    }

                    if let shareURL = target.shareURL {
                        ShareLink(item: shareURL, subject: Text(target.previewSummary)) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: side, height: side)
                                .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isSubmitting)
                        .accessibilityLabel("系统分享")
                        .accessibilityIdentifier("dynamic.repost.systemShare")
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: submit) {
                if isSubmitting {
                    ProgressView()
                        .controlSize(.small)
                        .frame(minWidth: 44, minHeight: Self.controlSize)
                } else {
                    Text("转发")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 8)
                        .frame(minHeight: Self.controlSize)
                }
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .foregroundStyle(canSubmit ? .primary : .secondary)
            .tint(.primary)
            .controlSize(.small)
            .disabled(!canSubmit)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel(isSubmitting ? "正在转发" : "转发")
            .accessibilityIdentifier("dynamic.repost.submit")
        }
        .font(.body)
        .foregroundStyle(.primary)
    }

    private func focusEditor() {
        guard !isSubmitting else { return }
        withOptionalAnimation {
            if inputMode != .keyboard { inputMode = .keyboard }
            isEditorFocused = true
        }
    }

    private func toggleEmotes() {
        guard !isSubmitting else { return }
        Haptics.light()
        withOptionalAnimation {
            inputMode = inputMode == .emotes ? .keyboard : .emotes
            isEditorFocused = true
        }
    }

    private func withOptionalAnimation(_ action: () -> Void) {
        if reduceMotion { action() } else { withAnimation(.smooth, action) }
    }

    private func submit() {
        guard canSubmit else { return }
        let account = dependencies.sessionStore.credentialSnapshot(
            for: .interaction, multiAccountEnabled: dependencies.libraryStore.multiAccountEnabled)
        guard account.isLoggedIn else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            errorMessage = "请先登录账号后再转发"
            return
        }

        errorMessage = nil
        isSubmitting = true
        Haptics.light()
        let textSnapshot = draftText
        let shouldAlsoComment = alsoComment && canToggleAlsoComment

        submitTask = Task { @MainActor in
            defer { isSubmitting = false }
            do {
                let result = try await dependencies.api.repostToDynamic(
                    target: target,
                    rawText: textSnapshot,
                    alsoComment: shouldAlsoComment
                )
                try Task.checkCancellation()
                Haptics.success()
                onCompleted?(result)
                closeComposer()
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

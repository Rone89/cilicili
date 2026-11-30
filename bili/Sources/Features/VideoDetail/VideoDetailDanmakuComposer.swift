import SwiftUI
import UIKit

struct VideoDetailDanmakuComposerTarget: Identifiable, Equatable {
    let cid: Int
    let bvid: String
    let progressMilliseconds: Int
    let wasPlayingBeforeOpen: Bool

    var id: String {
        "\(bvid)-\(cid)-\(progressMilliseconds)"
    }
}

/// 对齐当前活跃窗口与呈现者的方向锁，确保在横屏就地全屏及系统原生全屏上
/// 弹出弹幕输入浮层时始终保持横屏，不会被强制旋转回竖屏。
private final class VideoDetailDanmakuComposerHostViewController: UIHostingController<AnyView> {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if let window = viewIfLoaded?.window {
            return AppOrientationLock.resolvedSupportedOrientations(for: window)
        }
        return presentingViewController?.supportedInterfaceOrientations
            ?? AppOrientationLock.supportedOrientations
    }

    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        presentingViewController?.preferredInterfaceOrientationForPresentation
            ?? super.preferredInterfaceOrientationForPresentation
    }

    override var shouldAutorotate: Bool {
        presentingViewController?.shouldAutorotate ?? true
    }
}

struct VideoDetailDanmakuComposerPresenter: UIViewControllerRepresentable {
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay

    @Binding var target: VideoDetailDanmakuComposerTarget?
    @Binding var style: DanmakuSendStylePreference
    let initialDraft: String
    let isVIPAccount: Bool
    let isLoggedIn: Bool
    let horizontalPadding: CGFloat
    let onDraftChange: (String) -> Void
    let onSubmit: (String, DanmakuSendStylePreference) async throws -> Void
    let onDismiss: (VideoDetailDanmakuComposerTarget, Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> PresenterViewController {
        let controller = PresenterViewController()
        controller.view.backgroundColor = .clear
        controller.view.isOpaque = false
        return controller
    }

    func updateUIViewController(_ controller: PresenterViewController, context: Context) {
        context.coordinator.update(
            target: target,
            colorScheme: appContentColorScheme ?? inheritedColorScheme,
            style: $style,
            initialDraft: initialDraft,
            isVIPAccount: isVIPAccount,
            isLoggedIn: isLoggedIn,
            horizontalPadding: horizontalPadding,
            onDraftChange: onDraftChange,
            onSubmit: onSubmit,
            onDismiss: onDismiss,
            presenter: controller,
            targetBinding: $target,
            splitColumnOverlay: splitColumnOverlay
        )
    }

    static func dismantleUIViewController(_ uiViewController: PresenterViewController, coordinator: Coordinator) {
        coordinator.dismantle()
    }

    final class PresenterViewController: UIViewController {}

    @MainActor
    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        private weak var presentedController: VideoDetailDanmakuComposerHostViewController?
        private var activeTarget: VideoDetailDanmakuComposerTarget?
        private var pendingPresentationTask: Task<Void, Never>?
        private weak var activeSplitOverlay: VideoDetailSplitColumnOverlayController?
        private var onDismissHandler: ((VideoDetailDanmakuComposerTarget, Bool) -> Void)?
        private var didSendCurrentTarget = false

        func dismantle() {
            let ownerID = ObjectIdentifier(self)
            activeSplitOverlay?.dismissInlineComposerIfOwned(by: ownerID)
            activeSplitOverlay = nil
            pendingPresentationTask?.cancel()
            pendingPresentationTask = nil
            if let presentedController,
               presentedController.presentingViewController != nil || presentedController.isBeingPresented {
                presentedController.dismiss(animated: false)
            }
            presentedController = nil
            activeTarget = nil
        }

        func update(
            target: VideoDetailDanmakuComposerTarget?,
            colorScheme: ColorScheme,
            style: Binding<DanmakuSendStylePreference>,
            initialDraft: String,
            isVIPAccount: Bool,
            isLoggedIn: Bool,
            horizontalPadding: CGFloat,
            onDraftChange: @escaping (String) -> Void,
            onSubmit: @escaping (String, DanmakuSendStylePreference) async throws -> Void,
            onDismiss: @escaping (VideoDetailDanmakuComposerTarget, Bool) -> Void,
            presenter: UIViewController,
            targetBinding: Binding<VideoDetailDanmakuComposerTarget?>,
            splitColumnOverlay: VideoDetailSplitColumnOverlayController?
        ) {
            onDismissHandler = onDismiss
            let ownerID = ObjectIdentifier(self)

            guard let target else {
                pendingPresentationTask?.cancel()
                pendingPresentationTask = nil
                if let overlay = splitColumnOverlay ?? activeSplitOverlay {
                    DispatchQueue.main.async {
                        overlay.dismissInlineComposerIfOwned(by: ownerID)
                    }
                }
                activeSplitOverlay = nil
                let dismissedTarget = activeTarget
                let didSend = didSendCurrentTarget
                activeTarget = nil
                didSendCurrentTarget = false
                if let presentedController {
                    self.presentedController = nil
                    if presentedController.presentingViewController != nil
                        || presentedController.isBeingPresented {
                        presentedController.dismiss(animated: true) {
                            if let dismissedTarget {
                                onDismiss(dismissedTarget, didSend)
                            }
                        }
                        return
                    }
                }
                if let dismissedTarget {
                    onDismiss(dismissedTarget, didSend)
                }
                return
            }

            if activeTarget?.id != target.id {
                activeTarget = target
                didSendCurrentTarget = false
            }

            let closeComposer: (Bool) -> Void = { [weak self] didSend in
                if didSend {
                    self?.didSendCurrentTarget = true
                }
                targetBinding.wrappedValue = nil
            }

            let rootView = AnyView(
                DanmakuComposerPresentationContainer(
                    onBackgroundTap: { closeComposer(false) }
                ) {
                    VideoDetailDanmakuComposerView(
                        initialDraft: initialDraft,
                        style: style,
                        isVIPAccount: isVIPAccount,
                        isLoggedIn: isLoggedIn,
                        horizontalPadding: horizontalPadding,
                        onDraftChange: onDraftChange,
                        onSubmit: onSubmit,
                        onClose: closeComposer
                    )
                }
                .environment(\.colorScheme, colorScheme)
                .environment(\.appContentColorScheme, colorScheme)
                .preferredColorScheme(colorScheme)
            )

            if let splitColumnOverlay, splitColumnOverlay.isSplitColumnMode {
                if let presentedController {
                    self.presentedController = nil
                    if presentedController.presentingViewController != nil
                        || presentedController.isBeingPresented {
                        presentedController.dismiss(animated: false)
                    }
                }
                activeSplitOverlay = splitColumnOverlay
                let targetID = "danmaku-\(target.id)"
                DispatchQueue.main.async {
                    splitColumnOverlay.presentInlineComposer(
                        ownerID: ownerID,
                        targetID: targetID,
                        content: rootView,
                        onDismiss: {
                            targetBinding.wrappedValue = nil
                        }
                    )
                }
                return
            }

            if let overlay = activeSplitOverlay {
                DispatchQueue.main.async {
                    overlay.dismissInlineComposerIfOwned(by: ownerID)
                }
                activeSplitOverlay = nil
            }

            if let presentedController {
                presentedController.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
                presentedController.rootView = rootView
                return
            }

            let host = VideoDetailDanmakuComposerHostViewController(rootView: rootView)
            host.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
            host.view.backgroundColor = .clear
            host.view.isOpaque = false
            host.view.alpha = 0
            host.modalPresentationStyle = .overFullScreen
            host.modalTransitionStyle = .crossDissolve
            host.presentationController?.delegate = self
            presentedController = host
            presentWhenAvailable(host, from: presenter)
        }

        private func presentWhenAvailable(
            _ host: VideoDetailDanmakuComposerHostViewController,
            from presenter: UIViewController
        ) {
            pendingPresentationTask?.cancel()
            pendingPresentationTask = Task { @MainActor [weak self, weak presenter] in
                guard let self else { return }
                while !Task.isCancelled {
                    guard let presenter,
                          self.presentedController === host
                    else { return }

                    let anchor = Self.topMostPresenter(from: presenter)
                    if anchor.viewIfLoaded?.window != nil,
                       anchor.transitionCoordinator == nil,
                       !anchor.isBeingPresented,
                       !anchor.isBeingDismissed,
                       anchor !== host {
                        anchor.present(host, animated: false) {
                            UIView.animate(
                                withDuration: 0.16,
                                delay: 0,
                                options: [.curveEaseOut, .beginFromCurrentState]
                            ) {
                                host.view.alpha = 1
                            }
                        }
                        self.pendingPresentationTask = nil
                        return
                    }

                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }

        /// 沿呈现链向上定位最顶层可承载控制器：竖屏时返回根控制器，
        /// 进入原生 `AVPlayerViewController` 全屏时直接落在 `AVFullScreenViewController` 之上，不退出全屏。
        private static func topMostPresenter(from presenter: UIViewController) -> UIViewController {
            var root = presenter
            while let parent = root.parent {
                root = parent
            }
            var top = root
            while let presented = top.presentedViewController, !presented.isBeingDismissed {
                top = presented
            }
            return top
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            pendingPresentationTask?.cancel()
            pendingPresentationTask = nil
            presentedController = nil
            if let dismissedTarget = activeTarget {
                let didSend = didSendCurrentTarget
                activeTarget = nil
                didSendCurrentTarget = false
                onDismissHandler?(dismissedTarget, didSend)
            }
        }
    }
}

private struct DanmakuComposerPresentationContainer<Content: View>: View {
    let onBackgroundTap: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.24)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onBackgroundTap)

            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

struct VideoDetailDanmakuComposerView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @Binding var style: DanmakuSendStylePreference
    let isVIPAccount: Bool
    let isLoggedIn: Bool
    let horizontalPadding: CGFloat
    let onDraftChange: (String) -> Void
    let onSubmit: (String, DanmakuSendStylePreference) async throws -> Void
    let onClose: (Bool) -> Void

    @State private var draftText: String
    @State private var showsStylePanel = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var isInputFocused = false

    init(
        initialDraft: String,
        style: Binding<DanmakuSendStylePreference>,
        isVIPAccount: Bool,
        isLoggedIn: Bool,
        horizontalPadding: CGFloat,
        onDraftChange: @escaping (String) -> Void,
        onSubmit: @escaping (String, DanmakuSendStylePreference) async throws -> Void,
        onClose: @escaping (Bool) -> Void
    ) {
        _draftText = State(initialValue: initialDraft)
        _style = style
        self.isVIPAccount = isVIPAccount
        self.isLoggedIn = isLoggedIn
        self.horizontalPadding = horizontalPadding
        self.onDraftChange = onDraftChange
        self.onSubmit = onSubmit
        self.onClose = onClose
    }

    private var trimmedText: String {
        draftText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSend: Bool {
        !trimmedText.isEmpty && !isSubmitting
    }

    private var isCompactHeight: Bool {
        verticalSizeClass == .compact
    }

    private var maxEditorLines: Int {
        isCompactHeight ? 2 : 4
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompactHeight ? 8 : 10) {
            if let errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.footnote)
                    Text(errorMessage)
                        .font(.footnote)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.red)
                .padding(.horizontal, 4)
                .accessibilityIdentifier("video.detail.danmakuComposer.error")
            } else if !isLoggedIn {
                HStack(spacing: 6) {
                    Image(systemName: "person.crop.circle.badge.exclamationmark")
                        .font(.footnote)
                    Text("请先登录账号后再发送弹幕")
                        .font(.footnote)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            }

            inputBar

            if showsStylePanel {
                Divider()
                    .opacity(0.35)
                stylePanel
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(isCompactHeight ? 10 : 12)
        .frame(maxWidth: 560)
        .biliGlassEffect(interactive: true, in: .rect(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, min(horizontalPadding, 16))
        .padding(.vertical, isCompactHeight ? 6 : 10)
        .animation(.snappy(duration: 0.22), value: showsStylePanel)
        .onAppear {
            if !isVIPAccount && style.isVIPColorful {
                style.isVIPColorful = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                if !showsStylePanel {
                    isInputFocused = true
                }
            }
        }
        .onChange(of: draftText) { _, nextValue in
            if errorMessage != nil {
                errorMessage = nil
            }
            onDraftChange(nextValue)
        }
        .onChange(of: isInputFocused) { _, focused in
            if focused && showsStylePanel {
                showsStylePanel = false
            }
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                if showsStylePanel {
                    showsStylePanel = false
                    isInputFocused = true
                } else {
                    isInputFocused = false
                    showsStylePanel = true
                }
            } label: {
                Image(systemName: "textformat")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(showsStylePanel ? appTintColor : .secondary)
                    .frame(width: 36, height: 36)
                    .background(
                        (showsStylePanel ? appTintColor.opacity(0.14) : Color(uiColor: .secondarySystemFill)),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .padding(.bottom, 1)
            .accessibilityLabel("弹幕样式")
            .accessibilityIdentifier("video.detail.danmakuComposer.styleToggle")

            HStack(alignment: .bottom, spacing: 6) {
                DanmakuAutoGrowingTextView(
                    text: $draftText,
                    isFocused: $isInputFocused,
                    placeholder: "发条弹幕见证当下……",
                    maxLines: maxEditorLines,
                    maxLength: DanmakuSendStylePreference.maxMessageLength,
                    isEditable: !isSubmitting,
                    onSubmit: {
                        submitIfReady()
                    }
                )

                if draftText.count >= 80 || (!draftText.isEmpty && !isSubmitting) {
                    HStack(spacing: 4) {
                        if draftText.count >= 80 {
                            Text("\(draftText.count)/\(DanmakuSendStylePreference.maxMessageLength)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(
                                    draftText.count >= DanmakuSendStylePreference.maxMessageLength ? .red : .secondary
                                )
                                .accessibilityIdentifier("video.detail.danmakuComposer.counter")
                        }

                        if !draftText.isEmpty && !isSubmitting {
                            Button {
                                draftText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清空弹幕内容")
                        }
                    }
                    .padding(.bottom, 9)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
            .background(
                Color(uiColor: .secondarySystemFill),
                in: RoundedRectangle(cornerRadius: 19, style: .continuous)
            )

            Button {
                submitIfReady()
            } label: {
                Group {
                    if isSubmitting {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 36, height: 36)
                .background(
                    canSend ? appTintColor : Color(uiColor: .tertiarySystemFill),
                    in: Circle()
                )
            }
            .buttonStyle(.plain)
            .padding(.bottom, 1)
            .disabled(!canSend)
            .accessibilityLabel("发送弹幕")
            .accessibilityIdentifier("video.detail.danmakuComposer.send")
        }
    }

    private var stylePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("字号")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, alignment: .leading)

                HStack(spacing: 8) {
                    ForEach(DanmakuSendFontSize.allCases) { option in
                        styleChip(
                            title: option.title,
                            isSelected: style.fontSize == option
                        ) {
                            style.fontSize = option
                        }
                    }
                }
            }

            HStack(spacing: 12) {
                Text("位置")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, alignment: .leading)

                HStack(spacing: 8) {
                    ForEach(DanmakuSendMode.allCases) { option in
                        styleChip(
                            title: option.title,
                            isSelected: style.mode == option
                        ) {
                            style.mode = option
                        }
                    }
                }
            }

            HStack(alignment: .top, spacing: 12) {
                Text("颜色")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, alignment: .leading)
                    .padding(.top, 6)

                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 8),
                    spacing: 8
                ) {
                    ForEach(DanmakuSendStylePreference.presetColors, id: \.self) { rgb in
                        colorSwatch(
                            rgb: rgb,
                            isSelected: !style.isVIPColorful && style.colorRGB == rgb
                        ) {
                            style.isVIPColorful = false
                            style.colorRGB = rgb
                        }
                    }

                    if isVIPAccount {
                        vipGradientSwatch(isSelected: style.isVIPColorful) {
                            style.isVIPColorful = true
                        }
                    }

                    ColorPicker(
                        "自定义弹幕颜色",
                        selection: customColorBinding,
                        supportsOpacity: false
                    )
                    .labelsHidden()
                    .frame(width: 28, height: 28)
                    .accessibilityLabel("自定义弹幕颜色")
                }
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 4)
        .accessibilityIdentifier("video.detail.danmakuComposer.stylePanel")
    }

    private func styleChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? appTintColor : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    isSelected ? appTintColor.opacity(0.16) : Color(uiColor: .secondarySystemFill),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func colorSwatch(rgb: UInt32, isSelected: Bool, action: @escaping () -> Void) -> some View {
        let swatchColor = Color(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
        return Button(action: action) {
            Circle()
                .fill(swatchColor)
                .overlay(
                    Circle()
                        .strokeBorder(
                            Color.primary.opacity(rgb == 0xFF_FF_FF ? 0.25 : 0.12),
                            lineWidth: 1
                        )
                )
                .padding(3)
                .overlay(
                    Circle()
                        .strokeBorder(isSelected ? appTintColor : .clear, lineWidth: 2)
                )
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: "颜色 #%06X", rgb))
    }

    private func vipGradientSwatch(isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 1.0, green: 0.42, blue: 0.62),
                            Color(red: 1.0, green: 0.60, blue: 0.38),
                            Color(red: 1.0, green: 0.82, blue: 0.40),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .padding(3)
                .overlay(
                    Circle()
                        .strokeBorder(isSelected ? appTintColor : .clear, lineWidth: 2)
                )
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("大会员渐变彩色")
    }

    private var customColorBinding: Binding<Color> {
        Binding(
            get: {
                let rgb = style.colorRGB
                return Color(
                    red: Double((rgb >> 16) & 0xFF) / 255,
                    green: Double((rgb >> 8) & 0xFF) / 255,
                    blue: Double(rgb & 0xFF) / 255
                )
            },
            set: { nextColor in
                var red: CGFloat = 1
                var green: CGFloat = 1
                var blue: CGFloat = 1
                var alpha: CGFloat = 1
                UIColor(nextColor).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                let r = UInt32(min(max(Int((red * 255).rounded()), 0), 255))
                let g = UInt32(min(max(Int((green * 255).rounded()), 0), 255))
                let b = UInt32(min(max(Int((blue * 255).rounded()), 0), 255))
                style.isVIPColorful = false
                style.colorRGB = (r << 16) | (g << 8) | b
            }
        )
    }

    private func submitIfReady() {
        guard canSend else { return }
        let message = trimmedText
        let effectiveStyle = isVIPAccount
            ? style
            : DanmakuSendStylePreference(
                mode: style.mode,
                fontSize: style.fontSize,
                colorRGB: style.colorRGB,
                isVIPColorful: false
            )
        errorMessage = nil
        isSubmitting = true
        Task { @MainActor in
            do {
                try await onSubmit(message, effectiveStyle)
                isSubmitting = false
                isInputFocused = false
                onClose(true)
            } catch {
                isSubmitting = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// 点播弹幕专用自适应多行 `UITextView`：
/// - 自动软折行增高（竖屏 4 行 / 横屏 2 行），超出上限后转为内部滚动；
/// - 键盘右下角显示「发送」并拦截回车直接提交，粘贴多行文本自动拍平为空格；
/// - 中文拼音组词阶段（`markedTextRange != nil`）不提前截断，避免打断候选词。
@MainActor
final class DanmakuComposerTextView: UITextView {
    static let verticalInset: CGFloat = 9
    static let minimumControlHeight: CGFloat = 38

    let placeholderLabel: UILabel = {
        let label = UILabel()
        label.font = UIFont.preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .placeholderText
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.isUserInteractionEnabled = false
        label.isAccessibilityElement = false
        return label
    }()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        backgroundColor = .clear
        font = UIFont.preferredFont(forTextStyle: .subheadline)
        adjustsFontForContentSizeCategory = true
        textColor = .label
        returnKeyType = .send
        enablesReturnKeyAutomatically = true
        isScrollEnabled = false
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = true
        textContainerInset = UIEdgeInsets(
            top: Self.verticalInset,
            left: 0,
            bottom: Self.verticalInset,
            right: 0
        )
        self.textContainer.lineFragmentPadding = 0
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        addSubview(placeholderLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let lineHeight = ceil((font ?? UIFont.preferredFont(forTextStyle: .subheadline)).lineHeight)
        let availableWidth = max(0, bounds.width - textContainerInset.left - textContainerInset.right)
        placeholderLabel.frame = CGRect(
            x: textContainerInset.left,
            y: textContainerInset.top,
            width: availableWidth,
            height: lineHeight
        )
    }

    func updatePlaceholderVisibility() {
        placeholderLabel.isHidden = !(text ?? "").isEmpty || markedTextRange != nil
    }

    func measuredFittingHeight(forWidth width: CGFloat, maxLines: Int) -> (height: CGFloat, exceedsLimit: Bool) {
        let effectiveWidth = max(width, 40)
        let lineHeight = (font ?? UIFont.preferredFont(forTextStyle: .subheadline)).lineHeight
        let insetsHeight = textContainerInset.top + textContainerInset.bottom
        let minHeight = max(Self.minimumControlHeight, ceil(lineHeight + insetsHeight))
        let maxHeight = max(minHeight, ceil(lineHeight * CGFloat(max(1, maxLines)) + insetsHeight))
        let fitting = sizeThatFits(CGSize(width: effectiveWidth, height: .greatestFiniteMagnitude))
        let rawHeight = ceil(fitting.height)
        let clamped = min(max(rawHeight, minHeight), maxHeight)
        return (height: clamped, exceedsLimit: rawHeight > maxHeight + 1)
    }

    func syncScrollEnabled(forWidth width: CGFloat, maxLines: Int) {
        let widthToMeasure = width > 1 ? width : bounds.width
        guard widthToMeasure > 1 else { return }
        let metrics = measuredFittingHeight(forWidth: widthToMeasure, maxLines: maxLines)
        if isScrollEnabled != metrics.exceedsLimit {
            isScrollEnabled = metrics.exceedsLimit
            if !metrics.exceedsLimit {
                contentOffset = .zero
            }
        }
    }
}

struct DanmakuAutoGrowingTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let placeholder: String
    let maxLines: Int
    let maxLength: Int
    let isEditable: Bool
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> DanmakuComposerTextView {
        let textView = DanmakuComposerTextView()
        textView.delegate = context.coordinator
        textView.placeholderLabel.text = placeholder
        textView.text = text
        textView.isEditable = isEditable
        textView.accessibilityLabel = placeholder
        textView.accessibilityIdentifier = "video.detail.danmakuComposer.editor"
        textView.updatePlaceholderVisibility()
        return textView
    }

    func updateUIView(_ uiView: DanmakuComposerTextView, context: Context) {
        context.coordinator.parent = self
        uiView.placeholderLabel.text = placeholder
        uiView.isEditable = isEditable

        if uiView.markedTextRange == nil && uiView.text != text {
            uiView.text = text
            uiView.updatePlaceholderVisibility()
            if text.isEmpty {
                uiView.isScrollEnabled = false
                uiView.contentOffset = .zero
            } else {
                uiView.syncScrollEnabled(forWidth: uiView.bounds.width, maxLines: maxLines)
            }
            uiView.invalidateIntrinsicContentSize()
        } else {
            uiView.updatePlaceholderVisibility()
            uiView.syncScrollEnabled(forWidth: uiView.bounds.width, maxLines: maxLines)
        }

        if isFocused {
            if !uiView.isFirstResponder, uiView.isEditable {
                DispatchQueue.main.async {
                    guard uiView.window != nil, uiView.isEditable, !uiView.isFirstResponder else { return }
                    uiView.becomeFirstResponder()
                }
            }
        } else if uiView.isFirstResponder {
            DispatchQueue.main.async {
                guard uiView.isFirstResponder else { return }
                uiView.resignFirstResponder()
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: DanmakuComposerTextView, context: Context) -> CGSize? {
        let proposedWidth = proposal.width ?? uiView.bounds.width
        let resolvedWidth = proposedWidth > 1 ? proposedWidth : 240
        let metrics = uiView.measuredFittingHeight(forWidth: resolvedWidth, maxLines: maxLines)
        return CGSize(width: resolvedWidth, height: metrics.height)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: DanmakuAutoGrowingTextView

        init(parent: DanmakuAutoGrowingTextView) {
            self.parent = parent
        }

        static func sanitizedSingleLineText(_ raw: String) -> String {
            raw
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            guard !parent.isFocused else { return }
            DispatchQueue.main.async {
                self.parent.isFocused = true
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            guard parent.isFocused else { return }
            DispatchQueue.main.async {
                self.parent.isFocused = false
            }
        }

        func textView(
            _ textView: UITextView,
            shouldChangeTextIn range: NSRange,
            replacementText replacement: String
        ) -> Bool {
            // 键盘右下角「发送」触发直接提交，不插入换行。
            if replacement == "\n", textView.markedTextRange == nil {
                parent.onSubmit()
                return false
            }

            // 拼音/日文等输入法组词期间放行，避免打断候选词。
            if textView.markedTextRange != nil {
                return true
            }

            // 粘贴或外部输入带换行符时自动拍平为空格，并按剩余字数上限截断。
            let containsNewline = replacement.contains("\n") || replacement.contains("\r")
            let current = textView.text ?? ""
            guard let swiftRange = Range(range, in: current) else { return true }
            let sanitizedReplacement = containsNewline ? Self.sanitizedSingleLineText(replacement) : replacement
            let prefixCount = current[..<swiftRange.lowerBound].count
            let suffixCount = current[swiftRange.upperBound...].count
            let remainingBudget = max(0, parent.maxLength - prefixCount - suffixCount)

            if !containsNewline && sanitizedReplacement.count <= remainingBudget {
                return true
            }

            let clipped = String(sanitizedReplacement.prefix(remainingBudget))
            let updated = current.replacingCharacters(in: swiftRange, with: clipped)
            textView.text = updated
            let newCursorUTF16 = range.location + (clipped as NSString).length
            textView.selectedRange = NSRange(location: newCursorUTF16, length: 0)
            syncChangedText(textView)
            return false
        }

        func textViewDidChange(_ textView: UITextView) {
            syncChangedText(textView)
        }

        private func syncChangedText(_ textView: UITextView) {
            let composerView = textView as? DanmakuComposerTextView
            composerView?.updatePlaceholderVisibility()

            // 输入法处于组词态时不改写文本内容，但即时刷新高度以支持折行。
            if textView.markedTextRange != nil {
                composerView?.syncScrollEnabled(forWidth: textView.bounds.width, maxLines: parent.maxLines)
                textView.invalidateIntrinsicContentSize()
                return
            }

            var current = textView.text ?? ""
            let sanitized = Self.sanitizedSingleLineText(current)
            let limited = sanitized.count > parent.maxLength
                ? String(sanitized.prefix(parent.maxLength))
                : sanitized
            if limited != current {
                let previousLocation = textView.selectedRange.location
                current = limited
                textView.text = limited
                let clampedLocation = min(previousLocation, (limited as NSString).length)
                textView.selectedRange = NSRange(location: clampedLocation, length: 0)
                composerView?.updatePlaceholderVisibility()
            }

            composerView?.syncScrollEnabled(forWidth: textView.bounds.width, maxLines: parent.maxLines)
            textView.invalidateIntrinsicContentSize()

            if parent.text != current {
                parent.text = current
            }
        }
    }
}

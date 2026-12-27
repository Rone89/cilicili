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

private struct RepostComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFirstResponder: Bool
    let placeholder: String
    let placesCursorAtStartOnInitialFocus: Bool
    let pendingInsertCommand: (id: UUID, token: String)?
    let pendingDeleteCommandID: UUID?

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.font = UIFont.preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = .label
        textView.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        textView.textContainer.lineFragmentPadding = 0
        textView.keyboardDismissMode = .interactive
        textView.isScrollEnabled = true
        textView.accessibilityIdentifier = "dynamic.repost.editor"

        let placeholderLabel = UILabel()
        placeholderLabel.text = placeholder
        placeholderLabel.font = UIFont.preferredFont(forTextStyle: .body)
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.textColor = .tertiaryLabel
        placeholderLabel.numberOfLines = 0
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.isUserInteractionEnabled = false
        placeholderLabel.isAccessibilityElement = false
        textView.addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: 4),
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor),
            placeholderLabel.trailingAnchor.constraint(equalTo: textView.frameLayoutGuide.trailingAnchor),
        ])
        context.coordinator.placeholderLabel = placeholderLabel

        textView.text = text
        placeholderLabel.isHidden = !text.isEmpty
        if placesCursorAtStartOnInitialFocus, !text.isEmpty {
            textView.selectedRange = NSRange(location: 0, length: 0)
        }
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.parent = self
        if textView.text != text {
            let previousRange = textView.selectedRange
            textView.text = text
            let maxLoc = (text as NSString).length
            textView.selectedRange = NSRange(location: min(previousRange.location, maxLoc), length: 0)
        }
        context.coordinator.placeholderLabel?.isHidden = !text.isEmpty

        if let insert = pendingInsertCommand, context.coordinator.lastHandledInsertID != insert.id {
            context.coordinator.lastHandledInsertID = insert.id
            let result = RepostTextEditingHelper.insertToken(
                insert.token, in: textView.text ?? "", selectedRange: textView.selectedRange)
            textView.text = result.text
            textView.selectedRange = result.nextRange
            context.coordinator.placeholderLabel?.isHidden = !result.text.isEmpty
            let updatedText = result.text
            DispatchQueue.main.async {
                if self.text != updatedText { self.text = updatedText }
            }
        }

        if let deleteID = pendingDeleteCommandID, context.coordinator.lastHandledDeleteID != deleteID {
            context.coordinator.lastHandledDeleteID = deleteID
            let result = RepostTextEditingHelper.deleteBackward(
                in: textView.text ?? "", selectedRange: textView.selectedRange)
            textView.text = result.text
            textView.selectedRange = result.nextRange
            context.coordinator.placeholderLabel?.isHidden = !result.text.isEmpty
            let updatedText = result.text
            DispatchQueue.main.async {
                if self.text != updatedText { self.text = updatedText }
            }
        }

        if isFirstResponder, !textView.isFirstResponder, textView.window != nil {
            DispatchQueue.main.async {
                guard self.isFirstResponder, !textView.isFirstResponder, textView.window != nil else { return }
                textView.becomeFirstResponder()
                if self.placesCursorAtStartOnInitialFocus, !context.coordinator.didApplyInitialCursor {
                    context.coordinator.didApplyInitialCursor = true
                    textView.selectedRange = NSRange(location: 0, length: 0)
                }
            }
        } else if !isFirstResponder, textView.isFirstResponder {
            DispatchQueue.main.async {
                if !self.isFirstResponder, textView.isFirstResponder {
                    textView.resignFirstResponder()
                }
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RepostComposerTextView
        weak var placeholderLabel: UILabel?
        var lastHandledInsertID: UUID?
        var lastHandledDeleteID: UUID?
        var didApplyInitialCursor = false

        init(parent: RepostComposerTextView) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            let updated = textView.text ?? ""
            placeholderLabel?.isHidden = !updated.isEmpty
            if parent.text != updated {
                parent.text = updated
            }
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if parent.placesCursorAtStartOnInitialFocus, !didApplyInitialCursor {
                didApplyInitialCursor = true
                textView.selectedRange = NSRange(location: 0, length: 0)
            }
            if !parent.isFirstResponder {
                DispatchQueue.main.async { self.parent.isFirstResponder = true }
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFirstResponder {
                DispatchQueue.main.async { self.parent.isFirstResponder = false }
            }
        }
    }
}

struct DynamicRepostComposerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @EnvironmentObject private var dependencies: AppDependencies

    let target: BiliRepostTarget
    var onCompleted: ((DynamicRepostExecutionResult) -> Void)?

    @State private var draftText: String
    @State private var alsoComment = false
    @State private var isEditorFocused = true
    @State private var showsEmotePicker = false
    @State private var emotePackages: [CommentEmotePackageModel] = []
    @State private var selectedEmotePackageID: Int?
    @State private var isLoadingEmotes = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var pendingInsertCommand: (id: UUID, token: String)?
    @State private var pendingDeleteCommandID: UUID?

    private let placesCursorAtStart: Bool

    init(target: BiliRepostTarget, onCompleted: ((DynamicRepostExecutionResult) -> Void)? = nil) {
        self.target = target
        self.onCompleted = onCompleted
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

    private var helperHintText: String {
        if isOverLimit {
            return "超出 \(draftText.count - DynamicRepostComposerPolicy.maxCharacterCount) 字，请精简后再转发"
        }
        if draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "留空将按默认「转发动态」直接发布"
        }
        if alsoComment && canToggleAlsoComment {
            return "转发成功后将同步发表为一条评论"
        }
        return target.canComment ? "支持插入表情或勾选同时评论" : "支持插入表情"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    if let errorMessage, !errorMessage.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(errorMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button {
                                self.errorMessage = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("关闭错误提示")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            Color.orange.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    VStack(spacing: 6) {
                        RepostComposerTextView(
                            text: $draftText,
                            isFirstResponder: $isEditorFocused,
                            placeholder: "说说分享心得…（留空也可直接转发）",
                            placesCursorAtStartOnInitialFocus: placesCursorAtStart,
                            pendingInsertCommand: pendingInsertCommand,
                            pendingDeleteCommandID: pendingDeleteCommandID
                        )
                        .frame(minHeight: 96, maxHeight: showsEmotePicker ? 112 : 168)

                        HStack(spacing: 8) {
                            Text(helperHintText)
                                .font(.caption)
                                .foregroundStyle(isOverLimit ? Color.red : Color.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text("\(draftText.count) / \(DynamicRepostComposerPolicy.maxCharacterCount)")
                                .font(.caption.monospacedDigit().weight(isOverLimit ? .semibold : .regular))
                                .foregroundStyle(isOverLimit ? Color.red : Color.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    previewCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                toolbarRow
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                if showsEmotePicker {
                    Group {
                        if isLoadingEmotes && emotePackages.isEmpty {
                            ProgressView()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            DynamicInlineCommentEmotePicker(
                                packages: emotePackages,
                                selectedPackageID: selectedEmotePackageID,
                                onSelectPackage: { selectedEmotePackageID = $0 },
                                bottomSafeAreaInset: 8,
                                deleteButtonTrailingInset: 16,
                                onSelectEmote: { emote, _ in
                                    Haptics.light()
                                    pendingInsertCommand = (UUID(), emote.token)
                                },
                                onDelete: {
                                    Haptics.light()
                                    pendingDeleteCommandID = UUID()
                                }
                            )
                        }
                    }
                    .frame(height: 248)
                    .padding(.horizontal, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    Spacer(minLength: 0)
                }
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("转发到动态")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(isSubmitting)
                        .accessibilityIdentifier("dynamic.repost.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: submit) {
                        HStack(spacing: 6) {
                            if isSubmitting {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            }
                            Text(isSubmitting ? "转发中" : "转发")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 32)
                        .background(appTintFillColor, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting || isOverLimit)
                    .opacity((isSubmitting || isOverLimit) ? 0.5 : 1)
                    .accessibilityIdentifier("dynamic.repost.submit")
                }
            }
            .onChange(of: draftText) { _, newValue in
                if !DynamicRepostComposerPolicy.canEnableAlsoComment(target: target, rawText: newValue), alsoComment {
                    alsoComment = false
                }
            }
            .onChange(of: isEditorFocused) { _, focused in
                if focused, showsEmotePicker {
                    withAnimation(.snappy(duration: 0.22)) { showsEmotePicker = false }
                }
            }
            .task {
                await loadEmotePackagesIfNeeded()
            }
        }
        .presentationDetents(showsEmotePicker ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isSubmitting)
    }

    private var previewCard: some View {
        HStack(spacing: 10) {
            if let thumbnailURL = target.previewThumbnailURL {
                CachedRemoteImage(url: thumbnailURL, targetPixelSize: 160) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    previewFallbackThumbnail
                }
                .frame(width: 64, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                previewFallbackThumbnail
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(target.kindBadge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(appTintColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(appTintColor.opacity(0.12), in: Capsule(style: .continuous))
                    Text(target.previewAuthorLine)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(target.previewSummary)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(
            Color(.tertiarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dynamic.repost.preview")
    }

    private var previewFallbackThumbnail: some View {
        ZStack {
            Color(.secondarySystemFill)
            Image(systemName: target.kindBadge.contains("视频") ? "play.rectangle.fill" : "text.quote")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var toolbarRow: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.light()
                let nextOpen = !showsEmotePicker
                if nextOpen {
                    isEditorFocused = false
                    Task { await loadEmotePackagesIfNeeded() }
                } else {
                    isEditorFocused = true
                }
                withAnimation(.snappy(duration: 0.22)) {
                    showsEmotePicker = nextOpen
                }
            } label: {
                Image(systemName: showsEmotePicker ? "keyboard" : "face.smiling")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(showsEmotePicker ? appTintColor : Color.primary)
                    .frame(width: 44, height: 44)
                    .background(
                        showsEmotePicker ? appTintColor.opacity(0.14) : Color(.secondarySystemFill),
                        in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsEmotePicker ? "切换回键盘" : "打开表情面板")
            .accessibilityIdentifier("dynamic.repost.emoteToggle")

            if target.canComment {
                Button {
                    guard canToggleAlsoComment else {
                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                        errorMessage = "输入配文后才能勾选「同时评论」"
                        return
                    }
                    Haptics.light()
                    alsoComment.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: alsoComment ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(alsoComment ? appTintColor : Color.secondary)
                        Text("同时评论")
                            .font(.footnote.weight(alsoComment ? .semibold : .medium))
                            .foregroundStyle(alsoComment ? appTintColor : Color.primary)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 38)
                    .background(
                        alsoComment ? appTintColor.opacity(0.12) : Color(.secondarySystemGroupedBackground),
                        in: Capsule(style: .continuous))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                alsoComment ? appTintColor.opacity(0.45) : Color(.separator).opacity(0.35),
                                lineWidth: 0.7)
                    }
                }
                .buttonStyle(.plain)
                .opacity(canToggleAlsoComment ? 1 : 0.48)
                .accessibilityLabel("同时评论")
                .accessibilityValue(alsoComment ? "已开启" : "未开启")
                .accessibilityIdentifier("dynamic.repost.alsoComment")
            }

            Spacer(minLength: 8)

            if let shareURL = target.shareURL {
                ShareLink(item: shareURL, subject: Text(target.previewSummary)) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .background(Color(.secondarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("系统分享")
                .accessibilityIdentifier("dynamic.repost.systemShare")
            }
        }
    }

    private func loadEmotePackagesIfNeeded() async {
        guard emotePackages.isEmpty, !isLoadingEmotes else { return }
        isLoadingEmotes = true
        defer { isLoadingEmotes = false }
        if let loaded = try? await dependencies.api.fetchCommentEmotePackages(), !loaded.isEmpty {
            emotePackages = loaded
            selectedEmotePackageID = loaded.first?.id
        }
    }

    private func submit() {
        guard !isSubmitting, !isOverLimit else { return }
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

        Task { @MainActor in
            defer { isSubmitting = false }
            do {
                let result = try await dependencies.api.repostToDynamic(
                    target: target,
                    rawText: textSnapshot,
                    alsoComment: shouldAlsoComment
                )
                Haptics.success()
                onCompleted?(result)
                dismiss()
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                errorMessage = error.localizedDescription
            }
        }
    }
}

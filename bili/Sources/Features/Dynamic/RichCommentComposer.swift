import Combine
import PhotosUI
import SwiftUI
import UIKit

enum RichCommentDraftElement: Equatable, Sendable {
    case text(String)
    case emote(String)

    var displayString: String {
        switch self {
        case .text(let value):
            return value
        case .emote:
            return "\u{FFFC}"
        }
    }

    var serializedString: String {
        switch self {
        case .text(let value), .emote(let value):
            return value
        }
    }
}

struct RichCommentSelection: Equatable, Sendable {
    let location: Int
    let length: Int

    init(_ range: NSRange) {
        location = range.location
        length = range.length
    }

    var nsRange: NSRange {
        NSRange(location: location, length: length)
    }
}

struct RichCommentImageDraft: Identifiable, Equatable, Sendable {
    let id: UUID
    let sourceIdentifier: String?
    let data: Data

    init(id: UUID = UUID(), sourceIdentifier: String?, data: Data) {
        self.id = id
        self.sourceIdentifier = sourceIdentifier
        self.data = data
    }
}

struct RichCommentMentionSuggestion: Identifiable, Equatable, Sendable {
    let mid: Int
    let name: String
    let face: String?
    let roleLabel: String?

    var id: Int { mid }
}

struct RichCommentComposerExtras {
    let suggestedMentions: [RichCommentMentionSuggestion]
    let currentPlaybackSeconds: (@MainActor () -> TimeInterval?)?
    let captureVideoFrameJPEGData: (@MainActor () -> Data?)?

    init(
        suggestedMentions: [RichCommentMentionSuggestion] = [],
        currentPlaybackSeconds: (@MainActor () -> TimeInterval?)? = nil,
        captureVideoFrameJPEGData: (@MainActor () -> Data?)? = nil
    ) {
        self.suggestedMentions = suggestedMentions
        self.currentPlaybackSeconds = currentPlaybackSeconds
        self.captureVideoFrameJPEGData = captureVideoFrameJPEGData
    }

    static func suggestedAuthor(
        mid: Int?,
        name: String?,
        face: String?,
        roleLabel: String = "作者"
    ) -> RichCommentComposerExtras {
        guard let mid, mid > 0,
              let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmedName.isEmpty else {
            return RichCommentComposerExtras()
        }
        return RichCommentComposerExtras(
            suggestedMentions: [
                RichCommentMentionSuggestion(
                    mid: mid,
                    name: trimmedName,
                    face: face?.normalizedBiliURL(),
                    roleLabel: roleLabel
                )
            ]
        )
    }
}

struct RichCommentSubmissionMetadata: Equatable, Sendable {
    let atNameToMid: [String: Int]
    let syncToDynamic: Bool

    static let empty = RichCommentSubmissionMetadata(atNameToMid: [:], syncToDynamic: false)
}

struct RichCommentDraft: Equatable, Sendable {
    var elements: [RichCommentDraftElement]
    var selection: RichCommentSelection?
    var images: [RichCommentImageDraft]
    var replyTarget: DynamicCommentComposerTarget?
    var unavailableImageCount: Int
    var mentionedUsers: [String: Int]
    var syncToDynamic: Bool

    init(
        elements: [RichCommentDraftElement] = [],
        selection: RichCommentSelection? = nil,
        images: [RichCommentImageDraft] = [],
        replyTarget: DynamicCommentComposerTarget? = nil,
        unavailableImageCount: Int = 0,
        mentionedUsers: [String: Int] = [:],
        syncToDynamic: Bool = false
    ) {
        self.elements = Self.normalized(elements)
        self.selection = selection
        self.images = images
        self.replyTarget = replyTarget
        self.unavailableImageCount = max(0, unavailableImageCount)
        self.mentionedUsers = mentionedUsers
        self.syncToDynamic = syncToDynamic
    }

    var displayText: String {
        elements.map(\.displayString).joined()
    }

    /// Cursor movement is not a new draft, but text, attachments and reply changes are.
    @discardableResult
    mutating func clearIfMatchingSubmission(_ submitted: RichCommentDraft) -> Bool {
        guard elements == submitted.elements,
              images == submitted.images,
              replyTarget == submitted.replyTarget,
              unavailableImageCount == submitted.unavailableImageCount,
              mentionedUsers == submitted.mentionedUsers,
              syncToDynamic == submitted.syncToDynamic else { return false }
        self = RichCommentDraft()
        return true
    }


    var serializedMessage: String {
        elements.map(\.serializedString).joined()
    }

    var containsEmote: Bool {
        elements.contains {
            if case .emote = $0 { return true }
            return false
        }
    }

    var hasContent: Bool {
        !serializedMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || containsEmote
            || !images.isEmpty
            || unavailableImageCount > 0
    }

    var canSubmitWithCurrentAPI: Bool {
        !serializedMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func replacing(_ range: NSRange, with replacement: [RichCommentDraftElement]) -> RichCommentDraft {
        let displayLength = displayText.utf16.count
        let start = min(max(range.location, 0), displayLength)
        let end = min(max(start + max(range.length, 0), start), displayLength)
        var result = [RichCommentDraftElement]()
        var cursor = 0
        var didInsert = false

        for element in elements {
            let elementLength = element.displayString.utf16.count
            let elementStart = cursor
            let elementEnd = cursor + elementLength

            if end <= elementStart {
                if !didInsert {
                    Self.append(replacement, to: &result)
                    didInsert = true
                }
                Self.append(element, to: &result)
            } else if start >= elementEnd {
                Self.append(element, to: &result)
            } else {
                let localStart = max(start - elementStart, 0)
                let localEnd = min(end - elementStart, elementLength)
                if case .text(let value) = element {
                    let nsValue = value as NSString
                    if localStart > 0 {
                        Self.append(.text(nsValue.substring(with: NSRange(location: 0, length: localStart))), to: &result)
                    }
                    if !didInsert {
                        Self.append(replacement, to: &result)
                        didInsert = true
                    }
                    if localEnd < elementLength {
                        Self.append(
                            .text(nsValue.substring(from: localEnd)),
                            to: &result
                        )
                    }
                } else if !didInsert {
                    Self.append(replacement, to: &result)
                    didInsert = true
                }
            }
            cursor = elementEnd
        }

        if !didInsert {
            Self.append(replacement, to: &result)
        }

        var updated = self
        updated.elements = Self.normalized(result)
        return updated
    }

    func insertingText(_ text: String, at selection: RichCommentSelection?) -> RichCommentDraft {
        let range = selection?.nsRange ?? NSRange(location: displayText.utf16.count, length: 0)
        return replacing(range, with: text.isEmpty ? [] : [.text(text)])
    }

    func insertingMention(name: String, mid: Int) -> RichCommentDraft {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, mid > 0 else { return self }
        let insertion = insertingPaddedSnippet("@\(trimmed) ", leadingSpaceRequired: true)
        var updated = insertion
        updated.mentionedUsers[trimmed] = mid
        return updated
    }

    func insertingPlaybackTimestamp(seconds: Int) -> RichCommentDraft {
        let label = BiliCommentTimestampExtractor.formatSeconds(max(0, seconds))
        return insertingPaddedSnippet("\(label) ", leadingSpaceRequired: true)
    }

    private func insertingPaddedSnippet(_ snippet: String, leadingSpaceRequired: Bool) -> RichCommentDraft {
        let current = displayText
        let range = selection?.nsRange ?? NSRange(location: current.utf16.count, length: 0)
        let startLocation = min(max(range.location, 0), current.utf16.count)
        let needsLeadingSpace: Bool = {
            guard leadingSpaceRequired, startLocation > 0 else { return false }
            let prefix = (current as NSString).substring(with: NSRange(location: startLocation - 1, length: 1))
            return prefix != " " && prefix != "\n" && prefix != "\t"
        }()
        let textToInsert = needsLeadingSpace ? " \(snippet)" : snippet
        var updated = replacing(range, with: [.text(textToInsert)])
        updated.selection = RichCommentSelection(
            NSRange(location: startLocation + textToInsert.utf16.count, length: 0)
        )
        return updated
    }

    func resolvedAtNameToMid(in message: String) -> [String: Int] {
        mentionedUsers.filter { name, mid in
            mid > 0 && message.contains("@\(name)")
        }
    }

    private static func normalized(_ elements: [RichCommentDraftElement]) -> [RichCommentDraftElement] {
        var result = [RichCommentDraftElement]()
        append(elements, to: &result)
        return result
    }

    private static func append(_ elements: [RichCommentDraftElement], to result: inout [RichCommentDraftElement]) {
        elements.forEach { append($0, to: &result) }
    }

    private static func append(_ element: RichCommentDraftElement, to result: inout [RichCommentDraftElement]) {
        guard case .text(let value) = element,
              let last = result.last,
              case .text(let existing) = last
        else {
            result.append(element)
            return
        }
        result[result.count - 1] = .text(existing + value)
    }
}

/// Shared reference storage crosses the independent composer hosting controller.
/// Bindings capture this object, rather than a parent view's value-state snapshot.
@MainActor
final class RichCommentDraftStore: ObservableObject {
    @Published private var drafts: [String: RichCommentDraft] = [:]

    func binding(for target: DynamicCommentComposerTarget) -> Binding<RichCommentDraft> {
        Binding(
            get: { self.drafts[target.id] ?? RichCommentDraft(replyTarget: target) },
            set: { self.drafts[target.id] = $0 }
        )
    }
}

struct RichCommentComposerPresenter: UIViewControllerRepresentable {
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.commentLikeTarget) private var inheritedCommentTarget
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    @Binding var target: DynamicCommentComposerTarget?
    let draft: (DynamicCommentComposerTarget) -> Binding<RichCommentDraft>
    let api: BiliAPIClient
    let horizontalPadding: CGFloat?
    let contentTarget: CommentLikeTarget?
    let extras: RichCommentComposerExtras?
    let submit: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let submitWithMetadata: (
        (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
    )?

    init(
        target: Binding<DynamicCommentComposerTarget?>,
        draft: @escaping (DynamicCommentComposerTarget) -> Binding<RichCommentDraft>,
        api: BiliAPIClient,
        horizontalPadding: CGFloat? = nil,
        contentTarget: CommentLikeTarget? = nil,
        extras: RichCommentComposerExtras? = nil,
        submit: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
        submitWithMetadata: (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
        )? = nil
    ) {
        self._target = target
        self.draft = draft
        self.api = api
        self.horizontalPadding = horizontalPadding
        self.contentTarget = contentTarget
        self.extras = extras
        self.submit = submit
        self.submitWithMetadata = submitWithMetadata
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> PresenterViewController {
        let controller = PresenterViewController()
        controller.view.backgroundColor = .clear
        controller.view.isOpaque = false
        return controller
    }

    func updateUIViewController(
        _ controller: PresenterViewController,
        context: Context
    ) {
        context.coordinator.update(
            target: target,
            colorScheme: appContentColorScheme ?? inheritedColorScheme,
            draft: draft,
            api: api,
            horizontalPadding: horizontalPadding,
            contentTarget: contentTarget ?? inheritedCommentTarget,
            extras: extras,
            submit: submit,
            submitWithMetadata: submitWithMetadata,
            presenter: controller,
            targetBinding: $target,
            splitColumnOverlay: splitColumnOverlay
        )
    }

    static func dismantleUIViewController(_ uiViewController: PresenterViewController, coordinator: Coordinator) {
        coordinator.dismantle()
    }

    final class PresenterViewController: UIViewController {}

    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        private weak var presentedController: UIHostingController<AnyView>?
        private var presentedTargetID: String?
        private var pendingPresentationTask: Task<Void, Never>?
        private weak var activeSplitOverlay: VideoDetailSplitColumnOverlayController?

        func dismantle() {
            let ownerID = ObjectIdentifier(self)
            activeSplitOverlay?.dismissInlineComposerIfOwned(by: ownerID)
            activeSplitOverlay = nil
            pendingPresentationTask?.cancel()
            pendingPresentationTask = nil
        }

        func update(
            target: DynamicCommentComposerTarget?,
            colorScheme: ColorScheme,
            draft: @escaping (DynamicCommentComposerTarget) -> Binding<RichCommentDraft>,
            api: BiliAPIClient,
            horizontalPadding: CGFloat?,
            contentTarget: CommentLikeTarget?,
            extras: RichCommentComposerExtras?,
            submit: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
            submitWithMetadata: (
                (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
            )?,
            presenter: UIViewController,
            targetBinding: Binding<DynamicCommentComposerTarget?>,
            splitColumnOverlay: VideoDetailSplitColumnOverlayController?
        ) {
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
                guard let presentedController else { return }
                self.presentedController = nil
                presentedTargetID = nil
                if presentedController.presentingViewController != nil
                    || presentedController.isBeingPresented {
                    presentedController.dismiss(animated: true)
                }
                return
            }

            let rootView = AnyView(
                RichCommentComposerPresentationView(
                    onBackgroundTap: {
                        targetBinding.wrappedValue = nil
                    }
                ) {
                    ScopedRichCommentComposerView(
                        sessionStore: api.sessionStore,
                        libraryStore: api.libraryStore,
                        localDraft: draft(target),
                        target: target,
                        contentTarget: contentTarget,
                        api: api,
                        horizontalPadding: horizontalPadding ?? 20,
                        extras: extras,
                        submit: submit,
                        submitWithMetadata: submitWithMetadata,
                        onDismiss: {
                            targetBinding.wrappedValue = nil
                        }
                    )
                }
                .environment(\.colorScheme, colorScheme)
                .environment(\.appContentColorScheme, colorScheme)
                .preferredColorScheme(colorScheme)
            )

            if let splitColumnOverlay, splitColumnOverlay.isSplitColumnMode {
                // In landscape two-column split, host the composer strictly inside
                // the right-hand detail/comments column without covering the video.
                if let presentedController {
                    self.presentedController = nil
                    presentedTargetID = nil
                    if presentedController.presentingViewController != nil
                        || presentedController.isBeingPresented {
                        presentedController.dismiss(animated: false)
                    }
                }
                activeSplitOverlay = splitColumnOverlay
                let targetID = target.id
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
                presentedTargetID = target.id
                presentedController.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
                presentedController.rootView = rootView
                return
            }

            let host = UIHostingController(rootView: rootView)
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

        private func presentWhenAvailable(
            _ host: UIHostingController<AnyView>,
            from presenter: UIViewController
        ) {
            pendingPresentationTask?.cancel()
            pendingPresentationTask = Task { @MainActor [weak self, weak presenter] in
                guard let self else { return }
                while !Task.isCancelled {
                    guard let presenter,
                          self.presentedController === host
                    else { return }

                    let root = Self.rootViewController(for: presenter)
                    if root.viewIfLoaded?.window != nil,
                       root.presentedViewController == nil,
                       root.transitionCoordinator == nil,
                       !root.isBeingPresented,
                       !root.isBeingDismissed {
                        root.present(host, animated: false) {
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

        private static func rootViewController(for presenter: UIViewController) -> UIViewController {
            var root = presenter
            while let parent = root.parent {
                root = parent
            }
            return root
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            pendingPresentationTask?.cancel()
            pendingPresentationTask = nil
            presentedController = nil
            presentedTargetID = nil
        }
    }
}

private struct RichCommentComposerPresentationView<Content: View>: View {
    let onBackgroundTap: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onBackgroundTap)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

enum RichCommentInputMode: Equatable {
    case keyboard
    case emotes
}

private extension NSAttributedString.Key {
    static let richCommentEmoteToken = NSAttributedString.Key("cc.bili.richCommentEmoteToken")
}

struct RichCommentTextView: UIViewRepresentable {
    @Binding var draft: RichCommentDraft
    @Binding var isFocused: Bool
    let inputMode: RichCommentInputMode
    let inputViewHeight: CGFloat
    let emotes: [BiliInlineEmote]
    var emotePackages: [CommentEmotePackageModel] = []
    let dynamicTypeSize: DynamicTypeSize
    var deleteButtonTrailingInset: CGFloat = 34
    let onFocusChange: (Bool) -> Void
    let onEditorTap: () -> Void
    let onHeightChange: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            draft: $draft,
            onFocusChange: onFocusChange,
            onHeightChange: onHeightChange
        )
    }

    func makeUIView(context: Context) -> RichCommentUIKitTextView {
        let textView = RichCommentUIKitTextView()
        textView.delegate = context.coordinator
        textView.onTap = onEditorTap
        textView.updateTypingAttributes()
        context.coordinator.applyIfNeeded(draft: draft, to: textView, emotes: emotes)
        textView.configureInputView(
            mode: inputMode,
            height: inputViewHeight,
            emotes: emotes,
            packages: emotePackages,
            deleteButtonTrailingInset: deleteButtonTrailingInset
        )
        textView.setFocused(isFocused)
        return textView
    }

    func updateUIView(_ textView: RichCommentUIKitTextView, context: Context) {
        context.coordinator.updateDraftBinding($draft)
        context.coordinator.onFocusChange = onFocusChange
        context.coordinator.onHeightChange = onHeightChange
        textView.onTap = onEditorTap
        textView.font = .preferredFont(forTextStyle: .body)
        textView.updateTypingAttributes()
        textView.configureInputView(
            mode: inputMode,
            height: inputViewHeight,
            emotes: emotes,
            packages: emotePackages,
            deleteButtonTrailingInset: deleteButtonTrailingInset
        )
        context.coordinator.applyIfNeeded(draft: draft, to: textView, emotes: emotes)
        textView.setFocused(isFocused)
        textView.reportHeightIfNeeded()
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var draft: RichCommentDraft
        var onFocusChange: (Bool) -> Void
        var onHeightChange: (CGFloat) -> Void
        private var isApplyingDraft = false
        private var renderedElements: [RichCommentDraftElement] = []
        private var renderedFontPointSize: CGFloat?
        private var imageTask: Task<Void, Never>?

        init(
            draft: Binding<RichCommentDraft>,
            onFocusChange: @escaping (Bool) -> Void,
            onHeightChange: @escaping (CGFloat) -> Void
        ) {
            _draft = draft
            self.onFocusChange = onFocusChange
            self.onHeightChange = onHeightChange
        }

        deinit {
            imageTask?.cancel()
        }

        func updateDraftBinding(_ binding: Binding<RichCommentDraft>) {
            _draft = binding
        }

        func applyIfNeeded(
            draft: RichCommentDraft,
            to textView: RichCommentUIKitTextView,
            emotes: [BiliInlineEmote]
        ) {
            // UIKit can commit another keystroke after SwiftUI captured this
            // render value. Only the current binding may replace editor text.
            guard draft == self.draft, textView.markedTextRange == nil else { return }
            // UITextView can notify a selection/layout change before didChange
            // publishes the new characters. An unchanged model is not an external
            // edit and must not replace that in-flight native buffer.
            if draft.elements == renderedElements,
               textView.text != draft.displayText { return }
            let font = textView.font ?? UIFont.preferredFont(forTextStyle: .body)
            let effectiveDraft = draft

            let shouldReplaceText = renderedElements != effectiveDraft.elements
                || textView.text != effectiveDraft.displayText
                || renderedFontPointSize != font.pointSize
            if shouldReplaceText {
                isApplyingDraft = true
                textView.attributedText = Self.attributedString(
                    for: effectiveDraft.elements,
                    font: font,
                    emotes: emotes
                )
                let selection = effectiveDraft.selection?.nsRange
                    ?? NSRange(location: textView.text.utf16.count, length: 0)
                textView.selectedRange = Self.clamped(selection, to: textView.text.utf16.count)
                isApplyingDraft = false
                renderedElements = effectiveDraft.elements
                renderedFontPointSize = font.pointSize
                loadMissingImages(in: textView, elements: effectiveDraft.elements, emotes: emotes)
            } else if let selection = effectiveDraft.selection?.nsRange,
                      textView.selectedRange != selection {
                isApplyingDraft = true
                textView.selectedRange = Self.clamped(selection, to: textView.text.utf16.count)
                isApplyingDraft = false
            }
        }

        func textView(
            _ textView: UITextView,
            shouldChangeTextIn range: NSRange,
            replacementText text: String
        ) -> Bool {
            guard !isApplyingDraft,
                  let richTextView = textView as? RichCommentUIKitTextView
            else { return false }

            // Let UITextView own marked text. Returning false here interrupts the
            // IME composition buffer, so pinyin is committed as Latin characters.
            if text.isEmpty,
               range.length == 0,
               range.location > 0,
               isEmoteAttachment(at: range.location - 1, in: richTextView) {
                deleteBackward(in: richTextView)
                return false
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isApplyingDraft,
                  textView.markedTextRange == nil,
                  let richTextView = textView as? RichCommentUIKitTextView
            else { return }

            let elements = Self.elements(from: richTextView.attributedText)
            var updatedDraft = draft
            updatedDraft.elements = elements
            updatedDraft.selection = RichCommentSelection(richTextView.selectedRange)
            renderedElements = elements
            renderedFontPointSize = richTextView.font?.pointSize
            if updatedDraft != draft {
                draft = updatedDraft
            }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isApplyingDraft, textView.markedTextRange == nil,
                  textView.text == renderedElements.map({ $0.displayString }).joined()
            else { return }
            let selection = RichCommentSelection(textView.selectedRange)
            if draft.selection != selection {
                draft.selection = selection
            }
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            DispatchQueue.main.async { [weak self] in
                self?.onFocusChange(true)
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            DispatchQueue.main.async { [weak self] in
                self?.onFocusChange(false)
            }
        }

        func insertEmote(_ token: String, into textView: RichCommentUIKitTextView) {
            guard let emote = textView.availableEmotes.first(where: { $0.token == token }) else { return }
            let range = draft.selection?.nsRange
                ?? textView.selectedRange
            applyReplacement(
                range,
                with: [.emote(emote.token)],
                selectionLocation: range.location + 1,
                to: textView
            )
            textView.becomeFirstResponder()
        }

        func insertPlainText(_ text: String, into textView: RichCommentUIKitTextView) {
            guard !text.isEmpty else { return }
            let range = draft.selection?.nsRange
                ?? textView.selectedRange
            applyReplacement(
                range,
                with: [.text(text)],
                selectionLocation: range.location + text.utf16.count,
                to: textView
            )
            textView.becomeFirstResponder()
        }

        func deleteBackward(in textView: RichCommentUIKitTextView) {
            let selection = textView.selectedRange
            guard selection.length > 0 || selection.location > 0 else { return }

            let range: NSRange
            if selection.length > 0 {
                range = selection
            } else {
                range = (textView.text as NSString).rangeOfComposedCharacterSequence(
                    at: selection.location - 1
                )
            }
            applyReplacement(range, with: [], selectionLocation: range.location, to: textView)
            textView.becomeFirstResponder()
        }

        func reportHeight(_ height: CGFloat) {
            onHeightChange(height)
        }

        private func applyReplacement(
            _ range: NSRange,
            with replacement: [RichCommentDraftElement],
            selectionLocation: Int,
            to textView: RichCommentUIKitTextView
        ) {
            var updatedDraft = draft.replacing(range, with: replacement)
            updatedDraft.selection = RichCommentSelection(NSRange(location: selectionLocation, length: 0))
            draft = updatedDraft
            applyIfNeeded(draft: updatedDraft, to: textView, emotes: textView.availableEmotes)
        }

        private func isEmoteAttachment(at location: Int, in textView: RichCommentUIKitTextView) -> Bool {
            guard location >= 0, location < textView.attributedText.length else { return false }
            guard textView.attributedText.attribute(
                .attachment,
                at: location,
                effectiveRange: nil
            ) is NSTextAttachment else { return false }
            return textView.attributedText.attribute(
                .richCommentEmoteToken,
                at: location,
                effectiveRange: nil
            ) as? String != nil
        }

        private static func elements(from attributedText: NSAttributedString) -> [RichCommentDraftElement] {
            guard attributedText.length > 0 else { return [] }

            var elements = [RichCommentDraftElement]()
            attributedText.enumerateAttributes(
                in: NSRange(location: 0, length: attributedText.length)
            ) { attributes, range, _ in
                if let token = attributes[.richCommentEmoteToken] as? String {
                    elements.append(.emote(token))
                } else {
                    let text = attributedText.attributedSubstring(from: range).string
                    if !text.isEmpty {
                        elements.append(.text(text))
                    }
                }
            }
            return RichCommentDraft(elements: elements).elements
        }

        private func loadMissingImages(
            in textView: RichCommentUIKitTextView,
            elements: [RichCommentDraftElement],
            emotes: [BiliInlineEmote]
        ) {
            imageTask?.cancel()
            let missing = elements.compactMap { element -> (String, URL)? in
                guard case .emote(let token) = element,
                      let emote = emotes.first(where: { $0.token == token }),
                      let urlString = emote.displayURL,
                      let url = URL(string: urlString),
                      BiliEmoteImageStore.shared.cachedImage(for: url) == nil
                else { return nil }
                return (token, url)
            }
            guard !missing.isEmpty else { return }

            imageTask = Task { @MainActor [weak self, weak textView] in
                for (token, url) in missing {
                    guard !Task.isCancelled,
                          let image = await BiliEmoteImageStore.shared.image(for: url),
                          let self,
                          let textView
                    else { return }
                    self.updateAttachmentImage(image, token: token, in: textView)
                }
            }
        }

        private func updateAttachmentImage(_ image: UIImage, token: String, in textView: RichCommentUIKitTextView) {
            let range = NSRange(location: 0, length: textView.attributedText.length)
            textView.textStorage.enumerateAttribute(
                .richCommentEmoteToken,
                in: range
            ) { value, attributeRange, _ in
                guard value as? String == token,
                      let attachment = textView.attributedText.attribute(
                        .attachment,
                        at: attributeRange.location,
                        effectiveRange: nil
                      ) as? NSTextAttachment
                else { return }
                attachment.image = image
                textView.layoutManager.invalidateLayout(forCharacterRange: attributeRange, actualCharacterRange: nil)
                textView.setNeedsDisplay()
            }
        }

        private static func attributedString(
            for elements: [RichCommentDraftElement],
            font: UIFont,
            emotes: [BiliInlineEmote]
        ) -> NSAttributedString {
            let result = NSMutableAttributedString()
            let baseAttributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor.label
            ]
            for element in elements {
                switch element {
                case .text(let text):
                    result.append(NSAttributedString(string: text, attributes: baseAttributes))
                case .emote(let token):
                    let emote = emotes.first(where: { $0.token == token })
                    let size = font.lineHeight
                    let ratio = (emote?.width ?? 1) / max(emote?.height ?? 1, 1)
                    let attachment = NSTextAttachment()
                    if let urlString = emote?.displayURL,
                       let url = URL(string: urlString),
                       let image = BiliEmoteImageStore.shared.cachedImage(for: url) {
                        attachment.image = image
                    } else {
                        attachment.image = BiliEmoteImageStore.shared.placeholderImage(size: size)
                    }
                    attachment.bounds = CGRect(
                        x: 0,
                        y: (font.capHeight - size) / 2,
                        width: max(size * ratio, size),
                        height: size
                    )
                    let attachmentLocation = result.length
                    result.append(NSAttributedString(attachment: attachment))
                    result.addAttributes(
                        [
                            .richCommentEmoteToken: token,
                            .font: font
                        ],
                        range: NSRange(location: attachmentLocation, length: 1)
                    )
                }
            }
            result.addAttribute(
                .paragraphStyle,
                value: NSParagraphStyle.default,
                range: NSRange(location: 0, length: result.length)
            )
            return result
        }

        private static func clamped(_ range: NSRange, to length: Int) -> NSRange {
            let location = min(max(range.location, 0), length)
            let available = max(length - location, 0)
            return NSRange(location: location, length: min(max(range.length, 0), available))
        }
    }
}

final class RichCommentUIKitTextView: UITextView {
    var onTap: (() -> Void)?
    var availableEmotes = [BiliInlineEmote]()

    private var emoteInputView: RichCommentEmoteInputView?
    private var inputMode: RichCommentInputMode = .keyboard
    private var wantsFocus = false
    private var lastInputViewHeight: CGFloat = 0
    private var reportedHeight: CGFloat = 0
    private var measuredKeyboardHeight: CGFloat = 0

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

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
        accessibilityLabel = "评论内容"
        accessibilityIdentifier = "dynamic.comment.composer.editor"
    }

    required init?(coder: NSCoder) {
        nil
    }

    func updateTypingAttributes() {
        typingAttributes = [
            .font: font ?? UIFont.preferredFont(forTextStyle: .body),
            .foregroundColor: textColor ?? UIColor.label
        ]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportHeightIfNeeded()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if window != nil {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(keyboardFrameChanged(_:)),
                name: UIResponder.keyboardDidChangeFrameNotification,
                object: nil
            )
        }
        setFocused(wantsFocus)
    }

    @objc private func keyboardFrameChanged(_ notification: Notification) {
        guard let window,
              let value = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue
        else { return }
        let screenFrame = value.cgRectValue
        let keyboardFrame = window.coordinateSpace.convert(
            screenFrame,
            from: window.screen.coordinateSpace
        )
        let height = max(0, window.bounds.maxY - keyboardFrame.minY)
        if height > 0 {
            measuredKeyboardHeight = max(measuredKeyboardHeight, height)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        wantsFocus = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onTap?()
            if !self.isFirstResponder {
                self.becomeFirstResponder()
            }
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
        emotes: [BiliInlineEmote],
        packages: [CommentEmotePackageModel] = [],
        deleteButtonTrailingInset: CGFloat = 34
    ) {
        availableEmotes = emotes
        let resolvedHeight = max(height, max(measuredKeyboardHeight, 216))
        var shouldReload = inputMode != mode
        if mode == .emotes {
            let inputView = emoteInputView ?? RichCommentEmoteInputView(
                frame: CGRect(x: 0, y: 0, width: max(bounds.width, 320), height: resolvedHeight),
                inputViewStyle: .keyboard
            )
            let resolvedPackages: [CommentEmotePackageModel]
            if !packages.isEmpty {
                resolvedPackages = packages
            } else if !emotes.isEmpty {
                resolvedPackages = [
                    CommentEmotePackageModel(
                        id: 0,
                        title: "默认",
                        iconURL: emotes.first?.displayURL,
                        type: 1,
                        emoteSizeTier: 1,
                        emotes: emotes
                    )
                ]
            } else {
                resolvedPackages = []
            }
            inputView.configure(
                height: resolvedHeight,
                packages: resolvedPackages,
                deleteButtonTrailingInset: deleteButtonTrailingInset,
                insertEmote: { [weak self] emote, isTextOnly in
                    guard let self,
                          let coordinator = self.delegate as? RichCommentTextView.Coordinator
                    else { return }
                    if isTextOnly || emote.displayURL == nil {
                        coordinator.insertPlainText(emote.token, into: self)
                    } else {
                        coordinator.insertEmote(emote.token, into: self)
                    }
                },
                deleteBackward: { [weak self] in
                    guard let self,
                          let coordinator = self.delegate as? RichCommentTextView.Coordinator
                    else { return }
                    coordinator.deleteBackward(in: self)
                }
            )
            emoteInputView = inputView
            self.inputView = inputView
            shouldReload = shouldReload || abs(lastInputViewHeight - resolvedHeight) > 0.5
            lastInputViewHeight = resolvedHeight
        } else {
            inputView = nil
        }
        inputMode = mode
        if shouldReload, isFirstResponder {
            reloadInputViews()
        }
    }

    func reportHeightIfNeeded() {
        let fittingSize = sizeThatFits(CGSize(width: max(bounds.width, 1), height: .greatestFiniteMagnitude))
        let height = min(max(fittingSize.height, 44), 132)
        guard abs(height - reportedHeight) > 0.5 else { return }
        reportedHeight = height
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let coordinator = self.delegate as? RichCommentTextView.Coordinator
            else { return }
            coordinator.reportHeight(height)
        }
    }
}

final class RichCommentEmoteInputView: UIInputView {
    private let hostingController = UIHostingController(rootView: AnyView(EmptyView()))
    private var panelHeight: CGFloat = 216
    private var bottomSafeAreaInset: CGFloat = 0
    private var currentPackages = [CommentEmotePackageModel]()
    private var selectedPackageID: Int?
    private var deleteButtonTrailingInset: CGFloat = 34
    private var insertEmote: ((BiliInlineEmote, Bool) -> Void)?
    private var deleteBackward: (() -> Void)?

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: panelHeight)
    }

    override init(frame: CGRect, inputViewStyle: UIInputView.Style) {
        super.init(frame: frame, inputViewStyle: inputViewStyle)
        allowsSelfSizing = true
        backgroundColor = .clear
        hostingController.view.backgroundColor = .clear
        hostingController.view.insetsLayoutMarginsFromSafeArea = false
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: panelHeight)
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        let inset = safeAreaInsets.bottom
        guard abs(bottomSafeAreaInset - inset) > 0.5 else { return }
        bottomSafeAreaInset = inset
        updatePickerRootView()
    }

    func configure(
        height: CGFloat,
        packages: [CommentEmotePackageModel],
        deleteButtonTrailingInset: CGFloat = 34,
        insertEmote: @escaping (BiliInlineEmote, Bool) -> Void,
        deleteBackward: @escaping () -> Void
    ) {
        if abs(panelHeight - height) > 0.5 {
            panelHeight = height
            invalidateIntrinsicContentSize()
        }
        currentPackages = packages
        if let selectedPackageID,
           !packages.contains(where: { $0.id == selectedPackageID }) {
            self.selectedPackageID = packages.first?.id
        } else if selectedPackageID == nil {
            selectedPackageID = packages.first?.id
        }
        self.deleteButtonTrailingInset = deleteButtonTrailingInset
        self.insertEmote = insertEmote
        self.deleteBackward = deleteBackward
        updatePickerRootView()
    }

    private func updatePickerRootView() {
        hostingController.rootView = AnyView(
            DynamicInlineCommentEmotePicker(
                packages: currentPackages,
                selectedPackageID: selectedPackageID,
                onSelectPackage: { [weak self] packageID in
                    guard let self, self.selectedPackageID != packageID else { return }
                    self.selectedPackageID = packageID
                    self.updatePickerRootView()
                },
                bottomSafeAreaInset: bottomSafeAreaInset,
                deleteButtonTrailingInset: deleteButtonTrailingInset,
                onSelectEmote: insertEmote ?? { _, _ in },
                onDelete: deleteBackward
            )
            .ignoresSafeArea(.container, edges: .bottom)
        )
    }
}

struct RichCommentAttachmentStrip: View {
    @Binding var images: [RichCommentImageDraft]
    let isUploading: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(images) { image in
                    ZStack(alignment: .topTrailing) {
                        if let uiImage = UIImage(data: image.data) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 68, height: 68)
                                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                        } else {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(.secondary.opacity(0.12))
                                .frame(width: 68, height: 68)
                        }

                        if isUploading {
                            ProgressView()
                                .controlSize(.small)
                                .padding(4)
                                .background(.regularMaterial, in: Circle())
                        } else {
                            Button {
                                images.removeAll { $0.id == image.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.65))
                                    .font(.body)
                            }
                            .buttonStyle(.plain)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                            .accessibilityLabel("移除图片")
                            .accessibilityIdentifier("dynamic.comment.composer.removeImage")
                        }
                    }
                    .accessibilityElement(children: .contain)
                }
            }
            .padding(.vertical, 2)
        }
        .frame(height: 72)
        .accessibilityIdentifier("dynamic.comment.composer.attachments")
    }
}

struct RichCommentComposerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Binding var draft: RichCommentDraft
    let target: DynamicCommentComposerTarget
    let api: BiliAPIClient
    let extras: RichCommentComposerExtras?
    let horizontalPadding: CGFloat
    let submit: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let submitWithMetadata: (
        (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
    )?
    let onDismiss: (() -> Void)?

    @State private var inputMode: RichCommentInputMode = .keyboard
    @State private var isEditorFocused = false
    @State private var editorHeight: CGFloat = 44
    @State private var emotePackages = [CommentEmotePackageModel]()
    @State private var emotes = [BiliInlineEmote]()
    @State private var selectedPhotos = [PhotosPickerItem]()
    @State private var pendingSelectedPhotos = [PhotosPickerItem]()
    @State private var showsPhotoPicker = false
    @State private var showsMentionPicker = false
    @State private var isLoadingImages = false
    @State private var isSubmitting = false
    @State private var keepsNewerDraftAfterSending = false
    @State private var photoLoadGeneration = UUID()
    @State private var errorMessage: String?
    @State private var photoLoadTask: Task<Void, Never>?
    @State private var submitTask: Task<Void, Never>?

    private enum Limits {
        static let maximumImageCount = 9
    }

    private enum ControlLayout {
        static let size: CGFloat = 32
    }

    init(
        draft: Binding<RichCommentDraft>,
        target: DynamicCommentComposerTarget,
        api: BiliAPIClient,
        extras: RichCommentComposerExtras? = nil,
        submit: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
        submitWithMetadata: (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
        )? = nil,
        horizontalPadding: CGFloat = 20,
        onDismiss: (() -> Void)? = nil
    ) {
        self._draft = draft
        self.target = target
        self.api = api
        self.extras = extras
        self.submit = submit
        self.submitWithMetadata = submitWithMetadata
        self.horizontalPadding = horizontalPadding
        self.onDismiss = onDismiss
    }

    private var canSend: Bool {
        draft.canSubmitWithCurrentAPI
            && draft.unavailableImageCount == 0
            && !isSubmitting
            && !isLoadingImages
    }

    private let resolvedInputViewHeight: CGFloat = 216

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if draft.unavailableImageCount > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("上次选择的 \(draft.unavailableImageCount) 张图片未恢复，请重新添加")
                        .font(.footnote)
                        .accessibilityIdentifier("comment.draft.missingImages")
                    Button {
                        draft.unavailableImageCount = 0
                    } label: {
                        Text(draft.images.isEmpty ? "仅保留文字" : "使用当前已选图片")
                            .font(.footnote)
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .accessibilityIdentifier("comment.draft.acknowledgeMissingImages")
                }
            }
            if keepsNewerDraftAfterSending {
                Text("评论已发送，后续修改已保留")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("dynamic.comment.composer.newerDraftPreserved")
            }
            if let authorName = target.authorName,
               !authorName.isEmpty {
                Label("回复 @\(authorName)", systemImage: "arrowshape.turn.up.left")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            RichCommentTextView(
                draft: $draft,
                isFocused: $isEditorFocused,
                inputMode: inputMode,
                inputViewHeight: resolvedInputViewHeight,
                emotes: emotes,
                emotePackages: emotePackages,
                dynamicTypeSize: dynamicTypeSize,
                deleteButtonTrailingInset: horizontalPadding + 14,
                onFocusChange: { isEditorFocused = $0 },
                onEditorTap: focusEditor,
                onHeightChange: { editorHeight = $0 }
            )
            .frame(height: min(max(editorHeight, 44), 132))
            .accessibilityIdentifier("dynamic.comment.composer.editor")

            if !draft.images.isEmpty {
                RichCommentAttachmentStrip(
                    images: $draft.images,
                    isUploading: isSubmitting
                )
            } else if isLoadingImages {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在读取图片")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("dynamic.comment.composer.imageLoading")
            }

            if draft.syncToDynamic {
                Label("将同步转发到动态", systemImage: "arrowshape.turn.up.forward.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(appTintColor)
            }

            HStack(spacing: 8) {
                Button(action: toggleEmotes) {
                    Image(systemName: inputMode == .emotes ? "keyboard" : "face.smiling")
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: ControlLayout.size, height: ControlLayout.size)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
                .accessibilityLabel(inputMode == .emotes ? "切换至系统键盘" : "选择表情")
                .accessibilityIdentifier("dynamic.comment.composer.emote")

                if target.rootID == nil {
                    Button {
                        showsPhotoPicker = true
                    } label: {
                        Image(systemName: "photo")
                            .frame(width: ControlLayout.size, height: ControlLayout.size)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .disabled(draft.images.count >= Limits.maximumImageCount || isSubmitting)
                    .accessibilityLabel("添加图片")
                    .accessibilityIdentifier("dynamic.comment.composer.photo")
                }

                Button {
                    isEditorFocused = false
                    showsMentionPicker = true
                } label: {
                    Image(systemName: "at")
                        .frame(width: ControlLayout.size, height: ControlLayout.size)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
                .disabled(isSubmitting)
                .accessibilityLabel("@用户")
                .accessibilityIdentifier("dynamic.comment.composer.mention")

                if let currentPlaybackSeconds = extras?.currentPlaybackSeconds {
                    Button {
                        let seconds = max(0, Int((currentPlaybackSeconds() ?? 0).rounded(.down)))
                        draft = draft.insertingPlaybackTimestamp(seconds: seconds)
                        focusEditor()
                    } label: {
                        Image(systemName: "clock")
                            .frame(width: ControlLayout.size, height: ControlLayout.size)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .disabled(isSubmitting)
                    .accessibilityLabel("插入当前播放时间")
                    .accessibilityIdentifier("dynamic.comment.composer.timestamp")
                }

                if target.rootID == nil, let captureFrame = extras?.captureVideoFrameJPEGData {
                    Button {
                        captureVideoFrame(using: captureFrame)
                    } label: {
                        Image(systemName: "camera.viewfinder")
                            .frame(width: ControlLayout.size, height: ControlLayout.size)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .disabled(draft.images.count >= Limits.maximumImageCount || isSubmitting)
                    .accessibilityLabel("截取当前视频画面")
                    .accessibilityIdentifier("dynamic.comment.composer.captureFrame")
                }

                Button {
                    draft.syncToDynamic.toggle()
                    Haptics.light()
                } label: {
                    Image(
                        systemName: draft.syncToDynamic
                            ? "arrowshape.turn.up.forward.fill"
                            : "arrowshape.turn.up.forward"
                    )
                    .foregroundStyle(draft.syncToDynamic ? appTintColor : .primary)
                    .frame(width: ControlLayout.size, height: ControlLayout.size)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
                .disabled(isSubmitting)
                .accessibilityLabel("同时转发到动态")
                .accessibilityValue(draft.syncToDynamic ? "已开启" : "已关闭")
                .accessibilityIdentifier("dynamic.comment.composer.syncToDynamic")

                Spacer(minLength: 0)

                Button(action: submitDraft) {
                    if isSubmitting {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: ControlLayout.size, height: ControlLayout.size)
                    } else {
                        Image(systemName: "paperplane.fill")
                            .frame(width: ControlLayout.size, height: ControlLayout.size)
                    }
                }
                .modifier(RichCommentSendButtonAppearance(isEnabled: canSend, tint: appTintColor))
                .controlSize(.small)
                .disabled(!canSend)
                .accessibilityLabel(isSubmitting ? "正在发送评论" : "发送评论")
                .accessibilityIdentifier("dynamic.comment.composer.send")
            }
            .font(.body)
            .foregroundStyle(.primary)
        }
        #if DEBUG
        .background {
            if ProcessInfo.processInfo.arguments.contains("commentAppearance") {
                CommentSheetAppearanceProbe(identifier: "comment.appearance.composerStyle")
                    .frame(width: 100, height: 20)
                    .allowsHitTesting(false)
            }
        }
        #endif
        .padding(14)
        .frame(maxWidth: .infinity)
        .biliGlassEffect(interactive: true, in: .rect(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 12)
        .presentationBackground(Color.clear)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isSubmitting)
        .task {
            if draft.replyTarget == nil {
                draft.replyTarget = target.authorName == nil ? nil : target
            }
            isEditorFocused = true
            let packages = (try? await api.fetchCommentEmotePackages()) ?? []
            emotePackages = packages
            emotes = packages
                .filter { !$0.isTextEmotePackage }
                .flatMap(\.emotes)
        }
        .onChange(of: selectedPhotos) { _, items in
            guard !items.isEmpty else { return }
            pendingSelectedPhotos = items
            if !showsPhotoPicker {
                processPendingPhotos()
            }
        }
        .onChange(of: showsPhotoPicker) { _, isPresented in
            guard !isPresented else { return }
            processPendingPhotos()
        }
        .photosPicker(
            isPresented: $showsPhotoPicker,
            selection: $selectedPhotos,
            maxSelectionCount: max(0, Limits.maximumImageCount - draft.images.count),
            matching: .images,
            preferredItemEncoding: .current
        )
        .sheet(isPresented: $showsMentionPicker, onDismiss: {
            focusEditor()
        }) {
            RichCommentMentionPickerSheet(
                api: api,
                suggestedUsers: resolvedSuggestedMentions,
                onSelect: { name, mid in
                    draft = draft.insertingMention(name: name, mid: mid)
                    showsMentionPicker = false
                }
            )
        }
        .onDisappear {
            photoLoadTask?.cancel()
            submitTask?.cancel()
            isEditorFocused = false
        }
        .alert("评论发送失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "请稍后重试")
        }
    }

    private func focusEditor() {
        guard !isSubmitting else { return }
        withOptionalAnimation {
            if inputMode != .keyboard {
                inputMode = .keyboard
            }
            isEditorFocused = true
        }
    }

    private func toggleEmotes() {
        guard !isSubmitting else { return }
        withOptionalAnimation {
            inputMode = inputMode == .emotes ? .keyboard : .emotes
            isEditorFocused = true
        }
    }

    private var resolvedSuggestedMentions: [RichCommentMentionSuggestion] {
        var result = [RichCommentMentionSuggestion]()
        var seenMIDs = Set<Int>()
        if let replyName = target.authorName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !replyName.isEmpty,
           let replyMID = target.authorMID,
           replyMID > 0,
           seenMIDs.insert(replyMID).inserted {
            result.append(
                RichCommentMentionSuggestion(
                    mid: replyMID,
                    name: replyName,
                    face: nil,
                    roleLabel: "回复对象"
                )
            )
        }
        for suggestion in extras?.suggestedMentions ?? [] where suggestion.mid > 0 {
            if seenMIDs.insert(suggestion.mid).inserted {
                result.append(suggestion)
            }
        }
        return result
    }

    private func captureVideoFrame(using captureFrame: @MainActor () -> Data?) {
        guard draft.images.count < Limits.maximumImageCount, !isSubmitting else { return }
        guard let jpegData = captureFrame(), !jpegData.isEmpty else {
            errorMessage = "当前暂无可截取的视频画面"
            return
        }
        var updatedDraft = draft
        updatedDraft.images.append(
            RichCommentImageDraft(sourceIdentifier: nil, data: jpegData)
        )
        draft = updatedDraft
        Haptics.light()
        focusEditor()
    }

    private func withOptionalAnimation(_ action: () -> Void) {
        if reduceMotion {
            action()
        } else {
            withAnimation(.smooth, action)
        }
    }

    private func loadSelectedPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        photoLoadTask?.cancel()
        let generation = UUID()
        photoLoadGeneration = generation
        let knownIdentifiers = Set(draft.images.compactMap(\.sourceIdentifier))
        let newItems = items.filter { item in
            guard let identifier = item.itemIdentifier else { return true }
            return !knownIdentifiers.contains(identifier)
        }
        guard !newItems.isEmpty else {
            isLoadingImages = false
            selectedPhotos = []
            return
        }

        isLoadingImages = true
        photoLoadTask = Task { @MainActor in
            defer {
                if generation == photoLoadGeneration {
                    isLoadingImages = false
                    selectedPhotos = []
                }
            }

            for item in newItems {
                guard !Task.isCancelled else { return }
                do {
                    let loadedData = try await item.loadTransferable(type: Data.self)
                    try Task.checkCancellation()
                    guard generation == photoLoadGeneration else { return }
                    guard let data = loadedData else {
                        errorMessage = "无法读取所选图片"
                        continue
                    }
                    let normalized = await Self.normalizedImageData(data)
                    try Task.checkCancellation()
                    guard generation == photoLoadGeneration else { return }
                    guard let normalizedData = normalized else {
                        errorMessage = "无法处理所选图片"
                        continue
                    }
                    guard draft.images.count < Limits.maximumImageCount else { return }
                    var updatedDraft = draft
                    updatedDraft.images.append(RichCommentImageDraft(
                        sourceIdentifier: item.itemIdentifier,
                        data: normalizedData
                    ))
                    draft = updatedDraft
                } catch is CancellationError {
                    return
                } catch {
                    guard generation == photoLoadGeneration else { return }
                    errorMessage = error.localizedDescription
                }
            }
            guard !Task.isCancelled, generation == photoLoadGeneration else { return }
            focusEditor()
        }
    }

    private func processPendingPhotos() {
        let items = pendingSelectedPhotos.isEmpty ? selectedPhotos : pendingSelectedPhotos
        guard !items.isEmpty else { return }
        pendingSelectedPhotos = []
        loadSelectedPhotos(items)
    }

    private static func normalizedImageData(_ data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                guard let image = UIImage(data: data) else { return nil }
                return image.jpegData(compressionQuality: 0.88) ?? data
            }
        }.value
    }

    private func submitDraft() {
        guard canSend else { return }
        let submittedDraft = draft
        let submissionTarget = submittedDraft.replyTarget ?? target
        let message = submittedDraft.serializedMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        isSubmitting = true
        keepsNewerDraftAfterSending = false
        errorMessage = nil
        submitTask = Task { @MainActor in
            defer { isSubmitting = false }
            do {
                var pictures = [DynamicCommentImage]()
                for image in submittedDraft.images {
                    try Task.checkCancellation()
                    pictures.append(try await api.uploadDynamicCommentImage(image.data))
                }
                try await Task.checkCancellation()
                let metadata = RichCommentSubmissionMetadata(
                    atNameToMid: submittedDraft.resolvedAtNameToMid(in: message),
                    syncToDynamic: submittedDraft.syncToDynamic
                )
                if let submitWithMetadata {
                    try await submitWithMetadata(
                        submissionTarget,
                        message,
                        pictures.isEmpty ? nil : pictures,
                        metadata
                    )
                } else {
                    try await submit(submissionTarget, message, pictures.isEmpty ? nil : pictures)
                }
                try Task.checkCancellation()
                var currentDraft = draft
                Haptics.success()
                if currentDraft.clearIfMatchingSubmission(submittedDraft) {
                    draft = currentDraft
                    isEditorFocused = false
                    if let onDismiss {
                        onDismiss()
                    } else {
                        dismiss()
                    }
                } else {
                    keepsNewerDraftAfterSending = true
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct RichCommentMentionPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let api: BiliAPIClient
    let suggestedUsers: [RichCommentMentionSuggestion]
    let onSelect: (String, Int) -> Void

    @State private var query = ""
    @State private var results: [SearchUserItem] = []
    @State private var isSearching = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if trimmedQuery.isEmpty {
                    if !suggestedUsers.isEmpty {
                        Section("相关用户") {
                            ForEach(suggestedUsers) { user in
                                Button {
                                    onSelect(user.name, user.mid)
                                } label: {
                                    HStack(spacing: 10) {
                                        if let face = user.face, let url = URL(string: face) {
                                            CachedRemoteImage(url: url, targetPixelSize: 64) { image in
                                                image.resizable().scaledToFill()
                                            } placeholder: {
                                                Circle().fill(Color.secondary.opacity(0.2))
                                            }
                                            .frame(width: 32, height: 32)
                                            .clipShape(Circle())
                                        }
                                        Text(user.name)
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        if let role = user.roleLabel {
                                            Text(role)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Section {
                        Text("输入用户名关键词可搜索任意 B 站用户并插入 @提及。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else if isSearching && results.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if results.isEmpty {
                    Text("没有找到匹配的用户")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(results) { user in
                        Button {
                            onSelect(user.name, user.mid)
                        } label: {
                            HStack(spacing: 10) {
                                if let url = user.face.flatMap({ URL(string: $0.normalizedBiliURL()) }) {
                                    CachedRemoteImage(url: url, targetPixelSize: 64) { image in
                                        image.resizable().scaledToFill()
                                    } placeholder: {
                                        Circle().fill(Color.secondary.opacity(0.2))
                                    }
                                    .frame(width: 32, height: 32)
                                    .clipShape(Circle())
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(user.name)
                                        .foregroundStyle(.primary)
                                    if let fans = user.fans {
                                        Text("粉丝 \(BiliFormatters.compactCount(fans))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("@提及用户")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索用户名")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") {
                        dismiss()
                    }
                }
            }
            .task(id: trimmedQuery) {
                await performSearch()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor
    private func performSearch() async {
        let keyword = trimmedQuery
        guard !keyword.isEmpty else {
            results = []
            errorMessage = nil
            isSearching = false
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled, trimmedQuery == keyword else { return }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }
        do {
            results = try await api.searchUsers(keyword: keyword)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct RichCommentSendButtonAppearance: ViewModifier {
    let isEnabled: Bool
    let tint: Color

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .tint(tint)
                .foregroundStyle(.white)
        } else {
            content
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .foregroundStyle(.primary)
        }
    }
}

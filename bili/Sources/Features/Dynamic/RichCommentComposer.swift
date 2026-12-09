import Combine
import PhotosUI
import SwiftUI
import UIKit

// MARK: - Composer Target & Inline Emote Picker

nonisolated enum RichCommentComposerTouchPolicy {
    static let minimumToolControlSide: CGFloat = 44
    static let minimumCloseButtonHeight: CGFloat = 44
}

struct DynamicCommentComposerTarget: Identifiable, Equatable, Sendable {
    let rootID, parentID: Int?
    let authorName: String?
    let authorMID: Int?
    let previewText: String?
    init(
        rootID: Int?,
        parentID: Int?,
        authorName: String?,
        authorMID: Int? = nil,
        previewText: String? = nil
    ) {
        self.rootID = rootID
        self.parentID = parentID
        self.authorName = authorName
        self.authorMID = authorMID
        let normalizedPreview = previewText?
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.previewText = (normalizedPreview?.isEmpty == false) ? normalizedPreview : nil
    }
    static func == (lhs: DynamicCommentComposerTarget, rhs: DynamicCommentComposerTarget) -> Bool {
        lhs.rootID == rhs.rootID
            && lhs.parentID == rhs.parentID
            && lhs.authorName == rhs.authorName
            && lhs.authorMID == rhs.authorMID
    }
    static let dynamic = DynamicCommentComposerTarget(rootID: nil, parentID: nil, authorName: nil, authorMID: nil)
    static func reply(root: Comment, parent: Comment) -> DynamicCommentComposerTarget {
        DynamicCommentComposerTarget(
            rootID: root.rpid,
            parentID: parent.rpid,
            authorName: parent.member?.uname,
            authorMID: parent.member?.mid?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty.flatMap(Int.init),
            previewText: parent.content?.message
        )
    }
    var id: String {
        guard let rootID, let parentID else { return "dynamic" }
        return "reply:\(rootID):\(parentID)"
    }
    var title: String {
        if let authorName = authorName?.trimmingCharacters(in: .whitespacesAndNewlines), !authorName.isEmpty {
            return "回复 @\(authorName)"
        }
        return "发表评论"
    }
    var prompt: String {
        if let authorName = authorName?.trimmingCharacters(in: .whitespacesAndNewlines), !authorName.isEmpty {
            return "回复 @\(authorName)…"
        }
        return "发一条友善的评论…"
    }
}

nonisolated struct RichCommentComposerLayoutMetrics: Equatable, Sendable {
    let cardWidth: CGFloat
    let leadingMargin: CGFloat
    let trailingMargin: CGFloat
    let verticalOuterPadding: CGFloat
    let cardInnerPadding: CGFloat
    let cardCornerRadius: CGFloat
    let restingEditorMinHeight: CGFloat
    let maxEditorHeight: CGFloat

    var deleteButtonTrailingInset: CGFloat {
        trailingMargin + cardInnerPadding
    }
}

nonisolated enum RichCommentComposerLayoutPolicy {
    static let toolbarIconDimension: CGFloat = 34

    static func resolve(
        containerSize: CGSize,
        safeAreaInsets: EdgeInsets = EdgeInsets(),
        isDuoDisplay: Bool = false,
        availableAboveKeyboardHeight: CGFloat? = nil,
        minimumTopY: CGFloat = 0
    ) -> RichCommentComposerLayoutMetrics {
        let totalWidth = max(containerSize.width, 320)
        let totalHeight = max(containerSize.height, 320)
        // Compact non-Duo phone landscape respects hardware sensor/Dynamic Island horizontal safe areas;
        // iPhone portrait, Duo folded cover, Duo unfolded inner display, and iPad center over the full keyboard width.
        let isCompactPhoneLandscape = !isDuoDisplay && totalWidth > totalHeight && totalHeight < 450
        let safeLeading = isCompactPhoneLandscape ? max(safeAreaInsets.leading, 0) : 0
        let safeTrailing = isCompactPhoneLandscape ? max(safeAreaInsets.trailing, 0) : 0
        let usableWidth = max(totalWidth - safeLeading - safeTrailing, 280)

        let minSideMargin: CGFloat
        let maxReadableCardWidth: CGFloat
        if usableWidth >= 1100 {
            minSideMargin = 24
            maxReadableCardWidth = 600
        } else if usableWidth >= 600 {
            minSideMargin = 20
            maxReadableCardWidth = 560
        } else if usableWidth >= 450 {
            // Duo folded outer cover (~480-530pt)
            minSideMargin = 14
            maxReadableCardWidth = 540
        } else {
            // Standard iPhone portrait (375-440pt)
            minSideMargin = 12
            maxReadableCardWidth = 520
        }

        let cardWidth = min(max(usableWidth - minSideMargin * 2, 260), maxReadableCardWidth).rounded(.down)
        let extraSpace = max(usableWidth - cardWidth, 0)
        let leadingWithinUsable = (extraSpace / 2).rounded(.down)
        let trailingWithinUsable = max(extraSpace - leadingWithinUsable, 0)

        let leadingMargin = safeLeading + leadingWithinUsable
        let trailingMargin = safeTrailing + trailingWithinUsable

        let isShortHeight = totalHeight < 450
        let baseRestingEditorMinHeight: CGFloat = isShortHeight ? 54 : 72
        let baseMaxEditorHeight: CGFloat = isShortHeight ? 96 : 144
        let cardCornerRadius: CGFloat = usableWidth >= 500 ? 24 : 22
        var cardInnerPadding: CGFloat = 14
        var verticalOuterPadding: CGFloat = isShortHeight ? 6 : 10
        var restingEditorMinHeight = baseRestingEditorMinHeight
        var maxEditorHeight = baseMaxEditorHeight

        if minimumTopY > 0 {
            let aboveKeyboard = max(availableAboveKeyboardHeight ?? totalHeight, 160)
            let availableBelowVideo = aboveKeyboard - minimumTopY
            if availableBelowVideo < 290 {
                if availableBelowVideo < 190 {
                    verticalOuterPadding = 6
                    cardInnerPadding = 12
                }
                let chromeOverhead: CGFloat = availableBelowVideo < 190 ? 96 : 124
                let cappedMaxEditor = max(42, (availableBelowVideo - chromeOverhead).rounded(.down))
                maxEditorHeight = min(baseMaxEditorHeight, cappedMaxEditor)
                restingEditorMinHeight = min(baseRestingEditorMinHeight, maxEditorHeight)
            }
        }

        return RichCommentComposerLayoutMetrics(
            cardWidth: cardWidth,
            leadingMargin: leadingMargin,
            trailingMargin: trailingMargin,
            verticalOuterPadding: verticalOuterPadding,
            cardInnerPadding: cardInnerPadding,
            cardCornerRadius: cardCornerRadius,
            restingEditorMinHeight: restingEditorMinHeight,
            maxEditorHeight: maxEditorHeight
        )
    }
}

nonisolated enum RichCommentEmoteGridPolicy {
    static let packageTabMinHeight: CGFloat = 44
    static func columnCount(isTextPackage: Bool, isLargePackage: Bool, isAccessibilitySize: Bool) -> Int {
        if isTextPackage { return isAccessibilitySize ? 2 : 4 }
        if isLargePackage { return isAccessibilitySize ? 3 : 5 }
        return isAccessibilitySize ? 5 : 7
    }
}

struct DynamicInlineCommentEmotePicker: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let packages: [CommentEmotePackageModel]
    let selectedPackageID: Int?
    let onSelectPackage: ((Int) -> Void)?
    var bottomSafeAreaInset: CGFloat = 0
    var deleteButtonTrailingInset: CGFloat = 34
    let onSelectEmote: (BiliInlineEmote, Bool) -> Void
    var onDelete: (() -> Void)?
    @State private var localSelectedPackageID: Int?
    init(
        packages: [CommentEmotePackageModel], selectedPackageID: Int?, onSelectPackage: @escaping (Int) -> Void,
        bottomSafeAreaInset: CGFloat = 0, deleteButtonTrailingInset: CGFloat = 34,
        onSelectEmote: @escaping (BiliInlineEmote, Bool) -> Void, onDelete: (() -> Void)? = nil
    ) {
        self.packages = packages
        self.selectedPackageID = selectedPackageID
        self.onSelectPackage = onSelectPackage
        self.bottomSafeAreaInset = bottomSafeAreaInset
        self.deleteButtonTrailingInset = deleteButtonTrailingInset
        self.onSelectEmote = onSelectEmote
        self.onDelete = onDelete
    }
    private var activePackage: CommentEmotePackageModel? {
        if let preferredID = selectedPackageID ?? localSelectedPackageID,
            let matched = packages.first(where: { $0.id == preferredID })
        {
            return matched
        }
        return packages.first
    }
    private func columns(for package: CommentEmotePackageModel) -> [GridItem] {
        let count = RichCommentEmoteGridPolicy.columnCount(
            isTextPackage: package.isTextEmotePackage, isLargePackage: package.isLargeEmotePackage,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        if package.isTextEmotePackage {
            return Array(repeating: GridItem(.flexible(minimum: 64), spacing: 6), count: count)
        }
        if package.isLargeEmotePackage {
            return Array(repeating: GridItem(.flexible(minimum: 52), spacing: 6), count: count)
        }
        return Array(repeating: GridItem(.flexible(minimum: 40), spacing: 4), count: count)
    }
    var body: some View {
        let panelShape = UnevenRoundedRectangle(
            topLeadingRadius: 24, bottomLeadingRadius: bottomSafeAreaInset > 0 ? 0 : 24,
            bottomTrailingRadius: bottomSafeAreaInset > 0 ? 0 : 24, topTrailingRadius: 24, style: .continuous)
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                if let activePackage {
                    ScrollView {
                        LazyVGrid(columns: columns(for: activePackage), spacing: 6) {
                            ForEach(activePackage.emotes, id: \.token) { emote in
                                Button {
                                    onSelectEmote(emote, activePackage.isTextEmotePackage)
                                } label: {
                                    emoteCell(emote, in: activePackage)
                                }.buttonStyle(.plain).accessibilityLabel(emote.token)
                            }
                        }.padding(.horizontal, 10).padding(.top, onDelete == nil ? 8 : 56).padding(
                            .bottom, packages.count > 1 ? 8 : (8 + bottomSafeAreaInset))
                    }.id(activePackage.id)
                    if packages.count > 1 {
                        Divider().opacity(0.45)
                        packageTabBar(activePackageID: activePackage.id)
                    }
                } else {
                    ContentUnavailableView("暂无可用表情", systemImage: "face.smiling")
                }
            }
            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "delete.left")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(
                            width: RichCommentComposerTouchPolicy.minimumToolControlSide,
                            height: RichCommentComposerTouchPolicy.minimumToolControlSide
                        )
                        .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
                .padding(.trailing, deleteButtonTrailingInset)
                .accessibilityLabel("删除")
                .accessibilityHint("删除光标前的文字或表情")
                .accessibilityIdentifier("dynamic.comment.emotePicker.delete")
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(panelShape).background {
            Color.clear.biliGlassEffect(interactive: true, in: panelShape)
        }.accessibilityIdentifier("dynamic.comment.emotePicker")
    }
    @ViewBuilder private func emoteCell(_ emote: BiliInlineEmote, in package: CommentEmotePackageModel) -> some View {
        if package.isTextEmotePackage {
            Text(emote.token).font(.footnote).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.72).padding(
                .horizontal, 6
            ).frame(maxWidth: .infinity, minHeight: RichCommentComposerTouchPolicy.minimumToolControlSide).background(
                Color(uiColor: .secondarySystemFill).opacity(0.55),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            let iconDimension: CGFloat = package.isLargeEmotePackage ? 48 : 36
            CachedRemoteImage(
                url: emote.displayURL.flatMap(URL.init(string:)),
                targetPixelSize: package.isLargeEmotePackage ? 144 : 96
            ) {
                $0.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: "face.smiling").foregroundStyle(.secondary)
            }.frame(width: iconDimension, height: iconDimension).frame(
                maxWidth: .infinity, minHeight: package.isLargeEmotePackage ? 56 : 48)
        }
    }
    private func packageTabBar(activePackageID: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(packages) { package in
                    let isSelected = package.id == activePackageID
                    Button {
                        localSelectedPackageID = package.id
                        onSelectPackage?(package.id)
                    } label: {
                        Group {
                            if let iconURL = package.iconURL.flatMap(URL.init(string:)) {
                                CachedRemoteImage(url: iconURL, targetPixelSize: 72) {
                                    $0.resizable().scaledToFit()
                                } placeholder: {
                                    Text(String(package.title.prefix(2))).font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }.frame(width: 24, height: 24)
                            } else {
                                Text(String(package.title.prefix(3))).font(.caption2.weight(.medium)).lineLimit(1)
                                    .foregroundStyle(isSelected ? appTintColor : .secondary)
                            }
                        }.frame(minWidth: 44, minHeight: RichCommentEmoteGridPolicy.packageTabMinHeight).padding(.horizontal, 6).background(
                            isSelected ? appTintColor.opacity(0.16) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        ).contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }.buttonStyle(.plain).accessibilityLabel(package.title).accessibilityAddTraits(
                        isSelected ? .isSelected : []
                    ).accessibilityIdentifier("dynamic.comment.emotePicker.package.\(package.id)")
                }
            }.padding(.horizontal, 10).padding(.top, 6).padding(.bottom, max(6, bottomSafeAreaInset))
        }.accessibilityIdentifier("dynamic.comment.emotePicker.packages")
    }
}

// MARK: - Rich Draft Models & Store

enum RichCommentDraftElement: Equatable, Sendable {
    case text(String)
    case emote(String)
    var displayString: String {
        switch self {
        case .text(let value): value
        case .emote: "\u{FFFC}"
        }
    }
    var serializedString: String {
        switch self {
        case .text(let value), .emote(let value): value
        }
    }
}

struct RichCommentSelection: Equatable, Sendable {
    let location, length: Int
    init(_ range: NSRange) {
        location = range.location
        length = range.length
    }
    var nsRange: NSRange { NSRange(location: location, length: length) }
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
    let face, roleLabel: String?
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
    static func suggestedAuthor(mid: Int?, name: String?, face: String?, roleLabel: String = "作者")
        -> RichCommentComposerExtras
    {
        guard let mid, mid > 0, let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmedName.isEmpty
        else { return RichCommentComposerExtras() }
        return RichCommentComposerExtras(suggestedMentions: [
            RichCommentMentionSuggestion(
                mid: mid, name: trimmedName, face: face?.normalizedBiliURL(), roleLabel: roleLabel)
        ])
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
        elements: [RichCommentDraftElement] = [], selection: RichCommentSelection? = nil,
        images: [RichCommentImageDraft] = [], replyTarget: DynamicCommentComposerTarget? = nil,
        unavailableImageCount: Int = 0, mentionedUsers: [String: Int] = [:], syncToDynamic: Bool = false
    ) {
        self.elements = Self.normalized(elements)
        self.selection = selection
        self.images = images
        self.replyTarget = replyTarget
        self.unavailableImageCount = max(0, unavailableImageCount)
        self.mentionedUsers = mentionedUsers
        self.syncToDynamic = syncToDynamic
    }
    var displayText: String { elements.map(\.displayString).joined() }
    @discardableResult mutating func clearIfMatchingSubmission(_ submitted: RichCommentDraft) -> Bool {
        guard elements == submitted.elements, images == submitted.images, replyTarget == submitted.replyTarget,
            unavailableImageCount == submitted.unavailableImageCount, mentionedUsers == submitted.mentionedUsers,
            syncToDynamic == submitted.syncToDynamic
        else { return false }
        self = RichCommentDraft()
        return true
    }
    var serializedMessage: String { elements.map(\.serializedString).joined() }
    var containsEmote: Bool {
        elements.contains {
            if case .emote = $0 { return true }
            return false
        }
    }
    var hasContent: Bool {
        !serializedMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || containsEmote || !images.isEmpty
            || unavailableImageCount > 0
    }
    var canSubmitWithCurrentAPI: Bool { !serializedMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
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
                        Self.append(
                            .text(nsValue.substring(with: NSRange(location: 0, length: localStart))), to: &result)
                    }
                    if !didInsert {
                        Self.append(replacement, to: &result)
                        didInsert = true
                    }
                    if localEnd < elementLength { Self.append(.text(nsValue.substring(from: localEnd)), to: &result) }
                } else if !didInsert {
                    Self.append(replacement, to: &result)
                    didInsert = true
                }
            }
            cursor = elementEnd
        }
        if !didInsert { Self.append(replacement, to: &result) }
        var updated = self
        updated.elements = Self.normalized(result)
        return updated
    }
    func insertingMention(name: String, mid: Int) -> RichCommentDraft {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, mid > 0 else { return self }
        var updated = insertingPaddedSnippet("@\(trimmed) ")
        updated.mentionedUsers[trimmed] = mid
        return updated
    }
    func insertingPlaybackTimestamp(seconds: Int) -> RichCommentDraft {
        insertingPaddedSnippet("\(BiliCommentTimestampExtractor.formatSeconds(max(0, seconds))) ")
    }
    private func insertingPaddedSnippet(_ snippet: String) -> RichCommentDraft {
        let current = displayText
        let range = selection?.nsRange ?? NSRange(location: current.utf16.count, length: 0)
        let startLocation = min(max(range.location, 0), current.utf16.count)
        let needsLeadingSpace: Bool =
            if startLocation > 0 {
                ![" ", "\n", "\t"].contains(
                    (current as NSString).substring(with: NSRange(location: startLocation - 1, length: 1)))
            } else { false }
        let textToInsert = needsLeadingSpace ? " \(snippet)" : snippet
        var updated = replacing(range, with: [.text(textToInsert)])
        updated.selection = RichCommentSelection(NSRange(location: startLocation + textToInsert.utf16.count, length: 0))
        return updated
    }
    func resolvedAtNameToMid(in message: String) -> [String: Int] {
        mentionedUsers.filter { name, mid in mid > 0 && message.contains("@\(name)") }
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
        guard case .text(let value) = element, let last = result.last, case .text(let existing) = last else {
            result.append(element)
            return
        }
        result[result.count - 1] = .text(existing + value)
    }
}

@MainActor final class RichCommentDraftStore: ObservableObject {
    @Published private var drafts: [String: RichCommentDraft] = [:]
    func binding(for target: DynamicCommentComposerTarget) -> Binding<RichCommentDraft> {
        Binding(
            get: { self.drafts[target.id] ?? RichCommentDraft(replyTarget: target) },
            set: { self.drafts[target.id] = $0 })
    }
}

// MARK: - Presenter & UIKit Text Editor

struct RichCommentComposerPresenter: UIViewControllerRepresentable {
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.commentLikeTarget) private var inheritedCommentTarget
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    @Environment(\.appVideoSheetContext) private var envVideoSheetContext
    @Binding var target: DynamicCommentComposerTarget?
    let draft: (DynamicCommentComposerTarget) -> Binding<RichCommentDraft>
    let api: BiliAPIClient
    let horizontalPadding: CGFloat?
    let contentTarget: CommentLikeTarget?
    let extras: RichCommentComposerExtras?
    let submit: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let submitWithMetadata:
        (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )?
    init(
        target: Binding<DynamicCommentComposerTarget?>,
        draft: @escaping (DynamicCommentComposerTarget) -> Binding<RichCommentDraft>, api: BiliAPIClient,
        horizontalPadding: CGFloat? = nil, contentTarget: CommentLikeTarget? = nil,
        extras: RichCommentComposerExtras? = nil,
        submit: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
        submitWithMetadata: (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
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
            target: target, colorScheme: appContentColorScheme ?? inheritedColorScheme, draft: draft, api: api,
            horizontalPadding: horizontalPadding, contentTarget: contentTarget ?? inheritedCommentTarget,
            extras: extras, submit: submit, submitWithMetadata: submitWithMetadata, presenter: controller,
            targetBinding: $target, splitColumnOverlay: splitColumnOverlay, minimumTopY: minimumTopY)
    }
    static func dismantleUIViewController(_ uiViewController: PresenterViewController, coordinator: Coordinator) {
        coordinator.dismantle()
    }
    final class PresenterViewController: UIViewController {}
    final class ComposerOverlayHostingController: UIHostingController<AnyView> {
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
    private struct ComposerAdaptiveOverlayRoot<ComposerBody: View>: View {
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
            target: DynamicCommentComposerTarget?, colorScheme: ColorScheme,
            draft: @escaping (DynamicCommentComposerTarget) -> Binding<RichCommentDraft>, api: BiliAPIClient,
            horizontalPadding: CGFloat?, contentTarget: CommentLikeTarget?, extras: RichCommentComposerExtras?,
            submit: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
            submitWithMetadata: (
                (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata)
                    async throws -> Void
            )?, presenter: UIViewController, targetBinding: Binding<DynamicCommentComposerTarget?>,
            splitColumnOverlay: VideoDetailSplitColumnOverlayController?, minimumTopY: CGFloat = 0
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
                ComposerAdaptiveOverlayRoot(
                    minimumTopY: minimumTopY,
                    onBackdropTap: { targetBinding.wrappedValue = nil }
                ) { metrics in
                    ScopedRichCommentComposerView(
                        sessionStore: api.sessionStore,
                        libraryStore: api.libraryStore,
                        localDraft: draft(target),
                        target: target,
                        contentTarget: contentTarget,
                        api: api,
                        horizontalPadding: horizontalPadding ?? metrics.leadingMargin,
                        layoutMetrics: metrics,
                        extras: extras,
                        submit: submit,
                        submitWithMetadata: submitWithMetadata,
                        onDismiss: { targetBinding.wrappedValue = nil }
                    )
                }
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
            let host = ComposerOverlayHostingController(rootView: rootView)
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

enum RichCommentInputMode: Equatable { case keyboard, emotes }

extension NSAttributedString.Key {
    fileprivate static let richCommentEmoteToken = NSAttributedString.Key("cc.bili.richCommentEmoteToken")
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
    var onMarkedTextChange: ((Bool) -> Void)? = nil
    let onEditorTap: () -> Void
    let onHeightChange: (CGFloat) -> Void
    func makeCoordinator() -> Coordinator {
        Coordinator(
            draft: $draft,
            onFocusChange: onFocusChange,
            onMarkedTextChange: onMarkedTextChange,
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
            mode: inputMode, height: inputViewHeight, emotes: emotes, packages: emotePackages,
            deleteButtonTrailingInset: deleteButtonTrailingInset)
        textView.setFocused(isFocused)
        return textView
    }
    func updateUIView(_ textView: RichCommentUIKitTextView, context: Context) {
        context.coordinator.updateDraftBinding($draft)
        context.coordinator.onFocusChange = onFocusChange
        context.coordinator.onMarkedTextChange = onMarkedTextChange
        context.coordinator.onHeightChange = onHeightChange
        textView.onTap = onEditorTap
        textView.font = .preferredFont(forTextStyle: .body)
        textView.updateTypingAttributes()
        textView.configureInputView(
            mode: inputMode, height: inputViewHeight, emotes: emotes, packages: emotePackages,
            deleteButtonTrailingInset: deleteButtonTrailingInset)
        context.coordinator.applyIfNeeded(draft: draft, to: textView, emotes: emotes)
        textView.setFocused(isFocused)
        textView.reportHeightIfNeeded()
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var draft: RichCommentDraft
        var onFocusChange: (Bool) -> Void
        var onMarkedTextChange: ((Bool) -> Void)?
        var onHeightChange: (CGFloat) -> Void
        private var isApplyingDraft = false
        private var renderedElements: [RichCommentDraftElement] = []
        private var renderedFontPointSize: CGFloat?
        private var lastHasMarkedText = false
        private var imageTask: Task<Void, Never>?
        init(
            draft: Binding<RichCommentDraft>,
            onFocusChange: @escaping (Bool) -> Void,
            onMarkedTextChange: ((Bool) -> Void)? = nil,
            onHeightChange: @escaping (CGFloat) -> Void
        ) {
            _draft = draft
            self.onFocusChange = onFocusChange
            self.onMarkedTextChange = onMarkedTextChange
            self.onHeightChange = onHeightChange
        }
        deinit { imageTask?.cancel() }
        func updateDraftBinding(_ binding: Binding<RichCommentDraft>) { _draft = binding }
        func applyIfNeeded(draft: RichCommentDraft, to textView: RichCommentUIKitTextView, emotes: [BiliInlineEmote]) {
            guard draft == self.draft, textView.markedTextRange == nil else { return }
            if draft.elements == renderedElements, textView.text != draft.displayText { return }
            let font = textView.font ?? UIFont.preferredFont(forTextStyle: .body)
            let shouldReplaceText =
                renderedElements != draft.elements || textView.text != draft.displayText
                || renderedFontPointSize != font.pointSize
            if shouldReplaceText {
                isApplyingDraft = true
                textView.attributedText = Self.attributedString(for: draft.elements, font: font, emotes: emotes)
                let selection = draft.selection?.nsRange ?? NSRange(location: textView.text.utf16.count, length: 0)
                textView.selectedRange = Self.clamped(selection, to: textView.text.utf16.count)
                isApplyingDraft = false
                renderedElements = draft.elements
                renderedFontPointSize = font.pointSize
                loadMissingImages(in: textView, elements: draft.elements, emotes: emotes)
            } else if let selection = draft.selection?.nsRange, textView.selectedRange != selection {
                isApplyingDraft = true
                textView.selectedRange = Self.clamped(selection, to: textView.text.utf16.count)
                isApplyingDraft = false
            }
        }
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard !isApplyingDraft, let richTextView = textView as? RichCommentUIKitTextView else { return false }
            if text.isEmpty, range.length == 0, range.location > 0,
                isEmoteAttachment(at: range.location - 1, in: richTextView)
            {
                deleteBackward(in: richTextView)
                return false
            }
            return true
        }
        func textViewDidChange(_ textView: UITextView) {
            let hasMarked = textView.markedTextRange != nil
            if hasMarked != lastHasMarkedText {
                lastHasMarkedText = hasMarked
                onMarkedTextChange?(hasMarked)
            }
            guard !isApplyingDraft, !hasMarked,
                let richTextView = textView as? RichCommentUIKitTextView
            else { return }
            let elements = Self.elements(from: richTextView.attributedText)
            var updatedDraft = draft
            updatedDraft.elements = elements
            updatedDraft.selection = RichCommentSelection(richTextView.selectedRange)
            renderedElements = elements
            renderedFontPointSize = richTextView.font?.pointSize
            if updatedDraft != draft { draft = updatedDraft }
        }
        func textView(
            _ textView: UITextView,
            editMenuForTextIn range: NSRange,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            let filtered = suggestedActions.filter { element in
                if let menu = element as? UIMenu, menu.identifier == .autoFill {
                    return false
                }
                return true
            }
            return filtered.isEmpty ? nil : UIMenu(children: filtered)
        }
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isApplyingDraft, textView.markedTextRange == nil,
                textView.text == renderedElements.map(\.displayString).joined()
            else { return }
            let selection = RichCommentSelection(textView.selectedRange)
            if draft.selection != selection { draft.selection = selection }
        }
        func textViewDidBeginEditing(_ textView: UITextView) {
            DispatchQueue.main.async { [weak self] in self?.onFocusChange(true) }
        }
        func textViewDidEndEditing(_ textView: UITextView) {
            DispatchQueue.main.async { [weak self] in self?.onFocusChange(false) }
        }
        func insertEmote(_ token: String, into textView: RichCommentUIKitTextView) {
            guard let emote = textView.availableEmotes.first(where: { $0.token == token }) else { return }
            let range = draft.selection?.nsRange ?? textView.selectedRange
            applyReplacement(range, with: [.emote(emote.token)], selectionLocation: range.location + 1, to: textView)
            textView.becomeFirstResponder()
        }
        func insertPlainText(_ text: String, into textView: RichCommentUIKitTextView) {
            guard !text.isEmpty else { return }
            let range = draft.selection?.nsRange ?? textView.selectedRange
            applyReplacement(
                range, with: [.text(text)], selectionLocation: range.location + text.utf16.count, to: textView)
            textView.becomeFirstResponder()
        }
        func deleteBackward(in textView: RichCommentUIKitTextView) {
            let selection = textView.selectedRange
            guard selection.length > 0 || selection.location > 0 else { return }
            let range =
                selection.length > 0
                ? selection : (textView.text as NSString).rangeOfComposedCharacterSequence(at: selection.location - 1)
            applyReplacement(range, with: [], selectionLocation: range.location, to: textView)
            textView.becomeFirstResponder()
        }
        func reportHeight(_ height: CGFloat) { onHeightChange(height) }
        private func applyReplacement(
            _ range: NSRange, with replacement: [RichCommentDraftElement], selectionLocation: Int,
            to textView: RichCommentUIKitTextView
        ) {
            var updatedDraft = draft.replacing(range, with: replacement)
            updatedDraft.selection = RichCommentSelection(NSRange(location: selectionLocation, length: 0))
            draft = updatedDraft
            applyIfNeeded(draft: updatedDraft, to: textView, emotes: textView.availableEmotes)
        }
        private func isEmoteAttachment(at location: Int, in textView: RichCommentUIKitTextView) -> Bool {
            guard location >= 0, location < textView.attributedText.length,
                textView.attributedText.attribute(.attachment, at: location, effectiveRange: nil) is NSTextAttachment
            else { return false }
            return textView.attributedText.attribute(.richCommentEmoteToken, at: location, effectiveRange: nil)
                as? String != nil
        }
        private static func elements(from attributedText: NSAttributedString) -> [RichCommentDraftElement] {
            guard attributedText.length > 0 else { return [] }
            var elements = [RichCommentDraftElement]()
            attributedText.enumerateAttributes(in: NSRange(location: 0, length: attributedText.length)) {
                attributes, range, _ in
                if let token = attributes[.richCommentEmoteToken] as? String {
                    elements.append(.emote(token))
                } else {
                    let text = attributedText.attributedSubstring(from: range).string
                    if !text.isEmpty { elements.append(.text(text)) }
                }
            }
            return RichCommentDraft(elements: elements).elements
        }
        private func loadMissingImages(
            in textView: RichCommentUIKitTextView, elements: [RichCommentDraftElement], emotes: [BiliInlineEmote]
        ) {
            imageTask?.cancel()
            let missing = elements.compactMap { element -> (String, URL)? in
                guard case .emote(let token) = element, let emote = emotes.first(where: { $0.token == token }),
                    let urlString = emote.displayURL, let url = URL(string: urlString),
                    BiliEmoteImageStore.shared.cachedImage(for: url) == nil
                else { return nil }
                return (token, url)
            }
            guard !missing.isEmpty else { return }
            imageTask = Task { @MainActor [weak self, weak textView] in
                for (token, url) in missing {
                    guard !Task.isCancelled, let image = await BiliEmoteImageStore.shared.image(for: url), let self,
                        let textView
                    else { return }
                    let range = NSRange(location: 0, length: textView.attributedText.length)
                    textView.textStorage.enumerateAttribute(.richCommentEmoteToken, in: range) {
                        value, attributeRange, _ in
                        guard value as? String == token,
                            let attachment = textView.attributedText.attribute(
                                .attachment, at: attributeRange.location, effectiveRange: nil) as? NSTextAttachment
                        else { return }
                        attachment.image = image
                        textView.layoutManager.invalidateLayout(
                            forCharacterRange: attributeRange, actualCharacterRange: nil)
                        textView.setNeedsDisplay()
                    }
                }
            }
        }
        private static func attributedString(
            for elements: [RichCommentDraftElement], font: UIFont, emotes: [BiliInlineEmote]
        ) -> NSAttributedString {
            let result = NSMutableAttributedString()
            let baseAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.label]
            for element in elements {
                switch element {
                case .text(let text): result.append(NSAttributedString(string: text, attributes: baseAttributes))
                case .emote(let token):
                    let emote = emotes.first(where: { $0.token == token })
                    let size = font.lineHeight
                    let ratio = (emote?.width ?? 1) / max(emote?.height ?? 1, 1)
                    let attachment = NSTextAttachment()
                    attachment.image =
                        emote?.displayURL.flatMap(URL.init(string:)).flatMap {
                            BiliEmoteImageStore.shared.cachedImage(for: $0)
                        } ?? BiliEmoteImageStore.shared.placeholderImage(size: size)
                    attachment.bounds = CGRect(
                        x: 0, y: (font.capHeight - size) / 2, width: max(size * ratio, size), height: size)
                    let attachmentLocation = result.length
                    result.append(NSAttributedString(attachment: attachment))
                    result.addAttributes(
                        [.richCommentEmoteToken: token, .font: font],
                        range: NSRange(location: attachmentLocation, length: 1))
                }
            }
            result.addAttribute(
                .paragraphStyle, value: NSParagraphStyle.default, range: NSRange(location: 0, length: result.length))
            return result
        }
        private static func clamped(_ range: NSRange, to length: Int) -> NSRange {
            let location = min(max(range.location, 0), length)
            return NSRange(location: location, length: min(max(range.length, 0), max(length - location, 0)))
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
        accessibilityLabel = "评论内容"
        accessibilityIdentifier = "dynamic.comment.composer.editor"
    }
    required init?(coder: NSCoder) { nil }
    func updateTypingAttributes() {
        typingAttributes = [
            .font: font ?? UIFont.preferredFont(forTextStyle: .body), .foregroundColor: textColor ?? UIColor.label,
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
            if needsSwitchBackToKeyboard {
                self.onTap?()
            }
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
        mode: RichCommentInputMode, height: CGFloat, emotes: [BiliInlineEmote],
        packages: [CommentEmotePackageModel] = [], deleteButtonTrailingInset: CGFloat = 34
    ) {
        availableEmotes = emotes
        let resolvedHeight = max(height, max(measuredKeyboardHeight, 216))
        var shouldReload = inputMode != mode
        if mode == .emotes {
            let inputView =
                emoteInputView
                ?? RichCommentEmoteInputView(
                    frame: CGRect(x: 0, y: 0, width: max(bounds.width, 320), height: resolvedHeight),
                    inputViewStyle: .keyboard)
            let resolvedPackages =
                if !packages.isEmpty { packages } else if !emotes.isEmpty {
                    [
                        CommentEmotePackageModel(
                            id: 0, title: "默认", iconURL: emotes.first?.displayURL, type: 1, emoteSizeTier: 1,
                            emotes: emotes)
                    ]
                } else { [CommentEmotePackageModel]() }
            inputView.configure(
                height: resolvedHeight, packages: resolvedPackages,
                deleteButtonTrailingInset: deleteButtonTrailingInset,
                insertEmote: { [weak self] emote, isTextOnly in
                    guard let self, let coordinator = self.delegate as? RichCommentTextView.Coordinator else { return }
                    if isTextOnly || emote.displayURL == nil {
                        coordinator.insertPlainText(emote.token, into: self)
                    } else {
                        coordinator.insertEmote(emote.token, into: self)
                    }
                },
                deleteBackward: { [weak self] in
                    guard let self, let coordinator = self.delegate as? RichCommentTextView.Coordinator else { return }
                    coordinator.deleteBackward(in: self)
                })
            emoteInputView = inputView
            self.inputView = inputView
            shouldReload = shouldReload || abs(lastInputViewHeight - resolvedHeight) > 0.5
            lastInputViewHeight = resolvedHeight
        } else {
            inputView = nil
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
            guard let self, let coordinator = self.delegate as? RichCommentTextView.Coordinator else { return }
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
    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: panelHeight) }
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
            hostingController.view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { nil }
    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: size.width, height: panelHeight) }
    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        let inset = safeAreaInsets.bottom
        guard abs(bottomSafeAreaInset - inset) > 0.5 else { return }
        bottomSafeAreaInset = inset
        updatePickerRootView()
    }
    func configure(
        height: CGFloat, packages: [CommentEmotePackageModel], deleteButtonTrailingInset: CGFloat = 34,
        insertEmote: @escaping (BiliInlineEmote, Bool) -> Void, deleteBackward: @escaping () -> Void
    ) {
        if abs(panelHeight - height) > 0.5 {
            panelHeight = height
            invalidateIntrinsicContentSize()
        }
        currentPackages = packages
        if let selectedPackageID, !packages.contains(where: { $0.id == selectedPackageID }) {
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
                packages: currentPackages, selectedPackageID: selectedPackageID,
                onSelectPackage: { [weak self] packageID in
                    guard let self, self.selectedPackageID != packageID else { return }
                    self.selectedPackageID = packageID
                    self.updatePickerRootView()
                }, bottomSafeAreaInset: bottomSafeAreaInset, deleteButtonTrailingInset: deleteButtonTrailingInset,
                onSelectEmote: insertEmote ?? { _, _ in }, onDelete: deleteBackward
            ).ignoresSafeArea(.container, edges: .bottom))
    }
}

// MARK: - Composer View & Mention Picker

struct RichCommentComposerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var draft: RichCommentDraft
    let target: DynamicCommentComposerTarget
    let api: BiliAPIClient
    let extras: RichCommentComposerExtras?
    let horizontalPadding: CGFloat
    let layoutMetrics: RichCommentComposerLayoutMetrics?
    let submit: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let submitWithMetadata:
        (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )?
    let onDismiss: (() -> Void)?
    @State private var inputMode: RichCommentInputMode = .keyboard
    @State private var isEditorFocused = false
    @State private var hasMarkedText = false
    @State private var editorHeight: CGFloat = 72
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
    private static let maximumImageCount = 9
    private static let controlSize: CGFloat = RichCommentComposerLayoutPolicy.toolbarIconDimension
    init(
        draft: Binding<RichCommentDraft>, target: DynamicCommentComposerTarget, api: BiliAPIClient,
        extras: RichCommentComposerExtras? = nil,
        submit: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
        submitWithMetadata: (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )? = nil, horizontalPadding: CGFloat = 20, layoutMetrics: RichCommentComposerLayoutMetrics? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self._draft = draft
        self.target = target
        self.api = api
        self.extras = extras
        self.submit = submit
        self.submitWithMetadata = submitWithMetadata
        self.horizontalPadding = horizontalPadding
        self.layoutMetrics = layoutMetrics
        self.onDismiss = onDismiss
    }
    private var canSend: Bool {
        draft.canSubmitWithCurrentAPI && draft.unavailableImageCount == 0 && !isSubmitting && !isLoadingImages
    }
    private var showsPlaceholder: Bool {
        draft.displayText.isEmpty && !hasMarkedText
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

        let cardBody = VStack(alignment: .leading, spacing: 10) {
            if draft.unavailableImageCount > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("上次选择的 \(draft.unavailableImageCount) 张图片未恢复，请重新添加").font(.footnote).accessibilityIdentifier(
                        "comment.draft.missingImages")
                    Button {
                        draft.unavailableImageCount = 0
                    } label: {
                        Text(draft.images.isEmpty ? "仅保留文字" : "使用当前已选图片").font(.footnote).frame(
                            minHeight: 44, alignment: .leading
                        ).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.tint).accessibilityIdentifier(
                        "comment.draft.acknowledgeMissingImages")
                }
            }
            if keepsNewerDraftAfterSending {
                Text("评论已发送，后续修改已保留").font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier(
                    "dynamic.comment.composer.newerDraftPreserved")
            }
            composerContextHeader
            ZStack(alignment: .topLeading) {
                if showsPlaceholder {
                    Text(target.prompt)
                        .font(.body)
                        .foregroundStyle(Color(uiColor: .placeholderText))
                        .lineLimit(2)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                RichCommentTextView(
                    draft: $draft,
                    isFocused: $isEditorFocused,
                    inputMode: inputMode,
                    inputViewHeight: 216,
                    emotes: emotes,
                    emotePackages: emotePackages,
                    dynamicTypeSize: dynamicTypeSize,
                    deleteButtonTrailingInset: resolvedDeleteButtonTrailingInset,
                    onFocusChange: { isEditorFocused = $0 },
                    onMarkedTextChange: { hasMarkedText = $0 },
                    onEditorTap: focusEditor,
                    onHeightChange: { editorHeight = $0 }
                )
                .frame(maxWidth: .infinity)
                .frame(height: min(max(editorHeight, minEditorHeight), maxEditorHeight))
                .accessibilityIdentifier("dynamic.comment.composer.editor")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 2)
            .background(
                Color(uiColor: .tertiarySystemFill).opacity(0.65),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            if !draft.images.isEmpty {
                attachmentStrip
            } else if isLoadingImages {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在读取图片").font(.footnote).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier(
                    "dynamic.comment.composer.imageLoading")
            }
            if draft.syncToDynamic {
                Label("将同步转发到动态", systemImage: "arrowshape.turn.up.forward.fill").font(.caption.weight(.medium))
                    .foregroundStyle(appTintColor)
            }
            toolbarControls
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { focusEditor() }
            #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("commentAppearance") {
                    CommentSheetAppearanceProbe(identifier: "comment.appearance.composerStyle").frame(
                        width: 100, height: 20
                    ).allowsHitTesting(false)
                }
            #endif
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

        cardBody
            .presentationBackground(Color.clear)
            .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).interactiveDismissDisabled(
                isSubmitting
            ).task {
                if draft.replyTarget == nil { draft.replyTarget = target.authorName == nil ? nil : target }
                isEditorFocused = true
                let packages = (try? await api.fetchCommentEmotePackages()) ?? []
                emotePackages = packages
                emotes = packages.filter { !$0.isTextEmotePackage }.flatMap(\.emotes)
            }.onChange(of: selectedPhotos) { _, items in
                guard !items.isEmpty else { return }
                pendingSelectedPhotos = items
                if !showsPhotoPicker { processPendingPhotos() }
            }.onChange(of: showsPhotoPicker) { _, isPresented in if !isPresented { processPendingPhotos() } }
            .photosPicker(
                isPresented: $showsPhotoPicker, selection: $selectedPhotos,
                maxSelectionCount: max(0, Self.maximumImageCount - draft.images.count), matching: .images,
                preferredItemEncoding: .current
            ).sheet(isPresented: $showsMentionPicker, onDismiss: { focusEditor() }) {
                RichCommentMentionPickerSheet(
                    api: api, suggestedUsers: resolvedSuggestedMentions,
                    onSelect: { name, mid in
                        draft = draft.insertingMention(name: name, mid: mid)
                        showsMentionPicker = false
                    })
            }.onDisappear {
                photoLoadTask?.cancel()
                submitTask?.cancel()
                isEditorFocused = false
            }.alert(
                "评论发送失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "请稍后重试")
            }
    }
    private var composerContextHeader: some View {
        let trimmedAuthor = target.authorName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isReply = (trimmedAuthor?.isEmpty == false)
        return HStack(spacing: 6) {
            Image(systemName: isReply ? "arrowshape.turn.up.left" : "square.and.pencil")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(target.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .layoutPriority(1)
            if isReply, let previewText = target.previewText, !previewText.isEmpty {
                Text("·")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(previewText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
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
            .accessibilityLabel("收起评论输入框")
            .accessibilityIdentifier("dynamic.comment.composer.close")
        }
        .frame(minHeight: RichCommentComposerTouchPolicy.minimumCloseButtonHeight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dynamic.comment.composer.header")
    }
    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(draft.images) { image in
                    ZStack(alignment: .topTrailing) {
                        if let uiImage = UIImage(data: image.data) {
                            Image(uiImage: uiImage).resizable().scaledToFill().frame(width: 68, height: 68).clipShape(
                                .rect(cornerRadius: 12, style: .continuous))
                        } else {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.secondary.opacity(0.12)).frame(
                                width: 68, height: 68)
                        }
                        if isUploadingAttachment {
                            ProgressView().controlSize(.small).padding(4).background(.regularMaterial, in: Circle())
                        } else {
                            Button {
                                draft.images.removeAll { $0.id == image.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(
                                    .white, .black.opacity(0.65)
                                ).font(.body)
                            }.buttonStyle(.plain).frame(width: 44, height: 44).contentShape(Rectangle())
                                .accessibilityLabel("移除图片").accessibilityIdentifier(
                                    "dynamic.comment.composer.removeImage")
                        }
                    }.accessibilityElement(children: .contain)
                }
            }.padding(.vertical, 2)
        }.frame(height: 72).accessibilityIdentifier("dynamic.comment.composer.attachments")
    }
    private var isUploadingAttachment: Bool { isSubmitting }
    private func composerToolButton(
        systemImage: String, label: String, identifier: String, disabled: Bool = false, foreground: Color? = nil,
        value: String? = nil, transitionsSymbol: Bool = false, action: @escaping () -> Void
    ) -> some View {
        let side = max(Self.controlSize, RichCommentComposerTouchPolicy.minimumToolControlSide)
        let base = Button(action: action) {
            let icon = Image(systemName: systemImage).font(.system(size: 16, weight: .medium))
            Group {
                if transitionsSymbol {
                    icon.contentTransition(.symbolEffect(.replace)).foregroundStyle(foreground ?? .primary)
                } else {
                    icon.foregroundStyle(foreground ?? .primary)
                }
            }.frame(width: side, height: side).background(Color(uiColor: .tertiarySystemFill), in: Circle())
                .contentShape(Circle())
        }.buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.42 : 1).accessibilityLabel(
            label
        ).accessibilityIdentifier(identifier)
        return Group { if let value { base.accessibilityValue(value) } else { base } }
    }
    private var toolbarControls: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    composerToolButton(
                        systemImage: inputMode == .emotes ? "keyboard" : "face.smiling",
                        label: inputMode == .emotes ? "切换至系统键盘" : "选择表情", identifier: "dynamic.comment.composer.emote",
                        transitionsSymbol: true, action: toggleEmotes)
                    if target.rootID == nil {
                        composerToolButton(
                            systemImage: "photo", label: "添加图片", identifier: "dynamic.comment.composer.photo",
                            disabled: draft.images.count >= Self.maximumImageCount || isSubmitting
                        ) { showsPhotoPicker = true }
                    }
                    composerToolButton(
                        systemImage: "at", label: "@用户", identifier: "dynamic.comment.composer.mention",
                        disabled: isSubmitting
                    ) {
                        isEditorFocused = false
                        showsMentionPicker = true
                    }
                    if let currentPlaybackSeconds = extras?.currentPlaybackSeconds {
                        composerToolButton(
                            systemImage: "clock", label: "插入当前播放时间", identifier: "dynamic.comment.composer.timestamp",
                            disabled: isSubmitting
                        ) {
                            Haptics.light()
                            draft = draft.insertingPlaybackTimestamp(
                                seconds: max(0, Int((currentPlaybackSeconds() ?? 0).rounded(.down))))
                            focusEditor()
                        }
                    }
                    if target.rootID == nil, let captureFrame = extras?.captureVideoFrameJPEGData {
                        composerToolButton(
                            systemImage: "camera.viewfinder", label: "截取当前视频画面",
                            identifier: "dynamic.comment.composer.captureFrame",
                            disabled: draft.images.count >= Self.maximumImageCount || isSubmitting
                        ) {
                            Haptics.light()
                            captureVideoFrame(using: captureFrame)
                        }
                    }
                    composerToolButton(
                        systemImage: draft.syncToDynamic
                            ? "arrowshape.turn.up.forward.fill" : "arrowshape.turn.up.forward",
                        label: "同时转发到动态", identifier: "dynamic.comment.composer.syncToDynamic", disabled: isSubmitting,
                        foreground: draft.syncToDynamic ? appTintColor : .primary,
                        value: draft.syncToDynamic ? "已开启" : "已关闭"
                    ) {
                        draft.syncToDynamic.toggle()
                        Haptics.light()
                    }
                }.padding(.vertical, 2)
            }.scrollBounceBehavior(.basedOnSize).frame(maxWidth: .infinity, alignment: .leading)
            let sendButton = Button(action: submitDraft) {
                if isSubmitting {
                    ProgressView().controlSize(.small).frame(width: Self.controlSize, height: Self.controlSize)
                } else {
                    Image(systemName: "paperplane.fill").frame(width: Self.controlSize, height: Self.controlSize)
                }
            }
            if canSend {
                sendButton.buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(appTintFillColor).foregroundStyle(
                    .white
                ).controlSize(.small).keyboardShortcut(.return, modifiers: .command)
                    .accessibilityLabel(isSubmitting ? "正在发送评论" : "发送评论")
                    .accessibilityIdentifier("dynamic.comment.composer.send")
            } else {
                sendButton.buttonStyle(.glass).buttonBorderShape(.circle).foregroundStyle(.secondary).controlSize(.small)
                    .disabled(true).accessibilityLabel(isSubmitting ? "正在发送评论" : "发送评论").accessibilityIdentifier(
                        "dynamic.comment.composer.send")
            }
        }.font(.body).foregroundStyle(.primary)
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
        withOptionalAnimation {
            inputMode = inputMode == .emotes ? .keyboard : .emotes
            isEditorFocused = true
        }
    }
    private func withOptionalAnimation(_ action: () -> Void) {
        if reduceMotion { action() } else { withAnimation(.smooth, action) }
    }
    private var resolvedSuggestedMentions: [RichCommentMentionSuggestion] {
        var result = [RichCommentMentionSuggestion]()
        var seenMIDs = Set<Int>()
        if let replyName = target.authorName?.trimmingCharacters(in: .whitespacesAndNewlines), !replyName.isEmpty,
            let replyMID = target.authorMID, replyMID > 0, seenMIDs.insert(replyMID).inserted
        {
            result.append(RichCommentMentionSuggestion(mid: replyMID, name: replyName, face: nil, roleLabel: "回复对象"))
        }
        for suggestion in extras?.suggestedMentions ?? []
        where suggestion.mid > 0 && seenMIDs.insert(suggestion.mid).inserted { result.append(suggestion) }
        return result
    }
    private func captureVideoFrame(using captureFrame: @MainActor () -> Data?) {
        guard draft.images.count < Self.maximumImageCount, !isSubmitting else { return }
        guard let jpegData = captureFrame(), !jpegData.isEmpty else {
            errorMessage = "当前暂无可截取的视频画面"
            return
        }
        draft.images.append(RichCommentImageDraft(sourceIdentifier: nil, data: jpegData))
        Haptics.light()
        focusEditor()
    }
    private func processPendingPhotos() {
        let items = pendingSelectedPhotos.isEmpty ? selectedPhotos : pendingSelectedPhotos
        guard !items.isEmpty else { return }
        pendingSelectedPhotos = []
        photoLoadTask?.cancel()
        let generation = UUID()
        photoLoadGeneration = generation
        let knownIdentifiers = Set(draft.images.compactMap(\.sourceIdentifier))
        let newItems = items.filter { $0.itemIdentifier.map { !knownIdentifiers.contains($0) } ?? true }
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
                    let normalized = await Task.detached(priority: .userInitiated) {
                        autoreleasepool { UIImage(data: data).map { $0.jpegData(compressionQuality: 0.88) ?? data } }
                    }.value
                    try Task.checkCancellation()
                    guard generation == photoLoadGeneration else { return }
                    guard let normalizedData = normalized else {
                        errorMessage = "无法处理所选图片"
                        continue
                    }
                    guard draft.images.count < Self.maximumImageCount else { return }
                    draft.images.append(
                        RichCommentImageDraft(sourceIdentifier: item.itemIdentifier, data: normalizedData))
                } catch is CancellationError { return } catch {
                    if generation == photoLoadGeneration { errorMessage = error.localizedDescription }
                }
            }
            if !Task.isCancelled, generation == photoLoadGeneration { focusEditor() }
        }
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
                try Task.checkCancellation()
                let metadata = RichCommentSubmissionMetadata(
                    atNameToMid: submittedDraft.resolvedAtNameToMid(in: message),
                    syncToDynamic: submittedDraft.syncToDynamic)
                if let submitWithMetadata {
                    try await submitWithMetadata(submissionTarget, message, pictures.isEmpty ? nil : pictures, metadata)
                } else {
                    try await submit(submissionTarget, message, pictures.isEmpty ? nil : pictures)
                }
                try Task.checkCancellation()
                var currentDraft = draft
                Haptics.success()
                if currentDraft.clearIfMatchingSubmission(submittedDraft) {
                    draft = currentDraft
                    isEditorFocused = false
                    if let onDismiss { onDismiss() } else { dismiss() }
                } else {
                    keepsNewerDraftAfterSending = true
                }
            } catch is CancellationError { return } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }
}

private struct RichCommentMentionPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    let api: BiliAPIClient
    let suggestedUsers: [RichCommentMentionSuggestion]
    let onSelect: (String, Int) -> Void
    @State private var query = ""
    @State private var results: [SearchUserItem] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var searchRevision = 0
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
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
                                    userRow(
                                        name: user.name, avatarURL: user.face.flatMap(URL.init(string:)), subtitle: nil,
                                        trailingLabel: user.roleLabel)
                                }
                            }
                        }
                    }
                    Section { Text("输入用户名关键词可搜索任意 B 站用户并插入 @提及。").font(.footnote).foregroundStyle(.secondary) }
                } else if isSearching && results.isEmpty {
                    HStack(spacing: 8) {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text("正在搜索用户…").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                    }.padding(.vertical, 8)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("搜索用户失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("重试") { searchRevision &+= 1 }.buttonStyle(.borderedProminent).tint(appTintFillColor)
                    }
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: trimmedQuery)
                } else {
                    ForEach(results) { user in
                        Button {
                            onSelect(user.name, user.mid)
                        } label: {
                            userRow(
                                name: user.name, avatarURL: user.face.flatMap { URL(string: $0.normalizedBiliURL()) },
                                subtitle: user.fans.map { "粉丝 \(BiliFormatters.compactCount($0))" }, trailingLabel: nil)
                        }
                    }
                }
            }.navigationTitle("@提及用户").navigationBarTitleDisplayMode(.inline).softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false).searchable(
                text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索用户名"
            ).toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.tint(.primary).foregroundStyle(.primary)
                }
            }.toolbarVisibility(.hidden, for: .bottomBar).task(id: "\(trimmedQuery)-\(searchRevision)")
            { await performSearch() }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
    }
    private func userRow(name: String, avatarURL: URL?, subtitle: String?, trailingLabel: String?) -> some View {
        HStack(spacing: 10) {
            Group {
                if let avatarURL {
                    CachedRemoteImage(url: avatarURL, targetPixelSize: 64) {
                        $0.resizable().scaledToFill()
                    } placeholder: {
                        Circle().fill(Color.secondary.opacity(0.2))
                    }
                } else {
                    Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
                }
            }.frame(width: 32, height: 32).clipShape(Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(.primary)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            if let trailingLabel {
                Spacer()
                Text(trailingLabel).font(.caption).foregroundStyle(.secondary)
            }
        }.contentShape(Rectangle())
    }
    @MainActor private func performSearch() async {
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
        do { results = try await api.searchUsers(keyword: keyword) } catch is CancellationError { return } catch {
            errorMessage = error.localizedDescription
        }
    }
}

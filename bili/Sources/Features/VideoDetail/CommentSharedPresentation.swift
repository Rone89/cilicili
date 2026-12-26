import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

struct CommentRichMetadataView: View {
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.appThemeTintColor) private var appTintColor
    let comment: Comment
    let displayedContent: CommentContent?
    private var hasVoteOption: Bool {
        guard let voteOption = comment.voteOption else { return false }
        return !voteOption.desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var showsFallbackUpLikedBadge: Bool { comment.isUpLiked && !comment.hasUpLikedCardLabel }
    private var hasCardLabels: Bool { showsFallbackUpLikedBadge || !comment.cardLabels.isEmpty }
    private var embeddedVote: CommentVoteRef? { displayedContent?.vote ?? comment.content?.vote }
    var body: some View {
        if hasVoteOption || hasCardLabels || embeddedVote != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let voteOption = comment.voteOption,
                    !voteOption.desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    voteOptionRow(voteOption)
                }
                if let vote = embeddedVote, !vote.title.isEmpty || vote.id > 0 { voteCardView(vote) }
                if hasCardLabels {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if showsFallbackUpLikedBadge { CommentUpLikedBadge() }
                            ForEach(Array(comment.cardLabels.enumerated()), id: \.offset) { _, label in
                                cardLabelChip(label)
                            }
                        }
                    }
                }
            }.padding(.top, 6)
        }
    }
    @ViewBuilder private func voteOptionRow(_ option: CommentVoteOption) -> some View {
        let (labelText, labelColor): (String, Color) =
            switch option.labelKind {
            case .red: ("红方", .pink)
            case .blue: ("蓝方", .blue)
            case .unspecified, .plain: ("投票", .secondary)
            }
        let content = HStack(spacing: 6) {
            Text(labelText).font(.caption2.weight(.semibold)).foregroundStyle(labelColor).padding(.horizontal, 5)
                .padding(.vertical, 1.5).background(labelColor.opacity(0.12), in: Capsule())
            Text(option.desc).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        if let voteID = option.voteID, voteID > 0,
            let url = URL(string: "https://t.bilibili.com/vote/h5/index/#/result?vote_id=\(voteID)")
        {
            Button {
                openAppURL?(url)
            } label: {
                content.padding(.vertical, 6).frame(minHeight: 34, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).dynamicCommentHitArea(.control)
        } else {
            content
        }
    }
    private func voteCardView(_ vote: CommentVoteRef) -> some View {
        let voteURL =
            vote.id > 0 ? URL(string: "https://t.bilibili.com/vote/h5/index/#/result?vote_id=\(vote.id)") : nil
        return Button {
            if let voteURL { openAppURL?(voteURL) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.fill").font(.caption.weight(.semibold)).foregroundStyle(appTintColor)
                    .frame(width: 28, height: 28).background(
                        appTintColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(vote.title.isEmpty ? "评论投票" : vote.title).font(.caption.weight(.medium)).foregroundStyle(
                        .primary
                    ).lineLimit(1)
                    if let count = vote.count {
                        Text("\(BiliFormatters.compactCount(count)) 人参与").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }.padding(.horizontal, 10).padding(.vertical, 7).background(
                Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }.buttonStyle(.plain).disabled(voteURL == nil).dynamicCommentHitArea(.control)
    }
    @ViewBuilder private func cardLabelChip(_ label: CommentCardLabel) -> some View {
        let chip = Text(label.textContent).font(.caption2.weight(.medium)).foregroundStyle(appTintColor).padding(
            .horizontal, 7
        ).padding(.vertical, 2.5).background(appTintColor.opacity(0.1), in: Capsule())
        if let rawURL = label.jumpURL, let url = URL(string: rawURL.normalizedBiliURL()) {
            Button {
                openAppURL?(url)
            } label: {
                chip.padding(.vertical, 5).frame(minHeight: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).dynamicCommentHitArea(.control)
        } else {
            chip
        }
    }
}

struct CommentTranslatableBodyView: View {
    let comment: Comment
    var font: Font = .subheadline
    var textColor: Color = CommentPalette.bodyText
    var emoteSize: CGFloat = 21
    var leadingName: String? = nil
    var leadingNameColor: Color = CommentPalette.previewAuthorName
    var showsLeadingUPBadge: Bool = false
    var typographyRole: AppTypography.Role? = .commentBody
    var onNonLinkTap: (() -> Void)? = nil
    var onExpand: (() -> Void)? = nil
    nonisolated static func requiresTranslationObserver(canTranslate: Bool) -> Bool { canTranslate }
    var body: some View {
        if Self.requiresTranslationObserver(canTranslate: comment.canTranslate) {
            CommentTranslatableObservedBodyView(
                comment: comment, font: font, textColor: textColor, emoteSize: emoteSize,
                leadingName: leadingName, leadingNameColor: leadingNameColor,
                showsLeadingUPBadge: showsLeadingUPBadge, typographyRole: typographyRole,
                onNonLinkTap: onNonLinkTap, onExpand: onExpand)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                CommentBodyText(
                    content: comment.content, font: font, textColor: textColor, emoteSize: emoteSize,
                    leadingName: leadingName, leadingNameColor: leadingNameColor,
                    showsLeadingUPBadge: showsLeadingUPBadge, typographyRole: typographyRole,
                    onNonLinkTap: onNonLinkTap, onExpand: onExpand)
                CommentRichMetadataView(comment: comment, displayedContent: comment.content)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct CommentTranslatableObservedBodyView: View {
    private let translationStore = CommentTranslationStore.shared
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.commentLikeTarget) private var commentLikeTarget
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.commentActionCoordinator) private var coordinator
    @Environment(\.appThemeTintColor) private var appTintColor
    let comment: Comment
    let font: Font
    let textColor: Color
    let emoteSize: CGFloat
    let leadingName: String?
    let leadingNameColor: Color
    let showsLeadingUPBadge: Bool
    let typographyRole: AppTypography.Role?
    let onNonLinkTap: (() -> Void)?
    let onExpand: (() -> Void)?
    @State private var translationEntry: CommentTranslationStore.Entry?
    private var activeEntry: CommentTranslationStore.Entry? {
        translationEntry ?? translationStore.entry(for: comment.rpid)
    }
    var body: some View {
        let entry = activeEntry
        let displayedContent: CommentContent? = {
            if let entry, entry.showsTranslated, let translated = entry.translatedContent { return translated }
            return comment.content
        }()
        VStack(alignment: .leading, spacing: 0) {
            CommentBodyText(
                content: displayedContent, font: font, textColor: textColor, emoteSize: emoteSize,
                leadingName: leadingName, leadingNameColor: leadingNameColor, showsLeadingUPBadge: showsLeadingUPBadge,
                typographyRole: typographyRole, onNonLinkTap: onNonLinkTap, onExpand: onExpand)
            translationToggleButton(entry: entry).padding(.top, 4)
            CommentRichMetadataView(comment: comment, displayedContent: displayedContent)
        }.frame(maxWidth: .infinity, alignment: .leading).onAppear { translationEntry = translationStore.entry(for: comment.rpid) }.onChange(of: comment.rpid) {
            _, newRPID in translationEntry = translationStore.entry(for: newRPID)
        }.onReceive(translationStore.entryChangedPublisher) { changedID in
            guard changedID == comment.rpid else { return }
            translationEntry = translationStore.entry(for: comment.rpid)
        }
    }
    private func translationToggleButton(entry: CommentTranslationStore.Entry?) -> some View {
        let isTranslated = entry?.showsTranslated == true
        let isLoading = entry?.isLoading == true
        return Button {
            Task {
                await translationStore.toggleTranslation(
                    for: comment, target: commentLikeTarget ?? moderationContext?.target,
                    api: moderationContext?.api ?? dependencies.api,
                    onToast: { message in coordinator?.showToast(message) })
            }
        } label: {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "translate").font(.caption2.weight(.semibold))
                }
                Text(isTranslated ? "查看原文" : "翻译").font(.caption.weight(.medium))
            }.foregroundStyle(isTranslated ? appTintColor : CommentPalette.secondaryMeta).padding(.vertical, 8)
                .padding(.trailing, 10).frame(minHeight: 34, alignment: .leading)
                .padding(.vertical, 5).contentShape(Rectangle()).padding(.vertical, -5)
        }.buttonStyle(.plain).disabled(isLoading).dynamicCommentHitArea(.control)
    }
}

nonisolated enum CommentEmotePreviewPhase: Equatable, Sendable {
    case loading, loaded, failed
    static func resolve(hasLoadedImage: Bool, didFinishAttempt: Bool) -> Self {
        if hasLoadedImage { return .loaded }
        return didFinishAttempt ? .failed : .loading
    }
}

struct CommentEmotePreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let item: BiliEmotePreviewItem
    let onToast: (String) -> Void
    @State private var loadedImage: UIImage?
    @State private var didFinishAttempt = false
    @State private var reloadToken = 0
    private var loadPhase: CommentEmotePreviewPhase {
        CommentEmotePreviewPhase.resolve(hasLoadedImage: loadedImage != nil, didFinishAttempt: didFinishAttempt)
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(
                        Color(uiColor: .secondarySystemGroupedBackground)
                    ).frame(width: 112, height: 112)
                    switch loadPhase {
                    case .loaded:
                        if let loadedImage {
                            Image(uiImage: loadedImage).resizable().scaledToFit().frame(width: 88, height: 88)
                                .accessibilityLabel("表情图片 \(item.token)")
                        }
                    case .loading:
                        ProgressView().accessibilityLabel("正在加载表情图片")
                    case .failed:
                        VStack(spacing: 6) {
                            Image(systemName: "face.smiling").font(.title2).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Button("重新加载") {
                                reloadToken &+= 1
                            }.font(.caption.weight(.semibold)).tint(appTintColor)
                        }
                    }
                }.padding(.top, 8)
                VStack(spacing: 4) {
                    Text(item.token).font(.headline)
                    if let jumpTitle = item.jumpTitle, !jumpTitle.isEmpty {
                        Text(jumpTitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(spacing: 10) { actionButtons }
                    } else {
                        HStack(spacing: 12) { actionButtons }
                    }
                }.padding(.horizontal, 20)
                Spacer(minLength: 0)
            }.appNativeSheetRootChrome(title: "表情预览") {
                dismiss()
            }.task(id: "\(item.id)-\(reloadToken)") {
                didFinishAttempt = false
                let targetURL = item.animatedURL ?? item.imageURL
                if let image = await RemoteImageCache.shared.load(url: targetURL, scale: 3, targetPixelSize: 264) {
                    loadedImage = image
                } else {
                    loadedImage = BiliEmoteImageStore.shared.cachedImage(for: item.imageURL)
                }
                didFinishAttempt = true
            }
        }.appNativeNonVideoSheetSizing(kind: .shortContent, wideSizing: .form)
    }
    @ViewBuilder private var actionButtons: some View {
        Button {
            CommentCopyAction.copy(item.token)
            Haptics.success()
            dismiss()
            onToast("已复制表情名称")
        } label: {
            Label("复制表情名称", systemImage: "doc.on.doc").frame(maxWidth: .infinity, minHeight: 30)
        }.buttonStyle(.bordered).frame(minHeight: 44)
        if let jumpURL = item.jumpURL {
            Button {
                dismiss()
                openAppURL?(jumpURL)
            } label: {
                Label("表情详情", systemImage: "arrow.up.right.square").frame(maxWidth: .infinity, minHeight: 30)
            }.buttonStyle(.borderedProminent).tint(appTintFillColor).frame(minHeight: 44)
        }
    }
}

struct CommentShareCardPayload: Identifiable {
    let id = UUID()
    let comments: [Comment]
    let target: CommentLikeTarget?
    let contentOwnerMID: Int?
}

nonisolated enum CommentShareCardLayoutPolicy {
    static let exportCardWidth: CGFloat = 350
    static func previewCardWidth(containerWidth: CGFloat, horizontalPadding: CGFloat = 16) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else { return exportCardWidth }
        return min(max(containerWidth - horizontalPadding * 2, 240), exportCardWidth)
    }
}

struct CommentShareCardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appThemeTintColor) private var appTintColor
    let payload: CommentShareCardPayload
    let onToast: (String) -> Void
    @State private var showsFooterQR = true
    @State private var avatarsByURL: [String: UIImage] = [:]
    @State private var isExporting = false
    private var shareURLString: String {
        guard let first = payload.comments.first else { return "" }
        let type = Int(payload.target?.type ?? 1)
        let oid = payload.target?.oid ?? ""
        let rootID = (first.rootID ?? 0) > 0 ? (first.rootID ?? first.rpid) : first.rpid
        let secondary = payload.comments.last?.rpid ?? first.rpid
        if type == 1, !oid.isEmpty {
            let suffix = secondary != rootID ? "&comment_secondary_id=\(secondary)" : ""
            return "https://www.bilibili.com/video/av\(oid)?comment_on=1&comment_root_id=\(rootID)\(suffix)"
        }
        guard !oid.isEmpty else { return "" }
        let anchor = secondary != rootID ? "?anchor=\(secondary)" : ""
        return "bilibili://comment/detail/\(type)/\(oid)/\(rootID)/\(anchor)"
    }
    private var qrImage: UIImage? {
        let link = shareURLString
        guard !link.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 7, y: 7))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let previewWidth = CommentShareCardLayoutPolicy.previewCardWidth(containerWidth: proxy.size.width)
                ScrollView {
                    VStack(spacing: 16) {
                        cardContent(displayColorScheme: colorScheme, width: previewWidth).shadow(
                            color: .black.opacity(0.08), radius: 14, y: 6
                        ).padding(.horizontal, 16).padding(.top, 12)
                    }.frame(maxWidth: .infinity)
                }
            }.background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle(payload.comments.count > 1 ? "分享对话链卡片" : "分享评论卡片")
                .navigationBarTitleDisplayMode(.inline)
                .softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        AppSheetCloseButton { dismiss() }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            showsFooterQR.toggle()
                        } label: {
                            Label(
                                showsFooterQR ? "隐藏二维码与来源" : "显示二维码与来源",
                                systemImage: showsFooterQR ? "qrcode" : "qrcode.viewfinder"
                            ).labelStyle(.iconOnly)
                        }.tint(.primary).accessibilityLabel(showsFooterQR ? "隐藏二维码与来源" : "显示二维码与来源")
                        Button {
                            Task { await exportCardImage(isShare: true) }
                        } label: {
                            Label("分享", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
                        }.tint(.primary).disabled(isExporting).accessibilityLabel("分享")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await exportCardImage(isShare: false) }
                        } label: {
                            if isExporting {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("保存")
                            }
                        }.buttonStyle(.borderedProminent).tint(appTintColor).fontWeight(.semibold)
                            .disabled(isExporting).accessibilityLabel("保存到相册")
                    }
                }.toolbarVisibility(.hidden, for: .bottomBar).task {
                await preloadAvatars()
            }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
    }
    private func cardContent(displayColorScheme: ColorScheme, width: CGFloat) -> some View {
        let cardBg = displayColorScheme == .dark ? Color(uiColor: .secondarySystemGroupedBackground) : Color.white
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(payload.comments.enumerated()), id: \.element.id) { index, comment in
                if index > 0 { Divider().padding(.horizontal, 16) }
                commentCardRow(comment)
            }
            if showsFooterQR {
                Divider().padding(.horizontal, 16)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("cilicili · 评论分享").font(.caption.weight(.semibold)).foregroundStyle(.primary)
                        if !shareURLString.isEmpty { Text("识别右侧二维码定位原评论").font(.caption2).foregroundStyle(.secondary) }
                        Text(BiliFormatters.publishDate(Int(Date().timeIntervalSince1970))).font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if let qrImage {
                        Button {
                            CommentCopyAction.copy(shareURLString)
                            onToast("已复制评论定位链接")
                        } label: {
                            Image(uiImage: qrImage).interpolation(.none).resizable().frame(width: 64, height: 64)
                                .padding(4).background(
                                    Color.white, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }.buttonStyle(.plain).accessibilityLabel("复制评论定位链接").accessibilityHint("轻点复制原评论链接")
                    }
                }.padding(16)
            }
        }.frame(width: width, alignment: .leading).background(
            cardBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private func commentCardRow(_ comment: Comment) -> some View {
        let avatarURL = comment.member?.avatar?.normalizedBiliURL() ?? ""
        let avatarImage = avatarsByURL[avatarURL]
        let authorName = comment.member?.uname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "用户"
        let isUP = payload.contentOwnerMID != nil && Int(comment.member?.mid ?? "") == payload.contentOwnerMID
        let messageText = comment.content?.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return HStack(alignment: .top, spacing: 10) {
            Group {
                if let avatarImage {
                    Image(uiImage: avatarImage).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.tertiary)
                }
            }.frame(width: 34, height: 34).clipShape(Circle())
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(authorName.isEmpty ? "用户" : authorName).font(.subheadline.weight(.semibold)).foregroundStyle(
                        .primary
                    ).lineLimit(1)
                    if isUP { BilibiliUPBadge(size: 14, color: appTintColor) }
                    Spacer(minLength: 4)
                    if let like = comment.like, like > 0 {
                        Label(BiliFormatters.compactCount(like), systemImage: "hand.thumbsup").font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if !messageText.isEmpty {
                    Text(messageText).font(.subheadline).foregroundStyle(.primary).fixedSize(
                        horizontal: false, vertical: true)
                }
                if let timeText = BiliFormatters.relativeTime(comment.ctime).nilIfEmpty {
                    Text(timeText).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }.padding(16)
    }
    private func preloadAvatars() async {
        for comment in payload.comments {
            guard let urlString = comment.member?.avatar?.normalizedBiliURL(), avatarsByURL[urlString] == nil,
                let url = URL(string: urlString)
            else { continue }
            if let image = await RemoteImageCache.shared.load(url: url, scale: 3, targetPixelSize: 108) {
                avatarsByURL[urlString] = image
            }
        }
    }
    private func exportCardImage(isShare: Bool) async {
        isExporting = true
        defer { isExporting = false }
        let renderer = ImageRenderer(
            content: cardContent(
                displayColorScheme: colorScheme, width: CommentShareCardLayoutPolicy.exportCardWidth
            ).environment(\.colorScheme, colorScheme).environment(\.appThemeTintColor, appTintColor))
        renderer.scale = 3.0
        guard let image = renderer.uiImage else {
            onToast("生成评论卡片失败")
            return
        }
        if isShare {
            dismiss()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(260))
                CommentActivitySharePresenter.present(items: [image])
            }
        } else {
            let saved = await ZoomyPhotoLibrarySaver.saveImage(image)
            if saved {
                Haptics.success()
                onToast("已保存评论卡片到相册")
                dismiss()
            } else {
                onToast("请允许保存图片到相册权限")
            }
        }
    }
}

@MainActor private enum CommentActivitySharePresenter {
    static func present(items: [Any]) {
        guard let root = UIApplication.shared.playbackDetailForegroundKeyWindow?.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController, !next.isBeingDismissed {
            presenter = next
        }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        presenter.present(controller, animated: true)
    }
}

enum CommentRowMetrics {
    static let avatarSize: CGFloat = 34
    static let replyRootAvatarSize: CGFloat = 36
    static let subReplyAvatarSize: CGFloat = 30
    static let nestedSubReplyAvatarSize: CGFloat = 28
    static let avatarSpacing: CGFloat = 10
    static let contentLeadingOffset: CGFloat = avatarSize + avatarSpacing
    static let subReplyContentLeadingOffset: CGFloat = subReplyAvatarSize + avatarSpacing
    static let nestedSubReplyContentLeadingOffset: CGFloat = nestedSubReplyAvatarSize + avatarSpacing
}

struct CommentSheetSectionBand: View {
    var body: some View { Rectangle().fill(Color(uiColor: .secondarySystemFill).opacity(0.6)).frame(height: 6) }
}

struct CommentPinnedBadge: View {
    var body: some View {
        Text("置顶").font(.caption2.weight(.semibold)).foregroundStyle(CommentPalette.secondaryMeta)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .accessibilityLabel("置顶评论")
    }
}

struct CommentUpLikedBadge: View {
    var body: some View {
        Text("UP主觉得很赞").font(.caption2.weight(.medium)).foregroundStyle(CommentPalette.secondaryMeta)
            .padding(.horizontal, 7).padding(.vertical, 2.5)
            .background(Color(uiColor: .secondarySystemFill), in: Capsule())
    }
}

nonisolated enum CommentRepliesHeaderBarPolicy {
    static let showsViewModePicker = false

    static func showsSortControl(isTreeMode: Bool) -> Bool {
        !isTreeMode
    }
}

struct CommentRepliesHeaderBar: View {
    let totalCount: Int
    let selectedSort: CommentSort
    var isInteractive: Bool = true
    var isTreeMode: Bool = false
    var isLoadingAllForTree: Bool = false
    var treeProgress: Double = 0
    let selectSort: (CommentSort) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text("全部回复 · \(BiliFormatters.compactCount(max(totalCount, 0)))").font(.footnote.weight(.semibold))
                    .foregroundStyle(CommentPalette.authorName).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 6)
                if isLoadingAllForTree || CommentRepliesHeaderBarPolicy.showsSortControl(isTreeMode: isTreeMode) {
                    HStack(spacing: 6) {
                        if isLoadingAllForTree { ProgressView().controlSize(.mini) }
                        if CommentRepliesHeaderBarPolicy.showsSortControl(isTreeMode: isTreeMode) {
                            CommentSortControl(
                                selectedSort: selectedSort, isInteractive: isInteractive, style: .compact,
                                selectSort: selectSort
                            ).fixedSize()
                        }
                    }
                }
            }
            if isLoadingAllForTree { ProgressView(value: min(max(treeProgress, 0.05), 1)).tint(.secondary) }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("comments.replies.header")
    }
}

struct CommentRowLayout<Avatar: View, Header: View, BodyContent: View, Media: View, Reply: View>: View {
    let avatar: Avatar
    let header: Header
    let bodyContent: BodyContent
    let media: Media
    let reply: Reply
    let showsUpLikedBadge: Bool
    let fullRowReplyAction: (() -> Void)?
    let fullRowReplyAccessibilityLabel: String
    init(
        showsUpLikedBadge: Bool = false, fullRowReplyAction: (() -> Void)? = nil,
        fullRowReplyAccessibilityLabel: String = "回复评论", @ViewBuilder avatar: () -> Avatar,
        @ViewBuilder header: () -> Header, @ViewBuilder bodyContent: () -> BodyContent, @ViewBuilder media: () -> Media,
        @ViewBuilder reply: () -> Reply
    ) {
        self.avatar = avatar()
        self.header = header()
        self.bodyContent = bodyContent()
        self.media = media()
        self.reply = reply()
        self.showsUpLikedBadge = showsUpLikedBadge
        self.fullRowReplyAction = fullRowReplyAction
        self.fullRowReplyAccessibilityLabel = fullRowReplyAccessibilityLabel
    }
    var body: some View {
        DynamicCommentFullRowReplyTarget(action: fullRowReplyAction, accessibilityLabel: fullRowReplyAccessibilityLabel)
        {
            HStack(alignment: .top, spacing: CommentRowMetrics.avatarSpacing) {
                avatar
                VStack(alignment: .leading, spacing: 0) {
                    header
                    bodyContent.padding(.top, 4)
                    if showsUpLikedBadge { CommentUpLikedBadge().padding(.top, 6) }
                    media.padding(.top, 8)
                    reply.padding(.top, 8)
                }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            }.padding(.vertical, 12)
        }
    }
}

struct DynamicCommentFullRowReplyTarget<Content: View>: View {
    let action: (() -> Void)?
    let accessibilityLabel: String
    @ViewBuilder let content: () -> Content
    init(action: (() -> Void)?, accessibilityLabel: String, @ViewBuilder content: @escaping () -> Content) {
        self.action = action
        self.accessibilityLabel = accessibilityLabel
        self.content = content
    }
    var body: some View {
        ZStack(alignment: .topLeading) {
            if let action {
                Button(action: action) {
                    HStack(spacing: 0) { Spacer(minLength: 0) }.frame(
                        maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
                    ).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(accessibilityLabel).accessibilityHint("轻点以回复")
                    .accessibilityIdentifier("dynamic.comment.reply.fullRow")
            }
            content().zIndex(1)
        }.frame(maxWidth: .infinity, minHeight: action == nil ? nil : 44, alignment: .topLeading).dynamicCommentHitArea(
            .reply)
    }
}

private struct CommentHighlightFlashModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isHighlighted: Bool
    let tintColor: Color
    let steadyOpacity: Double
    let trigger: Int
    @State private var flashOpacity: Double = 0
    func body(content: Content) -> some View {
        content.background(tintColor.opacity(flashOpacity)).onAppear { triggerFlashIfNeeded() }.onChange(
            of: isHighlighted
        ) { _, _ in triggerFlashIfNeeded() }.onChange(of: trigger) { _, _ in triggerFlashIfNeeded() }
    }
    private func triggerFlashIfNeeded() {
        guard isHighlighted else {
            flashOpacity = 0
            return
        }
        if reduceMotion {
            flashOpacity = max(0.10, steadyOpacity)
            return
        }
        flashOpacity = max(0.18, steadyOpacity)
        withAnimation(.easeOut(duration: 0.95).delay(0.15)) { flashOpacity = steadyOpacity }
    }
}

struct CommentSheetToolbarConfiguration {
    let onDismiss: () -> Void
    let onRefresh: () -> Void
}

enum CommentSheetLevel { case primary, secondary }

enum VideoDetailSheetHeightPolicy {
    static let narrowBelowPlayerThreshold: CGFloat = 300
    static let narrowFallbackFraction: CGFloat = 0.56
    static let largeDetentMergeThreshold: CGFloat = 85
    static let compactSelectionMinHeight: CGFloat = 230
    static func belowVideoDetentHeight(
        containerHeight: CGFloat, playerBottomY: CGFloat, bottomSafeAreaInset _: CGFloat,
        videoAspectRatio: CGFloat? = nil
    ) -> CGFloat? {
        AppSheetSizingPolicy.belowVideoDetentHeight(
            containerHeight: containerHeight,
            playerBottomY: playerBottomY,
            videoAspectRatio: videoAspectRatio
        )
    }
    static func compactSelectionDetents(itemCount: Int, belowVideoMaxHeight: CGFloat?, containerHeight: CGFloat) -> (
        detents: Set<PresentationDetent>, initial: PresentationDetent
    ) {
        let contentHeight = CGFloat(56 + 26 + max(itemCount, 1) * 79)
        let narrowCap =
            (belowVideoMaxHeight ?? 0) > 0 && (belowVideoMaxHeight ?? 0) < narrowBelowPlayerThreshold
            ? (containerHeight * narrowFallbackFraction).rounded(.down) : belowVideoMaxHeight
        let cap = narrowCap ?? (containerHeight * CommentInteractionSettings.limitedSheetDetentFraction).rounded(.down)
        let fitted = max(compactSelectionMinHeight, min(contentHeight, cap))
        let initialDetent = PresentationDetent.height(fitted)
        let needsScrollMore = contentHeight > fitted + 20
        let hasRoomForLarge = (containerHeight - fitted) >= largeDetentMergeThreshold
        if belowVideoMaxHeight == nil && needsScrollMore && hasRoomForLarge {
            return ([initialDetent, .large], initialDetent)
        }
        return ([initialDetent], initialDetent)
    }
}

enum CommentSheetPresentationPolicy {
    static func shouldLimitHeight(limitsMaxHeight: Bool, verticalSizeClass: UserInterfaceSizeClass?) -> Bool {
        limitsMaxHeight && verticalSizeClass != .compact
    }
    static func detents(
        limitsMaxHeight: Bool, verticalSizeClass: UserInterfaceSizeClass?, videoDetailMaxHeight: CGFloat? = nil,
        sheetLevel: CommentSheetLevel = .primary, containerHeight: CGFloat = 900,
        portraitVideoMaxFraction: CGFloat? = nil
    ) -> (detents: Set<PresentationDetent>, initial: PresentationDetent) {
        if let portraitVideoMaxFraction,
           portraitVideoMaxFraction.isFinite,
           portraitVideoMaxFraction > 0,
           portraitVideoMaxFraction < 1
        {
            let cappedDetent = PresentationDetent.fraction(portraitVideoMaxFraction)
            return ([cappedDetent], cappedDetent)
        }
        if shouldLimitHeight(limitsMaxHeight: limitsMaxHeight, verticalSizeClass: verticalSizeClass) {
            if let videoDetailMaxHeight, videoDetailMaxHeight > 0 {
                let isNarrow = videoDetailMaxHeight < VideoDetailSheetHeightPolicy.narrowBelowPlayerThreshold
                let initialHeight =
                    isNarrow
                    ? (containerHeight * VideoDetailSheetHeightPolicy.narrowFallbackFraction).rounded(.down)
                    : videoDetailMaxHeight
                let initialDetent: PresentationDetent =
                    isNarrow
                    ? .fraction(VideoDetailSheetHeightPolicy.narrowFallbackFraction) : .height(videoDetailMaxHeight)
                return ([initialDetent], initialDetent)
            }
            let fraction =
                sheetLevel == .secondary
                ? CommentInteractionSettings.secondarySheetDetentFraction
                : CommentInteractionSettings.limitedSheetDetentFraction
            let initialDetent = PresentationDetent.fraction(fraction)
            return ([initialDetent, .large], initialDetent)
        }
        return ([.medium, .large], .medium)
    }
}

private struct CommentSheetPresentation: ViewModifier {
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    @Environment(\.videoDetailBelowPlayerSheetMaxHeight) private var videoDetailBelowPlayerSheetMaxHeight
    @Environment(\.appVideoSheetContext) private var videoSheetContext
    @Environment(\.appAdaptiveVideoSheetManagedDetents) private var managedDetents
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    @State private var selectedDetent: PresentationDetent = .medium
    let sheetLevel: CommentSheetLevel
    let onDismiss: () -> Void
    let onRefresh: () -> Void
    func body(content: Content) -> some View {
        let contentColorScheme = appContentColorScheme ?? inheritedColorScheme
        let activeVideoSheetContext = splitColumnOverlay?.videoSheetContext ?? videoSheetContext
        let resolvedVideoDetailMaxHeight =
            activeVideoSheetContext.belowVideoDetentHeight
            ?? (activeVideoSheetContext.isPortraitVideo
                ? nil
                : (videoDetailBelowPlayerSheetMaxHeight ?? splitColumnOverlay?.stackedBelowPlayerSheetMaxHeight))
        let portraitVideoMaxFraction = activeVideoSheetContext.portraitVideoSheetMaxFraction
        let shouldLimitHeight =
            (resolvedVideoDetailMaxHeight != nil || horizontalSizeClass != .regular)
            && CommentSheetPresentationPolicy.shouldLimitHeight(
                limitsMaxHeight: CommentInteractionSettings.defaultLimitsSheetMaxHeight,
                verticalSizeClass: verticalSizeClass)
        if splitSheetDismiss != nil || managedDetents {
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
                .appSynchronizedSheetAppearance(colorScheme: contentColorScheme).environment(
                    \.commentSheetToolbarConfiguration,
                    CommentSheetToolbarConfiguration(onDismiss: onDismiss, onRefresh: onRefresh))
        } else if let resolvedVideoDetailMaxHeight, resolvedVideoDetailMaxHeight > 0 {
            let stackedSpec = AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                kind: .mediumOrLarge,
                belowVideoHeight: resolvedVideoDetailMaxHeight,
                requiresDualDetentForEdgeAttachment: activeVideoSheetContext.requiresDualDetentForBelowVideoEdgeAttachment
            )
            let selectionBinding = Binding<PresentationDetent>(
                get: { stackedSpec.detents.contains(selectedDetent) ? selectedDetent : stackedSpec.initialDetent },
                set: { selectedDetent = $0 }
            )
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
                .appSynchronizedSheetAppearance(colorScheme: contentColorScheme)
                .presentationDetents(stackedSpec.detents, selection: selectionBinding)
                .presentationContentInteraction(.scrolls)
                .presentationDragIndicator(.visible)
                .appFullWidthSheetPresentation(
                    fallbackWidth: activeVideoSheetContext.containerWidth > 0
                        ? activeVideoSheetContext.containerWidth : nil
                )
                .onAppear { selectedDetent = stackedSpec.initialDetent }
                .environment(
                    \.commentSheetToolbarConfiguration,
                    CommentSheetToolbarConfiguration(onDismiss: onDismiss, onRefresh: onRefresh))
        } else {
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
                .appSynchronizedSheetAppearance(colorScheme: contentColorScheme)
                .commentSheetHeightDetents(
                    limitsHeight: shouldLimitHeight, videoDetailMaxHeight: resolvedVideoDetailMaxHeight,
                    portraitVideoMaxFraction: portraitVideoMaxFraction,
                    sheetLevel: sheetLevel, selectedDetent: $selectedDetent
                ).presentationDragIndicator(.visible).appFullWidthSheetPresentation().environment(
                    \.commentSheetToolbarConfiguration,
                    CommentSheetToolbarConfiguration(onDismiss: onDismiss, onRefresh: onRefresh))
        }
    }
}

private struct VideoDetailBelowPlayerSheetDetentsModifier: ViewModifier {
    @Environment(\.videoDetailBelowPlayerSheetMaxHeight) private var belowPlayerMaxHeight
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    @Environment(\.appVideoSheetContext) private var videoSheetContext
    @Environment(\.appAdaptiveVideoSheetManagedDetents) private var managedDetents
    @State private var selectedDetent: PresentationDetent?
    let fallback: Set<PresentationDetent>
    func body(content: Content) -> some View {
        let activeVideoSheetContext = splitColumnOverlay?.videoSheetContext ?? videoSheetContext
        let resolvedBelowVideoMaxHeight =
            activeVideoSheetContext.belowVideoDetentHeight
            ?? (activeVideoSheetContext.isPortraitVideo
                ? nil
                : (belowPlayerMaxHeight ?? splitColumnOverlay?.stackedBelowPlayerSheetMaxHeight))
        if managedDetents || activeVideoSheetContext.wideMode != .sheet {
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
        } else if let portraitMaxFraction = activeVideoSheetContext.portraitVideoSheetMaxFraction {
            let cappedDetents: Set<PresentationDetent> =
                fallback == [.medium] ? [.medium] : [.fraction(portraitMaxFraction)]
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
                .presentationDetents(cappedDetents)
                .presentationContentInteraction(.scrolls)
                .presentationSizing(.form)
        } else if let maxHeight = resolvedBelowVideoMaxHeight, maxHeight > 0 {
            let spec = AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                kind: fallback == [.medium] ? .shortContent : .mediumOrLarge,
                belowVideoHeight: maxHeight,
                requiresDualDetentForEdgeAttachment: activeVideoSheetContext.requiresDualDetentForBelowVideoEdgeAttachment
            )
            let selectionBinding = Binding<PresentationDetent>(
                get: {
                    if let selectedDetent, spec.detents.contains(selectedDetent) {
                        return selectedDetent
                    }
                    return spec.initialDetent
                },
                set: { selectedDetent = $0 }
            )
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
                .presentationDetents(spec.detents, selection: selectionBinding)
                .presentationContentInteraction(.scrolls)
                .onAppear { selectedDetent = spec.initialDetent }
                .presentationSizing(.form)
        } else {
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false).presentationDetents(fallback)
                .presentationSizing(.form)
        }
    }
}

extension View {
    func commentChildRouteEnvironment(
        openProfile: @escaping (VideoOwner) -> Void, fallbackOpenURL: ((URL) -> Void)?
    ) -> some View {
        environment(\.openVideoOwnerRouteAction, openProfile).environment(\.openAppURLAction) { url in
            if let owner = AppLinkRouter.userOwner(from: url) { openProfile(owner) } else { fallbackOpenURL?(url) }
        }.environment(\.openVideoAction, nil).environment(\.openLiveRoomAction, nil).environment(
            \.openPgcSeasonRouteAction, nil)
    }
    func commentOwnerProfileSheet(route: Binding<CommentOwnerProfileRoute?>) -> some View {
        sheet(item: route) { item in
            NavigationStack {
                UploaderView(owner: item.owner, horizontalInset: 20, isPresentedInSheet: true).environment(\.openVideoOwnerRouteAction, nil)
                    .environment(\.openVideoAction, nil).environment(\.openLiveRoomAction, nil).environment(
                        \.openPgcSeasonRouteAction, nil
                    ).videoDestinations().appNativeSheetRootChrome(
                        title: item.owner.name,
                        closeAccessibilityIdentifier: "comment.profile.close"
                    ) {
                        route.wrappedValue = nil
                    }
            }.softTopScrollEdgeContainer().appNativeNonVideoSheetSizing(
                kind: .detailContent, wideSizing: .page
            ).accessibilityIdentifier("comment.profile.sheet")
        }
    }
    @ViewBuilder func commentCopyContextMenu(text: String?, title: String) -> some View {
        if let copyText = text?.commentCopyText {
            contextMenu { Button(title, systemImage: "doc.on.doc") { CommentCopyAction.copy(copyText) } }
        } else {
            self
        }
    }
    func commentActionsMenu(
        longPressEnabled: Bool, text: String?, copyTitle: String, replyAction: (() -> Void)?, comment: Comment? = nil
    ) -> some View {
        modifier(
            CommentActionsMenu(
                longPressEnabled: longPressEnabled, text: text, copyTitle: copyTitle, replyAction: replyAction,
                comment: comment))
    }
    func commentLikeTarget(oid: String?, type: Int?, referer: String) -> some View {
        environment(\.commentLikeTarget, CommentLikeTarget(oid: oid, type: type, referer: referer))
    }
    func commentActionModals(
        coordinator: CommentActionCoordinator, libraryStore: LibraryStore,
        forcedColorScheme: ColorScheme? = nil, onToast: ((String) -> Void)? = nil
    ) -> some View {
        modifier(
            CommentActionModalsModifier(
                coordinator: coordinator, libraryStore: libraryStore,
                forcedColorScheme: forcedColorScheme, onToast: onToast))
    }
    func commentTreeLoadConfirmation(
        coordinator: CommentReplyTreeCoordinator, onConfirm: @escaping @MainActor () -> Void
    ) -> some View {
        alert(
            "加载全部回复以展示完整树状对话？",
            isPresented: Binding(
                get: { coordinator.showLoadAllConfirmation },
                set: { if !$0 { coordinator.showLoadAllConfirmation = false } })
        ) {
            Button("加载全部回复", action: onConfirm)
            Button("先看已加载回复") { coordinator.enableTreeWithLoadedReplies() }
            Button("取消", role: .cancel) { coordinator.showLoadAllConfirmation = false }
        } message: {
            Text("当前楼中楼页数较多，也可以先按已加载回复立即切换为树状视图。")
        }
    }
    func commentHighlightFlash(
        isHighlighted: Bool, tintColor: Color, steadyOpacity: Double = 0, trigger: Int = 0
    ) -> some View {
        modifier(
            CommentHighlightFlashModifier(
                isHighlighted: isHighlighted, tintColor: tintColor, steadyOpacity: steadyOpacity, trigger: trigger))
    }
    @ViewBuilder fileprivate func commentSheetHeightDetents(
        limitsHeight: Bool, videoDetailMaxHeight: CGFloat?, portraitVideoMaxFraction: CGFloat? = nil,
        sheetLevel: CommentSheetLevel, selectedDetent: Binding<PresentationDetent>
    ) -> some View {
        let policy = CommentSheetPresentationPolicy.detents(
            limitsMaxHeight: limitsHeight, verticalSizeClass: limitsHeight ? .regular : .compact,
            videoDetailMaxHeight: videoDetailMaxHeight, sheetLevel: sheetLevel,
            portraitVideoMaxFraction: portraitVideoMaxFraction)
        if limitsHeight || portraitVideoMaxFraction != nil {
            self.presentationDetents(policy.detents).presentationContentInteraction(.scrolls)
        } else {
            self.presentationDetents(policy.detents, selection: selectedDetent).presentationContentInteraction(.resizes)
        }
    }
    func commentSheetPresentation(
        level: CommentSheetLevel = .primary, onDismiss: @escaping () -> Void = {}, onRefresh: @escaping () -> Void = {}
    ) -> some View { modifier(CommentSheetPresentation(sheetLevel: level, onDismiss: onDismiss, onRefresh: onRefresh)) }
    func videoDetailBelowPlayerSheetDetents(fallback: Set<PresentationDetent> = [.medium, .large]) -> some View {
        modifier(VideoDetailBelowPlayerSheetDetentsModifier(fallback: fallback))
    }
}

import Combine
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

@MainActor
final class CommentTranslationStore: ObservableObject {
    static let shared = CommentTranslationStore()

    struct Entry: Equatable {
        var translatedContent: CommentContent?
        var showsTranslated: Bool
        var isLoading: Bool
    }

    @Published private var entries: [Int: Entry] = [:]
    let translationToggledPublisher = PassthroughSubject<Int, Never>()
    let entryChangedPublisher = PassthroughSubject<Int, Never>()

    private init() {}

    func entry(for rpid: Int) -> Entry? {
        entries[rpid]
    }

    func displayedContent(for comment: Comment) -> CommentContent? {
        guard let entry = entries[comment.rpid],
              entry.showsTranslated,
              let translatedContent = entry.translatedContent
        else {
            return comment.content
        }
        return translatedContent
    }

    func isShowingTranslation(for rpid: Int) -> Bool {
        entries[rpid]?.showsTranslated == true
    }

    func isLoading(for rpid: Int) -> Bool {
        entries[rpid]?.isLoading == true
    }

    func setCachedTranslation(_ content: CommentContent, for rpid: Int, show: Bool = true) {
        entries[rpid] = Entry(
            translatedContent: content,
            showsTranslated: show,
            isLoading: false
        )
        entryChangedPublisher.send(rpid)
        translationToggledPublisher.send(rpid)
    }

    func toggleTranslation(
        for comment: Comment,
        target: CommentLikeTarget?,
        api: BiliAPIClient,
        onToast: (@MainActor (String) -> Void)? = nil
    ) async {
        let rpid = comment.rpid
        guard rpid > 0 else { return }

        var existing = entries[rpid] ?? Entry(translatedContent: nil, showsTranslated: false, isLoading: false)
        guard !existing.isLoading else { return }

        if existing.showsTranslated {
            existing.showsTranslated = false
            entries[rpid] = existing
            entryChangedPublisher.send(rpid)
            translationToggledPublisher.send(rpid)
            return
        }

        if existing.translatedContent != nil {
            existing.showsTranslated = true
            entries[rpid] = existing
            entryChangedPublisher.send(rpid)
            translationToggledPublisher.send(rpid)
            return
        }

        guard let target, !target.oid.isEmpty, target.type > 0 else {
            onToast?("缺少评论上下文，暂无法翻译")
            return
        }

        existing.isLoading = true
        entries[rpid] = existing
        entryChangedPublisher.send(rpid)

        do {
            let translated = try await api.translateComment(
                oid: target.oid,
                type: target.type,
                rpid: rpid
            )
            entries[rpid] = Entry(
                translatedContent: translated,
                showsTranslated: true,
                isLoading: false
            )
            entryChangedPublisher.send(rpid)
            translationToggledPublisher.send(rpid)
        } catch {
            entries[rpid]?.isLoading = false
            entryChangedPublisher.send(rpid)
            onToast?("翻译失败：\(error.localizedDescription)")
        }
    }

    func clear() {
        entries.removeAll()
    }
}

struct CommentRichMetadataView: View {
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.appThemeTintColor) private var appTintColor

    let comment: Comment
    let displayedContent: CommentContent?

    private var hasVoteOption: Bool {
        guard let voteOption = comment.voteOption else { return false }
        return !voteOption.desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var showsFallbackUpLikedBadge: Bool {
        comment.isUpLiked && !comment.hasUpLikedCardLabel
    }

    private var hasCardLabels: Bool {
        showsFallbackUpLikedBadge || !comment.cardLabels.isEmpty
    }

    private var embeddedVote: CommentVoteRef? {
        displayedContent?.vote ?? comment.content?.vote
    }

    var body: some View {
        if hasVoteOption || hasCardLabels || embeddedVote != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let voteOption = comment.voteOption,
                   !voteOption.desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    voteOptionRow(voteOption)
                }

                if let vote = embeddedVote, (!vote.title.isEmpty || vote.id > 0) {
                    voteCardView(vote)
                }

                if hasCardLabels {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if showsFallbackUpLikedBadge {
                                CommentUpLikedBadge()
                            }
                            ForEach(Array(comment.cardLabels.enumerated()), id: \.offset) { _, label in
                                cardLabelChip(label)
                            }
                        }
                    }
                }
            }
            .padding(.top, 6)
        }
    }

    @ViewBuilder
    private func voteOptionRow(_ option: CommentVoteOption) -> some View {
        let labelText: String = {
            switch option.labelKind {
            case .red:
                return "红方"
            case .blue:
                return "蓝方"
            case .unspecified, .plain:
                return "投票"
            }
        }()
        let labelColor: Color = {
            switch option.labelKind {
            case .red:
                return .pink
            case .blue:
                return .blue
            case .unspecified, .plain:
                return .secondary
            }
        }()
        let content = HStack(spacing: 6) {
            Text(labelText)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(labelColor)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(labelColor.opacity(0.12), in: Capsule())

            Text(option.desc)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }

        if let voteID = option.voteID,
           voteID > 0,
           let url = URL(string: "https://t.bilibili.com/vote/h5/index/#/result?vote_id=\(voteID)") {
            Button {
                openAppURL?(url)
            } label: {
                content
            }
            .buttonStyle(.plain)
            .dynamicCommentHitArea(.control)
        } else {
            content
        }
    }

    private func voteCardView(_ vote: CommentVoteRef) -> some View {
        let voteURL = vote.id > 0
            ? URL(string: "https://t.bilibili.com/vote/h5/index/#/result?vote_id=\(vote.id)")
            : nil
        return Button {
            if let voteURL {
                openAppURL?(voteURL)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appTintColor)
                    .frame(width: 28, height: 28)
                    .background(appTintColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(vote.title.isEmpty ? "评论投票" : vote.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let count = vote.count {
                        Text("\(BiliFormatters.compactCount(count)) 人参与")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Color(uiColor: .secondarySystemFill),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(voteURL == nil)
        .dynamicCommentHitArea(.control)
    }

    @ViewBuilder
    private func cardLabelChip(_ label: CommentCardLabel) -> some View {
        let chip = Text(label.textContent)
            .font(.caption2.weight(.medium))
            .foregroundStyle(appTintColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(appTintColor.opacity(0.1), in: Capsule())

        if let rawURL = label.jumpURL,
           let url = URL(string: rawURL.normalizedBiliURL()) {
            Button {
                openAppURL?(url)
            } label: {
                chip
            }
            .buttonStyle(.plain)
            .dynamicCommentHitArea(.control)
        } else {
            chip
        }
    }
}

struct CommentTranslatableBodyView: View {
    private let translationStore = CommentTranslationStore.shared
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.commentLikeTarget) private var commentLikeTarget
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.commentActionCoordinator) private var coordinator
    @Environment(\.appThemeTintColor) private var appTintColor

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

    @State private var translationEntry: CommentTranslationStore.Entry?

    private var activeEntry: CommentTranslationStore.Entry? {
        translationEntry ?? translationStore.entry(for: comment.rpid)
    }

    var body: some View {
        let entry = activeEntry
        let displayedContent: CommentContent? = {
            if let entry, entry.showsTranslated, let translated = entry.translatedContent {
                return translated
            }
            return comment.content
        }()

        VStack(alignment: .leading, spacing: 0) {
            CommentBodyText(
                content: displayedContent,
                font: font,
                textColor: textColor,
                emoteSize: emoteSize,
                leadingName: leadingName,
                leadingNameColor: leadingNameColor,
                showsLeadingUPBadge: showsLeadingUPBadge,
                typographyRole: typographyRole,
                onNonLinkTap: onNonLinkTap,
                onExpand: onExpand
            )

            if comment.canTranslate {
                translationToggleButton(entry: entry)
                    .padding(.top, 4)
            }

            CommentRichMetadataView(
                comment: comment,
                displayedContent: displayedContent
            )
        }
        .onAppear {
            translationEntry = translationStore.entry(for: comment.rpid)
        }
        .onChange(of: comment.rpid) { _, newRPID in
            translationEntry = translationStore.entry(for: newRPID)
        }
        .onReceive(translationStore.entryChangedPublisher) { changedID in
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
                    for: comment,
                    target: commentLikeTarget ?? moderationContext?.target,
                    api: moderationContext?.api ?? dependencies.api,
                    onToast: { message in
                        coordinator?.showToast(message)
                    }
                )
            }
        } label: {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "translate")
                        .font(.caption2.weight(.semibold))
                }
                Text(isTranslated ? "查看原文" : "翻译")
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(isTranslated ? appTintColor : CommentPalette.secondaryMeta)
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .dynamicCommentHitArea(.control)
    }
}

struct CommentEmotePreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.appThemeTintColor) private var appTintColor

    let item: BiliEmotePreviewItem
    let onToast: (String) -> Void

    @State private var loadedImage: UIImage?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                        .frame(width: 112, height: 112)

                    if let loadedImage {
                        Image(uiImage: loadedImage)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 88, height: 88)
                    } else {
                        ProgressView()
                    }
                }
                .padding(.top, 8)

                VStack(spacing: 4) {
                    Text(item.token)
                        .font(.headline)
                    if let jumpTitle = item.jumpTitle, !jumpTitle.isEmpty {
                        Text(jumpTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        CommentCopyAction.copy(item.token)
                        dismiss()
                        onToast("已复制表情名称")
                    } label: {
                        Label("复制表情名称", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    if let jumpURL = item.jumpURL {
                        Button {
                            dismiss()
                            openAppURL?(jumpURL)
                        } label: {
                            Label("表情详情", systemImage: "arrow.up.right.square")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appTintColor)
                    }
                }
                .padding(.horizontal, 20)

                Spacer(minLength: 0)
            }
            .navigationTitle("表情预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: item.id) {
                let targetURL = item.animatedURL ?? item.imageURL
                if let image = await RemoteImageCache.shared.load(
                    url: targetURL,
                    scale: 3,
                    targetPixelSize: 264
                ) {
                    loadedImage = image
                } else {
                    loadedImage = BiliEmoteImageStore.shared.cachedImage(for: item.imageURL)
                }
            }
        }
        .presentationDetents([.height(290), .medium])
        .presentationDragIndicator(.visible)
    }
}

struct CommentShareCardPayload: Identifiable {
    let id = UUID()
    let comments: [Comment]
    let target: CommentLikeTarget?
    let contentOwnerMID: Int?

    init(
        comments: [Comment],
        target: CommentLikeTarget?,
        contentOwnerMID: Int?
    ) {
        self.comments = comments
        self.target = target
        self.contentOwnerMID = contentOwnerMID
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
    @State private var shareActivityItems: [Any]?

    private var cardWidth: CGFloat { 350 }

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
            ScrollView {
                VStack(spacing: 16) {
                    cardContent(displayColorScheme: colorScheme)
                        .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(payload.comments.count > 1 ? "保存对话链卡片" : "保存评论卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsFooterQR.toggle()
                    } label: {
                        Image(systemName: showsFooterQR ? "qrcode" : "qrcode.viewfinder")
                    }
                    .accessibilityLabel(showsFooterQR ? "隐藏二维码与来源" : "显示二维码与来源")
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button {
                        Task { await exportCardImage(isShare: true) }
                    } label: {
                        Label("分享", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isExporting)

                    Button {
                        Task { await exportCardImage(isShare: false) }
                    } label: {
                        Label(isExporting ? "生成中..." : "保存到相册", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appTintColor)
                    .disabled(isExporting)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial)
            }
            .sheet(isPresented: Binding(
                get: { shareActivityItems != nil },
                set: { if !$0 { shareActivityItems = nil } }
            )) {
                if let shareActivityItems {
                    CommentActivityShareSheet(items: shareActivityItems)
                }
            }
            .task {
                await preloadAvatars()
            }
        }
    }

    private func cardContent(displayColorScheme: ColorScheme) -> some View {
        let cardBg = displayColorScheme == .dark ? Color(uiColor: .secondarySystemGroupedBackground) : Color.white
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(payload.comments.enumerated()), id: \.element.id) { index, comment in
                if index > 0 {
                    Divider()
                        .padding(.horizontal, 16)
                }
                commentCardRow(comment)
            }

            if showsFooterQR {
                Divider()
                    .padding(.horizontal, 16)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("cilicili · 评论分享")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        if !shareURLString.isEmpty {
                            Text("识别右侧二维码定位原评论")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(BiliFormatters.publishDate(Int(Date().timeIntervalSince1970)))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 8)

                    if let qrImage {
                        Button {
                            CommentCopyAction.copy(shareURLString)
                            onToast("已复制评论定位链接")
                        } label: {
                            Image(uiImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 64, height: 64)
                                .padding(4)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
        }
        .frame(width: cardWidth, alignment: .leading)
        .background(cardBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func commentCardRow(_ comment: Comment) -> some View {
        let avatarURL = comment.member?.avatar?.normalizedBiliURL() ?? ""
        let avatarImage = avatarsByURL[avatarURL]
        let authorName = comment.member?.uname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "用户"
        let isUP = payload.contentOwnerMID != nil
            && Int(comment.member?.mid ?? "") == payload.contentOwnerMID
        let messageText = comment.content?.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return HStack(alignment: .top, spacing: 10) {
            Group {
                if let avatarImage {
                    Image(uiImage: avatarImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 34, height: 34)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(authorName.isEmpty ? "用户" : authorName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if isUP {
                        BilibiliUPBadge(size: 14, color: appTintColor)
                    }
                    Spacer(minLength: 4)
                    if let like = comment.like, like > 0 {
                        Label(BiliFormatters.compactCount(like), systemImage: "hand.thumbsup")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if !messageText.isEmpty {
                    Text(messageText)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let timeText = BiliFormatters.relativeTime(comment.ctime).nilIfEmpty {
                    Text(timeText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
    }

    private func preloadAvatars() async {
        for comment in payload.comments {
            guard let urlString = comment.member?.avatar?.normalizedBiliURL(),
                  avatarsByURL[urlString] == nil,
                  let url = URL(string: urlString)
            else { continue }
            if let image = await RemoteImageCache.shared.load(
                url: url,
                scale: 3,
                targetPixelSize: 108
            ) {
                avatarsByURL[urlString] = image
            }
        }
    }

    private func exportCardImage(isShare: Bool) async {
        isExporting = true
        defer { isExporting = false }

        let renderer = ImageRenderer(
            content: cardContent(displayColorScheme: colorScheme)
                .environment(\.colorScheme, colorScheme)
                .environment(\.appThemeTintColor, appTintColor)
        )
        renderer.scale = 3.0
        guard let image = renderer.uiImage else {
            onToast("生成评论卡片失败")
            return
        }

        if isShare {
            shareActivityItems = [image]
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

private struct CommentActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

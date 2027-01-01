import SwiftUI

nonisolated enum ArticleDetailPresentationPolicy {
    static let minimumInteractiveHeight: CGFloat = 44
    static let chineseCharactersPerMinute = 400

    static func estimatedReadingMinutes(wordCount: Int?) -> Int? {
        guard let wordCount, wordCount > 0 else { return nil }
        return max(1, Int(ceil(Double(wordCount) / Double(chineseCharactersPerMinute))))
    }

    static func wordCountAndReadingTimeSummary(wordCount: Int?) -> String? {
        guard let wordCount, wordCount > 0, let minutes = estimatedReadingMinutes(wordCount: wordCount) else {
            return nil
        }
        return "\(wordCount) 字 · 约 \(minutes) 分钟阅读"
    }
}

struct ArticleDetailDestination: View {
    let route: ArticleRoute
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openURL) private var openURL
    @State private var detail: ArticleDetail?
    @State private var loadErrorMessage: String?
    @State private var isLoading = false
    @State private var isNavigationTitleHidden = false
    var body: some View {
        Group {
            if let detail {
                ArticleDetailView(
                    route: route, detail: detail, api: dependencies.api,
                    isNavigationTitleHidden: $isNavigationTitleHidden, onRefresh: { await loadDetail() })
            } else if let loadErrorMessage {
                ErrorStateView(
                    title: "专栏加载失败", message: loadErrorMessage,
                    horizontalMargin: AdaptiveLayoutPolicy.compactHorizontalInset,
                    retry: { Task { await loadDetail() } }
                )
                    .overlay(alignment: .bottom) {
                        if let fallbackURL = route.webURL {
                            Button {
                                Haptics.light()
                                openURL(fallbackURL)
                            } label: {
                                Label("在浏览器中打开", systemImage: "safari").font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: ArticleDetailPresentationPolicy.minimumInteractiveHeight)
                            }.buttonStyle(.bordered).buttonBorderShape(.capsule).padding(.bottom, 32)
                        }
                    }
            } else {
                ArticleDetailLoadingPlaceholder(route: route)
            }
        }.navigationTitle("").navigationBarTitleDisplayMode(.inline).toolbar {
            DetailStickyAuthorPrincipalToolbar(
                title: "专栏详情", isNavigationTitleHidden: isNavigationTitleHidden, owner: resolvedAuthorOwner,
                avatarURLString: resolvedAuthorOwner?.face,
                avatarAccessibilityLabel: resolvedAuthorOwner.map { "查看作者 \($0.name)" } ?? "")
        }.softTopScrollEdgeContainer().bottomBarBackButton(showsToolbar: detail == nil).navigationHistoryTitle("专栏详情")
            .task(id: route) { await loadDetail() }
    }
    private var resolvedAuthorOwner: VideoOwner? {
        guard let mid = detail?.authorMID ?? route.authorMID, mid > 0 else { return nil }
        return VideoOwner(
            mid: mid, name: detail?.authorName ?? route.authorName ?? "UP主",
            face: detail?.authorAvatarURL?.absoluteString ?? route.authorAvatarURL?.absoluteString ?? "")
    }
    @MainActor private func loadDetail() async {
        guard !isLoading else { return }
        isLoading = true
        loadErrorMessage = nil
        do { detail = try await dependencies.api.fetchArticleDetail(for: route) } catch {
            loadErrorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

private struct ArticleDetailLoadingPlaceholder: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var containerSize: CGSize = .zero
    @State private var trailingChromeClearance: CGFloat = 0
    let route: ArticleRoute
    private var horizontalInset: CGFloat {
        containerSize.width > 0
            ? AdaptiveLayoutPolicy.horizontalInset(
                for: containerSize.width, horizontalSizeClass: horizontalSizeClass,
                containerHeight: containerSize.height, adaptiveEnabled: true)
            : LibraryStore.standardPageHorizontalInset
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let coverURL = route.coverURL {
                    Color(.secondarySystemBackground).aspectRatio(16 / 9, contentMode: .fit).overlay {
                        CachedRemoteImage(url: coverURL, targetPixelSize: 720, animatesAppearance: false) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color.clear
                        }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                    }.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                if !route.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(route.title).font(.title2.weight(.bold)).foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                }
                if let authorName = route.authorName, !authorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    HStack(spacing: 10) {
                        AvatarRemoteImage(urlString: route.authorAvatarURL?.absoluteString, pixelSize: 96) {
                            Image(systemName: "person.crop.circle.fill").foregroundStyle(.secondary)
                        }.frame(width: 34, height: 34).clipShape(Circle())
                        Text(authorName).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                    }
                }
                DelayedLoadingContent {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在加载专栏正文…").font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.top, 8)
                }
            }.padding(.horizontal, horizontalInset).padding(.top, 12).adaptiveReadableWidth()
                .padding(.trailing, trailingChromeClearance)
        }.onAdaptiveViewportChange(.content) { geometry in
            let rounded = CGSize(width: geometry.safeSize.width, height: geometry.safeSize.height.rounded(.down))
            if abs(rounded.width - containerSize.width) > 0.5 || abs(rounded.height - containerSize.height) > 0.5 {
                containerSize = rounded
            }
            if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                trailingChromeClearance = geometry.trailingChromeClearance
            }
        }.duoCoverFullWidthContainer().contentStateCanvasStyle(.standard).background(Color(.systemBackground))
    }
}

private struct ArticleDetailView: View {
    let route: ArticleRoute
    let detail: ArticleDetail
    let api: BiliAPIClient
    @Binding var isNavigationTitleHidden: Bool
    let onRefresh: () async -> Void
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @StateObject private var commentsViewModel: DynamicCommentsViewModel
    @StateObject private var runtimeSettings: DynamicCommentsRuntimeSettingsStore
    @State private var replySheetPresentation: DynamicCommentRepliesSheetPresentation?
    @State private var richCommentComposerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()
    @State private var viewportGeometry: AdaptiveViewportGeometry?
    @State private var currentLikeCount: Int?
    init(
        route: ArticleRoute, detail: ArticleDetail, api: BiliAPIClient, isNavigationTitleHidden: Binding<Bool>,
        onRefresh: @escaping () async -> Void
    ) {
        self.route = route
        self.detail = detail
        self.api = api
        _isNavigationTitleHidden = isNavigationTitleHidden
        self.onRefresh = onRefresh
        _currentLikeCount = State(initialValue: detail.stats?.likeCount ?? route.initialLikeCount)
        _commentsViewModel = StateObject(
            wrappedValue: DynamicCommentsViewModel(
                commentOID: detail.commentOID ?? route.commentOID, commentType: detail.commentType ?? route.commentType,
                replyCount: detail.stats?.replyCount, api: api))
        _runtimeSettings = StateObject(
            wrappedValue: DynamicCommentsRuntimeSettingsStore(libraryStore: api.libraryStore))
    }
    private var resolvedOID: String? { detail.commentOID ?? route.commentOID }
    private var resolvedType: Int? { detail.commentType ?? route.commentType }
    private var resolvedReferer: String { detail.webURL?.absoluteString ?? route.webURL?.absoluteString ?? "" }
    private var previewItems: [ZoomyImagePreviewItem] {
        var items: [ZoomyImagePreviewItem] = []
        if let coverURL = detail.coverURL, !bodyContainsImageURL(coverURL) {
            items.append(
                ZoomyImagePreviewItem(id: coverURL.absoluteString, thumbnailURL: coverURL, viewerURL: coverURL))
        }
        for case .image(_, let url, _, let width, let height) in detail.blocks {
            let validSize = (width ?? 0) > 0 && (height ?? 0) > 0
            items.append(
                ZoomyImagePreviewItem(
                    id: url.absoluteString, thumbnailURL: url, viewerURL: url,
                    aspectRatio: validSize ? width! / height! : nil,
                    originalPixelSize: validSize ? CGSize(width: width!, height: height!) : nil))
        }
        return items
    }
    private func bodyContainsImageURL(_ url: URL) -> Bool {
        detail.blocks.contains {
            if case .image(_, let blockURL, _, _, _) = $0 { return blockURL.absoluteString == url.absoluteString }
            return false
        }
    }
    private var articleInset: CGFloat {
        guard let viewportGeometry else { return api.libraryStore.standardPageHorizontalInset }
        return AdaptiveLayoutPolicy.horizontalInset(
            for: viewportGeometry.safeSize.width, horizontalSizeClass: horizontalSizeClass,
            containerHeight: viewportGeometry.safeSize.height, adaptiveEnabled: true)
    }
    var body: some View {
        let allPreviewItems = previewItems
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let coverURL = detail.coverURL, !bodyContainsImageURL(coverURL) {
                    ArticleRemoteImageBlockView(
                        url: coverURL, caption: nil, width: nil, height: nil, aspectRatio: 16 / 9,
                        previewItems: allPreviewItems)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(detail.title).font(.title2.weight(.bold)).foregroundStyle(.primary).textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                    if detail.categoryName != nil || detail.publishTime != nil || detail.wordCount != nil {
                        metadataRow
                    }
                }
                if detail.authorName != nil || detail.authorAvatarURL != nil { authorRow }
                if let stats = detail.stats,
                    stats.viewCount != nil || stats.likeCount != nil || stats.coinCount != nil
                        || stats.favoriteCount != nil || stats.replyCount != nil
                {
                    statsBar(stats)
                }
                Divider()
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(detail.blocks) { block in
                        ArticleBlockView(block: block, previewItems: allPreviewItems, onOpenURL: { openURL($0) })
                    }
                }
                if commentsViewModel.canLoadComments {
                    Divider().padding(.top, 8)
                    DynamicCommentsSheetContent(
                        viewModel: commentsViewModel, highlightedCommentID: nil,
                        selectSort: { sort in Task { await commentsViewModel.selectSort(sort) } },
                        showReplies: {
                            replySheetPresentation = DynamicCommentRepliesSheetPresentation(
                                rootComment: $0, initialReplyID: nil)
                        },
                        showReplyInThread: { root, reply in
                            replySheetPresentation = DynamicCommentRepliesSheetPresentation.thread(
                                root: root, reply: reply)
                        }, contentHorizontalPadding: 0, showsInlineComposer: false,
                        openCommentComposer: { richCommentComposerTarget = .dynamic },
                        replyToComment: { root, parent in richCommentComposerTarget = .reply(root: root, parent: parent)
                        })
                }
            }.padding(.horizontal, articleInset).padding(.top, 12).padding(.bottom, 28).adaptiveReadableWidth().padding(
                .trailing, viewportGeometry?.trailingChromeClearance ?? 0)
        }.duoCoverFullWidthContainer().onAdaptiveViewportChange(.content) { nextGeometry in
            if viewportGeometry != nextGeometry { viewportGeometry = nextGeometry }
        }.defersRemoteImageLoadsDuringFastScroll().scrollIndicators(.hidden).scrollEdgeEffectStyle(.soft, for: .top)
            .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false).nativeBottomScrollEdgeBlurVisibility(
                isHidden: richCommentComposerTarget != nil
            ).onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.y + $0.contentInsets.top > 18
            } action: { _, isHidden in
                guard isNavigationTitleHidden != isHidden else { return }
                if reduceMotion {
                    isNavigationTitleHidden = isHidden
                } else {
                    withAnimation(.smooth(duration: 0.18)) { isNavigationTitleHidden = isHidden }
                }
            }.refreshable { await refreshArticleAndComments() }.nativePullRefreshSensitivity()
                .contentStateCanvasStyle(.standard).background(Color(.systemBackground)).toolbarBackground(
                .automatic, for: .bottomBar
            ).toolbar {
                DetailMoreToolbarMenu(
                    shareURL: detail.webURL ?? route.webURL,
                    shareSubject: detail.title.isEmpty ? nil : detail.title,
                    shareLabel: "分享专栏",
                    identifier: "article.detail.more",
                    onCopyToast: { commentActionCoordinator.showToast("已复制链接") },
                    onRefresh: { await refreshArticleAndComments() })
                if richCommentComposerTarget == nil {
                    DetailBottomInteractionToolbar(
                        idPrefix: "article.detail.composer", initialIsLiked: detail.isLiked,
                        initialLikeCount: detail.stats?.likeCount ?? route.initialLikeCount ?? 0,
                        commentCount: commentsViewModel.displayedReplyCount ?? 0,
                        multiAccountEnabled: { api.libraryStore.multiAccountEnabled },
                        canComment: commentsViewModel.canLoadComments,
                        canLike: !(detail.dynamicID ?? route.dynamicID ?? "").trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ).isEmpty || (detail.cvID ?? 0) > 0, syncsExternalLikeState: false, appliesHitArea: false,
                        openComment: { richCommentComposerTarget = .dynamic },
                        onLikeStateChange: { currentLikeCount = $0.likeCount },
                        onShowToast: { commentActionCoordinator.showToast($0) },
                        performLike: { isLiked in
                            if let dynamicID = (detail.dynamicID ?? route.dynamicID)?.trimmingCharacters(
                                in: .whitespacesAndNewlines), !dynamicID.isEmpty
                            {
                                try await api.setDynamicLike(dynamicID: dynamicID, liked: isLiked)
                            } else if let cvID = detail.cvID, cvID > 0 {
                                try await api.setArticleLike(cvID: cvID, liked: isLiked)
                            }
                        }
                    )
                }
            }.toolbar(richCommentComposerTarget != nil ? .hidden : .automatic, for: .bottomBar).background {
                RichCommentComposerPresenter(
                    target: $richCommentComposerTarget, draft: { richCommentDrafts.binding(for: $0) }, api: api,
                    contentTarget: CommentLikeTarget(oid: resolvedOID, type: resolvedType, referer: resolvedReferer),
                    extras: composerExtras,
                    submit: { target, message, pictures in
                        try await submitDynamicComment(
                            api: api, oid: resolvedOID, type: resolvedType, viewModel: commentsViewModel,
                            target: target, message: message, pictures: pictures,
                            referer: resolvedReferer.trimmedNil)
                    },
                    submitWithMetadata: { target, message, pictures, metadata in
                        try await submitDynamicComment(
                            api: api, oid: resolvedOID, type: resolvedType, viewModel: commentsViewModel,
                            target: target, message: message, pictures: pictures, metadata: metadata,
                            referer: resolvedReferer.trimmedNil)
                    }
                ).allowsHitTesting(false)
            }.environment(\.commentContentOwnerMID, detail.authorMID).environment(
                \.commentModerationContext,
                commentsViewModel.makeCommentModerationContext(
                    contentOwnerMID: detail.authorMID, referer: resolvedReferer,
                    onToast: { commentActionCoordinator.showToast($0) })
            ).commentActionModals(coordinator: commentActionCoordinator, libraryStore: api.libraryStore).commentLikeTarget(
                oid: resolvedOID, type: resolvedType, referer: resolvedReferer
            ).task(id: resolvedOID) {
                commentsViewModel.setFilterPolicy(runtimeSettings.filterPolicy)
                await commentsViewModel.loadInitial()
            }.onChange(of: runtimeSettings.filterPolicy) { _, policy in commentsViewModel.setFilterPolicy(policy) }
            .appFullWidthCommentSheet(item: $replySheetPresentation) { presentation in
                DynamicCommentRepliesSheet(
                    rootComment: presentation.rootComment, replyStore: commentsViewModel.replyStore, api: api,
                    initialReplyID: presentation.initialReplyID, initialDialogReply: presentation.initialDialogReply,
                    composerExtras: composerExtras,
                    submitReply: { target, message, pictures in
                        try await submitDynamicComment(
                            api: api, oid: resolvedOID, type: resolvedType, viewModel: commentsViewModel,
                            target: target, message: message, pictures: pictures,
                            referer: resolvedReferer.trimmedNil)
                    },
                    submitReplyWithMetadata: { target, message, pictures, metadata in
                        try await submitDynamicComment(
                            api: api, oid: resolvedOID, type: resolvedType, viewModel: commentsViewModel,
                            target: target, message: message, pictures: pictures, metadata: metadata,
                            referer: resolvedReferer.trimmedNil)
                    }
                ).environment(\.commentContentOwnerMID, detail.authorMID).environment(
                    \.commentModerationContext,
                    commentsViewModel.makeCommentModerationContext(
                        contentOwnerMID: detail.authorMID, referer: resolvedReferer,
                        onToast: { commentActionCoordinator.showToast($0) })
                ).commentLikeTarget(oid: resolvedOID, type: resolvedType, referer: resolvedReferer)
            }
    }
    private var composerExtras: RichCommentComposerExtras {
        .suggestedAuthor(mid: detail.authorMID, name: detail.authorName, face: detail.authorAvatarURL?.absoluteString)
    }
    private func refreshArticleAndComments() async {
        await onRefresh()
        if commentsViewModel.canLoadComments { await commentsViewModel.loadInitial() }
    }
    private var metadataRow: some View {
        PlaybackSettingsWrappingFlowLayout(spacing: 8, rowSpacing: 6) {
            if let categoryName = detail.categoryName, !categoryName.isEmpty {
                Text(categoryName).font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 8)
                    .padding(.vertical, 3).background(Color(.secondarySystemBackground), in: Capsule())
            }
            if let publishTime = detail.publishTime, publishTime > 0 {
                Text(
                    Date(timeIntervalSince1970: TimeInterval(publishTime)).formatted(
                        date: .abbreviated, time: .shortened)
                ).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            if let summary = ArticleDetailPresentationPolicy.wordCountAndReadingTimeSummary(wordCount: detail.wordCount) {
                Text(summary).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
    private var authorRow: some View {
        let owner = detail.authorMID.flatMap {
            $0 > 0
                ? VideoOwner(
                    mid: $0, name: detail.authorName ?? "UP主", face: detail.authorAvatarURL?.absoluteString ?? "") : nil
        }
        return HStack(spacing: 10) {
            if let owner {
                VideoOwnerRouteLink(owner: owner) { authorIdentity }
                    .accessibilityLabel("查看作者 \(owner.name) 的个人空间")
            } else {
                authorIdentity
            }
            Spacer(minLength: 0)
        }
    }
    private var authorIdentity: some View {
        HStack(spacing: 10) {
            AvatarRemoteImage(urlString: detail.authorAvatarURL?.absoluteString, pixelSize: 96) {
                Image(systemName: "person.crop.circle.fill").foregroundStyle(.secondary)
            }.frame(width: 34, height: 34).clipShape(Circle()).accessibilityHidden(true)
            Text(detail.authorName ?? "UP主").font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
        }.frame(minHeight: ArticleDetailPresentationPolicy.minimumInteractiveHeight).contentShape(Rectangle())
    }
    private func statsBar(_ stats: ArticleStats) -> some View {
        let items: [(icon: String, label: String, value: Int?)] = [
            ("eye", "阅读", stats.viewCount), ("hand.thumbsup", "点赞", currentLikeCount ?? stats.likeCount),
            (BiliCoinSymbol.outline, "投币", stats.coinCount), ("star", "收藏", stats.favoriteCount),
            ("bubble.right", "评论", stats.replyCount),
        ]
        return PlaybackSettingsWrappingFlowLayout(spacing: 16, rowSpacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                if let value = item.value {
                    let countText = BiliFormatters.compactCount(value)
                    HStack(spacing: 4) {
                        Image(systemName: item.icon).accessibilityHidden(true)
                        Text(countText).monospacedDigit()
                    }.accessibilityElement(children: .combine).accessibilityLabel("\(item.label) \(countText)")
                }
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}

private struct ArticleBlockView: View {
    let block: ArticleBlock
    let previewItems: [ZoomyImagePreviewItem]
    let onOpenURL: (URL) -> Void
    var body: some View {
        switch block {
        case .heading(_, let level, let text):
            let font: Font =
                switch level {
                case 1: .title2.weight(.bold)
                case 2: .title3.weight(.bold)
                case 3: .headline.weight(.semibold)
                default: .subheadline.weight(.semibold)
                }
            Text(text).font(font).foregroundStyle(.primary).textSelection(.enabled).padding(.top, level <= 2 ? 6 : 2)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(_, let runs, let alignment):
            let textAlign: TextAlignment =
                switch alignment {
                case .leading: .leading
                case .center: .center
                case .trailing: .trailing
                }
            let frameAlign: Alignment =
                switch alignment {
                case .leading: .leading
                case .center: .center
                case .trailing: .trailing
                }
            ArticleRunsText(runs: runs).font(.body).lineSpacing(5).multilineTextAlignment(textAlign).frame(
                maxWidth: .infinity, alignment: frameAlign
            ).textSelection(.enabled)
        case .blockquote(_, let runs):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.45)).frame(width: 3)
                ArticleRunsText(runs: runs).font(.callout).foregroundStyle(.secondary).lineSpacing(4).textSelection(
                    .enabled)
            }.padding(.vertical, 6).padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading).background(
                Color(.secondarySystemBackground).opacity(0.65),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .list(_, let ordered, let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, runs in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ordered ? "\(index + 1)." : "•").font(.body.weight(.semibold)).foregroundStyle(.secondary)
                        ArticleRunsText(runs: runs).font(.body).lineSpacing(4).textSelection(.enabled)
                    }
                }
            }
        case .code(_, let language, let text):
            VStack(alignment: .leading, spacing: 6) {
                if let language, !language.isEmpty {
                    Text(language).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(text).font(.system(.callout, design: .monospaced)).foregroundStyle(.primary).textSelection(
                        .enabled)
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(
                Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        case .image(_, let url, let caption, let width, let height):
            ArticleRemoteImageBlockView(
                url: url, caption: caption, width: width, height: height, aspectRatio: nil, previewItems: previewItems)
        case .divider: Divider().padding(.vertical, 4)
        case .linkCard(_, let title, let subtitle, let coverURL, let url):
            let cardContent = HStack(spacing: 12) {
                if let coverURL {
                    CachedRemoteImage(url: coverURL, targetPixelSize: 160) {
                        $0.resizable().scaledToFill()
                    } placeholder: {
                        BiliMediaPlaceholder(style: .image, iconSize: 16)
                    }.frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }.padding(12).background(
                Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if let url {
                let targetRoute = ArticleRoute(source: ArticleRoute.parseSource(from: url), title: title, webURL: url)
                if case .url = targetRoute.source {
                    Button {
                        onOpenURL(url)
                    } label: {
                        cardContent
                    }.buttonStyle(.plain)
                } else {
                    NavigationLink(value: targetRoute) { cardContent }.buttonStyle(.plain)
                }
            } else {
                cardContent
            }
        }
    }
}

private struct ArticleRunsText: View {
    let runs: [ArticleTextRun]
    var body: some View {
        var result = AttributedString()
        for run in runs {
            var segment = AttributedString(run.text)
            if run.isBold && run.isItalic {
                segment.font = .body.bold().italic()
            } else if run.isBold {
                segment.font = .body.bold()
            } else if run.isItalic {
                segment.font = .body.italic()
            } else if run.isCode {
                segment.font = .system(.callout, design: .monospaced)
                segment.backgroundColor = Color(.secondarySystemBackground)
            }
            if run.isStrikethrough { segment.strikethroughStyle = .single }
            if let linkURL = run.linkURL { segment.link = linkURL }
            result.append(segment)
        }
        return Text(result)
    }
}

private struct ArticleRemoteImageBlockView: View {
    let url: URL
    let caption: String?
    let width, height, aspectRatio: CGFloat?
    let previewItems: [ZoomyImagePreviewItem]
    @State private var isViewerPresented = false
    private var resolvedAspectRatio: CGFloat {
        if let aspectRatio, aspectRatio > 0 { return aspectRatio }
        if let width, let height, width > 0, height > 0 { return max(width / height, 0.2) }
        return 16 / 10
    }
    var body: some View {
        VStack(alignment: .center, spacing: 6) {
            DynamicImageCellRemoteContent(
                normalizedURLString: url.absoluteString, mediaBadgeText: nil, showsLongImage: false,
                previewItems: previewItems, previewItemID: url.absoluteString, previewGroup: nil, targetPixelSize: 1200,
                cornerRadius: 10, contentMode: .fit, contentAlignment: .center,
                onViewerPresentationChange: { isViewerPresented = $0 }
            ).aspectRatio(resolvedAspectRatio, contentMode: .fit).frame(maxWidth: .infinity).clipShape(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
            ).opacity(isViewerPresented ? 0.99 : 1)
            if let caption, !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(caption).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
    }
}

// MARK: - Shared Detail Chrome & Comment Submission

struct DetailStickyAuthorPrincipalToolbar: ToolbarContent {
    let title: String
    let isNavigationTitleHidden: Bool
    let owner: VideoOwner?
    let avatarURLString: String?
    let avatarAccessibilityLabel: String
    @ToolbarContentBuilder var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            ZStack(alignment: .center) {
                Text(title).font(.headline).opacity(isNavigationTitleHidden ? 0 : 1).accessibilityHidden(
                    isNavigationTitleHidden)
                if avatarURLString != nil || owner != nil {
                    stickyAvatar.opacity(isNavigationTitleHidden ? 1 : 0).allowsHitTesting(isNavigationTitleHidden)
                        .accessibilityHidden(!isNavigationTitleHidden)
                }
            }
        }
    }
    @ViewBuilder private var stickyAvatar: some View {
        let content = AvatarRemoteImage(urlString: avatarURLString, pixelSize: 108) {
            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
        }.frame(width: 36, height: 36).clipShape(Circle()).overlay {
            Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        }.accessibilityLabel(avatarAccessibilityLabel)
        if let owner, owner.mid > 0 {
            VideoOwnerRouteLink(owner: owner) { content }.buttonStyle(.plain)
        } else {
            content
        }
    }
}

struct DetailMoreToolbarMenu: ToolbarContent {
    @Environment(\.openURL) private var openURL
    let shareURL: URL?
    var shareSubject: String? = nil
    var shareLabel: String = "分享"
    let identifier: String
    let onCopyToast: () -> Void
    let onRefresh: () async -> Void
    var onDelete: (() -> Void)? = nil
    @ToolbarContentBuilder var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if let shareURL {
                    ShareLink(item: shareURL, subject: shareSubject.map(Text.init)) {
                        Label(shareLabel, systemImage: "square.and.arrow.up")
                    }
                    Button("复制链接", systemImage: "link") {
                        UIPasteboard.general.string = shareURL.absoluteString
                        onCopyToast()
                    }
                    Button("在浏览器中打开", systemImage: "safari") { openURL(shareURL) }
                }
                Button("刷新", systemImage: "arrow.clockwise") { Task { await onRefresh() } }
                if let onDelete {
                    Section {
                        Button("删除动态", systemImage: "trash", role: .destructive) {
                            onDelete()
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
            }.foregroundStyle(.primary).tint(.primary).accessibilityIdentifier(identifier).accessibilityLabel("更多操作")
        }
    }
}

struct DetailBottomInteractionToolbar: ToolbarContent {
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.usesDuoVerticalBar) private var usesDuoVerticalBar
    let idPrefix: String
    let initialIsLiked: Bool
    let initialLikeCount, commentCount: Int
    let multiAccountEnabled: () -> Bool
    let canComment, canLike, syncsExternalLikeState, appliesHitArea: Bool
    let openComment: () -> Void
    var onLikeStateChange: ((DynamicLikeDisplayState) -> Void)?
    var onShowToast: ((String) -> Void)?
    let performLike: (Bool) async throws -> Void
    @State private var likeState: DynamicLikeDisplayState
    @State private var isMutatingLike = false
    @State private var errorMessage: String?
    init(
        idPrefix: String, initialIsLiked: Bool, initialLikeCount: Int, commentCount: Int,
        multiAccountEnabled: @escaping () -> Bool, canComment: Bool,
        canLike: Bool = true, syncsExternalLikeState: Bool = true, appliesHitArea: Bool = true,
        openComment: @escaping () -> Void, onLikeStateChange: ((DynamicLikeDisplayState) -> Void)? = nil,
        onShowToast: ((String) -> Void)? = nil,
        performLike: @escaping (Bool) async throws -> Void
    ) {
        self.idPrefix = idPrefix
        self.initialIsLiked = initialIsLiked
        self.initialLikeCount = initialLikeCount
        self.commentCount = commentCount
        self.multiAccountEnabled = multiAccountEnabled
        self.canComment = canComment
        self.canLike = canLike
        self.syncsExternalLikeState = syncsExternalLikeState
        self.appliesHitArea = appliesHitArea
        self.openComment = openComment
        self.onLikeStateChange = onLikeStateChange
        self.onShowToast = onShowToast
        self.performLike = performLike
        _likeState = State(initialValue: DynamicLikeDisplayState(isLiked: initialIsLiked, likeCount: initialLikeCount))
    }
    private var sourceLikeState: DynamicLikeDisplayState {
        DynamicLikeDisplayState(isLiked: initialIsLiked, likeCount: initialLikeCount)
    }
    @ToolbarContentBuilder var body: some ToolbarContent {
        if usesDuoVerticalBar {
            ToolbarItem(placement: .bottomBar) { BottomBarBackButton() }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItemGroup(placement: .bottomBar) {
                commentButton
                likeButton
            }
        } else {
            ToolbarItem(placement: .bottomBar) { BottomBarBackButton() }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { commentButton }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { likeButton }
        }
    }
    @ViewBuilder private var commentButton: some View {
        let placeholderText = CommentComposerAccessPolicy.resolvedComposerPlaceholder(
            replyCountText: commentCount > 0 ? BiliFormatters.compactCount(commentCount) : nil,
            isInputDisabled: !canComment)
        let base = Group {
            if usesDuoVerticalBar {
                Button(action: openComment) {
                    Label("评论", systemImage: canComment ? "square.and.pencil" : "lock.fill").labelStyle(.iconOnly)
                        .font(.body)
                }
            } else {
                Button(action: openComment) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: canComment ? "square.and.pencil" : "lock.fill").font(.body)
                        Text(placeholderText).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                            .contentTransition(reduceMotion ? .identity : .numericText()).lineLimit(1)
                    }.padding(.horizontal, 4)
                }.buttonBorderShape(.capsule)
            }
        }.controlSize(.small).imageScale(.medium).foregroundStyle(.primary).tint(.primary)
            .accessibilityLabel(placeholderText).accessibilityValue("共 \(commentCount) 条").accessibilityIdentifier(
                "\(idPrefix).comment"
            ).disabled(!canComment)
        if appliesHitArea { base.dynamicCommentHitArea(.control) } else { base }
    }
    @ViewBuilder private var likeButton: some View {
        let likeTint: Color = likeState.isLiked ? appTintColor : .primary
        let base = Button(action: toggleLike) {
            Label {
                Text(likeState.isLiked ? "取消点赞" : "点赞")
            } icon: {
                Image(systemName: likeState.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup").font(.body).symbolEffect(
                    .bounce, options: reduceMotion ? .nonRepeating : .default, value: likeState.isLiked)
            }.labelStyle(.iconOnly)
        }.controlSize(.small).imageScale(.medium).foregroundStyle(likeTint).tint(likeTint).disabled(
            isMutatingLike || !canLike
        ).accessibilityLabel(likeState.isLiked ? "取消点赞" : "点赞").accessibilityValue(
            "\(likeState.isLiked ? "已点赞" : "未点赞")，\(likeState.likeCount) 个赞"
        ).accessibilityAddTraits(likeState.isLiked ? .isSelected : []).accessibilityIdentifier("\(idPrefix).like")
            .onChange(of: sourceLikeState) { _, state in
                if syncsExternalLikeState, !isMutatingLike { likeState = state }
            }.onChange(of: likeState) { _, newState in onLikeStateChange?(newState) }.alert(
                "操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "请稍后重试")
            }
        if appliesHitArea { base.dynamicCommentHitArea(.control) } else { base }
    }
    private func reportLikeIssue(_ message: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        AccessibilityNotification.Announcement(message).post()
        if let onShowToast {
            onShowToast(message)
        } else {
            errorMessage = message
        }
    }
    private func toggleLike() {
        let account = sessionStore.credentialSnapshot(
            for: .interaction, multiAccountEnabled: multiAccountEnabled())
        guard account.isLoggedIn else {
            reportLikeIssue("请先登录账号")
            return
        }
        guard !isMutatingLike else { return }
        let previousState = likeState
        let targetState = previousState.toggled()
        isMutatingLike = true
        likeState = targetState
        Task { @MainActor in
            do {
                try await performLike(targetState.isLiked)
                Haptics.success()
            } catch {
                likeState = previousState
                reportLikeIssue("操作失败：\(error.localizedDescription)")
            }
            isMutatingLike = false
        }
    }
}

@MainActor func submitDynamicComment(
    api: BiliAPIClient, oid: String?, type: Int?, viewModel: DynamicCommentsViewModel,
    target: DynamicCommentComposerTarget, message: String, pictures: [DynamicCommentImage]? = nil,
    metadata: RichCommentSubmissionMetadata = .empty, referer: String? = nil
) async throws {
    guard let oid, let type else { throw BiliAPIError.missingPayload }
    let inserted = try await api.addDynamicComment(
        oid: oid, type: type, message: message, root: target.rootID, parent: target.parentID,
        pictures: target.rootID == nil ? pictures : nil,
        atNameToMid: metadata.atNameToMid.isEmpty ? nil : metadata.atNameToMid,
        syncToDynamic: metadata.syncToDynamic, referer: referer)
    if let inserted {
        viewModel.insertSubmittedComment(inserted, target: target)
    } else {
        viewModel.registerSubmittedComment()
        await viewModel.reload()
    }
}

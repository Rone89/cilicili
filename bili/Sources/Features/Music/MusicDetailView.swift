import Combine
import SwiftUI
import UIKit

nonisolated enum MusicDetailLayoutPolicy {
    static let minimumInteractiveHeight: CGFloat = 44
    static let coverSide: CGFloat = 84
    static let coverCornerRadius: CGFloat = 14
    static let inlineNavigationTitleScrollThreshold: CGFloat = 76
    static let skeletonRowCount = 4

    static func showsInlineNavigationTitle(scrollOffset: CGFloat) -> Bool {
        scrollOffset > inlineNavigationTitleScrollThreshold
    }
}

nonisolated enum MusicCountFormatter {
    static func compact(_ value: Int64) -> String {
        let clamped = max(0, value)
        if clamped >= 100_000_000 {
            let tenths = Int64((Double(clamped) / 10_000_000.0).rounded(.toNearestOrEven))
            return "\(tenths / 10).\(tenths % 10)亿"
        }
        if clamped >= 10_000 {
            let tenths = Int64((Double(clamped) / 1_000.0).rounded(.toNearestOrEven))
            return "\(tenths / 10).\(tenths % 10)万"
        }
        return String(clamped)
    }
}

@MainActor final class MusicDetailViewModel: ObservableObject {
    let route: MusicDetailRoute
    @Published private(set) var detail: MusicDetailInfo?
    @Published private(set) var recommendVideos: [MusicRecommendVideo] = []
    @Published private(set) var isLoadingDetail = false
    @Published private(set) var isLoadingRecommendVideos = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var detailErrorMessage: String?
    @Published private(set) var recommendErrorMessage: String?
    @Published private(set) var isUpdatingWish = false
    @Published private(set) var isResolvingMV = false
    @Published private(set) var toastNotice: SearchActionFeedbackNotice?

    private let api: BiliAPIClient
    private let sessionStore: SessionStore
    private var requestGeneration = 0
    private var hasLoadedOnce = false

    init(
        route: MusicDetailRoute,
        api: BiliAPIClient,
        sessionStore: SessionStore
    ) {
        self.route = route
        self.api = api
        self.sessionStore = sessionStore
    }

    var resolvedTitle: String {
        let fetched = detail?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return fetched.isEmpty ? route.navigationTitle : fetched
    }

    var hasMV: Bool {
        guard let detail else { return false }
        let bvid = detail.mvBVID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !bvid.isEmpty { return true }
        return (detail.mvAID ?? 0) > 0
    }

    var resolvedCoverURLString: String? {
        if let mvCover = detail?.mvCover?.normalizedBiliURL(), !mvCover.isEmpty {
            return mvCover
        }
        return recommendVideos.first?.cover.normalizedBiliURL()
    }

    var commentSheetSubject: CommentsSheetSubject? {
        guard let detail, let comment = detail.comment, comment.oid > 0 else { return nil }
        let primaryArtist = detail.artists.first
        return CommentsSheetSubject(
            id: "music:\(route.musicID):\(comment.oid)",
            commentOID: String(comment.oid),
            commentType: comment.pageType,
            replyCount: comment.count >= 0 ? comment.count : nil,
            ownerMID: primaryArtist.flatMap { $0.mid > 0 ? Int($0.mid) : nil },
            ownerName: primaryArtist?.name,
            ownerFace: primaryArtist?.face,
            referer: route.canonicalWebURL.absoluteString
        )
    }

    func loadInitialIfNeeded() async {
        guard !hasLoadedOnce, !isLoadingDetail, !isLoadingRecommendVideos else { return }
        hasLoadedOnce = true
        await loadAll(isRefresh: false)
    }

    func refresh() async {
        await loadAll(isRefresh: detail != nil || !recommendVideos.isEmpty)
    }

    func retryDetail() async {
        let generation = requestGeneration
        isLoadingDetail = true
        detailErrorMessage = nil
        do {
            let info = try await api.fetchMusicDetail(musicID: route.musicID)
            guard generation == requestGeneration, !Task.isCancelled else { return }
            detail = info
            detailErrorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard generation == requestGeneration, !Task.isCancelled else { return }
            detailErrorMessage = Self.userFacingMessage(for: error, fallback: "音乐信息加载失败，请稍后重试")
        }
        if generation == requestGeneration {
            isLoadingDetail = false
        }
    }

    func retryRecommendVideos() async {
        let generation = requestGeneration
        isLoadingRecommendVideos = true
        recommendErrorMessage = nil
        do {
            let list = try await api.fetchMusicRecommendVideos(musicID: route.musicID)
            guard generation == requestGeneration, !Task.isCancelled else { return }
            recommendVideos = list
            recommendErrorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard generation == requestGeneration, !Task.isCancelled else { return }
            recommendErrorMessage = Self.userFacingMessage(for: error, fallback: "相关视频加载失败，请稍后重试")
        }
        if generation == requestGeneration {
            isLoadingRecommendVideos = false
        }
    }

    func toggleWish() async {
        guard !isUpdatingWish else { return }
        guard sessionStore.isLoggedIn else {
            presentToast("请先登录后操作", isSuccess: false)
            return
        }
        guard let previous = detail else {
            presentToast("音乐信息暂未加载，请稍后重试", isSuccess: false)
            return
        }

        let targetState = !previous.isWished
        var optimistic = previous
        optimistic.isWished = targetState
        optimistic.wishCount = max(0, previous.wishCount + (targetState ? 1 : -1))
        detail = optimistic
        isUpdatingWish = true
        Haptics.light()

        do {
            try await api.setMusicWish(musicID: route.musicID, wished: targetState)
            Haptics.success()
            presentToast(targetState ? "已加入想听" : "已取消想听", isSuccess: true)
        } catch {
            detail = previous
            presentToast(Self.userFacingMessage(for: error, fallback: "操作失败，请稍后重试"), isSuccess: false)
        }

        isUpdatingWish = false
    }

    func resolveMVVideoItem() async -> VideoItem? {
        guard let detail, !isResolvingMV else { return nil }
        let trimmedBVID = detail.mvBVID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedBVID.isEmpty {
            let resolvedAID = detail.mvAID.flatMap { $0 > 0 ? Int($0) : nil }
            let resolvedCID = detail.mvCID.flatMap { $0 > 0 ? Int($0) : nil }
            let owner = detail.artists.first.flatMap { artist -> VideoOwner? in
                guard artist.mid > 0 else { return nil }
                return VideoOwner(mid: Int(artist.mid), name: artist.name, face: artist.face)
            }
            return VideoItem(
                bvid: trimmedBVID,
                aid: resolvedAID,
                title: resolvedTitle,
                pic: detail.mvCover?.normalizedBiliURL(),
                desc: nil,
                duration: nil,
                pubdate: nil,
                owner: owner,
                stat: nil,
                cid: resolvedCID,
                pages: nil,
                dimension: nil
            )
        }
        guard let aid = detail.mvAID, aid > 0 else { return nil }
        isResolvingMV = true
        defer { isResolvingMV = false }
        do {
            return try await api.fetchVideoDetail(aid: Int(aid))
        } catch {
            presentToast(Self.userFacingMessage(for: error, fallback: "MV 信息加载失败"), isSuccess: false)
            return nil
        }
    }

    func presentToast(_ message: String, isSuccess: Bool) {
        toastNotice = SearchActionFeedbackNotice(isSuccess: isSuccess, message: message)
    }

    func setToastNotice(_ notice: SearchActionFeedbackNotice?) {
        toastNotice = notice
    }

    private func loadAll(isRefresh: Bool) async {
        requestGeneration += 1
        let generation = requestGeneration

        if isRefresh {
            isRefreshing = true
        } else {
            isLoadingDetail = true
            isLoadingRecommendVideos = true
            detailErrorMessage = nil
            recommendErrorMessage = nil
        }

        async let detailResult: Result<MusicDetailInfo, Error> = {
            do {
                return .success(try await api.fetchMusicDetail(musicID: route.musicID))
            } catch {
                return .failure(error)
            }
        }()

        async let videosResult: Result<[MusicRecommendVideo], Error> = {
            do {
                return .success(try await api.fetchMusicRecommendVideos(musicID: route.musicID))
            } catch {
                return .failure(error)
            }
        }()

        let resolvedDetail = await detailResult
        let resolvedVideos = await videosResult

        guard generation == requestGeneration, !Task.isCancelled else { return }

        switch resolvedDetail {
        case .success(let info):
            detail = info
            detailErrorMessage = nil
        case .failure(let error):
            if !(error is CancellationError) {
                let message = Self.userFacingMessage(for: error, fallback: "音乐信息加载失败，请稍后重试")
                if detail == nil {
                    detailErrorMessage = message
                } else {
                    presentToast(message, isSuccess: false)
                }
            }
        }

        switch resolvedVideos {
        case .success(let list):
            recommendVideos = list
            recommendErrorMessage = nil
        case .failure(let error):
            if !(error is CancellationError) {
                let message = Self.userFacingMessage(for: error, fallback: "相关视频加载失败，请稍后重试")
                if recommendVideos.isEmpty {
                    recommendErrorMessage = message
                } else {
                    presentToast(message, isSuccess: false)
                }
            }
        }

        if generation == requestGeneration {
            isLoadingDetail = false
            isLoadingRecommendVideos = false
            isRefreshing = false
        }
    }

    private static func userFacingMessage(for error: Error, fallback: String) -> String {
        if let apiError = error as? BiliAPIError {
            switch apiError {
            case .missingSESSDATA, .missingCSRF:
                return "请先登录后操作"
            case .api(let code, let message):
                if code == -101 { return "请先登录后操作" }
                let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return trimmed.isEmpty ? fallback : trimmed
            default:
                return apiError.localizedDescription
            }
        }
        let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? fallback : message
    }
}

@MainActor private final class MusicDetailViewModelHolder: ObservableObject {
    @Published private(set) var viewModel: MusicDetailViewModel?
    private var configuredMusicID: String?

    func configure(route: MusicDetailRoute, api: BiliAPIClient, sessionStore: SessionStore) {
        guard configuredMusicID != route.musicID || viewModel == nil else { return }
        configuredMusicID = route.musicID
        viewModel = MusicDetailViewModel(route: route, api: api, sessionStore: sessionStore)
    }
}

struct MusicDetailDestinationView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var sessionStore: SessionStore
    let route: MusicDetailRoute
    @StateObject private var holder = MusicDetailViewModelHolder()

    var body: some View {
        Group {
            if let viewModel = holder.viewModel {
                MusicDetailContentView(viewModel: viewModel)
            } else {
                InitialContentLoadingView(title: "正在加载音乐")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemBackground))
                    .navigationTitle(route.navigationTitle)
                    .navigationHistoryTitle(route.navigationTitle)
            }
        }
        .environment(\.isRootTabContent, false)
        .contentStateCanvasStyle(.standard)
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarBackButton()
        .task(id: route.musicID) {
            holder.configure(route: route, api: dependencies.api, sessionStore: sessionStore)
            if let viewModel = holder.viewModel {
                await viewModel.loadInitialIfNeeded()
            }
        }
    }
}

private struct MusicDetailContentView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openVideoAction) private var openVideoAction
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @ObservedObject var viewModel: MusicDetailViewModel

    @State private var showsInlineTitle = false
    @State private var browserItem: InAppBrowserItem?
    @State private var commentSheetSubject: CommentsSheetSubject?
    @State private var viewportSize: CGSize = .zero
    @State private var trailingChromeClearance: CGFloat = 0

    private var horizontalInset: CGFloat {
        guard viewportSize.width > 0 else { return LibraryStore.standardPageHorizontalInset }
        return AdaptiveLayoutPolicy.horizontalInset(
            for: viewportSize.width,
            horizontalSizeClass: horizontalSizeClass,
            containerHeight: viewportSize.height > 0 ? viewportSize.height : 900,
            adaptiveEnabled: true
        )
    }

    private var toastNoticeBinding: Binding<SearchActionFeedbackNotice?> {
        Binding(
            get: { viewModel.toastNotice },
            set: { newValue in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    viewModel.setToastNotice(newValue)
                }
            }
        )
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                headerSection
                    .padding(.horizontal, horizontalInset)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                    .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth)

                Divider()
                    .padding(.horizontal, horizontalInset)
                    .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth)

                recommendVideosSection
                    .padding(.horizontal, horizontalInset)
                    .padding(.top, 16)
                    .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth)
            }
            .padding(.trailing, trailingChromeClearance)
            .padding(.bottom, 28)
        }
        .background(Color(.systemBackground))
        .contentStateCanvasStyle(.standard)
        .defersRemoteImageLoadsDuringFastScroll()
        .nativeTopNavigationChrome()
        .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
        .navigationTitle(showsInlineTitle ? viewModel.resolvedTitle : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationHistoryTitle(viewModel.resolvedTitle)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            let offset = geometry.contentOffset.y + geometry.contentInsets.top
            return MusicDetailLayoutPolicy.showsInlineNavigationTitle(scrollOffset: offset)
        } action: { _, shouldShow in
            if shouldShow != showsInlineTitle {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    showsInlineTitle = shouldShow
                }
            }
        }
        .onAdaptiveViewportChange(.content) { geometry in
            let rounded = CGSize(width: geometry.safeSize.width, height: geometry.safeSize.height.rounded(.down))
            if abs(rounded.width - viewportSize.width) > 0.5 || abs(rounded.height - viewportSize.height) > 0.5 {
                viewportSize = rounded
            }
            if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                trailingChromeClearance = geometry.trailingChromeClearance
            }
        }
        .refreshable {
            await viewModel.refresh()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                moreActionsMenu
            }
        }
        .sheet(item: $browserItem) { item in
            InAppBrowserView(url: item.url)
                .ignoresSafeArea()
        }
        .appFullWidthCommentSheet(item: $commentSheetSubject) { subject in
            DynamicCommentsSheet(subject: subject, api: dependencies.api)
        }
        .floatingGlassNoticeOverlay(
            notice: toastNoticeBinding,
            minimumHeight: MusicDetailLayoutPolicy.minimumInteractiveHeight
        )
    }

    @ViewBuilder private var headerSection: some View {
        if let detail = viewModel.detail {
            MusicHeroHeaderView(
                detail: detail,
                coverURLString: viewModel.resolvedCoverURLString,
                hasMV: viewModel.hasMV,
                isUpdatingWish: viewModel.isUpdatingWish,
                isResolvingMV: viewModel.isResolvingMV,
                onCopyText: { text, message in
                    copyToPasteboard(text, message: message)
                },
                onToggleWish: {
                    Task { await viewModel.toggleWish() }
                },
                onOpenMV: {
                    Task { await openMV() }
                },
                onOpenComments: {
                    if let subject = viewModel.commentSheetSubject {
                        Haptics.light()
                        commentSheetSubject = subject
                    }
                }
            )
        } else if viewModel.isLoadingDetail {
            MusicHeroSkeletonView()
                .accessibilityLabel("正在加载音乐信息")
        } else if let errorMessage = viewModel.detailErrorMessage {
            VStack(alignment: .leading, spacing: 14) {
                Text(viewModel.resolvedTitle)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                ErrorStateView(title: "音乐信息加载失败", message: errorMessage) {
                    Task { await viewModel.retryDetail() }
                }
            }
        } else {
            MusicHeroSkeletonView()
        }
    }

    @ViewBuilder private var recommendVideosSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("使用该 BGM 的视频")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                if !viewModel.recommendVideos.isEmpty {
                    Text(MusicCountFormatter.compact(Int64(viewModel.recommendVideos.count)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(softBadgeTextColor)
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(appTintColor.opacity(0.14), in: Capsule())
                }
                Spacer(minLength: 0)
            }

            if viewModel.recommendVideos.isEmpty && viewModel.isLoadingRecommendVideos {
                LazyVStack(spacing: 10) {
                    ForEach(0..<MusicDetailLayoutPolicy.skeletonRowCount, id: \.self) { _ in
                        SearchVideoResultSkeletonRow()
                    }
                }
                .accessibilityLabel("正在加载使用该 BGM 的视频")
            } else if viewModel.recommendVideos.isEmpty, let errorMessage = viewModel.recommendErrorMessage {
                ErrorStateView(title: "相关视频加载失败", message: errorMessage) {
                    Task { await viewModel.retryRecommendVideos() }
                }
                .padding(.top, 18)
            } else if viewModel.recommendVideos.isEmpty {
                EmptyStateView(
                    title: "暂无相关视频",
                    systemImage: "music.note.list",
                    message: "暂时没有使用该 BGM 的推荐视频，下拉刷新试试。"
                )
                .padding(.top, 18)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.recommendVideos) { item in
                        let videoItem = item.toVideoItem()
                        VideoRouteLink(videoItem) {
                            SearchVideoResultRow(video: videoItem)
                        }
                        .searchVideoContextMenu(
                            video: videoItem,
                            showsOwnerAction: (videoItem.owner?.mid ?? 0) > 0,
                            onActionFeedback: { isSuccess, message in
                                withAnimation(reduceMotion ? nil : .spring(duration: 0.26)) {
                                    viewModel.presentToast(message, isSuccess: isSuccess)
                                }
                            }
                        )
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func openMV() async {
        Haptics.light()
        guard let videoItem = await viewModel.resolveMVVideoItem() else { return }
        if let openVideoAction {
            openVideoAction(videoItem)
        } else if let url = URL(string: "https://www.bilibili.com/video/\(videoItem.bvid)") {
            browserItem = InAppBrowserItem(url: url)
        }
    }

    private func copyToPasteboard(_ value: String, message: String) {
        UIPasteboard.general.string = value
        Haptics.success()
        AccessibilityNotification.Announcement(message).post()
        withAnimation(reduceMotion ? nil : .spring(duration: 0.26)) {
            viewModel.presentToast(message, isSuccess: true)
        }
    }

    private var moreActionsMenu: some View {
        Menu {
            ShareLink(
                item: viewModel.route.canonicalWebURL,
                subject: Text(viewModel.resolvedTitle)
            ) {
                Label("分享音乐", systemImage: "square.and.arrow.up")
            }

            Button {
                Haptics.light()
                browserItem = InAppBrowserItem(url: viewModel.route.canonicalWebURL)
            } label: {
                Label("在浏览器中打开", systemImage: "safari")
            }

            Button {
                copyToPasteboard(viewModel.route.canonicalWebURL.absoluteString, message: "已复制音乐链接")
            } label: {
                Label("复制音乐链接", systemImage: "doc.on.doc")
            }

            Divider()

            Button {
                Haptics.light()
                Task { await viewModel.refresh() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
        } label: {
            Label("更多操作", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .tint(.primary)
                .foregroundStyle(.primary)
        }
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier("music.detail.moreMenu")
    }
}

private struct MusicHeroHeaderView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor

    let detail: MusicDetailInfo
    let coverURLString: String?
    let hasMV: Bool
    let isUpdatingWish: Bool
    let isResolvingMV: Bool
    let onCopyText: (String, String) -> Void
    let onToggleWish: () -> Void
    let onOpenMV: () -> Void
    let onOpenComments: () -> Void

    private var metadataEntries: [(label: String, value: String)] {
        var rows: [(String, String)] = []
        if let originArtist = detail.originArtist?.trimmingCharacters(in: .whitespacesAndNewlines), !originArtist.isEmpty {
            rows.append(("原唱", originArtist))
        }
        if let album = detail.album?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty {
            rows.append(("专辑", album))
        }
        if let source = detail.musicSource?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
            rows.append(("出处", source))
        }
        if let publishDate = detail.publishDate?.trimmingCharacters(in: .whitespacesAndNewlines), !publishDate.isEmpty {
            rows.append(("发行", publishDate))
        }
        return rows
    }

    private var statsEntries: [(label: String, value: String, systemImage: String)] {
        var rows: [(String, String, String)] = []
        if detail.lastHeat > 0 {
            rows.append(("热度", MusicCountFormatter.compact(detail.lastHeat), "flame"))
        }
        if detail.listenPV > 0 {
            rows.append(("播放", MusicCountFormatter.compact(detail.listenPV), "play.circle"))
        }
        if detail.useCount > 0 {
            rows.append(("使用", MusicCountFormatter.compact(detail.useCount), "square.stack"))
        }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                coverView

                VStack(alignment: .leading, spacing: 8) {
                    Text(detail.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onCopyText(detail.title, "已复制歌名")
                        }
                        .contextMenu {
                            Button {
                                onCopyText(detail.title, "已复制歌名")
                            } label: {
                                Label("复制歌名", systemImage: "doc.on.doc")
                            }
                        }
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityHint("轻点复制歌名")
                        .accessibilityIdentifier("music.detail.title")

                    if !detail.artists.isEmpty {
                        artistsRow
                    }
                }
            }

            if !metadataEntries.isEmpty {
                metadataBlock
            }

            if !detail.achievements.isEmpty {
                achievementsFlow
            }

            if !statsEntries.isEmpty {
                statsStrip
            }

            actionCapsuleBar
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var coverView: some View {
        let side = MusicDetailLayoutPolicy.coverSide
        let cornerRadius = MusicDetailLayoutPolicy.coverCornerRadius
        let normalized = coverURLString?.normalizedBiliURL()
        let fallbackURL = normalized.flatMap(URL.init(string:))
        let thumbURL = normalized.flatMap { URL(string: $0.biliImageThumbnailURL(maxSide: 336)) } ?? fallbackURL

        Group {
            if let thumbURL {
                ZoomyRemoteImage(
                    url: thumbURL,
                    fallbackURL: fallbackURL,
                    viewerURL: fallbackURL,
                    targetPixelSize: 336,
                    cornerRadius: cornerRadius,
                    contentMode: .fill
                ) {
                    coverPlaceholder(cornerRadius: cornerRadius)
                }
            } else {
                coverPlaceholder(cornerRadius: cornerRadius)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.24), lineWidth: 0.6)
                .allowsHitTesting(false)
        }
    }

    private func coverPlaceholder(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color(.tertiarySystemFill))
            .overlay {
                Image(systemName: "music.note")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
    }

    private var artistsRow: some View {
        MusicWrappingFlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(detail.artists) { artist in
                let displayText: String = {
                    let identity = artist.identity?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return identity.isEmpty ? artist.name : "\(identity): \(artist.name)"
                }()

                if artist.mid > 0 {
                    let owner = VideoOwner(mid: Int(artist.mid), name: artist.name, face: artist.face)
                    VideoOwnerRouteLink(owner: owner) {
                        artistPillContent(face: artist.face, text: displayText, showsChevron: true)
                    }
                    .accessibilityLabel("查看 \(artist.name) 的主页")
                } else {
                    Button {
                        onCopyText(artist.name, "已复制「\(artist.name)」")
                    } label: {
                        artistPillContent(face: artist.face, text: displayText, showsChevron: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(displayText)
                    .accessibilityHint("轻点复制姓名")
                }
            }
        }
    }

    private func artistPillContent(face: String?, text: String, showsChevron: Bool) -> some View {
        HStack(spacing: 5) {
            if let faceURLString = face?.normalizedBiliURL(),
                let avatarURL = URL(string: faceURLString.biliImageThumbnailURL(maxSide: 72))
            {
                CachedRemoteImage(url: avatarURL, targetPixelSize: 72) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(Color(.quaternarySystemFill))
                }
                .frame(width: 16, height: 16)
                .clipShape(Circle())
            } else {
                Image(systemName: "person.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }

            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .contentShape(Capsule())
    }

    private var metadataBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(metadataEntries, id: \.label) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entry.label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(entry.value)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
    }

    private var achievementsFlow: some View {
        MusicWrappingFlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(detail.achievements, id: \.self) { badge in
                HStack(spacing: 4) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(softBadgeTextColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(appTintColor.opacity(0.14), in: Capsule())
            }
        }
    }

    private var statsStrip: some View {
        HStack(spacing: 14) {
            ForEach(statsEntries, id: \.label) { entry in
                HStack(spacing: 4) {
                    Image(systemName: entry.systemImage)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Text(entry.value)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                    Text(entry.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(entry.label) \(entry.value)")
            }
            Spacer(minLength: 0)
        }
    }

    private var actionCapsuleBar: some View {
        HStack(spacing: 10) {
            MusicActionCapsuleButton(
                title: detail.wishCount > 0 ? MusicCountFormatter.compact(detail.wishCount) : "想听",
                systemImage: detail.isWished ? "heart.fill" : "heart",
                isSelected: detail.isWished,
                isBusy: isUpdatingWish,
                accessibilityLabel: detail.isWished ? "取消想听" : "加入想听",
                accessibilityIdentifier: "music.detail.wishButton",
                action: onToggleWish
            )

            if hasMV {
                MusicActionCapsuleButton(
                    title: "看 MV",
                    systemImage: "play.rectangle.fill",
                    isSelected: false,
                    isBusy: isResolvingMV,
                    accessibilityLabel: "观看 MV 视频",
                    accessibilityIdentifier: "music.detail.mvButton",
                    action: onOpenMV
                )
            }

            if let comment = detail.comment, comment.oid > 0 {
                let title = comment.count > 0 ? "评论 \(MusicCountFormatter.compact(Int64(comment.count)))" : "评论"
                MusicActionCapsuleButton(
                    title: title,
                    systemImage: "bubble.left",
                    isSelected: false,
                    isBusy: false,
                    accessibilityLabel: comment.count > 0 ? "查看评论，共 \(comment.count) 条" : "查看评论",
                    accessibilityIdentifier: "music.detail.commentButton",
                    action: onOpenComments
                )
            }

            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }
}

private struct MusicActionCapsuleButton: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor

    let title: String
    let systemImage: String
    let isSelected: Bool
    let isBusy: Bool
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: systemImage)
                        .font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.footnote.weight(isSelected ? .semibold : .medium))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? softBadgeTextColor : .primary)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(
                isSelected ? appTintColor.opacity(0.14) : Color(.tertiarySystemFill),
                in: Capsule()
            )
            .overlay {
                if isSelected {
                    Capsule()
                        .strokeBorder(appTintColor.opacity(0.30), lineWidth: 0.75)
                }
            }
            .frame(minHeight: MusicDetailLayoutPolicy.minimumInteractiveHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .opacity(isBusy ? 0.72 : 1.0)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

private struct MusicHeroSkeletonView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                SkeletonBlock(
                    width: MusicDetailLayoutPolicy.coverSide,
                    height: MusicDetailLayoutPolicy.coverSide,
                    shape: .rounded(MusicDetailLayoutPolicy.coverCornerRadius)
                )
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonBlock(height: 22, shape: .rounded(6))
                    SkeletonBlock(width: 140, height: 18, shape: .rounded(6))
                    SkeletonBlock(width: 110, height: 22, shape: .capsule)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 12) {
                SkeletonBlock(width: 72, height: 14, shape: .capsule)
                SkeletonBlock(width: 78, height: 14, shape: .capsule)
                SkeletonBlock(width: 72, height: 14, shape: .capsule)
            }
            HStack(spacing: 10) {
                SkeletonBlock(width: 84, height: 34, shape: .capsule)
                SkeletonBlock(width: 80, height: 34, shape: .capsule)
                SkeletonBlock(width: 88, height: 34, shape: .capsule)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct MusicWrappingFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if currentX > 0, currentX + size.width > maxWidth {
                maxRowWidth = max(maxRowWidth, currentX - spacing)
                currentX = 0
                currentY += rowHeight + lineSpacing
                rowHeight = 0
            }
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        maxRowWidth = max(maxRowWidth, currentX > 0 ? currentX - spacing : 0)
        let resolvedWidth = maxWidth.isFinite ? maxWidth : maxRowWidth
        return CGSize(width: resolvedWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if currentX > bounds.minX, currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
            )
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

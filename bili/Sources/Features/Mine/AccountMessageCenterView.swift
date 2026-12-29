import SwiftUI
import UIKit

nonisolated enum AccountMessagePresentationPolicy {
    static let commentThreadSheetTitle = "评论详情"
    static let avatarMinimumHitSide: CGFloat = 44
    static let unreadBadgeLightHex = "#D72638"
    static let unreadBadgeDarkHex = "#DC2B3B"

    static func showsInlineLikeMutedBadge(isLikeNotificationMuted: Bool) -> Bool { isLikeNotificationMuted }
    static func supportsSwipeMuteLike(category: AccountMessageCategory, serverID: Int?) -> Bool {
        category == .like && serverID != nil
    }
    static func unreadBadgeBackgroundUIColor() -> UIColor {
        UIColor { traits in
            if traits.accessibilityContrast == .high {
                return traits.userInterfaceStyle == .dark
                    ? AppThemeTintColor.staticUIColor(hex: "#C91F2E")
                    : AppThemeTintColor.staticUIColor(hex: "#B81D2B")
            }
            return traits.userInterfaceStyle == .dark
                ? AppThemeTintColor.staticUIColor(hex: unreadBadgeDarkHex)
                : AppThemeTintColor.staticUIColor(hex: unreadBadgeLightHex)
        }
    }
}

enum AccountMessageCenterRoute: Hashable {
    case privateMessages
    case inbox
    case category(AccountMessageCategory)
    case followers
    var navigationTitle: String {
        switch self {
        case .privateMessages: "私信"
        case .inbox: "全部通知"
        case .category(let category): category.title
        case .followers: "新增粉丝"
        }
    }
    @ViewBuilder @MainActor func destinationView(viewModel: AccountMessageCenterViewModel) -> some View {
        switch self {
        case .privateMessages: AccountPrivateMessageSessionsView(viewModel: viewModel).bottomBarBackButton()
        case .inbox: AccountMessageInboxView(viewModel: viewModel).bottomBarBackButton()
        case .category(let category): AccountMessageFeedView(category: category, viewModel: viewModel).bottomBarBackButton()
        case .followers: AccountMessageFollowersView(viewModel: viewModel).bottomBarBackButton()
        }
    }
}

struct AccountMessageTitleScrollSample: Equatable {
    let sum, insetsTop: CGFloat
    static let zero = Self(sum: 0, insetsTop: 0)
    static func quantized(sum: CGFloat, insetsTop: CGFloat) -> Self {
        let clampedInsets = (insetsTop * 2).rounded() / 2
        let saturation = FeedChromeTitleState.fadeDistance + 4
        let clampedSum: CGFloat = sum > saturation ? saturation : (sum * 2).rounded() / 2
        return Self(sum: clampedSum, insetsTop: clampedInsets)
    }
}

struct AccountMessageCenterView: View {
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.isRootTabContent) private var isRootTabContent
    @StateObject private var titleState = FeedChromeTitleState()
    @State private var showsDiagnostics = false
    @State private var confirmationToastMessage: String?
    @AppStorage(PlaybackDeveloperMenuPolicy.showsPlayerDebugEntriesKey) private var showsDeveloperDebugEntries = false
    var body: some View {
        List {
            if sessionStore.isLoggedIn {
                Section("私信与总览") {
                    messageDestinationLink(.privateMessages) {
                        AccountMessageCategoryRow(
                            title: "私信", systemImage: "bubble.left.and.bubble.right",
                            unreadText: viewModel.privateMessageUnreadBadgeText)
                    }
                    messageDestinationLink(.inbox) {
                        AccountMessageCategoryRow(
                            title: "全部通知", systemImage: "tray.full", unreadText: viewModel.unreadSummary.badgeText())
                    }
                }
                Section("互动分类") {
                    ForEach(AccountMessageCategory.allCases) { category in
                        messageDestinationLink(.category(category)) {
                            AccountMessageCategoryRow(
                                title: category.title, systemImage: category.systemImage,
                                unreadText: viewModel.unreadBadgeText(for: category))
                        }
                    }
                    messageDestinationLink(.followers) {
                        AccountMessageCategoryRow(title: "新增粉丝", systemImage: "person.badge.plus", unreadText: nil)
                    }
                }
            } else {
                Section { LibraryEmptyRow(title: "登录后可查看账号消息", systemImage: "person.crop.circle") }
            }
        }.navigationTitle(isRootTabContent ? "" : "通知").toolbarTitleDisplayMode(.inline)
            .contentMargins(.top, isRootTabContent ? 0 : nil, for: .scrollContent)
            .standardPageHorizontalContentMargins(maxContentWidth: AdaptiveLayoutPolicy.readableListMaxWidth)
            .formScrollsToTopOnRootTabReselection()
            .onScrollGeometryChange(for: AccountMessageTitleScrollSample.self) { geometry in
                guard isRootTabContent else { return .zero }
                return AccountMessageTitleScrollSample.quantized(
                    sum: geometry.contentOffset.y + geometry.contentInsets.top,
                    insetsTop: geometry.contentInsets.top)
            } action: { _, sample in
                guard isRootTabContent else { return }
                titleState.update(
                    scrollSum: sample.sum, insetsTop: sample.insetsTop, tracksRefreshInsetInflation: false)
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarVisibility(.visible, for: .navigationBar)
            .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: !isRootTabContent)
            .rootFloatingFeedTitle(
                AppTab.messages.title, state: titleState, accessibilityID: "messages.feed.title",
                isEnabled: isRootTabContent
            ).toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        Haptics.light()
                        Task {
                            await viewModel.markAllNotificationsRead()
                            if viewModel.actionErrorMessage == nil {
                                Haptics.success()
                                confirmationToastMessage = "已将全部通知标为已读"
                            }
                        }
                    } label: {
                        if viewModel.isMarkingAllRead {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("通知全部已读", systemImage: "checkmark.circle").labelStyle(.iconOnly)
                        }
                    }.tint(.primary).foregroundStyle(.primary).disabled(
                        !sessionStore.isLoggedIn || viewModel.unreadSummary.total == 0 || viewModel.isMarkingAllRead
                    ).accessibilityLabel("通知全部已读").accessibilityValue(
                        viewModel.unreadSummary.total > 0 ? "\(viewModel.unreadSummary.total) 条未读" : "暂无未读")
                    Button {
                        Haptics.light()
                        Task { await viewModel.refreshUnread(force: true) }
                    } label: {
                        if viewModel.unreadState.isLoading {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("刷新账号消息", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                        }
                    }.tint(.primary).foregroundStyle(.primary).disabled(
                        !sessionStore.isLoggedIn || viewModel.unreadState.isLoading
                    ).accessibilityLabel("刷新账号消息")
                    if showsDeveloperDebugEntries {
                        Button {
                            showsDiagnostics = true
                        } label: {
                            Label("账号消息诊断", systemImage: "waveform.path.ecg").labelStyle(.iconOnly)
                        }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("账号消息诊断")
                    }
                }
            }.task(id: sessionStore.playbackCredentialVersion) {
                if sessionStore.isLoggedIn { await viewModel.refreshUnread() }
            }.refreshable { await viewModel.refreshUnread(force: true) }.sheet(isPresented: $showsDiagnostics) {
                AccountMessageDiagnosticsView(store: viewModel.diagnosticsStore).softTopScrollEdgeContainer()
            }.accountMessageActionBanner(viewModel: viewModel, successToast: $confirmationToastMessage)
    }
    @ViewBuilder private func messageDestinationLink<Label: View>(
        _ route: AccountMessageCenterRoute, @ViewBuilder label: () -> Label
    ) -> some View {
        if isRootTabContent {
            NavigationLink(value: route, label: label)
        } else {
            NavigationLink { route.destinationView(viewModel: viewModel) } label: { label() }
        }
    }
}

extension View {
    fileprivate func accountMessageReadableListChrome(title: String) -> some View {
        visibleInlineNavigationTitle(title).standardPageHorizontalContentMargins(
            maxContentWidth: AdaptiveLayoutPolicy.readableListMaxWidth
        ).nativeTopScrollEdgeEffect()
    }
    fileprivate func accountMessageActionAlert(viewModel: AccountMessageCenterViewModel) -> some View {
        modifier(AccountMessageFeedbackBannerModifier(viewModel: viewModel, successToast: .constant(nil)))
    }
    fileprivate func accountMessageActionBanner(
        viewModel: AccountMessageCenterViewModel, successToast: Binding<String?>
    ) -> some View {
        modifier(AccountMessageFeedbackBannerModifier(viewModel: viewModel, successToast: successToast))
    }
    fileprivate func accountMessageDeleteDialog(
        pendingDeletion: Binding<AccountMessageItem?>, viewModel: AccountMessageCenterViewModel
    ) -> some View {
        confirmationDialog(
            "删除这条通知？",
            isPresented: Binding(
                get: { pendingDeletion.wrappedValue != nil }, set: { if !$0 { pendingDeletion.wrappedValue = nil } }),
            titleVisibility: .visible
        ) {
            if let target = pendingDeletion.wrappedValue {
                Button("删除", role: .destructive) {
                    pendingDeletion.wrappedValue = nil
                    Task { await viewModel.delete(target) }
                }
            }
            Button("取消", role: .cancel) { pendingDeletion.wrappedValue = nil }
        }
    }
}

private struct AccountMessageInboxView: View {
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    @EnvironmentObject private var sessionStore: SessionStore
    @State private var filter: AccountMessageInboxFilter = .all
    @State private var searchText = ""
    @State private var debouncedSearchText = ""
    @State private var pendingDeletion: AccountMessageItem?
    var body: some View {
        List {
            if !sessionStore.isLoggedIn {
                Section { LibraryEmptyRow(title: "登录后可查看账号消息", systemImage: "person.crop.circle") }
            } else {
                let items = viewModel.filteredItems(filter: filter, searchText: debouncedSearchText)
                ForEach(viewModel.loadedFeedErrorMessages, id: \.self) { message in
                    Section {
                        LibraryErrorRow(title: "部分消息加载失败", message: message) { Task { await viewModel.refreshAll() } }
                    }
                }
                if items.isEmpty {
                    Section {
                        if viewModel.isLoadingAllFeeds {
                            LibraryLoadingRow(title: "正在加载通知")
                        } else {
                            LibraryEmptyRow(
                                title: debouncedSearchText.isEmpty ? "没有符合筛选的通知" : "没有找到相关通知",
                                systemImage: debouncedSearchText.isEmpty ? filter.systemImage : "magnifyingglass")
                        }
                    }
                } else {
                    AccountMessageGroupedSections(
                        items: items, viewModel: viewModel, showsEarlierHeaderWhenNoNew: true,
                        pendingDeletion: $pendingDeletion)
                }
                ForEach(viewModel.loadMoreErrorsForInbox(filter: filter), id: \.self) { message in
                    Section {
                        LibraryErrorRow(title: "加载更多失败", message: message) {
                            Task { await viewModel.loadMoreForInbox(filter: filter) }
                        }
                    }
                }
                if viewModel.isLoadingMoreForInbox(filter: filter) {
                    Section { LibraryLoadingRow(title: "正在加载更多通知") }
                } else if viewModel.hasMoreForInbox(filter: filter) {
                    Section {
                        LibraryLoadMoreTriggerRow(title: "加载更多") {
                            Task { await viewModel.loadMoreForInbox(filter: filter) }
                        }
                    }
                }
            }
        }.accountMessageReadableListChrome(title: "全部通知").searchable(text: $searchText, prompt: "搜索已加载消息").toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("筛选", selection: $filter) {
                        ForEach(AccountMessageInboxFilter.allCases) { option in
                            Label(option.title, systemImage: option.systemImage).tag(option)
                        }
                    }
                } label: {
                    Label(
                        "筛选：\(filter.title)",
                        systemImage: filter == .all ? "line.3.horizontal.decrease.circle" : filter.systemImage
                    ).labelStyle(.iconOnly)
                }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("筛选：\(filter.title)")
            }
        }.task(id: searchText) {
            if searchText.isEmpty {
                debouncedSearchText = ""
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(150))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            debouncedSearchText = searchText
        }.task { await viewModel.loadAllIfNeeded() }.refreshable { await viewModel.refreshAll() }
            .accountMessageDeleteDialog(pendingDeletion: $pendingDeletion, viewModel: viewModel)
            .accountMessageActionAlert(viewModel: viewModel)
    }
}

struct AccountMessageFeedView: View {
    let category: AccountMessageCategory
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    @EnvironmentObject private var sessionStore: SessionStore
    @State private var pendingDeletion: AccountMessageItem?
    var body: some View {
        let feed = viewModel.feedState(for: category)
        List {
            if !sessionStore.isLoggedIn {
                Section { LibraryEmptyRow(title: "登录后可查看账号消息", systemImage: "person.crop.circle") }
            } else if feed.items.isEmpty {
                switch feed.state {
                case .loading: Section { LibraryLoadingRow(title: "正在加载\(category.title)") }
                case .failed(let message):
                    Section {
                        LibraryErrorRow(title: "加载\(category.title)失败", message: message) {
                            Task { await viewModel.refresh(category) }
                        }
                    }
                case .idle, .loaded:
                    Section { LibraryEmptyRow(title: category.emptyTitle, systemImage: category.systemImage) }
                }
            } else {
                if case .failed(let message) = feed.state {
                    Section {
                        LibraryErrorRow(title: "刷新失败", message: message) { Task { await viewModel.refresh(category) } }
                    }
                }
                AccountMessageGroupedSections(
                    items: feed.items, viewModel: viewModel, showsEarlierHeaderWhenNoNew: false,
                    pendingDeletion: $pendingDeletion,
                    onItemAppear: { item in await viewModel.loadMoreIfNeeded(category, current: item) })
                if feed.loadMoreState.isLoading {
                    Section { LibraryLoadingRow(title: "正在加载更多") }
                } else if case .failed(let message) = feed.loadMoreState {
                    Section {
                        LibraryErrorRow(title: "加载更多失败", message: message) {
                            Task { await viewModel.loadMore(category) }
                        }
                    }
                } else if feed.hasMore {
                    Section { LibraryLoadMoreTriggerRow(title: "加载更多") { Task { await viewModel.loadMore(category) } } }
                }
            }
        }.accountMessageReadableListChrome(title: category.title).toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Haptics.light()
                    Task { await viewModel.refresh(category) }
                } label: {
                    if feed.state.isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("刷新\(category.title)", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }
                }.tint(.primary).foregroundStyle(.primary).disabled(!sessionStore.isLoggedIn || feed.state.isLoading)
                    .accessibilityLabel("刷新\(category.title)")
            }
        }.task { await viewModel.loadIfNeeded(category) }.refreshable { await viewModel.refresh(category) }
            .accountMessageDeleteDialog(pendingDeletion: $pendingDeletion, viewModel: viewModel)
            .accountMessageActionAlert(viewModel: viewModel)
    }
}

private struct AccountMessageGroupedSections: View {
    let items: [AccountMessageItem]
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    let showsEarlierHeaderWhenNoNew: Bool
    @Binding var pendingDeletion: AccountMessageItem?
    var onItemAppear: ((AccountMessageItem) async -> Void)? = nil
    var body: some View {
        let newItems = items.filter(viewModel.isNew)
        let earlierItems = items.filter { !viewModel.isNew($0) }
        if !newItems.isEmpty { Section("新消息") { rows(newItems) } }
        if !earlierItems.isEmpty {
            if !newItems.isEmpty {
                Section("更早") { rows(earlierItems) }
            } else if showsEarlierHeaderWhenNoNew {
                Section("消息") { rows(earlierItems) }
            } else {
                Section { rows(earlierItems) }
            }
        }
    }
    private func rows(_ subset: [AccountMessageItem]) -> some View {
        ForEach(subset) { item in
            let canMuteLike = AccountMessagePresentationPolicy.supportsSwipeMuteLike(
                category: item.category, serverID: item.serverID)
            AccountMessageFeedRow(item: item, viewModel: viewModel).swipeActions(
                edge: .trailing, allowsFullSwipe: false
            ) {
                if item.canDelete {
                    Button(role: .destructive) {
                        pendingDeletion = item
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
                if canMuteLike {
                    Button {
                        Task { await viewModel.toggleLikeNotification(item) }
                    } label: {
                        Label(
                            item.isLikeNotificationMuted ? "恢复提醒" : "停止提醒",
                            systemImage: item.isLikeNotificationMuted ? "bell" : "bell.slash")
                    }.tint(item.isLikeNotificationMuted ? .blue : .orange)
                }
            }.contextMenu {
                if canMuteLike {
                    Button {
                        Task { await viewModel.toggleLikeNotification(item) }
                    } label: {
                        Label(
                            item.isLikeNotificationMuted ? "接收点赞提醒" : "停止点赞提醒",
                            systemImage: item.isLikeNotificationMuted ? "bell" : "bell.slash")
                    }
                }
                if item.canDelete {
                    Button(role: .destructive) {
                        pendingDeletion = item
                    } label: {
                        Label("删除通知", systemImage: "trash")
                    }
                }
            }.task { await onItemAppear?(item) }
        }
    }
}

private struct AccountMessageFeedbackBannerModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    @Binding var successToast: String?
    private var activeBanner: (message: String, isError: Bool)? {
        if let error = viewModel.actionErrorMessage, !error.isEmpty { return (error, true) }
        if let success = successToast, !success.isEmpty { return (success, false) }
        return nil
    }
    func body(content: Content) -> some View {
        let transition: AnyTransition =
            reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
        content.overlay(alignment: .top) {
            if let banner = activeBanner {
                Button {
                    Haptics.light()
                    dismissBanner()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(banner.isError ? Color.orange : Color.primary)
                            .accessibilityHidden(true)
                        Text(banner.message).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .biliGlassEffect(interactive: true, in: Capsule())
                    .contentShape(Capsule())
                }.buttonStyle(.plain)
                    .padding(.top, 10).padding(.horizontal, 16)
                    .transition(transition)
                    .accessibilityLabel(banner.message)
                    .accessibilityHint("轻点关闭提示")
                    .accessibilityAction(named: Text("关闭提示")) { dismissBanner() }
            }
        }.animation(reduceMotion ? nil : .smooth(duration: 0.22), value: activeBanner?.message)
            .task(id: activeBanner?.message) {
                guard let banner = activeBanner else { return }
                if banner.isError {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
                AccessibilityNotification.Announcement(banner.message).post()
                let isAssistive = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
                let delaySeconds = isAssistive ? 5.5 : 3.0
                try? await Task.sleep(for: .seconds(delaySeconds))
                guard !Task.isCancelled else { return }
                dismissBanner()
            }
    }
    private func dismissBanner() {
        if viewModel.actionErrorMessage != nil { viewModel.clearActionError() }
        if successToast != nil { successToast = nil }
    }
}

private struct AccountMessageCategoryRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let title, systemImage: String
    let unreadText: String?
    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: systemImage).font(.system(size: 18, weight: .medium)).foregroundStyle(appTintColor).frame(
                width: 28, height: 28
            ).accessibilityHidden(true)
            Text(title).appTypography(.messageName, fallback: .subheadline.weight(.medium))
            Spacer(minLength: 8)
            if let unreadText {
                Text(unreadText).appTypography(.badge, fallback: .caption2.weight(.bold)).foregroundStyle(.white)
                    .monospacedDigit().padding(.horizontal, 7).frame(minWidth: 22, minHeight: 20).background(
                        Color(uiColor: AccountMessagePresentationPolicy.unreadBadgeBackgroundUIColor()), in: Capsule()
                    ).accessibilityLabel("\(unreadText) 条未读")
            }
        }.padding(.vertical, 3)
    }
}

private struct AccountMessageFeedRow: View {
    let item: AccountMessageItem
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    @Environment(\.appThemeTintColor) private var appTintColor
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AccountMessageAvatar(item: item)
            if item.canShowLikeDetail {
                NavigationLink {
                    AccountMessageLikeDetailView(item: item, viewModel: viewModel).bottomBarBackButton()
                } label: {
                    messageContent
                }.buttonStyle(.plain)
            } else if item.routeURL != nil || item.commentTarget != nil {
                AccountMessageRouteButton(item: item, viewModel: viewModel) { messageContent }
            } else {
                messageContent
            }
        }.padding(.vertical, 5)
    }
    private var messageContent: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).appTypography(.messageName, fallback: .subheadline.weight(.semibold)).foregroundStyle(
                    .primary
                ).lineLimit(2)
                BiliEmoteText(
                    content: nil, plainText: item.body, inlineEmotes: viewModel.inlineEmotes, font: .subheadline,
                    textColor: .primary, emoteSize: 21, showsLinkButtons: false, typographyRole: .messagePreview
                ).lineLimit(5)
                ForEach(Array(item.contextLines.enumerated()), id: \.offset) { _, context in
                    HStack(alignment: .center, spacing: 6) {
                        Capsule().fill(Color(uiColor: .separator)).frame(width: 2.5, height: 14).accessibilityHidden(true)
                        BiliEmoteText(
                            content: nil, plainText: context, inlineEmotes: viewModel.inlineEmotes, font: .caption,
                            textColor: .secondary, emoteSize: 17, showsLinkButtons: false, typographyRole: .metadata
                        ).lineLimit(1)
                    }
                }
                let showsMutedBadge = AccountMessagePresentationPolicy.showsInlineLikeMutedBadge(
                    isLikeNotificationMuted: item.isLikeNotificationMuted)
                let isMutatingItem = viewModel.isMutating(item)
                if item.displayTime != nil || showsMutedBadge || isMutatingItem {
                    HStack(spacing: 6) {
                        if let displayTime = item.displayTime {
                            Text(displayTime).appTypography(.tertiaryMetadata, fallback: .caption2).foregroundStyle(.secondary)
                        }
                        if showsMutedBadge {
                            Label("已停止提醒", systemImage: "bell.slash.fill").font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 2).background(
                                    Color(uiColor: .secondarySystemFill), in: Capsule())
                        }
                        if isMutatingItem { ProgressView().controlSize(.mini) }
                    }
                }
                if item.category == .system, AccountMessageRichTextParser.containsLink(in: item.body),
                    item.routeURL != nil
                {
                    Label("查看详情", systemImage: "arrow.up.right.square").appTypography(
                        .action, fallback: .caption.weight(.medium)
                    ).foregroundStyle(appTintColor)
                }
            }
            Spacer(minLength: 2)
            if let coverURLString = item.coverURLString {
                CachedRemoteImage(
                    url: URL(string: coverURLString.biliCoverThumbnailURL(width: 192, height: 120)),
                    fallbackURL: URL(string: coverURLString), targetPixelSize: 192
                ) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.gray.opacity(0.14)
                }.frame(width: 64, height: 42).videoCoverSurface(cornerRadius: 6, shadowLevel: .subtle)
            }
        }.contentShape(Rectangle())
    }
}

private struct AccountMessageRouteButton<Label: View>: View {
    let item: AccountMessageItem
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    @ViewBuilder let label: () -> Label
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.openURL) private var openURL
    @State private var isResolving = false
    @State private var commentTarget: AccountMessageCommentTarget?
    @State private var unavailableTarget: AccountMessageUnavailableTarget?
    var body: some View {
        Button {
            guard !isResolving else { return }
            isResolving = true
            Task {
                let resolution = await viewModel.resolveRoute(for: item)
                guard !Task.isCancelled else { return }
                isResolving = false
                switch resolution {
                case .open(let url): if let openAppURL { openAppURL(url) } else { openURL(url) }
                case .comment(let target): commentTarget = target
                case .unavailable(let target): unavailableTarget = target
                }
            }
        } label: {
            label().overlay(alignment: .topTrailing) {
                if isResolving { ProgressView().controlSize(.small).padding(4) }
            }
        }.buttonStyle(.plain).disabled(isResolving).appFullWidthCommentSheet(item: $commentTarget) { target in
            AccountMessageCommentThreadSheet(target: target, viewModel: viewModel).softTopScrollEdgeContainer()
        }.sheet(item: $unavailableTarget) { target in
            AccountMessageUnavailableView(target: target).softTopScrollEdgeContainer()
        }
    }
}

private struct AccountMessageCommentThreadSheet: View {
    let target: AccountMessageCommentTarget
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.dismiss) private var dismiss
    @State private var state: LoadingState = .idle
    @State private var thread: AccountMessageCommentThread?
    var body: some View {
        NavigationStack {
            content.environment(\.openVideoOwnerRouteAction, nil).environment(\.openVideoAction, nil).environment(
                \.openLiveRoomAction, nil
            ).environment(\.openPgcSeasonRouteAction, nil).videoDestinations()
                .navigationTitle(AccountMessagePresentationPolicy.commentThreadSheetTitle)
                .navigationBarTitleDisplayMode(.inline)
                .softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        AppSheetCloseButton { dismiss() }
                    }
                    if let originalURL = target.originalURL {
                        ToolbarItem(placement: .topBarTrailing) {
                            AppLinkButton(url: originalURL) {
                                Label("查看\(target.contentTitle)", systemImage: "arrow.up.right.square")
                                    .labelStyle(.iconOnly)
                            }
                                .tint(.primary)
                                .accessibilityLabel("查看\(target.contentTitle)")
                        }
                    }
                }
                .toolbarVisibility(.hidden, for: .bottomBar)
        }.commentSheetPresentation().task(id: target.id) { await load() }
    }
    @ViewBuilder private var content: some View {
        if let thread {
            let replyItems = VideoDetailCommentReplyDisplayItems.make(replies: thread.replies, rootComment: thread.root)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if thread.requestedReplyWasUnavailable {
                            Label("目标回复不可见，已显示所在评论串", systemImage: "exclamationmark.bubble").font(.caption)
                                .foregroundStyle(.secondary).padding(.horizontal, 16)
                        }
                        CommentReplyRootView(comment: thread.root).padding(.horizontal, 16).id(thread.root.id)
                        CommentSheetSectionBand()
                        ForEach(replyItems) { item in
                            CommentReplyDetailRow(item: item, showDialog: nil).id(item.id)
                                .padding(.leading, 24)
                                .padding(.trailing, 16)
                                .frame(maxWidth: .infinity, alignment: .leading).background(
                                    item.id == thread.focusedReplyID ? appTintColor.opacity(0.12) : Color.clear)
                        }
                    }.padding(.vertical, 16).adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readableListMaxWidth)
                }.task(id: thread.focusedReplyID) {
                    guard let focusedReplyID = thread.focusedReplyID else { return }
                    await Task.yield()
                    if reduceMotion {
                        proxy.scrollTo(focusedReplyID, anchor: .center)
                    } else {
                        withAnimation(.easeInOut(duration: 0.24)) {
                            proxy.scrollTo(focusedReplyID, anchor: .center)
                        }
                    }
                }
            }
        } else {
            switch state {
            case .loading: ProgressView("正在定位评论").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView {
                    Label("评论暂时不可见", systemImage: "text.bubble.fill")
                } description: {
                    Text(message)
                } actions: {
                    Button {
                        Haptics.light()
                        Task { await load() }
                    } label: {
                        Label("重试", systemImage: "arrow.clockwise").padding(.horizontal, 12).frame(minHeight: 36)
                    }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(appTintFillColor)
                        .frame(minHeight: 44)
                    if let originalURL = target.originalURL {
                        AppLinkButton(url: originalURL) {
                            Label("查看\(target.contentTitle)", systemImage: "arrow.up.right.square")
                                .padding(.horizontal, 12).frame(minHeight: 36)
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule).frame(minHeight: 44)
                    }
                }
            case .idle, .loaded: ContentUnavailableView("没有找到评论", systemImage: "text.bubble")
            }
        }
    }
    private func load() async {
        guard !state.isLoading else { return }
        state = .loading
        do {
            let value = try await viewModel.fetchCommentThread(for: target)
            guard !Task.isCancelled else { return }
            thread = value
            state = .loaded
        } catch is CancellationError { state = .idle } catch { state = .failed(error.localizedDescription) }
    }
}

private struct AccountMessageUnavailableView: View {
    let target: AccountMessageUnavailableTarget
    @Environment(\.dismiss) private var dismiss
    @State private var browserItem: InAppBrowserItem?
    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label(target.title, systemImage: "exclamationmark.triangle")
            } description: {
                Text(target.message)
            } actions: {
                if let originalURL = target.originalURL {
                    Button("在网页中尝试打开") { browserItem = InAppBrowserItem(url: originalURL) }
                }
            }.appNativeSheetRootChrome(title: target.title) {
                dismiss()
            }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
            .sheet(item: $browserItem) { item in InAppBrowserView(url: item.url).ignoresSafeArea().presentationSizing(.page) }
    }
}

private struct AccountMessageAvatar: View {
    let item: AccountMessageItem
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    var body: some View {
        let hitSide = AccountMessagePresentationPolicy.avatarMinimumHitSide
        if let owner = item.primaryOwner {
            if let openVideoOwnerRoute {
                Button {
                    openVideoOwnerRoute(owner)
                } label: {
                    avatar.frame(minWidth: hitSide, minHeight: hitSide).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("打开\(owner.name)的主页")
            } else {
                NavigationLink(value: owner) {
                    avatar.frame(minWidth: hitSide, minHeight: hitSide).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("打开\(owner.name)的主页")
            }
        } else {
            avatar
        }
    }
    private var avatar: some View {
        AvatarRemoteImage(urlString: item.avatarURLString, pixelSize: 112) {
            Image(systemName: item.category.systemImage).font(.system(size: 17, weight: .medium)).foregroundStyle(
                .secondary
            ).frame(maxWidth: .infinity, maxHeight: .infinity).background(
                Color(uiColor: .secondarySystemGroupedBackground))
        }.frame(width: 40, height: 40).clipShape(Circle())
    }
}

private struct AccountMessageActorListRow: View {
    let actor: AccountMessageActor
    let avatarSize: CGFloat
    var sign: String? = nil
    var inlineEmotes: [String: BiliInlineEmote] = [:]
    let displayTime: String?
    var timeRole: AppTypography.Role = .metadata
    var timeFallback: Font = .caption
    var timeStyle: HierarchicalShapeStyle = .secondary
    var body: some View {
        if let owner = actor.owner { VideoOwnerRouteLink(owner: owner) { content } } else { content }
    }
    private var content: some View {
        HStack(spacing: 12) {
            AvatarRemoteImage(urlString: actor.avatarURLString, pixelSize: 112) {
                Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
            }.frame(width: avatarSize, height: avatarSize).clipShape(Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(actor.name).appTypography(.author, fallback: .subheadline.weight(.medium))
                if let sign {
                    BiliEmoteText(
                        content: nil, plainText: sign, inlineEmotes: inlineEmotes, font: .caption,
                        textColor: .secondary, emoteSize: 17, showsLinkButtons: false, typographyRole: .metadata
                    ).lineLimit(1)
                }
                if let displayTime {
                    Text(displayTime).appTypography(timeRole, fallback: timeFallback).foregroundStyle(timeStyle)
                }
            }
        }.padding(.vertical, 2)
    }
}

private struct AccountMessageLikeDetailView: View {
    let item: AccountMessageItem
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    @State private var entries: [AccountMessageLikeDetailItem] = []
    @State private var state: LoadingState = .idle
    @State private var loadMoreState: LoadingState = .idle
    @State private var cardTitle: String?
    @State private var page = 1
    @State private var lastMID: Int?
    @State private var hasMore = true
    var body: some View {
        List {
            if let routeURL = item.routeURL {
                Section {
                    AppLinkButton(url: routeURL) {
                        Label(cardTitle ?? item.contextLines.first ?? "查看被点赞的内容", systemImage: "arrow.up.right.square")
                            .lineLimit(2)
                    }
                }
            }
            if entries.isEmpty {
                switch state {
                case .loading: Section { LibraryLoadingRow(title: "正在加载点赞详情") }
                case .failed(let message):
                    Section {
                        LibraryErrorRow(title: "加载点赞详情失败", message: message) { Task { await load(reset: true) } }
                    }
                case .idle, .loaded: Section { LibraryEmptyRow(title: "暂无点赞用户", systemImage: "heart") }
                }
            } else {
                if case .failed(let message) = state {
                    Section { LibraryErrorRow(title: "刷新失败", message: message) { Task { await load(reset: true) } } }
                }
                Section("点赞用户") {
                    ForEach(entries) { entry in
                        AccountMessageActorListRow(actor: entry.actor, avatarSize: 42, displayTime: entry.displayTime)
                            .task { if entry.id == entries.last?.id && hasMore { await load(reset: false) } }
                    }
                }
                if loadMoreState.isLoading {
                    Section { LibraryLoadingRow(title: "正在加载更多") }
                } else if case .failed(let message) = loadMoreState {
                    Section {
                        LibraryErrorRow(title: "加载更多失败", message: message) {
                            if hasMore { Task { await load(reset: false) } }
                        }
                    }
                }
            }
        }.accountMessageReadableListChrome(title: "点赞详情").task { if state == .idle { await load(reset: true) } }.refreshable {
            await load(reset: true)
        }
    }
    private func load(reset: Bool) async {
        guard !state.isLoading, !loadMoreState.isLoading else { return }
        if reset { state = .loading } else { loadMoreState = .loading }
        let requestedPage = reset ? 1 : page
        let requestedLastMID = reset ? nil : lastMID
        do {
            let result = try await viewModel.fetchLikeDetail(for: item, page: requestedPage, lastMID: requestedLastMID)
            guard !Task.isCancelled else { return }
            if reset {
                entries = result.items
            } else {
                var seen = Set(entries.map(\.id))
                entries.append(contentsOf: result.items.filter { seen.insert($0.id).inserted })
            }
            cardTitle = result.title ?? cardTitle
            page = requestedPage + 1
            lastMID = result.nextLastMID
            hasMore =
                result.hasMore && !result.items.isEmpty
                && (requestedLastMID == nil || result.nextLastMID != requestedLastMID)
            state = .loaded
            loadMoreState = .idle
        } catch is CancellationError { return } catch {
            if reset {
                state = .failed(error.localizedDescription)
            } else {
                loadMoreState = .failed(error.localizedDescription)
            }
        }
    }
}

private struct AccountMessageFollowersView: View {
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    @State private var followers: [AccountMessageFollower] = []
    @State private var state: LoadingState = .idle
    @State private var loadMoreState: LoadingState = .idle
    @State private var page = 1
    @State private var total: Int?
    @State private var hasMore = true
    var body: some View {
        List {
            if followers.isEmpty {
                switch state {
                case .loading: Section { LibraryLoadingRow(title: "正在加载新增粉丝") }
                case .failed(let message):
                    Section {
                        LibraryErrorRow(title: "加载新增粉丝失败", message: message) { Task { await load(reset: true) } }
                    }
                case .idle, .loaded: Section { LibraryEmptyRow(title: "暂时没有粉丝", systemImage: "person.2") }
                }
            } else {
                if case .failed(let message) = state {
                    Section { LibraryErrorRow(title: "刷新失败", message: message) { Task { await load(reset: true) } } }
                }
                Section {
                    ForEach(followers) { follower in
                        AccountMessageActorListRow(
                            actor: follower.actor, avatarSize: 44, sign: follower.sign,
                            inlineEmotes: viewModel.inlineEmotes, displayTime: follower.displayTime,
                            timeRole: .tertiaryMetadata, timeFallback: .caption2, timeStyle: .secondary
                        ).task { if follower.id == followers.last?.id && hasMore { await load(reset: false) } }
                    }
                } header: {
                    if let total { Text("共 \(total) 人") }
                }
                if loadMoreState.isLoading {
                    Section { LibraryLoadingRow(title: "正在加载更多粉丝") }
                } else if case .failed(let message) = loadMoreState {
                    Section {
                        LibraryErrorRow(title: "加载更多失败", message: message) {
                            if hasMore { Task { await load(reset: false) } }
                        }
                    }
                }
            }
        }.accountMessageReadableListChrome(title: "新增粉丝").task { if state == .idle { await load(reset: true) } }.refreshable {
            await load(reset: true)
        }
    }
    private func load(reset: Bool) async {
        guard !state.isLoading, !loadMoreState.isLoading else { return }
        if reset { state = .loading } else { loadMoreState = .loading }
        let requestedPage = reset ? 1 : page
        do {
            let result = try await viewModel.fetchFollowers(page: requestedPage)
            guard !Task.isCancelled else { return }
            if reset {
                followers = result.items
            } else {
                var seen = Set(followers.map(\.id))
                followers.append(contentsOf: result.items.filter { seen.insert($0.id).inserted })
            }
            page = requestedPage + 1
            total = result.total
            hasMore = result.hasMore && !result.items.isEmpty
            state = .loaded
            loadMoreState = .idle
        } catch is CancellationError { return } catch {
            if reset {
                state = .failed(error.localizedDescription)
            } else {
                loadMoreState = .failed(error.localizedDescription)
            }
        }
    }
}

struct AccountMessageDiagnosticsView: View {
    @ObservedObject var store: AccountMessageDiagnosticsStore
    @Environment(\.dismiss) private var dismiss
    @State private var didCopy = false
    var body: some View {
        NavigationStack {
            ScrollView {
                Text(store.report).appTypography(.diagnostic, fallback: .system(.caption, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.navigationTitle("消息诊断").navigationBarTitleDisplayMode(.inline).softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false).toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetCloseButton { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        store.reset()
                    } label: {
                        Label("清空诊断", systemImage: "trash").labelStyle(.iconOnly)
                    }.tint(.primary).disabled(store.events.isEmpty).accessibilityLabel("清空诊断")
                    Button {
                        UIPasteboard.general.string = store.report
                        didCopy = true
                    } label: {
                        Label(didCopy ? "已复制诊断" : "复制诊断", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                            .labelStyle(.iconOnly)
                    }.tint(.primary).accessibilityLabel("复制诊断")
                }
            }.toolbarVisibility(.hidden, for: .bottomBar)
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
    }
}

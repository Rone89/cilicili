import SwiftUI

nonisolated enum ContentFilterPresentationPolicy {
    static let navigationTitle = "内容过滤"
    static let minimumDeleteHitSide: CGFloat = 44

    static func minimumViewCountOptionTitle(_ count: Int) -> String {
        guard count > 0 else { return "不过滤" }
        return "\(BiliFormatters.compactCount(count))播放"
    }
}

struct MineContentFilterSettingsView: View {
    let libraryStore: LibraryStore
    @ObservedObject var sessionStore: SessionStore
    let api: BiliAPIClient
    var body: some View {
        Form {
            Section("动态与视频") {
                MineSettingsToggle(
                    "屏蔽广告动态", info: "按常见推广关键词过滤广告动态。", get: { libraryStore.blocksAdDynamics },
                    set: { libraryStore.setBlocksAdDynamics($0) })
                MineSettingsToggle(
                    "屏蔽带货动态", info: "按 B 站商品组件和商品元数据过滤带货动态。", get: { libraryStore.blocksGoodsDynamics },
                    set: { libraryStore.setBlocksGoodsDynamics($0) })
                MineSettingsToggle(
                    "屏蔽充电视频", info: "在首页推荐、相关推荐、动态和搜索结果中隐藏充电专属视频。", get: { libraryStore.blocksChargingVideos },
                    set: { libraryStore.setBlocksChargingVideos($0) }
                ).accessibilityIdentifier("mine.contentFilter.blocksChargingVideos")
                NavigationLink {
                    DynamicKeywordFilterSettingsView(libraryStore: libraryStore).bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(
                        title: "自定义动态关键词", subtitle: "\(libraryStore.blockedDynamicKeywords.count) 个关键词")
                }
            }
            Section("评论区") {
                MineSettingsToggle(
                    "屏蔽带货评论", get: { libraryStore.blocksGoodsComments },
                    set: { libraryStore.setBlocksGoodsComments($0) })
                MineSettingsToggle(
                    "屏蔽置顶抽奖动态", info: "自动隐藏评论区置顶的抽奖动态评论，支持识别互动抽奖、预约抽奖和抽奖动态蓝链。",
                    get: { libraryStore.blocksPinnedLotteryComments },
                    set: { libraryStore.setBlocksPinnedLotteryComments($0) }
                ).accessibilityIdentifier("mine.contentFilter.blocksPinnedLotteryComments")
                MineSettingsToggle(
                    "屏蔽纯 @ 评论", get: { libraryStore.blocksAtOnlyComments },
                    set: { libraryStore.setBlocksAtOnlyComments($0) })
                MineSettingsMenuPicker(
                    "屏蔽过多 @ 评论", get: { libraryStore.blockedCommentAtLimit },
                    set: { libraryStore.setBlockedCommentAtLimit($0) }
                ) {
                    ForEach(LibraryStore.supportedBlockedCommentAtLimits, id: \.self) { limit in
                        Text(limit == 0 ? "不过滤" : "≥ \(limit) 个 @").tag(limit)
                    }
                }
                NavigationLink {
                    CommentKeywordFilterSettingsView(libraryStore: libraryStore).bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(
                        title: "自定义评论关键词 / 正则", subtitle: "\(libraryStore.blockedCommentKeywords.count) 条规则")
                }
            }
            Section("推荐过滤") {
                NavigationLink {
                    LocalBlockedUPSettingsView(libraryStore: libraryStore, api: api).bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(
                        title: "本地已屏蔽的 UP 主", subtitle: "\(libraryStore.blockedHomeRecommendationUPMIDs.count) 位 UP 主")
                }
                HomeNegativeFeedbackTempFilterRow(libraryStore: libraryStore, sessionStore: sessionStore)
                MineSettingsMenuPicker(
                    "最短时长", get: { libraryStore.recommendMinimumDurationSeconds },
                    set: { libraryStore.setRecommendMinimumDurationSeconds($0) }
                ) {
                    ForEach(LibraryStore.supportedRecommendMinimumDurations, id: \.self) { seconds in
                        Text(seconds == 0 ? "不过滤" : "\(seconds) 秒").tag(seconds)
                    }
                }
                MineSettingsMenuPicker(
                    "最低播放量", get: { libraryStore.recommendMinimumViewCount },
                    set: { libraryStore.setRecommendMinimumViewCount($0) }
                ) {
                    ForEach(LibraryStore.supportedRecommendMinimumViews, id: \.self) { count in
                        Text(ContentFilterPresentationPolicy.minimumViewCountOptionTitle(count)).tag(count)
                    }
                }
                MineSettingsMenuPicker(
                    "最低点赞率", get: { libraryStore.recommendMinimumLikeRatioPercent },
                    set: { libraryStore.setRecommendMinimumLikeRatioPercent($0) }
                ) {
                    ForEach(LibraryStore.supportedRecommendMinimumLikeRatios, id: \.self) { percent in
                        Text(percent == 0 ? "不过滤" : "\(percent)%").tag(percent)
                    }
                }
                NavigationLink {
                    RecommendKeywordFilterSettingsView(libraryStore: libraryStore).bottomBarBackButton()
                } label: {
                    PlainSettingsNavigationRow(
                        title: "标题关键词", subtitle: "\(libraryStore.blockedRecommendKeywords.count) 个关键词")
                }
                MineSettingsToggle(
                    "应用到相关推荐", info: "默认只过滤首页推荐；打开后也会过滤视频详情页相关推荐。",
                    get: { libraryStore.appliesRecommendFiltersToRelatedVideos },
                    set: { libraryStore.setAppliesRecommendFiltersToRelatedVideos($0) })
            }
            Section("黑名单") {
                NavigationLink("黑名单管理") {
                    AccountBlacklistSettingsView(sessionStore: sessionStore, libraryStore: libraryStore, api: api)
                        .bottomBarBackButton()
                }
            }
        }.mineSettingsFormChrome(title: ContentFilterPresentationPolicy.navigationTitle, tint: libraryStore.appTintColor)
    }
}

struct DynamicKeywordFilterSettingsView: View {
    let libraryStore: LibraryStore
    var body: some View {
        KeywordFilterSettingsView(
            title: "动态屏蔽词", tintColor: libraryStore.appTintColor, placeholder: "输入关键词",
            footer: "命中任意关键词的动态会自动隐藏。关键词会匹配正文、标题、视频标题和转发内容。", emptyText: "还没有添加关键词",
            keywords: libraryStore.blockedDynamicKeywords, onAdd: { libraryStore.addBlockedDynamicKeyword($0) },
            onRemove: { libraryStore.removeBlockedDynamicKeyword($0) },
            onClear: { libraryStore.clearBlockedDynamicKeywords() })
    }
}

nonisolated enum KeywordFilterInputValidationPolicy {
    static func validationError(draft: String, existing: [String], allowsRegex: Bool) -> String? {
        let normalized = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        if existing.contains(where: { $0.caseInsensitiveCompare(normalized) == .orderedSame }) {
            return "该屏蔽规则已存在"
        }
        if allowsRegex, normalized.hasPrefix("/"), normalized.hasSuffix("/") {
            guard normalized.count >= 2 else { return "正则表达式格式无效" }
            let pattern = String(normalized.dropFirst().dropLast())
            guard !pattern.isEmpty else { return "正则表达式不能为空" }
            do {
                _ = try NSRegularExpression(pattern: pattern)
            } catch {
                return "正则表达式格式无效"
            }
        }
        return nil
    }
}

struct CommentKeywordFilterSettingsView: View {
    let libraryStore: LibraryStore
    var body: some View {
        KeywordFilterSettingsView(
            title: "评论屏蔽词", tintColor: libraryStore.appTintColor, placeholder: "输入关键词或 /正则表达式/",
            footer: "命中任意规则的评论和子回复会自动隐藏；支持普通关键词与 /正则/ 格式。", emptyText: "还没有添加评论屏蔽规则",
            allowsRegex: true, keywords: libraryStore.blockedCommentKeywords,
            onAdd: { libraryStore.addBlockedCommentKeyword($0) },
            onRemove: { libraryStore.removeBlockedCommentKeyword($0) },
            onClear: { libraryStore.clearBlockedCommentKeywords() })
    }
}

struct RecommendKeywordFilterSettingsView: View {
    let libraryStore: LibraryStore
    var body: some View {
        KeywordFilterSettingsView(
            title: "推荐屏蔽词", tintColor: libraryStore.appTintColor, placeholder: "输入关键词", footer: "命中标题关键词的推荐视频会自动隐藏。",
            emptyText: "还没有添加关键词", keywords: libraryStore.blockedRecommendKeywords,
            onAdd: { libraryStore.addBlockedRecommendKeyword($0) },
            onRemove: { libraryStore.removeBlockedRecommendKeyword($0) },
            onClear: { libraryStore.clearBlockedRecommendKeywords() })
    }
}

private struct KeywordFilterSettingsView: View {
    let title: String
    let tintColor: Color
    let placeholder, footer, emptyText: String
    var allowsRegex = false
    let keywords: [String]
    let onAdd: (String) -> Void
    let onRemove: (String) -> Void
    let onClear: () -> Void
    @State private var draftKeyword = ""
    @State private var isConfirmingClear = false
    @FocusState private var isDraftFocused: Bool
    var body: some View {
        let normalized = draftKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let validationError = KeywordFilterInputValidationPolicy.validationError(
            draft: draftKeyword, existing: keywords, allowsRegex: allowsRegex)
        let canAdd = !normalized.isEmpty && validationError == nil
        List {
            Section {
                TextField(placeholder, text: $draftKeyword).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($isDraftFocused).submitLabel(.done).onSubmit { if canAdd { add(normalized) } }
                if let validationError {
                    Label(validationError, systemImage: "exclamationmark.triangle.fill").font(.caption)
                        .foregroundStyle(.orange)
                }
                Button {
                    add(normalized)
                } label: {
                    MineSettingsLabel("添加关键词")
                }.disabled(!canAdd)
            } header: {
                MineSettingsSectionHeader("添加关键词", info: footer)
            }
            Section("已屏蔽关键词") {
                if keywords.isEmpty {
                    Text(emptyText).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(keywords.enumerated()), id: \.offset) { _, keyword in
                        HStack(spacing: 10) {
                            Text(keyword).lineLimit(1)
                            Spacer(minLength: 8)
                            Button(role: .destructive) {
                                Haptics.light()
                                onRemove(keyword)
                            } label: {
                                Image(systemName: "minus.circle").frame(
                                    width: ContentFilterPresentationPolicy.minimumDeleteHitSide,
                                    height: ContentFilterPresentationPolicy.minimumDeleteHitSide
                                ).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel("删除 \(keyword)")
                        }
                    }.onDelete { indexSet in
                        for index in indexSet where keywords.indices.contains(index) {
                            onRemove(keywords[index])
                        }
                    }
                    Button(role: .destructive) {
                        isConfirmingClear = true
                    } label: {
                        MineSettingsLabel("清空全部")
                    }
                }
            }
        }.confirmationDialog("清空全部屏蔽关键词？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("清空全部", role: .destructive, action: onClear)
            Button("取消", role: .cancel) {}
        } message: {
            Text("共 \(keywords.count) 条已屏蔽关键词将被移除且无法恢复。")
        }.tint(tintColor).listStyle(.insetGrouped).standardPageHorizontalContentMargins().nativeTopScrollEdgeEffect()
            .visibleInlineNavigationTitle(title)
    }
    private func add(_ normalized: String) {
        guard !normalized.isEmpty else { return }
        onAdd(normalized)
        draftKeyword = ""
        isDraftFocused = true
    }
}

private struct LocalBlockedUPSettingsView: View {
    let libraryStore: LibraryStore
    let api: BiliAPIClient
    var body: some View {
        let sortedMIDs = libraryStore.blockedHomeRecommendationUPMIDs.sorted()
        List {
            Section {
                if sortedMIDs.isEmpty {
                    Text("暂无本地屏蔽的 UP 主").foregroundStyle(.secondary)
                } else {
                    ForEach(sortedMIDs, id: \.self) { mid in
                        let name = libraryStore.blockedHomeRecommendationUPNames[String(mid)]
                        HStack {
                            Text(name ?? "名称暂不可用")
                            Spacer(minLength: 8)
                            Button("解除屏蔽") {
                                Haptics.light()
                                libraryStore.unblockHomeRecommendationUP(mid: mid)
                                AccessibilityNotification.Announcement("已解除屏蔽 \(name ?? "该 UP 主")").post()
                            }.buttonStyle(.borderless).frame(minHeight: 44)
                                .accessibilityLabel("解除屏蔽 \(name ?? "该 UP 主")")
                        }
                    }.onDelete { offsets in
                        for index in offsets { libraryStore.unblockHomeRecommendationUP(mid: sortedMIDs[index]) }
                    }
                }
            } header: {
                MineSettingsSectionHeader(
                    "本地已屏蔽的 UP 主", info: "仅管理本机首页推荐屏蔽，不会解除 Bilibili 服务器拉黑。解除后，该 UP 的内容可在后续推荐中再次出现。")
            }
        }.tint(libraryStore.appTintColor).listStyle(.insetGrouped).standardPageHorizontalContentMargins()
            .nativeTopScrollEdgeEffect().visibleInlineNavigationTitle("已屏蔽的 UP 主").task {
                for mid in sortedMIDs {
                    guard !Task.isCancelled else { return }
                    if libraryStore.blockedHomeRecommendationUPNames[String(mid)] == nil,
                        let name = try? await api.fetchUploaderName(mid: Int(mid))
                    {
                        libraryStore.updateBlockedHomeRecommendationUPName(mid: mid, name: name)
                    }
                }
            }
    }
}

private struct AccountBlacklistSettingsView: View {
    @ObservedObject var sessionStore: SessionStore
    let libraryStore: LibraryStore
    let api: BiliAPIClient
    @State private var users: [AccountBlockedUser] = []
    @State private var nextPage = 1
    @State private var hasMore = false
    @State private var loading = false
    @State private var loadID = UUID()
    @State private var errorMessage: String?
    @State private var pendingRemoval: AccountBlockedUser?
    @State private var removing = false
    var body: some View {
        List {
            Section {
                if sessionStore.mainAccountMID == nil {
                    Text("请先登录账户").foregroundStyle(.secondary)
                } else {
                    ForEach(users) { user in
                        HStack {
                            Text(user.uname)
                            Spacer()
                            Button("解除拉黑") {
                                Haptics.light()
                                pendingRemoval = user
                            }.buttonStyle(.borderless).frame(minHeight: 44).disabled(removing)
                        }
                    }
                    if loading { ProgressView() }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(.secondary)
                        Button("重试") { Task { await load(reset: users.isEmpty) } }.disabled(loading)
                    } else if users.isEmpty && !loading {
                        Text("暂无已拉黑用户").foregroundStyle(.secondary)
                    }
                    if hasMore { Button("加载更多") { Task { await load(reset: false) } }.disabled(loading || removing) }
                }
            } header: {
                MineSettingsSectionHeader("账户黑名单", info: "管理当前主账户在 Bilibili 已拉黑的用户。解除账户拉黑不会解除本机推荐屏蔽。")
            }
        }.tint(libraryStore.appTintColor).listStyle(.insetGrouped).standardPageHorizontalContentMargins()
            .nativeTopScrollEdgeEffect().visibleInlineNavigationTitle("账户黑名单").task(id: sessionStore.mainAccountMID) { await load(reset: true) }.refreshable
        { await load(reset: true) }.confirmationDialog(
            "解除拉黑「\(pendingRemoval?.uname ?? "")」？",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible
        ) {
            if let user = pendingRemoval { Button("解除拉黑", role: .destructive) { Task { await unblock(user) } } }
            Button("取消", role: .cancel) { pendingRemoval = nil }
        }
    }
    @MainActor private func load(reset: Bool) async {
        guard reset || (!loading && !removing) else { return }
        let requestID = UUID()
        loadID = requestID
        if reset {
            users = []
            nextPage = 1
            hasMore = false
            pendingRemoval = nil
            errorMessage = nil
            loading = false
        }
        guard let account = sessionStore.mainAccountMID else { return }
        loading = true
        errorMessage = nil
        let page = reset ? 1 : nextPage
        do {
            let result = try await api.fetchAccountBlacklist(page: page, expectedAccountMID: account)
            guard !Task.isCancelled, loadID == requestID, sessionStore.mainAccountMID == account else { return }
            let incoming = result.list ?? []
            let known = Set(users.map(\.mid))
            users += incoming.filter { !known.contains($0.mid) }
            libraryStore.syncBlockedCommentAuthorMIDs(Set(users.map { Int64($0.mid) }))
            nextPage = page + 1
            hasMore = !incoming.isEmpty && page * 50 < result.total
        } catch {
            if !Task.isCancelled, loadID == requestID, sessionStore.mainAccountMID == account {
                errorMessage = error.localizedDescription
            }
        }
        if loadID == requestID, sessionStore.mainAccountMID == account { loading = false }
    }
    @MainActor private func unblock(_ user: AccountBlockedUser) async {
        guard let account = sessionStore.mainAccountMID, !removing else { return }
        removing = true
        pendingRemoval = nil
        do {
            try await api.unblockUploader(mid: user.mid, expectedAccountMID: account)
            libraryStore.removeBlockedCommentAuthorMID(Int64(user.mid))
            removing = false
            if sessionStore.mainAccountMID == account { await load(reset: true) }
        } catch {
            if sessionStore.mainAccountMID == account { errorMessage = error.localizedDescription }
            removing = false
        }
    }
}

private struct HomeNegativeFeedbackTempFilterRow: View {
    let libraryStore: LibraryStore
    let sessionStore: SessionStore
    @State private var showsClearConfirmation = false
    @State private var revision = 0

    private var accountIdentity: String {
        sessionStore.recommendCacheIdentityKey(
            guestModeEnabled: libraryStore.guestModeEnabled,
            multiAccountEnabled: libraryStore.multiAccountEnabled)
    }

    var body: some View {
        let _ = revision
        let summary = libraryStore.homeNegativeFeedbackFilterSummary(for: accountIdentity)
        let totalCount = summary.hiddenVideoCount + summary.softHiddenUploaderCount + summary.softHiddenRegionCount
        let subtitle: String = {
            guard totalCount > 0 else { return "暂无临时隐藏或软过滤记录" }
            var parts: [String] = []
            if summary.hiddenVideoCount > 0 { parts.append("已隐藏 \(summary.hiddenVideoCount) 条视频") }
            if summary.softHiddenUploaderCount > 0 { parts.append("临时过滤 \(summary.softHiddenUploaderCount) 位 UP") }
            if summary.softHiddenRegionCount > 0 { parts.append("临时过滤 \(summary.softHiddenRegionCount) 个分区") }
            return parts.joined(separator: " · ")
        }()
        Button {
            if totalCount > 0 { showsClearConfirmation = true }
        } label: {
            PlainSettingsNavigationRow(title: "不感兴趣临时过滤", subtitle: subtitle)
        }
        .buttonStyle(.plain)
        .disabled(totalCount == 0)
        .onReceive(libraryStore.homeNegativeFeedbackRevisionPublisher) { value in
            revision = value
        }
        .confirmationDialog("清除不感兴趣临时过滤？", isPresented: $showsClearConfirmation, titleVisibility: .visible) {
            Button("清除本账号临时过滤记录", role: .destructive) {
                libraryStore.clearHomeNegativeFeedbackFilters(for: accountIdentity)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅清除本机保存的不感兴趣隐藏记录与临时 UP/分区软过滤，不影响永久屏蔽的 UP 主和 B 站账号黑名单。")
        }
    }
}

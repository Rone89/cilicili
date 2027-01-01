import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit
import WebKit

nonisolated struct AccountRoleBadge: Equatable, Identifiable, Sendable {
    enum Emphasis: Equatable, Sendable { case primary, secondary }
    let id: String
    let title: String
    let emphasis: Emphasis
}

nonisolated enum AccountRoleBadgePolicy {
    static func badges(
        forAccountMID mid: Int, mainMID: Int?, playbackMID: Int?, dynamicFeedMID: Int?, interactionMID: Int?,
        accountCount: Int, recommendMID: Int? = nil
    ) -> [AccountRoleBadge] {
        var result = [AccountRoleBadge]()
        if mainMID == mid {
            result.append(AccountRoleBadge(id: "main", title: "主账号", emphasis: .primary))
            guard accountCount > 1 else { return result }
        }
        if let recommendMID, recommendMID == mid, recommendMID != mainMID {
            result.append(AccountRoleBadge(id: "recommend", title: "推荐", emphasis: .secondary))
        }
        if let playbackMID, playbackMID == mid, playbackMID != mainMID {
            result.append(AccountRoleBadge(id: "playback", title: "播放", emphasis: .secondary))
        }
        if let dynamicFeedMID, dynamicFeedMID == mid, dynamicFeedMID != mainMID {
            result.append(AccountRoleBadge(id: "dynamic", title: "动态", emphasis: .secondary))
        }
        if let interactionMID, interactionMID == mid, interactionMID != mainMID {
            result.append(AccountRoleBadge(id: "interaction", title: "互动", emphasis: .secondary))
        }
        return result
    }
    static func showsManagementMenu(forAccountMID mid: Int, mainMID: Int?) -> Bool {
        mid != mainMID
    }
    static func accessibilityRolesSummary(badges: [AccountRoleBadge]) -> String? {
        guard !badges.isEmpty else { return nil }
        return badges.map(\.title).joined(separator: "、")
    }
}

nonisolated struct AccountLogoutConfirmationCopy: Equatable, Sendable {
    let title: String
    let confirmButton: String
    let message: String
}

nonisolated enum AuthPresentationPolicy {
    static let minimumButtonHeight: CGFloat = 44
    static func stacksQRCodePrimaryActionsVertically(isAccessibilitySize: Bool) -> Bool {
        isAccessibilitySize
    }
}

nonisolated enum AccountManagementCopyPolicy {
    static func logoutConfirmationCopy(accountCount: Int) -> AccountLogoutConfirmationCopy {
        if accountCount > 1 {
            return AccountLogoutConfirmationCopy(
                title: "确认退出所有账号？", confirmButton: "退出所有账号",
                message: "将清除所有已保存账号的本地登录凭据。")
        }
        return AccountLogoutConfirmationCopy(
            title: "确认退出登录？", confirmButton: "退出登录",
            message: "将清除当前账号的本地登录凭据。")
    }
}

struct MineAccountManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @ObservedObject var sessionStore: SessionStore
    let libraryStore: LibraryStore
    let api: BiliAPIClient
    @State private var isShowingWebLogin = false
    @State private var isAddingAccount = false
    @State private var isConfirmingLogoutAll = false
    @State private var pendingRemoveAccount: BiliAccountSummary?
    @State private var errorMessage: String?
    @State private var copiedUIDMessage: String?
    @State private var copiedUIDTask: Task<Void, Never>?
    private var logoutCopy: AccountLogoutConfirmationCopy {
        AccountManagementCopyPolicy.logoutConfirmationCopy(accountCount: sessionStore.accounts.count)
    }
    var body: some View {
        Form {
            Section("已保存账号") { ForEach(sessionStore.accounts) { account in accountRow(account) } }
            purposeSection
            Section {
                Button {
                    isShowingWebLogin = true
                } label: {
                    MineSettingsLabel("添加账号（网页登录）", systemImage: "person.crop.circle.badge.plus")
                }.disabled(isAddingAccount)
                if isAddingAccount {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在验证账号").foregroundStyle(.secondary)
                    }
                }
                if let copiedUIDMessage {
                    Label(copiedUIDMessage, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }
            } footer: {
                Text("新增账号使用独立的临时网页登录环境，不会自动带入当前主账号的 Cookie；目前仅支持通过网页登录添加更多账号。")
            }
            if sessionStore.isLoggedIn || !sessionStore.accounts.isEmpty {
                Section {
                    Button(role: .destructive) {
                        isConfirmingLogoutAll = true
                    } label: {
                        Label(
                            logoutCopy.confirmButton,
                            systemImage: "rectangle.portrait.and.arrow.right")
                    }.accessibilityIdentifier("mine.accountManagement.logoutAll")
                }
            }
        }.tint(libraryStore.appTintColor).formStyle(.grouped).standardPageHorizontalContentMargins()
            .nativeTopScrollEdgeEffect().visibleInlineNavigationTitle("账号管理").sheet(isPresented: $isShowingWebLogin) {
                BiliWebLoginView(usesIsolatedSession: true) { cookies in addAccount(cookies) }
            }.alert(
                "账号操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "未知错误")
            }.confirmationDialog(logoutCopy.title, isPresented: $isConfirmingLogoutAll, titleVisibility: .visible) {
                Button(logoutCopy.confirmButton, role: .destructive) {
                    performAccountAction {
                        try sessionStore.logout()
                        BiliWebCookieStore.clearLoginCookies()
                        dismiss()
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(logoutCopy.message)
            }.confirmationDialog(
                "确认删除「\(pendingRemoveAccount?.displayName ?? "该账号")」？",
                isPresented: Binding(
                    get: { pendingRemoveAccount != nil },
                    set: { if !$0 { pendingRemoveAccount = nil } }),
                titleVisibility: .visible
            ) {
                if let targetAccount = pendingRemoveAccount {
                    Button("删除账号", role: .destructive) {
                        let targetMID = targetAccount.mid
                        let targetName = targetAccount.displayName
                        pendingRemoveAccount = nil
                        performAccountAction {
                            try sessionStore.removeAccount(mid: targetMID)
                            Haptics.light()
                            AccessibilityNotification.Announcement("已删除账号 \(targetName)").post()
                        }
                    }
                }
                Button("取消", role: .cancel) { pendingRemoveAccount = nil }
            } message: {
                Text("仅从本机移除该账号的登录凭证，不影响 B 站账号本身。")
            }.onDisappear { copiedUIDTask?.cancel() }
    }
    private var purposeSection: some View {
        Section {
            if sessionStore.accounts.isEmpty {
                ContentUnavailableView(
                    "还没有账号", systemImage: "person.crop.circle.badge.plus", description: Text("添加账号后才能分配用途。"))
            } else {
                let fallbackMID = sessionStore.mainAccountMID ?? sessionStore.accounts[0].mid
                accountPicker("主账号", "person.crop.circle.fill", selected: fallbackMID) {
                    try sessionStore.selectMainAccount(mid: $0)
                }
                accountPicker(
                    "首页推荐账号", "wand.and.stars", selected: sessionStore.recommendAccountMID ?? fallbackMID
                ) { try sessionStore.selectRecommendAccount(mid: $0) }
                accountPicker(
                    "视频播放账号", "play.rectangle.on.rectangle", selected: sessionStore.playbackAccountMID ?? fallbackMID
                ) { try sessionStore.selectPlaybackAccount(mid: $0) }
                accountPicker(
                    "动态浏览账号", "sparkles.rectangle.stack", selected: sessionStore.dynamicFeedAccountMID ?? fallbackMID
                ) { try sessionStore.selectDynamicFeedAccount(mid: $0) }
                accountPicker("点赞、投币与收藏", "hand.thumbsup", selected: sessionStore.interactionAccountMID ?? fallbackMID)
                { try sessionStore.selectInteractionAccount(mid: $0) }
                Picker(
                    selection: Binding(
                        get: { sessionStore.historyAccountPolicy },
                        set: { policy in performAccountAction { try sessionStore.setHistoryAccountPolicy(policy) } })
                ) {
                    ForEach(WatchHistoryAccountPolicy.allCases) { policy in Text(policy.title).tag(policy) }
                } label: {
                    MineSettingsLabel("观看记录", systemImage: "clock.arrow.circlepath")
                }.pickerStyle(.menu)
            }
        } header: {
            MineSettingsSectionHeader(
                "账号用途",
                info:
                    "主账号负责消息、关注和评论。首页推荐账号负责首页推荐与不感兴趣反馈；视频播放账号负责普通视频、番剧和画面预览；动态浏览账号负责动态列表和顶部关注 UP；互动账号负责点赞、投币、收藏及收藏夹。直播仍使用主账号。选择“不上传记录”后不会上传新进度，但仍可查看主账号已有历史。"
            )
        }
    }
    private func accountPicker(_ title: String, _ icon: String, selected: Int, select: @escaping (Int) throws -> Void)
        -> some View
    {
        Picker(selection: Binding(get: { selected }, set: { mid in performAccountAction { try select(mid) } })) {
            ForEach(sessionStore.accounts) { account in Text(account.displayName).tag(account.mid) }
        } label: {
            MineSettingsLabel(title, systemImage: icon)
        }.pickerStyle(.menu)
    }
    private func accountRow(_ account: BiliAccountSummary) -> some View {
        let badges = AccountRoleBadgePolicy.badges(
            forAccountMID: account.mid, mainMID: sessionStore.mainAccountMID,
            playbackMID: sessionStore.playbackAccountMID, dynamicFeedMID: sessionStore.dynamicFeedAccountMID,
            interactionMID: sessionStore.interactionAccountMID, accountCount: sessionStore.accounts.count,
            recommendMID: sessionStore.recommendAccountMID)
        let showsMenu = AccountRoleBadgePolicy.showsManagementMenu(
            forAccountMID: account.mid, mainMID: sessionStore.mainAccountMID)
        let rolesSummary = AccountRoleBadgePolicy.accessibilityRolesSummary(badges: badges)
        return HStack(spacing: 12) {
            AvatarRemoteImage(urlString: account.face, pixelSize: 96) {
                Circle().fill(.quaternary).overlay { Image(systemName: "person.fill").foregroundStyle(.secondary) }
            }.frame(width: 42, height: 42).clipShape(Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(account.displayName).appTypography(.settingsRow, fallback: .body).lineLimit(1)
                PlaybackSettingsWrappingFlowLayout(spacing: 6, rowSpacing: 5) {
                    Text("UID \(account.mid)").appTypography(.settingsSubtitle, fallback: .caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    ForEach(badges) { badge in
                        Text(badge.title).font(.caption2.weight(.semibold))
                            .foregroundStyle(badge.emphasis == .primary ? softBadgeTextColor : .secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(
                                badge.emphasis == .primary
                                    ? appTintColor.opacity(0.14) : Color(.tertiarySystemFill),
                                in: Capsule())
                    }
                }
            }.accessibilityElement(children: .ignore).accessibilityLabel(
                rolesSummary.map { "\(account.displayName)，UID \(account.mid)，\($0)" }
                    ?? "\(account.displayName)，UID \(account.mid)")
            Spacer(minLength: 8)
            if showsMenu {
                Menu {
                    Button {
                        performAccountAction {
                            try sessionStore.selectMainAccount(mid: account.mid)
                            Haptics.success()
                            AccessibilityNotification.Announcement("已将 \(account.displayName) 设为主账号").post()
                        }
                    } label: {
                        Label("设为当前主账号", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    Button {
                        copyAccountUID(account)
                    } label: {
                        Label("复制 UID（\(account.mid)）", systemImage: "doc.on.doc")
                    }
                    Divider()
                    Button(role: .destructive) {
                        pendingRemoveAccount = account
                    } label: {
                        Label("删除账号", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("\(account.displayName)账号管理")
            }
        }.padding(.vertical, 2).contextMenu {
            Button("复制 UID（\(account.mid)）", systemImage: "doc.on.doc") {
                copyAccountUID(account)
            }
            if showsMenu {
                Button("设为当前主账号", systemImage: "person.crop.circle.badge.checkmark") {
                    performAccountAction {
                        try sessionStore.selectMainAccount(mid: account.mid)
                        Haptics.success()
                        AccessibilityNotification.Announcement("已将 \(account.displayName) 设为主账号").post()
                    }
                }
                Divider()
                Button("删除账号", systemImage: "trash", role: .destructive) {
                    pendingRemoveAccount = account
                }
            }
        }.swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if showsMenu {
                Button(role: .destructive) {
                    pendingRemoveAccount = account
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        }
    }
    private func copyAccountUID(_ account: BiliAccountSummary) {
        UIPasteboard.general.string = String(account.mid)
        Haptics.success()
        let text = "已复制 \(account.displayName) 的 UID \(account.mid)"
        AccessibilityNotification.Announcement(text).post()
        copiedUIDMessage = text
        copiedUIDTask?.cancel()
        copiedUIDTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            copiedUIDMessage = nil
        }
    }
    private func performAccountAction(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
    private func addAccount(_ cookies: [HTTPCookie]) {
        do {
            let account = try sessionStore.saveAdditionalAccount(cookies)
            guard let credentials = sessionStore.credentialSnapshot(forAccountMID: account.mid) else {
                throw MultiAccountSessionError.accountNotFound
            }
            isAddingAccount = true
            Task {
                do {
                    let user = try await api.fetchNavUser(cookieHeader: credentials.cookieHeader)
                    sessionStore.updateAccountUser(mid: account.mid, user: user)
                } catch { errorMessage = "账号已保存，但资料验证失败：\(error.localizedDescription)" }
                isAddingAccount = false
            }
        } catch { errorMessage = error.localizedDescription }
    }
}

struct BiliWebLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    var usesIsolatedSession = false
    let onLoginCookies: ([HTTPCookie]) -> Void
    @State private var estimatedProgress: Double = 0
    @State private var isLoadingPage = true
    @State private var loadErrorMessage: String?
    @State private var reloadToken = 0
    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                BiliWebLoginWebView(
                    usesIsolatedSession: usesIsolatedSession, reloadToken: reloadToken,
                    onProgressChange: { progress, loading in
                        estimatedProgress = progress
                        isLoadingPage = loading
                    },
                    onLoadError: { message in
                        loadErrorMessage = message
                    },
                    onLoginCookies: { cookies in
                        onLoginCookies(cookies)
                        dismiss()
                    })
                if isLoadingPage {
                    ProgressView(value: min(max(estimatedProgress, 0.08), 1.0))
                        .progressViewStyle(.linear)
                        .tint(appTintColor)
                        .accessibilityLabel("正在加载登录页面")
                }
                if let loadErrorMessage {
                    ContentUnavailableView {
                        Label("登录页面加载失败", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(loadErrorMessage)
                    } actions: {
                        Button {
                            Haptics.light()
                            self.loadErrorMessage = nil
                            reloadToken &+= 1
                        } label: {
                            Text("重新加载").font(.subheadline.weight(.semibold)).padding(.horizontal, 14)
                                .frame(minHeight: AuthPresentationPolicy.minimumButtonHeight)
                        }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(appTintColor)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemBackground))
                }
            }.appNativeSheetRootChrome(title: "网页登录") {
                dismiss()
            }
        }.appNativeNonVideoSheetSizing(kind: .detailContent, wideSizing: .page)
    }
}

private struct BiliWebLoginWebView: UIViewRepresentable {
    private static let loginURL = URL(string: "https://passport.bilibili.com/login")!
    let usesIsolatedSession: Bool
    let reloadToken: Int
    let onProgressChange: (Double, Bool) -> Void
    let onLoadError: (String?) -> Void
    let onLoginCookies: ([HTTPCookie]) -> Void
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = usesIsolatedSession ? .nonPersistent() : .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        context.coordinator.observeProgress(of: webView)
        context.coordinator.loadLoginPage(in: webView)
        return webView
    }
    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            context.coordinator.loadLoginPage(in: webView)
        }
    }
    func makeCoordinator() -> Coordinator {
        Coordinator(
            reloadToken: reloadToken, onProgressChange: onProgressChange, onLoadError: onLoadError,
            onLoginCookies: onLoginCookies)
    }
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var lastReloadToken: Int
        private let onProgressChange: (Double, Bool) -> Void
        private let onLoadError: (String?) -> Void
        private let onLoginCookies: ([HTTPCookie]) -> Void
        private var progressObservation: NSKeyValueObservation?
        private var didCompleteLogin = false
        init(
            reloadToken: Int, onProgressChange: @escaping (Double, Bool) -> Void,
            onLoadError: @escaping (String?) -> Void, onLoginCookies: @escaping ([HTTPCookie]) -> Void
        ) {
            self.lastReloadToken = reloadToken
            self.onProgressChange = onProgressChange
            self.onLoadError = onLoadError
            self.onLoginCookies = onLoginCookies
        }
        func observeProgress(of webView: WKWebView) {
            progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                Task { @MainActor [weak self] in
                    self?.onProgressChange(view.estimatedProgress, view.isLoading)
                }
            }
        }
        func loadLoginPage(in webView: WKWebView) {
            onLoadError(nil)
            onProgressChange(0.1, true)
            var request = URLRequest(url: BiliWebLoginWebView.loginURL)
            request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
            request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
            webView.load(request)
        }
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            onLoadError(nil)
            onProgressChange(max(webView.estimatedProgress, 0.12), true)
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onProgressChange(1.0, false)
            inspectCookies(in: webView)
        }
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { inspectCookies(in: webView) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handleNavigationError(error)
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handleNavigationError(error)
        }
        private func handleNavigationError(_ error: Error) {
            let nsError = error as NSError
            guard nsError.code != NSURLErrorCancelled else { return }
            onProgressChange(0, false)
            onLoadError(error.localizedDescription)
        }
        func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.targetFrame == nil, let requestURL = navigationAction.request.url {
                webView.load(URLRequest(url: requestURL))
                decisionHandler(.cancel)
                return
            }
            inspectCookies(in: webView)
            decisionHandler(.allow)
        }
        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }
        private func inspectCookies(in webView: WKWebView) {
            guard !didCompleteLogin else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.didCompleteLogin else { return }
                let biliCookies = cookies.filter(BiliWebCookieStore.isStorableBiliCookie)
                guard biliCookies.contains(where: { $0.name == "SESSDATA" }) else { return }
                self.didCompleteLogin = true
                DispatchQueue.main.async { self.onLoginCookies(biliCookies) }
            }
        }
    }
}

enum BiliWebCookieStore {
    private static let storableCookieNames: Set<String> = [
        "buvid3", "buvid4", "b_nut", "buvid_fp", "buvid_fp_plain", "_uuid", "b_lsid", "bili_ticket",
        "bili_ticket_expires", "DedeUserID", "DedeUserID__ckMd5", "SESSDATA", "access_key", "bili_jct", "sid",
        "CURRENT_FNVAL", "CURRENT_QUALITY",
    ]
    static func isStorableBiliCookie(_ cookie: HTTPCookie) -> Bool {
        cookie.domain.localizedCaseInsensitiveContains("bilibili.com") && storableCookieNames.contains(cookie.name)
            && !cookie.value.isEmpty
    }
    static func clearLoginCookies() {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            for cookie in cookies where isStorableBiliCookie(cookie) {
                WKWebsiteDataStore.default().httpCookieStore.delete(cookie)
            }
        }
    }
}

struct QRCodeImage: View {
    let value: String
    var body: some View {
        if let image = Self.render(from: value) {
            Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
        } else {
            Image(systemName: "qrcode").font(.system(size: 96, weight: .regular)).foregroundStyle(.secondary)
        }
    }
    private static func render(from string: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaledImage = outputImage.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        guard let cgImage = CIContext().createCGImage(scaledImage, from: scaledImage.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

struct QRCodeLoginContent: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: QRCodeLoginState
    let refresh: () -> Void
    @State private var copiedURL = false
    @State private var copyResetTask: Task<Void, Never>?
    var body: some View {
        switch state {
        case .idle, .loading:
            VStack(spacing: 14) {
                ProgressView()
                Text(state.message).font(.subheadline).foregroundStyle(.secondary)
            }
        case .waiting(let info, _), .scanned(let info, _): activeView(info: info)
        case .expired(let message): retryView(systemImage: "qrcode", title: "二维码已过期", message: message)
        case .failed(let message):
            retryView(systemImage: "exclamationmark.triangle", title: "二维码登录失败", message: message)
        case .succeeded(let message):
            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 54, weight: .semibold)).foregroundStyle(
                    .green)
                Text(message).font(.headline)
            }
        }
    }
    private func activeView(info: QRCodeLoginInfo) -> some View {
        let isScanned: Bool = {
            if case .scanned = state { return true }
            return false
        }()
        return VStack(spacing: 18) {
            QRCodeImage(value: info.url).frame(width: 224, height: 224).padding(14).background(
                Color.white.opacity(0.96), in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            ).overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(
                    Color(.separator).opacity(0.28), lineWidth: 0.8)
            }.accessibilityLabel("登录二维码")
            Label(state.message, systemImage: isScanned ? "checkmark.circle" : "qrcode.viewfinder").font(
                .subheadline.weight(.semibold)
            ).foregroundStyle(isScanned ? appTintColor : .secondary).multilineTextAlignment(.center)
            let openBiliButton = Button {
                Haptics.light()
                var components = URLComponents()
                components.scheme = "bilibili"
                components.host = "browser"
                components.queryItems = [URLQueryItem(name: "url", value: info.url)]
                if let url = components.url { UIApplication.shared.open(url) }
            } label: {
                Label("用 B 站打开", systemImage: "arrow.up.forward.app")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(minHeight: AuthPresentationPolicy.minimumButtonHeight)
            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(appTintFillColor)

            let refreshButton = Button {
                Haptics.light()
                refresh()
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14)
                    .frame(minHeight: AuthPresentationPolicy.minimumButtonHeight)
            }.buttonStyle(.bordered).buttonBorderShape(.capsule)

            if AuthPresentationPolicy.stacksQRCodePrimaryActionsVertically(
                isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
            {
                VStack(spacing: 10) {
                    openBiliButton
                    refreshButton
                }
            } else {
                HStack(spacing: 12) {
                    openBiliButton
                    refreshButton
                }
            }
            Button {
                UIPasteboard.general.string = info.url
                Haptics.success()
                AccessibilityNotification.Announcement("已复制登录链接").post()
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { copiedURL = true }
                copyResetTask?.cancel()
                copyResetTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .easeIn(duration: 0.16)) { copiedURL = false }
                }
            } label: {
                Label(
                    copiedURL ? "已复制登录链接" : "复制登录链接",
                    systemImage: copiedURL ? "checkmark.circle.fill" : "doc.on.doc"
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(copiedURL ? Color.green : Color.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: AuthPresentationPolicy.minimumButtonHeight)
            }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(copiedURL ? .green : appTintColor)
                .onDisappear { copyResetTask?.cancel() }
        }
    }
    private func retryView(systemImage: String, title: String, message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage).font(.system(size: 48, weight: .semibold)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button {
                Haptics.light()
                refresh()
            } label: {
                Label("重新生成", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .frame(minHeight: AuthPresentationPolicy.minimumButtonHeight)
            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(appTintFillColor)
        }
    }
}

struct QRCodeLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: MineViewModel
    @State private var dismissTask: Task<Void, Never>?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    QRCodeLoginContent(state: viewModel.qrLoginState) { Task { await viewModel.startQRCodeLogin() } }
                }.frame(maxWidth: .infinity).padding(24)
            }.background(Color(.systemBackground))
                .appNativeSheetRootChrome(title: "扫码登录") {
                    dismiss()
                }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form).task { await viewModel.startQRCodeLogin() }.onChange(of: viewModel.qrLoginState) { _, state in
            guard case .succeeded = state else { return }
            dismissTask?.cancel()
            dismissTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(900))
                dismiss()
            }
        }.onDisappear {
            dismissTask?.cancel()
            viewModel.cancelQRCodeLogin()
        }
    }
}

nonisolated enum SMSLoginFormPolicy {
    static func readinessHint(phoneDigits: String, captchaKey: String, codeDigits: String) -> String? {
        if phoneDigits.isEmpty { return "请先输入手机号" }
        if captchaKey.isEmpty { return "请先轻点「获取验证码」" }
        if codeDigits.isEmpty { return "请输入收到的短信验证码" }
        return nil
    }
    static func sendCodeAccessibilityLabel(cooldown: Int, isSending: Bool) -> String {
        if isSending { return "正在获取验证码" }
        if cooldown > 0 { return "重新获取验证码，剩余 \(cooldown) 秒" }
        return "获取验证码"
    }
}

struct SMSLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var viewModel: MineViewModel
    @State private var countryCode = "86"
    @State private var phone = ""
    @State private var code = ""
    @State private var captchaKey = ""
    @State private var message = ""
    @State private var messageIsError = false
    @State private var isSendingCode = false
    @State private var isLoggingIn = false
    @State private var cooldown = 0
    @State private var cooldownTask: Task<Void, Never>?
    private var readinessHint: String? {
        guard !isLoggingIn else { return nil }
        return SMSLoginFormPolicy.readinessHint(
            phoneDigits: normalizedPhone, captchaKey: captchaKey, codeDigits: normalizedCode)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 8) {
                        Text("+").foregroundStyle(.secondary).accessibilityHidden(true)
                        TextField("86", text: $countryCode).keyboardType(.numberPad).textContentType(.telephoneNumber)
                            .frame(width: 58).accessibilityLabel("国际区号")
                        TextField("手机号", text: $phone).keyboardType(.phonePad).textContentType(.telephoneNumber)
                    }
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 10) {
                            codeTextField
                            sendCodeButton
                        }
                    } else {
                        HStack(spacing: 12) {
                            codeTextField
                            sendCodeButton
                        }
                    }
                }
                if !message.isEmpty {
                    Section {
                        Label(
                            message,
                            systemImage: message == "登录成功"
                                ? "checkmark.circle.fill"
                                : (messageIsError ? "exclamationmark.triangle.fill" : "info.circle")
                        ).font(.footnote).foregroundStyle(
                            message == "登录成功" ? .green : (messageIsError ? .red : .secondary))
                    }
                }
                Section {
                    Button(action: login) {
                        Group {
                            if isLoggingIn {
                                HStack(spacing: 8) {
                                    ProgressView().tint(.white)
                                    Text("登录中…").fontWeight(.semibold)
                                }
                            } else {
                                Label("登录", systemImage: "checkmark.circle").fontWeight(.semibold)
                            }
                        }.frame(maxWidth: .infinity, minHeight: AuthPresentationPolicy.minimumButtonHeight)
                    }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(appTintFillColor)
                        .disabled(!canLogin).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                        .accessibilityIdentifier("mine.smsLogin.submit")
                } footer: {
                    if let readinessHint {
                        Text(readinessHint)
                    }
                }
            }.appNativeSheetRootChrome(title: "短信验证码登录") {
                dismiss()
            }.onChange(of: message) { _, next in
                if !next.isEmpty { AccessibilityNotification.Announcement(next).post() }
            }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form).onDisappear { cooldownTask?.cancel() }
    }
    private var codeTextField: some View {
        TextField("验证码", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode)
    }
    private var sendCodeButton: some View {
        Button(action: sendCode) {
            Group {
                if isSendingCode {
                    ProgressView().controlSize(.small)
                } else {
                    Text(cooldown > 0 ? "\(cooldown)s" : "获取验证码").monospacedDigit()
                }
            }.frame(minHeight: AuthPresentationPolicy.minimumButtonHeight).contentShape(Rectangle())
        }.tint(appTintColor).disabled(!canSendCode).accessibilityLabel(
            SMSLoginFormPolicy.sendCodeAccessibilityLabel(cooldown: cooldown, isSending: isSendingCode))
    }
    private var normalizedPhone: String { phone.filter(\.isNumber) }
    private var normalizedCode: String { code.filter(\.isNumber) }
    private var canSendCode: Bool { !isSendingCode && !isLoggingIn && cooldown == 0 && !normalizedPhone.isEmpty }
    private var canLogin: Bool {
        !isSendingCode && !isLoggingIn && !captchaKey.isEmpty && !normalizedPhone.isEmpty && !normalizedCode.isEmpty
    }
    private func sendCode() {
        guard canSendCode else { return }
        isSendingCode = true
        message = ""
        messageIsError = false
        Task {
            do {
                captchaKey = try await viewModel.sendAppSMSCode(phone: normalizedPhone, countryCode: countryCode)
                Haptics.success()
                message = "验证码已发送"
                messageIsError = false
                cooldownTask?.cancel()
                cooldown = 60
                cooldownTask = Task { @MainActor in
                    while cooldown > 0, !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        if !Task.isCancelled { cooldown -= 1 }
                    }
                }
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                message = error.localizedDescription
                messageIsError = true
            }
            isSendingCode = false
        }
    }
    private func login() {
        guard canLogin else { return }
        isLoggingIn = true
        message = ""
        messageIsError = false
        Task {
            do {
                try await viewModel.completeAppSMSLogin(
                    phone: normalizedPhone, countryCode: countryCode, code: normalizedCode, captchaKey: captchaKey)
                Haptics.success()
                message = "登录成功"
                messageIsError = false
                try? await Task.sleep(for: .milliseconds(800))
                dismiss()
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                message = error.localizedDescription
                messageIsError = true
            }
            isLoggingIn = false
        }
    }
}

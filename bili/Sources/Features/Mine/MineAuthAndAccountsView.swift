import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit
import WebKit

struct MineAccountManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var sessionStore: SessionStore
    @ObservedObject var libraryStore: LibraryStore
    let api: BiliAPIClient
    @State private var isShowingWebLogin = false
    @State private var isAddingAccount = false
    @State private var isConfirmingLogoutAll = false
    @State private var pendingRemoveAccount: BiliAccountSummary?
    @State private var errorMessage: String?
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
                        ProgressView()
                        Text("正在验证账号").foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("新增账号使用独立的临时网页登录环境，不会自动带入当前主账号的 Cookie。首版暂不提供第二账号的短信和扫码登录。")
            }
            if sessionStore.isLoggedIn || !sessionStore.accounts.isEmpty {
                Section {
                    Button(role: .destructive) {
                        isConfirmingLogoutAll = true
                    } label: {
                        Label(
                            sessionStore.accounts.count > 1 ? "退出所有账号" : "退出登录",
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
            }.confirmationDialog("确定退出所有账号？", isPresented: $isConfirmingLogoutAll, titleVisibility: .visible) {
                Button("退出所有账号", role: .destructive) {
                    performAccountAction {
                        try sessionStore.logout()
                        BiliWebCookieStore.clearLoginCookies()
                        dismiss()
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将清除所有已保存账号的本地登录凭据。")
            }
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
                    "视频取流账号", "play.rectangle.on.rectangle", selected: sessionStore.playbackAccountMID ?? fallbackMID
                ) { try sessionStore.selectPlaybackAccount(mid: $0) }
                accountPicker(
                    "动态页取流账号", "sparkles.rectangle.stack", selected: sessionStore.dynamicFeedAccountMID ?? fallbackMID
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
                    "主账号负责首页、消息、关注和评论。视频取流账号负责普通视频、番剧和画面预览；动态页取流账号负责动态列表和顶部关注 UP；互动账号负责点赞、投币、收藏及收藏夹。直播仍使用主账号。选择“不上传记录”后不会上传新进度，但仍可查看主账号已有历史。"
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
        HStack(spacing: 12) {
            AvatarRemoteImage(urlString: account.face, pixelSize: 96) {
                Circle().fill(.quaternary).overlay { Image(systemName: "person.fill").foregroundStyle(.secondary) }
            }.frame(width: 42, height: 42).clipShape(Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(account.displayName).appTypography(.settingsRow, fallback: .body).lineLimit(1)
                Text("UID \(account.mid)").appTypography(.settingsSubtitle, fallback: .caption).foregroundStyle(
                    .secondary
                ).lineLimit(1)
            }
            Spacer(minLength: 8)
            Menu {
                Button(role: .destructive) {
                    pendingRemoveAccount = account
                } label: {
                    Label("删除账号", systemImage: "trash")
                }.disabled(sessionStore.mainAccountMID == account.mid)
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("\(account.displayName)账号管理")
        }.padding(.vertical, 2).confirmationDialog(
            "确认删除「\(pendingRemoveAccount?.displayName ?? "该账号")」？",
            isPresented: Binding(
                get: { pendingRemoveAccount?.mid == account.mid },
                set: { if !$0 { pendingRemoveAccount = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除账号", role: .destructive) {
                let targetMID = account.mid
                pendingRemoveAccount = nil
                performAccountAction { try sessionStore.removeAccount(mid: targetMID) }
            }
            Button("取消", role: .cancel) { pendingRemoveAccount = nil }
        } message: {
            Text("仅从本机移除该账号的登录凭证，不影响 B 站账号本身。")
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
                        Button("重新加载") {
                            self.loadErrorMessage = nil
                            reloadToken &+= 1
                        }.buttonStyle(.borderedProminent).tint(appTintColor)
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
    let state: QRCodeLoginState
    let refresh: () -> Void
    @State private var copiedURL = false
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
            HStack(spacing: 12) {
                Button {
                    var components = URLComponents()
                    components.scheme = "bilibili"
                    components.host = "browser"
                    components.queryItems = [URLQueryItem(name: "url", value: info.url)]
                    if let url = components.url { UIApplication.shared.open(url) }
                } label: {
                    Label("用 B 站打开", systemImage: "arrow.up.forward.app")
                }.buttonStyle(.borderedProminent).tint(appTintFillColor)
                Button(action: refresh) { Label("刷新", systemImage: "arrow.clockwise") }.buttonStyle(.bordered)
            }
            Button {
                UIPasteboard.general.string = info.url
                copiedURL = true
            } label: {
                Label(copiedURL ? "已复制链接" : "复制登录链接", systemImage: copiedURL ? "checkmark" : "doc.on.doc")
            }.buttonStyle(.bordered)
        }
    }
    private func retryView(systemImage: String, title: String, message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage).font(.system(size: 48, weight: .semibold)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(action: refresh) { Label("重新生成", systemImage: "arrow.clockwise") }.buttonStyle(.borderedProminent)
                .tint(appTintColor)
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

struct SMSLoginView: View {
    @Environment(\.dismiss) private var dismiss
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
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 8) {
                        Text("+").foregroundStyle(.secondary)
                        TextField("86", text: $countryCode).keyboardType(.numberPad).textContentType(.telephoneNumber)
                            .frame(width: 58)
                        TextField("手机号", text: $phone).keyboardType(.phonePad).textContentType(.telephoneNumber)
                    }
                    HStack(spacing: 12) {
                        TextField("验证码", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode)
                        Button(action: sendCode) {
                            if isSendingCode { ProgressView() } else { Text(cooldown > 0 ? "\(cooldown)s" : "获取验证码") }
                        }.disabled(!canSendCode)
                    }
                }
                if !message.isEmpty {
                    Section {
                        Text(message).font(.footnote).foregroundStyle(
                            message == "登录成功" ? .green : (messageIsError ? .red : .secondary))
                    }
                }
                Section {
                    Button(action: login) {
                        if isLoggingIn {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Label("登录", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                        }
                    }.disabled(!canLogin)
                }
            }.appNativeSheetRootChrome(title: "短信验证码登录") {
                dismiss()
            }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form).onDisappear { cooldownTask?.cancel() }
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
                message = "登录成功"
                messageIsError = false
                try? await Task.sleep(for: .milliseconds(800))
                dismiss()
            } catch {
                message = error.localizedDescription
                messageIsError = true
            }
            isLoggingIn = false
        }
    }
}

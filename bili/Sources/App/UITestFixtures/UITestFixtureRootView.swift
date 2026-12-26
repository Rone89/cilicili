#if DEBUG
import AVFoundation
import AVKit
import Combine
import Foundation
import OSLog
import SwiftUI
import UIKit

enum UITestFixtureScenario: String {
    case danmaku
    case danmakuSync, searchScroll, rootTabScroll, privateMessage, libraryManagement, commentSpacing
    case commentAppearance, dynamicReplies, dynamicPGC, dynamicSpacing, dynamicFeedTabs, dynamicFeedTabSettings
    case homeFeedback, videoOwnerMenu, mineTopBar, searchTopBar
    case dynamicDetail, fullscreen, commentAction, historyBack
    static var current: Self? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flagIndex = arguments.firstIndex(of: "--ui-test-fixture") else { return nil }
        let valueIndex = arguments.index(after: flagIndex)
        guard arguments.indices.contains(valueIndex) else { return nil }
        return Self(rawValue: arguments[valueIndex])
    }
    static var resetsPersistedState: Bool { FixtureSupport.hasArg("--ui-test-reset-state") }
    static var animationsEnabled: Bool { FixtureSupport.hasArg("--ui-test-enable-animations") }
    static var usesRootTabShell: Bool { FixtureSupport.hasArg("--ui-test-root-tab-shell") }
    static var autoOpensDynamicDetail: Bool { FixtureSupport.hasArg("--ui-test-auto-open-dynamic-detail") }
}

nonisolated private enum FixtureSupport {
    static func hasArg(_ flag: String) -> Bool { ProcessInfo.processInfo.arguments.contains(flag) }
    static func decode<T: Decodable>(_ json: String) -> T {
        try! JSONDecoder.bili.decode(T.self, from: Data(json.utf8))
    }
    static func decodeObject<T: Decodable>(_ object: Any) -> T {
        try! JSONDecoder.bili.decode(T.self, from: jsonData(object))
    }
    static func jsonData(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
    static func ephemeralSession(_ protocolClass: AnyClass, disablesCache: Bool = false) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [protocolClass]
        if disablesCache { config.urlCache = nil }
        return URLSession(configuration: config)
    }
    static func sampleVideo(
        id: Int, bvid: String, title: String, duration: Int = 120, owner: VideoOwner? = nil,
        feedback: HomeRecommendationFeedbackMetadata? = nil
    ) -> VideoItem {
        VideoItem(
            bvid: bvid, aid: id, title: title, pic: nil, desc: nil, duration: duration, pubdate: nil, owner: owner,
            stat: nil, cid: nil, pages: nil, dimension: nil, recommendationFeedback: feedback)
    }
    static func requestBodyData(_ request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}

struct UITestFixtureRootView: View {
    let scenario: UITestFixtureScenario
    @StateObject private var dependencies = AppDependencies()
    var body: some View {
        Group {
            switch scenario {
            case .danmaku: UITestDanmakuFixtureView(libraryStore: dependencies.libraryStore)
            case .danmakuSync: UITestDanmakuSyncFixtureView()
            case .searchScroll: UITestSearchScrollFixtureView(api: dependencies.api)
            case .rootTabScroll: UITestRootTabScrollFixtureView(dependencies: dependencies)
            case .privateMessage: UITestPrivateMessageFixtureView()
            case .libraryManagement: UITestLibraryManagementFixtureView()
            case .commentSpacing: UITestCommentSpacingFixtureView()
            case .commentAppearance: UITestCommentSheetAppearanceFixtureView()
            case .dynamicReplies: UITestDynamicRepliesFixtureView(dependencies: dependencies)
            case .dynamicPGC: UITestDynamicPGCFixtureView(api: dependencies.api)
            case .dynamicSpacing: UITestDynamicSpacingFixtureView()
            case .dynamicFeedTabs: UITestDynamicFeedTabsFixtureView(dependencies: dependencies)
            case .dynamicFeedTabSettings: UITestDynamicFeedTabSettingsFixtureView(dependencies: dependencies)
            case .homeFeedback: UITestHomeFeedbackFixtureView()
            case .videoOwnerMenu: UITestVideoOwnerMenuFixtureView(libraryStore: dependencies.libraryStore)
            case .mineTopBar: UITestMineTopBarFixtureView(dependencies: dependencies)
            case .searchTopBar: UITestSearchTopBarFixtureView(dependencies: dependencies)
            case .dynamicDetail: UITestDynamicDetailFixtureView(api: dependencies.api)
            case .fullscreen: UITestPlayerFixtureView()
            case .commentAction: UITestCommentActionFixtureView(api: dependencies.api)
            case .historyBack: UITestHistoryBackFixtureView()
            }
        }.environmentObject(dependencies).environmentObject(dependencies.libraryStore).environment(dependencies.libraryStore).environmentObject(
            dependencies.sessionStore)
    }
}

    nonisolated private class BaseFixtureURLProtocol: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            do {
                let data = try responseData()
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self, didFailWithError: error) }
        }
        func responseData() throws -> Data { Data() }
    }

    extension View {
        fileprivate func fixtureMeasuredHeight(_ height: Binding<CGFloat>) -> some View {
            onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: { _, v in
                if height.wrappedValue != v { height.wrappedValue = v }
            }
        }
    }

    @MainActor private func makeIsolatedFixtureContext(
        prefix: String, protocolClass: AnyClass, cookies: [String: String]? = nil,
        configureDefaults: ((UserDefaults) -> Void)? = nil
    ) -> (session: SessionStore, library: LibraryStore, urlSession: URLSession, api: BiliAPIClient) {
        let name = "\(prefix).\(UUID().uuidString)"
        let session = SessionStore(keychain: KeychainStore.inMemory(service: name))
        if let cookies { try? session.saveLoginCookies(cookies, credentialKind: .web) }
        let defaults = UserDefaults(suiteName: name)!
        configureDefaults?(defaults)
        let library = LibraryStore(userDefaults: defaults)
        let urlSession = FixtureSupport.ephemeralSession(protocolClass)
        let api = BiliAPIClient(
            session: urlSession, sessionStore: session, libraryStore: library, homeRecommendDiagnosticsStore: .shared)
        return (session, library, urlSession, api)
    }

    struct UITestCommentSheetAppearanceFixtureView: View {
        @EnvironmentObject private var dependencies: AppDependencies
        @State private var isPresented = false
        @State private var composerTarget: DynamicCommentComposerTarget?
        @StateObject private var drafts = RichCommentDraftStore()
        @State private var contentColorScheme: ColorScheme
        private let hostColorScheme: ColorScheme
        init() {
            let startsDark = FixtureSupport.hasArg("--comment-appearance-dark")
            _contentColorScheme = State(initialValue: startsDark ? .dark : .light)
            hostColorScheme = startsDark ? .light : .dark
        }
        var body: some View {
            NavigationStack {
                VStack {
                    Button("打开评论面板") { isPresented = true }.accessibilityIdentifier("comment.appearance.open")
                    Button("打开回复输入框") { composerTarget = .dynamic }.accessibilityIdentifier(
                        "comment.appearance.composer")
                    Button("切换 App 外观") { contentColorScheme = contentColorScheme == .light ? .dark : .light }
                        .accessibilityIdentifier("comment.appearance.rootToggle")
                }.background {
                    RichCommentComposerPresenter(
                        target: $composerTarget, draft: { drafts.binding(for: $0) }, api: dependencies.api,
                        submit: { _, _, _ in }
                    ).allowsHitTesting(false)
                }
            }.environment(\.colorScheme, contentColorScheme).preferredColorScheme(hostColorScheme).sheet(
                isPresented: $isPresented
            ) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            BiliEmoteText(
                                content: nil, plainText: "评论正文：拉大面板后仍应清晰可读。\n中文 English 123 🐈", textColor: .primary
                            ).accessibilityIdentifier("comment.appearance.body")
                            CommentSheetAppearanceProbe().frame(height: 30)
                            Button("切换评论外观") { contentColorScheme = contentColorScheme == .light ? .dark : .light }
                                .accessibilityIdentifier("comment.appearance.toggle")
                        }.padding(20)
                    }.navigationTitle("评论外观验证").navigationBarTitleDisplayMode(.inline)
                }.commentSheetPresentation()
            }.environment(\.appContentColorScheme, contentColorScheme)
        }
    }

    struct CommentSheetAppearanceProbe: UIViewRepresentable {
        @Environment(\.colorScheme) private var swiftUIStyle
        var identifier = "comment.appearance.nativeStyle"
        func makeUIView(context: Context) -> CommentSheetAppearanceProbeLabel {
            let label = CommentSheetAppearanceProbeLabel()
            label.accessibilityIdentifier = identifier
            label.swiftUIStyle = swiftUIStyle
            label.refreshAppearance()
            return label
        }
        func updateUIView(_ view: CommentSheetAppearanceProbeLabel, context: Context) {
            view.swiftUIStyle = swiftUIStyle
            view.refreshAppearance()
        }
    }

    final class CommentSheetAppearanceProbeLabel: UILabel {
        var swiftUIStyle: ColorScheme = .light
        override init(frame: CGRect) {
            super.init(frame: frame)
            textColor = .label
            backgroundColor = .systemBackground
            isAccessibilityElement = true
            accessibilityIdentifier = "comment.appearance.nativeStyle"
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _: UITraitCollection) in
                view.refreshAppearance()
            }
            refreshAppearance()
        }
        required init?(coder: NSCoder) { nil }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            refreshAppearance()
        }
        func refreshAppearance() {
            let suffix = swiftUIStyle == .dark ? "dark" : "light"
            switch traitCollection.userInterfaceStyle {
            case .light: text = "light/\(suffix)"
            case .dark: text = "dark/\(suffix)"
            default: text = "unspecified"
            }
        }
    }

    struct UITestCommentSpacingFixtureView: View {
        @State private var libraryStore: LibraryStore
        init() {
            let suite = "cc.bili.ui-tests.comment-spacing"
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            _libraryStore = State(initialValue: LibraryStore(userDefaults: defaults))
        }
        var body: some View {
            NavigationStack {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(Array(Self.samples.enumerated()), id: \.offset) { index, message in
                            CommentSpacingSampleRow(id: String(index), message: message)
                        }
                    }.padding(20)
                }.navigationTitle("评论行距验证")
            }.environmentObject(libraryStore).environment(libraryStore).environment(
                \.dynamicTypeSize, FixtureSupport.hasArg("--comment-spacing-accessibility") ? .accessibility3 : .large)
        }
        private static let samples = [
            "单行中文评论", "第一行中文\n第二行中文\n第三行中文", "中文 English 123\n中英文混排", "🥰👨‍👩‍👧‍👦\n原生 emoji 🐈", "图片表情 [doge]\n第二行 [doge]",
            "@用户\n提及用户的评论", "https://example.com\n包含链接的评论", "回复 @用户：正文\n第二行正文", "第一行 [doge]\n第二行 @用户\n第三行 🥰𰻞",
        ]
    }

    private struct CommentSpacingSampleRow: View {
        let id: String
        let content: CommentContent
        @State private var dynamicHeight: CGFloat = 0
        @State private var videoHeight: CGFloat = 0
        init(id: String, message: String) {
            self.id = id
            content = FixtureSupport.decodeObject([
                "message": message, "at_name_to_mid": ["用户": 1],
                "emote": [
                    "[doge]": [
                        "text": "[doge]",
                        "url": "https://i0.hdslb.com/bfs/emote/6ea59c827c414b4a2955fe79e0f6fd3dcd515e24.png",
                    ]
                ],
            ])
        }
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text("样例 \(id)")
                DynamicCommentText(
                    content: content, font: .subheadline, textColor: .primary, emoteSize: 21,
                    typographyRole: .commentBody
                ).commentActionsMenu(longPressEnabled: true, text: content.message, copyTitle: "复制评论", replyAction: nil)
                    .accessibilityIdentifier("comment.sample.dynamic.\(id)").fixtureMeasuredHeight($dynamicHeight)
                Text(String(format: "%.1f", dynamicHeight)).accessibilityIdentifier("comment.height.dynamic.\(id)")
                CommentBodyText(content: content, emoteSize: 21).fixtureMeasuredHeight($videoHeight)
                Text(String(format: "%.1f", videoHeight)).accessibilityIdentifier("comment.height.video.\(id)")
            }
        }
    }

    struct UITestDynamicPGCFixtureView: View {
        let api: BiliAPIClient
        @State private var selectedEpisodeID: Int?
        var body: some View {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 20) {
                        Text(selectedEpisodeID.map(String.init) ?? "未选择").accessibilityIdentifier("pgc.fixture.episode")
                        ForEach(Self.items) { item in
                            DynamicFeedCard(item: item, api: api, allowsDetailNavigation: false, showsActionBar: false)
                            Divider()
                        }
                    }.padding(20)
                }
            }.environment(\.openPgcSeasonRouteAction, .init { selectedEpisodeID = $0.episodeID })
        }
        private static let items: [DynamicFeedItem] = FixtureSupport.decode(
            #"""
            [
              {"id_str":"100001","type":"DYNAMIC_TYPE_PGC_UNION","modules":{"module_author":{"mid":1,"name":"番剧测试"},"module_dynamic":{"major":{"pgc":{"title":"测试番剧第一集","epid":101,"duration_text":"24:00","badge":{"text":"会员"}}}}}},
              {"id_str":"100002","type":"DYNAMIC_TYPE_FORWARD","modules":{"module_dynamic":{"desc":{"text":"转发番剧"}}},"orig":{"id_str":"100003","type":"DYNAMIC_TYPE_PGC","modules":{"module_dynamic":{"major":{"pgc":{"title":"转发番剧第二集","epid":102}}}}}}
            ]
            """#)
    }

    struct UITestDynamicRepliesFixtureView: View {
        @State private var path = NavigationPath()
        private let api: BiliAPIClient
        init(dependencies: AppDependencies) {
            api = BiliAPIClient(
                session: FixtureSupport.ephemeralSession(DynamicRepliesFixtureURLProtocol.self),
                sessionStore: dependencies.sessionStore, libraryStore: dependencies.libraryStore,
                homeRecommendDiagnosticsStore: dependencies.homeRecommendDiagnosticsStore)
        }
        var body: some View {
            NavigationStack(path: $path) {
                NavigationLink("打开动态详情", value: DynamicDetailTarget.loaded(Self.item)).dynamicDetailDestinations(
                    path: $path, api: api)
            }
        }
        private static let item: DynamicFeedItem = FixtureSupport.decode(
            #"{"id_str":"reply-pagination-fixture","type":"DYNAMIC_TYPE_WORD","basic":{"comment_id_str":"456","comment_type":17},"modules":{"module_dynamic":{"desc":{"text":"动态回复分页验证"}}}}"#
        )
    }

    nonisolated private final class DynamicRepliesFixtureURLProtocol: BaseFixtureURLProtocol {
        override func responseData() throws -> Data {
            let url = request.url!
            let data: [String: Any]
            switch url.path {
            case "/x/v2/reply/main":
                data = ["replies": [Self.comment(id: 100, text: "@提及用户", replyCount: 14)], "cursor": ["is_end": true]]
            case "/x/v2/reply/reply":
                let page = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first {
                    $0.name == "pn"
                }?.value
                let indices = page == "1" ? Array(1...12) : Array(13...14)
                data = [
                    "page": ["num": page == "1" ? 1 : 2, "size": 12, "count": 14],
                    "replies": indices.map { Self.comment(id: 100 + $0, text: "分页回复\($0)") },
                ]
            default: data = [:]
            }
            return try JSONSerialization.data(withJSONObject: ["code": 0, "data": data])
        }
        private static func comment(id: Int, text: String, replyCount: Int = 0) -> [String: Any] {
            var content: [String: Any] = ["message": text]
            if id == 100 { content["at_name_to_mid"] = ["提及用户": 1002] }
            return [
                "rpid": id, "rcount": replyCount, "content": content, "member": ["mid": "1001", "uname": "分页用户\(id)"],
            ]
        }
    }

    struct UITestDynamicSpacingFixtureView: View {
        @EnvironmentObject private var dependencies: AppDependencies
        @State private var path = NavigationPath()
        @State private var expanded: [String: Bool] = [:]
        var body: some View {
            NavigationStack(path: $path) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        ForEach(Self.samples, id: \.id) { sample in
                            DynamicSpacingSampleRow(
                                id: sample.id, segments: sample.segments,
                                isExpanded: Binding(
                                    get: { expanded[sample.id, default: false] }, set: { expanded[sample.id] = $0 }))
                        }
                        FixtureMeasuredRow(title: "转发原文：原生 Text 路径", heightID: "spacing.height.original") {
                            DynamicOriginalPreview(item: Self.originalItem, parentID: "fixture")
                        }
                        FixtureMeasuredRow(title: "评论对照", heightID: "spacing.height.comment") {
                            DynamicCommentText(
                                content: Self.commentContent, font: .system(size: 15), textColor: .primary,
                                emoteSize: 20)
                        }
                    }.padding(20)
                }.navigationTitle("动态间距验证").dynamicDetailDestinations(path: $path, api: dependencies.api).toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink("动态详情", value: DynamicDetailTarget.loaded(Self.detailItem))
                            .accessibilityIdentifier("spacing.detail")
                    }
                }
            }.environment(
                \.dynamicTypeSize, FixtureSupport.hasArg("--spacing-accessibility") ? .accessibility3 : .large)
        }
        private static let originalItem: DynamicOriginalItem = FixtureSupport.decode(
            #"{"id_str":"123456789","type":"DYNAMIC_TYPE_WORD","modules":{"module_dynamic":{"desc":{"text":"转发原文第一行\n原文第二行"}}}}"#
        )
        private static let commentContent: CommentContent = FixtureSupport.decode(#"{"message":"评论第一行\n评论第二行"}"#)
        private static let detailItem: DynamicFeedItem = FixtureSupport.decodeObject([
            "id_str": "spacing-detail", "type": "DYNAMIC_TYPE_FORWARD",
            "modules": ["module_dynamic": ["desc": ["text": (1...9).map { "详情第\($0)行全文" }.joined(separator: "\n")]]],
            "orig": [
                "id_str": "spacing-original", "type": "DYNAMIC_TYPE_WORD",
                "modules": [
                    "module_dynamic": ["desc": ["text": (1...9).map { "原文第\($0)行全文" }.joined(separator: "\n")]]
                ],
            ],
        ])
        private static let samples: [(id: String, segments: [DynamicTextSegment])] = [
            ("A", [.text("第一行纯中文正文\n第二行纯中文正文")]), ("B", [.text(String(repeating: "这是一段需要自动折行的长中文动态正文。", count: 9))]),
            ("C", [.text("中文与 English 12345\n混合文字和数字，保持原来的字号")]),
            ("D", [.text("🥰🎉👨‍👩‍👧‍👦🏳️‍🌈\n原生 emoji 和普通文字 🐈\n𰻞 العربية Unicode fallback")]),
            (
                "E",
                [
                    .text("第一行\n带 Bilibili 图片表情 "),
                    .emoji(
                        text: "[doge]",
                        url: "https://i0.hdslb.com/bfs/emote/6ea59c827c414b4a2955fe79e0f6fd3dcd515e24.png"),
                    .text("\n第三行"),
                ]
            ),
            (
                "F",
                [
                    .mention(text: "@测试用户", mid: 1, url: nil), .text(" 分享了内容\n"),
                    .link(title: "查看链接", url: "https://example.com/"), .text(" 与普通正文一起显示"),
                ]
            ), ("G", [.text("第一段\n\n第二段")]), ("H", [.text("第一段\n\n\n\n第二段")]),
            ("I", [.text((1...9).map { "第\($0)行：展开与收起的正文" }.joined(separator: "\n"))]),
        ]
    }

    private struct DynamicSpacingSampleRow: View {
        let id: String
        let segments: [DynamicTextSegment]
        @Binding var isExpanded: Bool
        @State private var height: CGFloat = 0
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(id).font(.headline)
                DynamicFeedTextContent(
                    collapsedInput: .dynamicFeedBody(segments: segments, emoteSize: 23, maxLines: 6),
                    expandedInput: .dynamicFeedBody(segments: segments, emoteSize: 23, maxLines: nil),
                    copyText: DynamicTextSegment.displayText(from: segments), preferredWidth: nil, onOpenDetail: nil,
                    isExpanded: $isExpanded
                ).fixtureMeasuredHeight($height)
                Text(String(format: "%.1f", height)).font(.caption2).accessibilityIdentifier("spacing.height.\(id)")
            }.accessibilityElement(children: .contain).accessibilityIdentifier("spacing.card.\(id)")
        }
    }

    private struct FixtureMeasuredRow<Content: View>: View {
        let title: String
        let heightID: String
        @ViewBuilder let content: () -> Content
        @State private var height: CGFloat = 0
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                content().fixtureMeasuredHeight($height)
                Text(String(format: "%.1f", height)).accessibilityIdentifier(heightID)
            }
        }
    }

    struct UITestHomeFeedbackFixtureView: View {
        @State private var library: LibraryStore
        @StateObject private var model: HomeViewModel
        @State private var path = [String]()
        @State private var noticeExpirationRequested = false
        private let controlsNoticeExpiration = FixtureSupport.hasArg("--feedback-controlled-notice-expiration")
        init() {
            let suite = "UITestHomeFeedback.\(UUID().uuidString)"
            let library = LibraryStore(userDefaults: UserDefaults(suiteName: suite)!)
            let keychain = KeychainStore.inMemory(service: suite)
            if !FixtureSupport.hasArg("--feedback-anonymous") {
                try! keychain.save("fixture-access-key", for: "ACCESS_KEY")
                try! keychain.save("SESSDATA=fixture; DedeUserID=1001", for: "LOGIN_COOKIE_HEADER")
                try! keychain.save("fixture", for: "SESSDATA")
            }
            let session = SessionStore(keychain: keychain)
            let api = BiliAPIClient(
                session: FixtureSupport.ephemeralSession(HomeFeedbackFixtureURLProtocol.self), sessionStore: session,
                libraryStore: library, homeRecommendDiagnosticsStore: .shared)
            let model = HomeViewModel(api: api, libraryStore: library, sessionStore: session)
            model.updateFeed((1...16).map(Self.video))
            model.state = .loaded
            _library = State(initialValue: library)
            _model = StateObject(wrappedValue: model)
        }
        var body: some View {
            NavigationStack(path: $path) {
                VStack {
                    GeometryReader { geometry in
                        ScrollView {
                            LazyVStack(spacing: 12) {
                                ForEach(model.videoCells) { cell in
                                    HomeFeedVideoCardButton(
                                        metrics: HomeFeedLayoutMetrics(
                                            mode: .borderedSingleColumn, containerWidth: geometry.size.width),
                                        video: cell.video, display: cell.display, actions: actions
                                    ).accessibilityIdentifier("fixture.feedback.card.\(cell.video.id)")
                                }
                            }.padding()
                        }
                        .background(HomeFeedLayout.borderedSingleColumn.homeFeedBackground)
                        .accessibilityIdentifier("fixture.feedback.scroll")
                    }
                }.overlay(alignment: .top) {
                    if let notice = model.recommendationFeedbackNotice {
                        HomeRecommendationFeedbackNoticeView(notice: notice).accessibilityIdentifier(
                            "fixture.feedback.message"
                        ).allowsHitTesting(false)
                    }
                }.task(id: model.recommendationFeedbackNotice) {
                    guard !controlsNoticeExpiration, model.recommendationFeedbackNotice != nil else { return }
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    model.recommendationFeedbackNotice = nil
                }.overlay(alignment: .bottomTrailing) {
                    if controlsNoticeExpiration, model.recommendationFeedbackNotice != nil {
                        Button("开始等待反馈提示消失") { noticeExpirationRequested = true }.accessibilityIdentifier(
                            "fixture.feedback.expireNotice")
                    }
                }.task(id: noticeExpirationRequested) {
                    guard controlsNoticeExpiration, noticeExpirationRequested else { return }
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    model.recommendationFeedbackNotice = nil
                    noticeExpirationRequested = false
                }.navigationDestination(for: String.self) { id in
                    Text("视频详情 \(id)").accessibilityIdentifier("fixture.feedback.detail")
                }
            }.environmentObject(library).environment(library)
        }
        private var actions: HomeFeedContentActions {
            HomeFeedContentActions(
                onVideoSelect: nil, onVideoTap: { path.append($0.id) }, onVideoPress: { _ in },
                onCardAppear: { _, _ in }, onCardDisappear: { _ in }, onLoadMore: { _ in },
                onRefreshFromLastSeenMarker: {},
                recommendationFeedback: HomeRecommendationFeedbackActions(
                    canSubmit: model.canSubmitRecommendationFeedback,
                    canSynchronizeBlock: model.canSynchronizeRecommendationBlock,
                    isBusy: model.isSubmittingRecommendationFeedback, submit: model.performRecommendationFeedback,
                    block: model.blockRecommendationUP))
        }
        private static func video(_ index: Int) -> VideoItem {
            let sameUP = index == 1 || index == 3
            return FixtureSupport.sampleVideo(
                id: index, bvid: "fixture-\(index)", title: "推荐视频 \(index)",
                owner: VideoOwner(mid: sameUP ? 123 : 456, name: sameUP ? "测试 UP" : "其他 UP", face: nil),
                feedback: metadata)
        }
        private static let metadata: HomeRecommendationFeedbackMetadata = FixtureSupport.decode(
            #"{"goto":"av","targetID":1001,"threePointV2":[{"type":"dislike","reasons":[{"id":7,"name":"不想看此类内容","toast":"将减少此类推荐"}]},{"type":"feedback","reasons":[{"id":8,"name":"看过了"}]}]}"#
        )
    }

    nonisolated private final class HomeFeedbackFixtureURLProtocol: BaseFixtureURLProtocol {
        override func responseData() throws -> Data {
            let fails = FixtureSupport.hasArg("--feedback-failure")
            return Data((fails ? #"{"code":-400,"message":"测试失败"}"# : #"{"code":0,"data":null}"#).utf8)
        }
    }

    struct UITestLibraryManagementFixtureView: View {
        @StateObject private var session: SessionStore
        @State private var library: LibraryStore
        @StateObject private var model: MineViewModel
        @State private var openedTitle = ""
        @State private var copiedLinkForTest = ""
        @State private var composerTarget: DynamicCommentComposerTarget?
        @State private var draft = RichCommentDraft()
        @State private var draftContentID = "fixture-A"
        @State private var composerGeneration = 0
        private let favorites, showsDetailMenu, showsCommentComposer: Bool
        init() {
            favorites = FixtureSupport.hasArg("--library-favorites")
            showsDetailMenu = FixtureSupport.hasArg("--library-detail-menu")
            showsCommentComposer = FixtureSupport.hasArg("--library-comment-composer")
            let cookies =
                FixtureSupport.hasArg("--library-logged-out")
                ? nil : ["SESSDATA": "fixture", "bili_jct": "fixture", "DedeUserID": "1001"]
            let ctx = makeIsolatedFixtureContext(
                prefix: "LibraryManagementFixture", protocolClass: LibraryManagementFixtureProtocol.self,
                cookies: cookies
            ) { defaults in
                if FixtureSupport.hasArg("--library-formerly-disabled") {
                    defaults.set(false, forKey: "cc.bili.experimental.accountLibraryManagement.v1")
                }
            }
            _session = StateObject(wrappedValue: ctx.session)
            _library = State(initialValue: ctx.library)
            _model = StateObject(wrappedValue: MineViewModel(api: ctx.api, sessionStore: ctx.session))
            if FixtureSupport.hasArg("--library-comment-missing-images") {
                _draft = State(
                    initialValue: RichCommentDraft(elements: [.text("restored text")], unavailableImageCount: 2))
            }
        }
        var body: some View {
            NavigationStack {
                AccountLibraryListPage(kind: favorites ? .favorites : .watchLater, viewModel: model)
                    .navigationDestination(for: FavoriteFolderRoute.self) { route in
                        FavoriteFolderContentPage(folder: route.folder, viewModel: model)
                    }
                    .navigationTitle(
                    favorites ? "收藏夹" : "稍后再看"
                ).environment(\.openVideoAction, .init { openedTitle = $0.title }).toolbar {
                    if showsDetailMenu {
                        ToolbarItem(placement: .topBarTrailing) {
                            VideoDetailMoreMenu(
                                api: model.libraryManagement.api, aid: 1,
                                shareURL: URL(string: "https://www.bilibili.com/video/BVfixture1"),
                                shareSubject: "测试视频 1", shareMessage: "分享测试视频")
                        }
                        ToolbarItem(placement: .bottomBar) {
                            VideoDetailToolbarCommentAction(onComment: {
                                openedTitle = "发表评论"
                                if showsCommentComposer { composerTarget = .dynamic }
                            })
                        }
                    }
                    if FixtureSupport.hasArg("--library-comment-shared-drafts") {
                        ToolbarItem(placement: .bottomBar) {
                            Menu("草稿测试") {
                                Button("重建评论入口") {
                                    draft = RichCommentDraft()
                                    composerGeneration += 1
                                }
                                Button("切换评论目标") {
                                    draftContentID = draftContentID == "fixture-A" ? "fixture-B" : "fixture-A"
                                    draft = RichCommentDraft()
                                    composerGeneration += 1
                                }
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Text(openedTitle.isEmpty ? "未打开视频" : openedTitle).accessibilityIdentifier(
                            "library.fixture.openedVideo"
                        ).accessibilityValue(copiedLinkForTest)
                    }
                }.background {
                    RichCommentComposerPresenter(
                        target: $composerTarget, draft: { _ in $draft }, api: model.libraryManagement.api,
                        contentTarget: FixtureSupport.hasArg("--library-comment-shared-drafts")
                            ? CommentLikeTarget(oid: draftContentID, type: 1, referer: "") : nil,
                        submit: { _, _, _ in
                            if FixtureSupport.hasArg("--library-comment-delayed-submit") {
                                try await Task.sleep(for: .seconds(8))
                            }
                        }
                    ).id(composerGeneration).allowsHitTesting(false)
                }
            }.onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
                if showsDetailMenu { copiedLinkForTest = UIPasteboard.general.string ?? "" }
            }.environmentObject(session).environmentObject(library).environment(library)
        }
    }

    nonisolated private final class LibraryManagementFixtureState: @unchecked Sendable {
        private let lock = NSLock()
        private var didFailWatchBatch = false
        private var didFailMoveRemoval = false
        private var watchIDs = FixtureSupport.hasArg("--library-batch-progress") ? Array(1...25) : [1, 2, 3]
        private var folderVideos = [
            9: FixtureSupport.hasArg("--library-paginated") ? Array(1...30) : [1, 2, 3], 10: [Int](),
        ]
        func response(_ request: URLRequest) -> Data {
            lock.lock()
            defer { lock.unlock() }
            let path = request.url!.path
            let fields =
                URLComponents(
                    string: "https://fixture/?" + String(
                        data: FixtureSupport.requestBodyData(request), encoding: .utf8)!)?.queryItems ?? []
            let body = Dictionary(fields.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, last in last })
            let resources =
                body["resources"]?.split(separator: ",").compactMap { Int($0.split(separator: ":")[0]) } ?? []
            let video: (Int) -> [String: Any] = { id in
                var item: [String: Any] = [
                    "aid": id, "bvid": "BVfixture\(id)", "title": "测试视频 \(id)",
                    "duration": FixtureSupport.hasArg("--library-sorting") ? id * 60 : 120,
                ]
                if FixtureSupport.hasArg("--library-watch-status") {
                    if id == 1 { item["progress"] = 30 }
                    if id == 2 { item["progress"] = -1 }
                }
                return item
            }
            func err(_ msg: String) -> Data { FixtureSupport.jsonData(["code": -400, "message": msg]) }
            var data: [String: Any] = [:]
            switch path {
            case "/x/v2/history/toview": data = ["list": watchIDs.map(video)]
            case "/x/v2/history/toview/add":
                if let aid = Int(body["aid"] ?? ""), !watchIDs.contains(aid) { watchIDs.append(aid) }
            case "/x/v2/history/toview/v2/dels":
                if FixtureSupport.hasArg("--library-single-removal-failure") { return err("测试移除失败") }
                let retryFixture = FixtureSupport.hasArg("--library-batch-retry")
                if retryFixture, resources.contains(where: { !watchIDs.contains($0) }) { return err("重复处理了已完成的项目") }
                if FixtureSupport.hasArg("--library-batch-failure"), resources.contains(21),
                    !retryFixture || !didFailWatchBatch
                {
                    didFailWatchBatch = true
                    return err("测试批次失败")
                }
                watchIDs.removeAll { resources.contains($0) }
            case "/x/v2/history/toview/clear": watchIDs = []
            case "/x/v3/fav/folder/created/list-all":
                data = [
                    "list": [9, 10].map {
                        [
                            "id": $0, "mid": 1001, "attr": 2, "title": $0 == 9 ? "来源收藏夹" : "目标收藏夹",
                            "media_count": folderVideos[$0]?.count ?? 0,
                        ]
                    }
                ]
            case "/x/v3/fav/resource/list":
                let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
                let id = Int(query?.first { $0.name == "media_id" }?.value ?? "9") ?? 9
                let videos = folderVideos[id] ?? []
                let paginated = FixtureSupport.hasArg("--library-paginated") && id == 9
                let page = Int(query?.first { $0.name == "pn" }?.value ?? "1") ?? 1
                let pageVideos =
                    paginated ? (page == 1 ? Array(videos.prefix(20)) : Array(videos.dropFirst(20))) : videos
                data = ["medias": pageVideos.map(video), "has_more": paginated && page == 1 && videos.count > 20]
            case "/x/v3/fav/resource/batch-deal":
                let retryFixture = FixtureSupport.hasArg("--library-move-retry")
                if let add = Int(body["add_media_ids"] ?? "") {
                    if retryFixture, resources.contains(where: { (folderVideos[add] ?? []).contains($0) }) {
                        return err("重复加入目标收藏夹")
                    }
                    folderVideos[add] = Array(Set((folderVideos[add] ?? []) + resources)).sorted()
                }
                if let remove = Int(body["del_media_ids"] ?? "") {
                    if FixtureSupport.hasArg("--library-single-removal-failure") { return err("测试移除失败") }
                    if retryFixture, !didFailMoveRemoval {
                        didFailMoveRemoval = true
                        return err("来源移除暂时失败")
                    }
                    folderVideos[remove]?.removeAll { resources.contains($0) }
                }
            default: break
            }
            return FixtureSupport.jsonData(["code": 0, "data": data])
        }
    }

    nonisolated private final class LibraryManagementFixtureProtocol: BaseFixtureURLProtocol {
        private static let state = LibraryManagementFixtureState()
        override func responseData() throws -> Data {
            if request.httpMethod == "POST", FixtureSupport.hasArg("--library-batch-progress") {
                Thread.sleep(forTimeInterval: 4)
            }
            return Self.state.response(request)
        }
    }

    struct UITestPrivateMessageFixtureView: View {
        @StateObject private var session: SessionStore
        @State private var library: LibraryStore
        @StateObject private var model: AccountMessageCenterViewModel
        @StateObject private var holder: MineViewModelHolder
        private let api: BiliAPIClient
        private let accessibilitySize, dark: Bool
        @State private var completedMessageRequests = 0
        @State private var completedRefreshSuspensions = 0
        @State private var completedRefreshActions = 0
        init() {
            accessibilitySize = FixtureSupport.hasArg("--private-message-accessibility")
            dark = FixtureSupport.hasArg("--private-message-dark")
            let ctx = makeIsolatedFixtureContext(
                prefix: "PrivateMessageFixture", protocolClass: PrivateMessageFixtureProtocol.self,
                cookies: [
                    "SESSDATA": "fixture", "bili_jct": "fixture",
                    "DedeUserID": String(PrivateMessageFixtureState.senderID),
                ])
            let service = AccountMessageService(sessionStore: ctx.session, api: ctx.api, session: ctx.urlSession)
            _session = StateObject(wrappedValue: ctx.session)
            _library = State(initialValue: ctx.library)
            let model = AccountMessageCenterViewModel(service: service, sessionStore: ctx.session)
            let holder = MineViewModelHolder()
            holder.accountMessageViewModel = model
            self.api = ctx.api
            _holder = StateObject(wrappedValue: holder)
            _model = StateObject(wrappedValue: model)
        }
        var body: some View {
            NavigationStack {
                List {
                    NavigationLink("打开私信") {
                        AccountPrivateMessageConversationView(
                            session: AccountPrivateMessageSession(
                                talkerID: 1002,
                                actor: AccountMessageActor(mid: 1002, name: "测试联系人", avatarURLString: nil),
                                preview: "你好", timestamp: nil, unreadCount: 0, lastMessageSequence: nil,
                                isPinned: false, isMuted: false), viewModel: model, onMarkedRead: {},
                            onConversationChanged: {
                                completedMessageRequests = PrivateMessageFixtureProtocol.messageRequestCount
                            })
                    }
                    NavigationLink("打开通知") {
                        RootMineNavigationDestination(
                            route: .accountMessages, holder: holder, libraryStore: library, sessionStore: session,
                            api: api)
                    }
                    metricRow("消息请求", completedMessageRequests, id: "privateMessage.fixture.requests")
                    metricRow("返回时保护刷新容器", completedRefreshSuspensions, id: "privateMessage.fixture.refreshSuspensions")
                    metricRow("下拉刷新提交", completedRefreshActions, id: "privateMessage.fixture.refreshActions")
                }.navigationTitle("私信测试").onAppear {
                    completedMessageRequests = PrivateMessageFixtureProtocol.messageRequestCount
                    completedRefreshSuspensions = PrivateMessageScrollGesturePriority.refreshPresentationSuspensions
                    completedRefreshActions = PrivateMessageScrollGesturePriority.refreshActionSubmissions
                }
            }.environmentObject(session).environmentObject(library).environment(library).dynamicTypeSize(
                accessibilitySize ? .accessibility3 : .large
            ).preferredColorScheme(dark ? .dark : .light)
        }
        private func metricRow(_ label: String, _ value: Int, id: String) -> some View {
            Text("\(label)：\(value)").accessibilityIdentifier(id).accessibilityValue(String(value))
        }
    }

    nonisolated private final class PrivateMessageFixtureState: @unchecked Sendable {
        static let senderID = Int.random(in: 900_000_000...999_999_999)
        private let lock = NSLock()
        private var sent = [String]()
        private var messageRequests = 0
        private var shouldFail = FixtureSupport.hasArg("--private-message-fail-once")
        var messageRequestCount: Int { lock.withLock { messageRequests } }
        func response(_ request: URLRequest) -> Data {
            lock.lock()
            defer { lock.unlock() }
            var data: [String: Any] = [:]
            switch request.url!.path {
            case "/x/web-interface/nav":
                data = [
                    "wbi_img": [
                        "img_url": "https://fixture.test/abcdef.png", "sub_url": "https://fixture.test/ghijkl.png",
                    ]
                ]
            case "/session_svr/v1/session_svr/get_sessions":
                data = [
                    "session_list": [
                        [
                            "talker_id": 1002, "unread_count": 0, "account_info": ["name": "测试联系人"],
                            "session_ts": 1_760_000_000_000_000,
                        ]
                    ]
                ]
            case "/svr_sync/v1/svr_sync/fetch_session_msgs":
                messageRequests += 1
                let refreshMarker =
                    FixtureSupport.hasArg("--private-message-refresh-marker") && messageRequests > 1 ? ["消息刷新已完成"] : []
                let history =
                    FixtureSupport.hasArg("--private-message-long-history")
                    ? (1...10).map { "历史消息 \($0)：用于验证滚动和下拉刷新。" } : []
                let texts =
                    ["你好，这是第一条消息。", "同一组消息，中英文 Hello 😀", "收到，谢谢！", "这是一段较长的私信正文，用于检查气泡宽度和大字体布局。支持原有图片、链接、表情和失败重试功能。"]
                    + history + sent + refreshMarker
                data = [
                    "has_more": 0,
                    "messages": texts.enumerated().map { index, text in
                        [
                            "sender_uid": index == 2 || index >= 4 ? Self.senderID : 1002, "receiver_id": Self.senderID,
                            "msg_type": 1, "msg_seqno": index + 1, "msg_key": index + 1,
                            "timestamp": 1_760_000_000 + (index < 3 ? index * 20 : 600 + index * 20),
                            "content": String(decoding: FixtureSupport.jsonData(["content": text]), as: UTF8.self),
                        ] as [String: Any]
                    },
                ]
            case "/web_im/v1/web_im/send_msg":
                if shouldFail {
                    shouldFail = false
                    return FixtureSupport.jsonData(["code": -1, "message": "测试发送失败，请重试"])
                }
                let form = String(decoding: FixtureSupport.requestBodyData(request), as: UTF8.self)
                let fields = URLComponents(string: "https://fixture.test/?" + form)?.queryItems ?? []
                if let content = fields.first(where: { $0.name == "msg[content]" })?.value,
                    let json = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: String],
                    let text = json["content"]
                {
                    sent.append(text)
                }
            default: break
            }
            return FixtureSupport.jsonData(["code": 0, "data": data])
        }
    }

    nonisolated private final class PrivateMessageFixtureProtocol: BaseFixtureURLProtocol {
        private static let state = PrivateMessageFixtureState()
        static var messageRequestCount: Int { state.messageRequestCount }
        override func responseData() throws -> Data { Self.state.response(request) }
    }

    struct UITestRootTabScrollFixtureView: View {
        let dependencies: AppDependencies
        private let api: BiliAPIClient
        @StateObject private var home: HomeViewModel
        @StateObject private var dynamic: DynamicViewModel
        @StateObject private var live: LiveViewModel
        @StateObject private var search: SearchViewModel
        @StateObject private var mine: MineViewModel
        @StateObject private var messages: AccountMessageCenterViewModel
        @StateObject private var requests = RootTabFixtureRequests.shared
        @StateObject private var searchAccessory = SearchBottomAccessoryStore()
        @State private var homeActions = HomeFeedScrollActions()
        @State private var selectedTab: AppTab = .home
        @State private var paths: [AppTab: NavigationPath] = [:]
        @State private var metrics = RootTabFixtureMetrics()
        @State private var scrollRequests: [AppTab: RootTabScrollRequest] = [:]
        @State private var mineQuery = ""
        @State private var isSearchPresented = false
        @FocusState private var searchFocused: Bool
        @FocusState private var mineFocused: Bool
        init(dependencies: AppDependencies) {
            self.dependencies = dependencies
            let keychain = KeychainStore.inMemory(service: "root-tab-scroll-fixture")
            try! keychain.save("SESSDATA=fixture; DedeUserID=1001", for: "LOGIN_COOKIE_HEADER")
            try! keychain.save("fixture", for: "SESSDATA")
            let session = SessionStore(keychain: keychain)
            let urlSession = FixtureSupport.ephemeralSession(RootTabFixtureURLProtocol.self)
            let api = BiliAPIClient(
                session: urlSession, sessionStore: dependencies.sessionStore, libraryStore: dependencies.libraryStore,
                homeRecommendDiagnosticsStore: .shared)
            self.api = api
            let feedAPI = BiliAPIClient(
                session: urlSession, sessionStore: session, libraryStore: dependencies.libraryStore,
                homeRecommendDiagnosticsStore: .shared)
            let videos = (1...60).map { FixtureSupport.sampleVideo(id: $0, bvid: "BVroot\($0)", title: "搜索结果 \($0)") }
            let home = HomeViewModel(api: feedAPI, libraryStore: dependencies.libraryStore, sessionStore: session)
            home.updateFeed(videos)
            home.state = .loaded
            _home = StateObject(wrappedValue: home)
            let dynamic = DynamicViewModel(api: feedAPI, libraryStore: dependencies.libraryStore, sessionStore: session)
            dynamic.items = (1...60).map { index in
                FixtureSupport.decode(
                    "{\"id_str\":\"\(index)\",\"type\":\"DYNAMIC_TYPE_WORD\",\"modules\":{\"module_author\":{\"mid\":1,\"name\":\"测试作者\"},\"module_dynamic\":{\"desc\":{\"text\":\"动态内容 \(index)\"}}}}"
                )
            }
            dynamic.state = .loaded
            _dynamic = StateObject(wrappedValue: dynamic)
            _live = StateObject(wrappedValue: LiveViewModel(api: api))
            let search = SearchViewModel(api: api)
            search.query = "保留关键词"
            search.results = videos.map(SearchResultItem.video)
            search.state = .loaded
            _search = StateObject(wrappedValue: search)
            _mine = StateObject(wrappedValue: MineViewModel(api: api, sessionStore: dependencies.sessionStore))
            _messages = StateObject(
                wrappedValue: AccountMessageCenterViewModel(
                    service: dependencies.accountMessageService, sessionStore: dependencies.sessionStore))
        }
        private var selection: Binding<AppTab> {
            Binding(
                get: { selectedTab },
                set: { tab in
                    if tab == selectedTab {
                        if paths[tab]?.isEmpty ?? true { scrollRequests[tab] = RootTabScrollRequest() }
                    } else {
                        selectedTab = tab
                    }
                })
        }
        var body: some View {
            let showsBottomAccessory =
                (paths[selectedTab]?.isEmpty ?? true) && !searchFocused
                && (selectedTab == .search || selectedTab == .mine)
            TabView(selection: selection) {
                ForEach(AppTab.defaultVisibleTabs) { tab in
                    Tab(value: tab, role: tab == .search ? .search : nil) {
                        navigationStack(tab)
                    } label: {
                        Label(tab.title, systemImage: tab.systemImage)
                    }
                }
            }.tabBarMinimizeBehavior(FixtureSupport.hasArg("--test-minimize") ? .onScrollDown : .never)
                .tabViewBottomAccessory(isEnabled: showsBottomAccessory) {
                    if selectedTab == .search {
                        SearchTabBottomAccessory(store: searchAccessory)
                    } else {
                        MineTabBottomSearchAccessory(text: $mineQuery, onActivate: {})
                    }
                }.safeAreaInset(edge: .bottom, spacing: 0) {
                    if selectedTab == .search && searchFocused {
                        SearchTabBottomAccessory(store: searchAccessory).padding(.vertical, 8)
                    }
                }.overlay(alignment: .topLeading) {
                    VStack {
                        RootTabFixtureMetricsView(
                            metrics: metrics, requests: requests, search: search, tab: selectedTab)
                        Button("重复当前") { selection.wrappedValue = selectedTab }.accessibilityIdentifier(
                            "fixture.root.reselect"
                        ).buttonStyle(.bordered)
                    }
                }
        }
        private func navigationStack(_ tab: AppTab) -> some View {
            let pathBinding = Binding(get: { paths[tab, default: NavigationPath()] }, set: { paths[tab] = $0 })
            return NavigationStack(path: pathBinding) {
                page(tab).environment(\.rootTabScrollRequest, scrollRequests[tab]).navigationHistoryTitle(tab.title)
                    .onScrollGeometryChange(for: CGFloat.self) {
                        $0.contentOffset.y + $0.contentInsets.top
                    } action: { _, value in
                        metrics.offsets[tab] = value
                    }.navigationTitle(tab.title).toolbarTitleDisplayMode(.inline).navigationDestination(
                        for: String.self
                    ) { _ in
                        ScrollView { Text("二级页面").frame(height: 1800) }.toolbar {
                            Button("返回") { paths[tab]?.removeLast() }
                        }
                    }.toolbar {
                        if tab == .search {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("输入") { isSearchPresented = true }.accessibilityIdentifier(
                                    "fixture.root.focusSearch")
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("详情") { paths[tab, default: NavigationPath()].append("detail") }
                                .accessibilityIdentifier("fixture.root.detail")
                        }
                    }
            }.coordinatesRootTabBarTransitions(
                isDetailPresented: !(paths[tab]?.isEmpty ?? true),
                onRootTabTap: selectedTab == tab ? { selection.wrappedValue = tab } : nil,
                capturesSelectedTabTap: tab == .search
            ).navigationHistoryStack(path: pathBinding, rootTitle: tab.title)
        }
        @ViewBuilder private func page(_ tab: AppTab) -> some View {
            switch tab {
            case .home:
                HomeFeedNativeCollectionViewHost(
                    viewModel: home,
                    scrollActions: homeActions,
                    layout: .singleColumn,
                    coverAspectRatio: .defaultValue,
                    padGridColumnDensity: .defaultValue,
                    actions: HomeFeedContentActions(
                        onVideoSelect: nil, onVideoTap: { _ in }, onVideoPress: { _ in },
                        onCardAppear: { _, _ in }, onCardDisappear: { _ in }, onLoadMore: { _ in },
                        onRefreshFromLastSeenMarker: {}),
                    onScrollOffsetChange: { value in metrics.offsets[.home] = value }
                )
                .ignoresSafeArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(HomeFeedLayout.singleColumn.homeFeedBackground)
            case .dynamic:
                DynamicFeedScrollContent(
                    api: api, viewModel: dynamic, isLoggedIn: true, contentWidth: 360, horizontalInset: 20,
                    layoutMode: FixtureSupport.hasArg("--test-dynamic-waterfall") ? .waterfall : .uniformGrid)
            case .favorites: AccountLibraryListPage(kind: .favorites, viewModel: mine)
            case .messages: AccountMessageCenterView(viewModel: messages)
            case .watchLater: AccountLibraryListPage(kind: .watchLater, viewModel: mine)
            case .history: AccountLibraryListPage(kind: .history, viewModel: mine)
            case .live: LiveFeedView(viewModel: live)
            case .search:
                SearchContentView(viewModel: search, showsHotSearches: false, accessoryStore: searchAccessory)
                    .searchable(text: $search.query, isPresented: $isSearchPresented).searchFocused($searchFocused)
                    .onChange(of: searchFocused) { _, value in searchAccessory.isSearchFocused = value }
            case .mine:
                MineContentView(
                    viewModel: mine, accountMessageViewModel: messages, sessionStore: dependencies.sessionStore,
                    libraryStore: dependencies.libraryStore, onQRCodeLogin: {}, onSMSLogin: {}, onWebLogin: {},
                    onOpenRoute: { _ in }, searchText: $mineQuery, isSearchFocused: $mineFocused)
            }
        }
    }

    @MainActor private final class RootTabFixtureMetrics: ObservableObject {
        @Published var offsets: [AppTab: CGFloat] = [:]
    }

    private struct RootTabFixtureMetricsView: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @ObservedObject var metrics: RootTabFixtureMetrics
        @ObservedObject var requests: RootTabFixtureRequests
        @ObservedObject var search: SearchViewModel
        let tab: AppTab
        var body: some View {
            VStack {
                Text(String(format: "%.1f", metrics.offsets[tab, default: 0])).accessibilityIdentifier(
                    "fixture.root.offset")
                Text("\(requests.count)").accessibilityIdentifier("fixture.root.requests")
                Text(search.query).accessibilityIdentifier("fixture.root.query")
                Text(reduceMotion ? "1" : "0").accessibilityIdentifier("fixture.root.reduceMotion")
            }.font(.caption2).allowsHitTesting(false)
        }
    }

    @MainActor private final class RootTabFixtureRequests: ObservableObject {
        static let shared = RootTabFixtureRequests()
        @Published var count = 0
    }

    nonisolated private final class RootTabFixtureURLProtocol: BaseFixtureURLProtocol {
        override func responseData() throws -> Data {
            Task { @MainActor in RootTabFixtureRequests.shared.count += 1 }
            let rooms = (1...60).map { ["roomid": $0, "title": "直播内容 \($0)", "uname": "测试主播"] as [String: Any] }
            return FixtureSupport.jsonData(["code": 0, "data": ["recommend_room_list": rooms]])
        }
    }

    struct UITestSearchScrollFixtureView: View {
        @StateObject private var viewModel: SearchViewModel
        @StateObject private var accessoryStore = SearchBottomAccessoryStore()
        @State private var path: [String] = []
        @State private var selectedTab: AppTab = .search
        @State private var searchText = "滚动位置测试"
        @FocusState private var isSearchFocused: Bool
        @State private var mineSearchText = ""
        @FocusState private var isMineSearchFocused: Bool
        init(api: BiliAPIClient) {
            let viewModel = SearchViewModel(api: api)
            viewModel.query = "滚动位置测试"
            viewModel.selectedScope = .video
            viewModel.results = Self.videos(prefix: "结果")
            viewModel.state = .loaded
            viewModel.hotSearches = [HotSearchItem(keyword: "热搜保留测试", showName: nil, icon: nil)]
            viewModel.hotSearchState = .loaded
            _viewModel = StateObject(wrappedValue: viewModel)
        }
        var body: some View {
            TabView(selection: $selectedTab) {
                ForEach(AppTab.defaultVisibleTabs) { tab in
                    Tab(value: tab, role: tab == .search ? .search : nil) {
                        if tab == .search {
                            searchNavigationStack
                        } else if tab == .mine {
                            NavigationStack {
                                Color.clear.navigationTitle("").navigationToolbarSearch(
                                    text: $mineSearchText, isFocused: $isMineSearchFocused, prompt: "搜索我的页功能",
                                    onSubmit: { isMineSearchFocused = false })
                            }
                        } else {
                            NavigationStack { Color.clear.navigationTitle(tab.title) }
                        }
                    } label: {
                        Label(tab.title, systemImage: tab.systemImage)
                    }
                }
            }.tabBarMinimizeBehavior(.onScrollDown).onChange(of: selectedTab) { _, tab in
                if tab != .search { isSearchFocused = false }
                if tab != .mine { isMineSearchFocused = false }
            }
        }
        private var searchNavigationStack: some View {
            let binding = Binding(
                get: { searchText },
                set: { query in
                    searchText = query
                    guard viewModel.query != query else { return }
                    viewModel.query = query
                    viewModel.queryChanged()
                })
            return NavigationStack(path: $path) {
                SearchContentView(viewModel: viewModel, showsHotSearches: true, accessoryStore: accessoryStore)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if FixtureSupport.hasArg("--search-test-dismiss-background") {
                            Button {
                            } label: {
                                Color(.systemGroupedBackground).frame(height: 44)
                            }.buttonStyle(.plain).accessibilityLabel("搜索内容空白区域").accessibilityIdentifier(
                                "fixture.search.dismissBackground")
                        }
                    }.toolbarTitleDisplayMode(.inline).navigationTitle("").navigationToolbarSearch(
                        text: binding, isFocused: $isSearchFocused, prompt: "搜索", trailingButtonCount: 2,
                        onSubmit: {
                            let keyword = viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !keyword.isEmpty else { return }
                            isSearchFocused = false
                            viewModel.results = Self.videos(prefix: keyword)
                            viewModel.state = .loaded
                        }
                    ).onChange(of: viewModel.query) { _, query in searchText = query }.onChange(of: isSearchFocused) {
                        _, isFocused in accessoryStore.isSearchFocused = isFocused
                    }.onChange(of: path.count) { _, count in if count > 0 { isSearchFocused = false } }.environment(
                        \.openVideoAction, .init { path.append($0.bvid) }
                    ).navigationDestination(for: String.self) { id in
                        VStack(spacing: 20) {
                            Text(id).accessibilityIdentifier("fixture.search.detail")
                            Button("返回搜索") { path.removeLast() }.accessibilityIdentifier("fixture.search.back")
                        }.navigationTitle("测试详情")
                    }.toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("新搜索") {
                                viewModel.clearQuery()
                                viewModel.query = "新搜索"
                                viewModel.results = Self.videos(prefix: "新结果")
                                viewModel.state = .loaded
                            }.accessibilityIdentifier("fixture.search.newQuery")
                        }
                    }
            }.coordinatesRootTabBarTransitions(isDetailPresented: !path.isEmpty)
        }
        private static func videos(prefix: String) -> [SearchResultItem] {
            (1...60).map {
                .video(FixtureSupport.sampleVideo(id: $0, bvid: "BVfixture\($0)", title: "\(prefix) \($0)"))
            }
        }
    }

    enum UITestVideoDetailNetworkFixture {
        static var isEnabled: Bool { FixtureSupport.hasArg("--ui-test-video-detail-network") }
        static func makeSession() -> URLSession {
            FixtureSupport.ephemeralSession(VideoDetailFixtureURLProtocol.self, disablesCache: true)
        }
    }

    nonisolated private final class VideoDetailFixtureURLProtocol: BaseFixtureURLProtocol {
        override func responseData() throws -> Data {
            let url = request.url!
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if url.path == "/x/v2/reply/main", FixtureSupport.hasArg("--ui-test-comment-sort-sentinel"),
                query.first(where: { $0.name == "mode" })?.value == "2", Self.commentPageOffset(query: query) == 0
            {
                Thread.sleep(forTimeInterval: 4)
            }
            let payload: Any
            switch url.path {
            case "/x/web-interface/view", "/x/web-interface/wbi/view":
                var video = Self.video
                if let aid = query.first(where: { $0.name == "aid" })?.value.flatMap(Int.init) {
                    video["aid"] = aid
                    video["bvid"] = "BVFixtureHome\(aid)"
                }
                if let bvid = query.first(where: { $0.name == "bvid" })?.value { video["bvid"] = bvid }
                payload = video
            case "/pgc/view/web/season":
                payload = [
                    "season_id": 30, "media_id": 300, "title": "测试番剧", "season_title": "测试番剧",
                    "cover": "https://ui-test.invalid/season.jpg",
                    "episodes": (1...3).map { index -> [String: Any] in
                        let id = 3000 + index
                        return [
                            "id": id, "aid": id, "cid": id, "ep_id": id, "title": "第\(index)话",
                            "long_title": "分集标题\(index)", "cover": "https://ui-test.invalid/ep\(index).jpg",
                            "duration": Self.fixtureDuration, "badge": index == 3 ? "预告" : "",
                        ]
                    },
                ]
            case "/x/emote/user/panel/web":
                payload = [
                    "packages": [
                        [
                            "emote": [
                                [
                                    "text": "[doge_金箍]", "url": "https://ui-test.invalid/doge.png", "width": 32,
                                    "height": 32,
                                ]
                            ]
                        ]
                    ]
                ]
            case "/x/web-interface/wbi/index/top/feed/rcmd", "/x/web-interface/index/top/feed/rcmd":
                payload = [
                    "item": (1...40).map { index -> [String: Any] in
                        var video = Self.video
                        video["bvid"] = "BVFixtureHome\(index)"
                        video["id"] = index
                        video["aid"] = index
                        video["goto"] = "av"
                        return video
                    }
                ]
            case "/x/web-interface/archive/related":
                payload = (1...20).map { index -> [String: Any] in
                    var video = Self.video
                    video["bvid"] = "BVFixtureRelated\(index)"
                    video["aid"] = index + 200
                    video["title"] = "相关视频 \(index)"
                    return video
                }
            case let path where path.contains("playurl"):
                let quality = Int(query.first { $0.name == "qn" }?.value ?? "80") ?? 80
                payload = [
                    "quality": quality, "accept_quality": [80, 64], "accept_description": ["1080P 高清", "720P 高清"],
                    "durl": [["url": "https://ui-test.invalid/video.mp4", "length": Self.fixtureDuration * 1000]],
                    "support_formats": [
                        ["quality": 80, "new_description": "1080P 高清", "format": "mp4"],
                        ["quality": 64, "new_description": "720P 高清", "format": "mp4"],
                    ],
                ]
            case "/x/web-interface/nav":
                payload = [
                    "isLogin": false,
                    "wbi_img": [
                        "img_url": "https://ui-test.invalid/abcdefghijklmnopqrstuvwxyz012345.png",
                        "sub_url": "https://ui-test.invalid/012345abcdefghijklmnopqrstuvwxyz.png",
                    ],
                ]
            case "/x/v2/reply/main": payload = Self.commentRepliesPayload(query: query)
            case "/x/v2/dm/post": payload = ["dmid": 987_654_321, "dmid_str": "987654321"]
            default: payload = [:] as [String: Any]
            }
            return try JSONSerialization.data(withJSONObject: ["code": 0, "data": payload, "result": payload])
        }
        private static var paginatesComments: Bool { FixtureSupport.hasArg("--ui-test-comment-pagination") }
        private static var totalCommentCount: Int { paginatesComments ? 60 : 25 }
        private static var fixtureDuration: Int { FixtureSupport.hasArg("--ui-test-recovery-long-video") ? 600 : 120 }
        private static func commentRepliesPayload(query: [URLQueryItem]) -> [String: Any] {
            let marker: String? = {
                guard FixtureSupport.hasArg("--ui-test-comment-sort-sentinel") else { return nil }
                switch query.first(where: { $0.name == "mode" })?.value {
                case "3": return "排序标记甲"
                case "2": return "排序标记乙"
                default: return nil
                }
            }()
            func commentPayload(_ index: Int) -> [String: Any] {
                let filler = index % 4 == 0 ? String(repeating: "这是一段用来撑高评论行的长文本内容，", count: 18) : ""
                var payload: [String: Any] = [
                    "rpid": index, "content": ["message": "详情评论 \(index)\(filler)"],
                    "member": ["mid": "1001", "uname": index == 1 ? (marker ?? "评论用户") : "评论用户"],
                ]
                if index == 1 && FixtureSupport.hasArg("--ui-test-comment-replies") {
                    payload["rcount"] = 2
                    payload["replies"] = [
                        [
                            "rpid": 10001,
                            "root": 1,
                            "parent": 1,
                            "content": ["message": "测试子回复 1"],
                            "member": ["mid": "1002", "uname": "回复用户"],
                        ]
                    ]
                }
                return payload
            }
            guard paginatesComments else {
                return ["replies": (1...totalCommentCount).map(commentPayload), "cursor": ["is_end": true]]
            }
            let offset = commentPageOffset(query: query)
            let end = min(offset + 20, totalCommentCount)
            var cursor: [String: Any] = ["is_end": end >= totalCommentCount]
            if end < totalCommentCount { cursor["next"] = String(end) }
            return ["replies": ((offset + 1)...end).map(commentPayload), "cursor": cursor]
        }
        private static func commentPageOffset(query: [URLQueryItem]) -> Int {
            guard let pagination = query.first(where: { $0.name == "pagination_str" })?.value,
                let data = pagination.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let offset = object["offset"] as? String
            else { return 0 }
            return Int(offset) ?? 0
        }
        private static var video: [String: Any] {
            let firstPage: [String: Any] = ["cid": 1001, "page": 1, "part": "测试分 P", "duration": fixtureDuration]
            let pages =
                FixtureSupport.hasArg("--ui-test-video-multi-page")
                ? [
                    firstPage, ["cid": 1002, "page": 2, "part": "第二分 P", "duration": fixtureDuration],
                    ["cid": 1003, "page": 3, "part": "第三分 P", "duration": fixtureDuration],
                ] : [firstPage]
            var video: [String: Any] = [
                "aid": 100, "bvid": "BV1xx411c7mD", "cid": 1001, "title": "固定视频详情回归", "desc": "视频详情测试正文",
                "duration": fixtureDuration, "pubdate": 1_700_000_000, "pic": "https://ui-test.invalid/pic.jpg",
                "owner": ["mid": 1001, "name": "测试 UP", "face": "https://ui-test.invalid/face.png"],
                "dimension": ["width": 1920, "height": 1080, "rotate": 0], "pages": pages,
                "stat": ["view": 1000, "like": 20, "reply": totalCommentCount],
            ]
            if FixtureSupport.hasArg("--ui-test-video-season") {
                let episodes: [[String: Any]] = (1...3).map { index in
                    let bvid = index == 1 ? "BV1xx411c7mD" : "BVFixtureSeason\(index)"
                    return [
                        "id": 900 + index, "aid": 900 + index, "bvid": bvid,
                        "cid": 2000 + index, "title": "合集视频 \(index)",
                        "cover": "https://ui-test.invalid/season-ep\(index).jpg", "duration": fixtureDuration,
                    ]
                }
                let section: [String: Any] = ["id": 1, "title": "正片", "episodes": episodes]
                video["ugc_season"] = [
                    "id": 900, "title": "测试合集", "cover": "https://ui-test.invalid/season.jpg", "sections": [section],
                ]
            }
            return video
        }
    }

    private struct UITestDynamicFeedTabsFixtureView: View {
        let dependencies: AppDependencies
        @Environment(LibraryStore.self) private var libraryStore
        @State private var path = NavigationPath()
        var body: some View {
            NavigationStack(path: $path) {
                DynamicContentRoot(
                    api: dependencies.api, libraryStore: dependencies.libraryStore,
                    sessionStore: dependencies.sessionStore
                ).environment(\.isRootTabContent, true).navigationTitle("").toolbarTitleDisplayMode(.inline).overlay(
                    alignment: .topTrailing
                ) { Button("详情") { path.append("detail") }.accessibilityIdentifier("fixture.pushDetail").padding(8) }
                .navigationDestination(for: String.self) { _ in
                    ScrollView { Text("二级页面").padding() }.navigationTitle("二级").toolbarTitleDisplayMode(.inline)
                }
            }.safeAreaInset(edge: .bottom, spacing: 0) { UITestDynamicTabsConfigProbe(libraryStore: libraryStore) }
        }
    }

    private struct UITestDynamicFeedTabSettingsFixtureView: View {
        let dependencies: AppDependencies
        @Environment(LibraryStore.self) private var libraryStore
        var body: some View {
            NavigationStack { MineInterfaceSettingsView(libraryStore: dependencies.libraryStore) }.safeAreaInset(
                edge: .bottom, spacing: 0
            ) { UITestDynamicTabsConfigProbe(libraryStore: libraryStore) }
        }
    }

    private struct UITestDynamicTabsConfigProbe: View {
        let libraryStore: LibraryStore
        var body: some View {
            Text(libraryStore.visibleDynamicFeedKinds.map(\.rawValue).joined(separator: ",")).font(.caption2)
                .monospaced().foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.bottom, 6)
                .accessibilityIdentifier("fixture.dynamicTabs.config")
        }
    }

    private struct UITestMineTopBarFixtureView: View {
        let dependencies: AppDependencies
        @StateObject private var holder = MineViewModelHolder()
        @State private var searchText = ""
        @FocusState private var isSearchFocused: Bool
        var body: some View {
            NavigationStack {
                MineView(
                    holder: holder, searchText: $searchText, isSearchFocused: $isSearchFocused, hasBackButton: false,
                    onOpenRoute: { _ in }
                ).environment(\.isRootTabContent, true).navigationTitle("").toolbarTitleDisplayMode(.inline)
            }.environmentObject(dependencies).environmentObject(dependencies.sessionStore).environmentObject(
                dependencies.libraryStore).environment(dependencies.libraryStore)
        }
    }

    private struct UITestSearchTopBarFixtureView: View {
        let dependencies: AppDependencies
        @StateObject private var holder = SearchViewModelHolder()
        @StateObject private var accessoryStore = SearchBottomAccessoryStore()
        @State private var searchText = ""
        @FocusState private var isSearchFocused: Bool
        var body: some View {
            NavigationStack {
                SearchView(
                    holder: holder, accessoryStore: accessoryStore, searchText: $searchText,
                    isSearchFocused: $isSearchFocused, onSubmit: { isSearchFocused = false }
                ).environment(\.isRootTabContent, true).navigationTitle("").toolbarTitleDisplayMode(.inline)
            }.environmentObject(dependencies).environmentObject(dependencies.libraryStore).environment(dependencies.libraryStore)
        }
    }

    struct UITestVideoOwnerMenuFixtureView: View {
        let libraryStore: LibraryStore
        @State private var isFollowing = false
        @State private var isMutatingFollow = false
        @State private var usesGlassButtons = false
        @State private var showsSpace = false
        @State private var hasOwner = true
        private let owner = VideoOwner(mid: 42, name: "测试 UP", face: nil)
        var body: some View {
            NavigationStack {
                GeometryReader { geometry in
                    VStack(spacing: 32) {
                        Toggle("液态玻璃按钮", isOn: $usesGlassButtons).accessibilityIdentifier("fixture.owner.glass")
                        Toggle("正在处理关注请求", isOn: $isMutatingFollow).accessibilityIdentifier("fixture.owner.mutating")
                        Toggle("UP 信息可用", isOn: $hasOwner).accessibilityIdentifier("fixture.owner.available")
                        VideoDetailActionStrip(
                            model: VideoDetailActionStripModel(
                                owner: hasOwner ? owner : nil, canFavorite: true,
                                shareURL: URL(string: "https://example.invalid/video"), shareSubject: "测试视频",
                                shareMessage: "测试视频", contentWidth: max(geometry.size.width - 40, 1),
                                isFollowing: isFollowing, isLiked: false, isCoined: false, isFavorited: false,
                                coinCount: 0, isMutatingLike: false, isMutatingCoin: false, isMutatingFavorite: false,
                                isMutatingFollow: isMutatingFollow), onFollow: { isFollowing.toggle() }, onLike: {},
                            onCoin: {}, onFavorite: {}
                        ).equatable().environment(
                            \.videoDetailActionButtonStyle, usesGlassButtons ? .liquidGlass : .plain
                        ).environment(\.openVideoOwnerRouteAction, .init { _ in showsSpace = true })
                        Spacer()
                    }.padding(20)
                }.navigationDestination(isPresented: $showsSpace) {
                    Text("测试 UP 的个人空间").accessibilityIdentifier("fixture.owner.space")
                }
            }.environment(\.appThemeTintColor, libraryStore.appTintColor)
        }
    }

    private let danmakuSyncProbeLog = Logger(subsystem: "cc.bili", category: "DanmakuSyncProbe")

    @MainActor struct UITestDanmakuSyncFixtureView: View {
        @State private var controller: PlayerController?
        @MainActor final class PlayerController: ObservableObject {
            let player: AVPlayer
            let host = DanmakuRendererHostView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
            private var timeObserver: Any?
            private var endObserver: NSObjectProtocol?
            init() {
                let item = AVPlayerItem(url: Self.makeLocalVideoURL())
                player = AVPlayer(playerItem: item)
                let host = self.host
                let items = Self.makeProbeItems()
                host.setClockMode(.avPlayer)
                host.setPlaybackPlayer(player)
                host.apply(configuration: Self.overlayConfig(items: items, revision: 1, time: 0))
                danmakuSyncProbeLog.info("probe configured items=\(items.count, privacy: .public)")
                @MainActor final class WindowRevisionBox { var value = 1 }
                let windowRevision = WindowRevisionBox()
                timeObserver = player.addPeriodicTimeObserver(
                    forInterval: CMTime(seconds: 1, preferredTimescale: 10), queue: .main
                ) { time in
                    let seconds = time.seconds
                    Task { @MainActor in
                        host.synchronizePlaybackTime(seconds)
                        windowRevision.value += 1
                        let windowed = items.filter { abs($0.time - seconds) < 10 }
                        host.apply(
                            configuration: Self.overlayConfig(
                                items: windowed, revision: windowRevision.value, time: seconds))
                        if let syncView = host.debugActiveRenderer as? DanmakuSynchronizedLayerView {
                            danmakuSyncProbeLog.info(
                                "probe t=\(String(format: "%.1f", seconds), privacy: .public) windowed=\(windowed.count, privacy: .public) \(syncView.debugLayerSummary, privacy: .public)"
                            )
                        }
                    }
                }
                endObserver = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
                ) { [weak player] _ in
                    Task { @MainActor [weak player] in
                        player?.seek(to: .zero)
                        player?.play()
                    }
                }
                player.play()
            }
            private static func overlayConfig(items: [DanmakuItem], revision: Int, time: Double)
                -> DanmakuOverlayConfiguration
            {
                DanmakuOverlayConfiguration(
                    items: items, itemsRevision: revision, currentTime: time, isPlaying: true, playbackRate: 1,
                    isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
                    settings: DanmakuSettings(danmakuKit: .init(displayArea: .full)), topInset: 28, bottomInset: 84)
            }
            static func makeProbeItems() -> [DanmakuItem] {
                let colors: [UInt32] = [0xFFFFFF, 0x55D6FF, 0xFFD6E7, 0xB7FF8A]
                let texts = [
                    "正如蓝宝石所言", "五千人blg决赛加涨然单人路对线", "加油啊", "BLG能否击败GEN?", "上单这个版本很难carry", "666", "分析师牛逼", "这波BP有问题啊",
                ]
                var items = (0..<132).map { index in
                    DanmakuItem(
                        id: "probe-\(index)", time: 0.6 + Double(index) * 0.45,
                        mode: index % 11 == 0 ? 5 : (index % 11 == 4 ? 4 : 1), fontSize: 25, color: colors[index % 4],
                        text: texts[index % texts.count])
                }
                for burst in 0..<8 {
                    items.append(
                        DanmakuItem(
                            id: "burst-\(burst)", time: 10.0 + Double(burst) * 0.12, mode: 1, fontSize: 25,
                            color: colors[burst % 4], text: "簇发弹幕\(burst)号排队测试"))
                }
                return items
            }
            static func makeLocalVideoURL() -> URL {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("danmaku-sync-probe.mov")
                try? FileManager.default.removeItem(at: url)
                let writer = try! AVAssetWriter(outputURL: url, fileType: .mov)
                let input = AVAssetWriterInput(
                    mediaType: .video,
                    outputSettings: [
                        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360,
                    ])
                let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                    assetWriterInput: input,
                    sourcePixelBufferAttributes: [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                        kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360,
                    ])
                writer.add(input)
                writer.startWriting()
                writer.startSession(atSourceTime: .zero)
                let sharedBuffer = Self.makeFrame(adaptor: adaptor)
                for frame in 0..<900 {
                    while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
                    adaptor.append(
                        sharedBuffer,
                        withPresentationTime: CMTime(seconds: Double(frame) / 15.0, preferredTimescale: 600))
                }
                input.markAsFinished()
                let semaphore = DispatchSemaphore(value: 0)
                writer.finishWriting { semaphore.signal() }
                semaphore.wait()
                return url
            }
            private static func makeFrame(adaptor: AVAssetWriterInputPixelBufferAdaptor) -> CVPixelBuffer {
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
                let pixelBuffer = buffer!
                CVPixelBufferLockBaseAddress(pixelBuffer, [])
                let width = CVPixelBufferGetWidth(pixelBuffer)
                let height = CVPixelBufferGetHeight(pixelBuffer)
                let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
                let base = CVPixelBufferGetBaseAddress(pixelBuffer)!
                for y in 0..<height {
                    let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                    for x in 0..<width {
                        let offset = x * 4
                        row[offset] = 40
                        row[offset + 1] = UInt8((x * 255 / width) & 0xFF)
                        row[offset + 2] = UInt8((y * 255 / height) & 0xFF)
                        row[offset + 3] = 255
                    }
                }
                CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
                return pixelBuffer
            }
            func tearDown() {
                if let timeObserver { player.removeTimeObserver(timeObserver) }
                endObserver.map { NotificationCenter.default.removeObserver($0) }
                player.pause()
                host.stop()
            }
        }
        var body: some View {
            Group {
                if let controller {
                    ZStack(alignment: .top) {
                        Color.black
                        VStack(spacing: 0) {
                            ZStack {
                                PlayerLayerView(player: controller.player)
                                HostEmbeddingView(host: controller.host).allowsHitTesting(false)
                            }.frame(width: 430, height: 242)
                            Text("danmaku-sync probe · portrait band 430×242").foregroundStyle(.white).padding(.top, 16)
                                .accessibilityIdentifier("ui.danmakuSync.ready")
                            Spacer()
                        }
                    }
                } else {
                    Color.black.task { controller = PlayerController() }
                }
            }.ignoresSafeArea().onDisappear { controller?.tearDown() }
        }
        private final class PlayerLayerHostView: UIView {
            let playerLayer = AVPlayerLayer()
            init(player: AVPlayer) {
                super.init(frame: .zero)
                playerLayer.player = player
                playerLayer.videoGravity = .resizeAspect
                layer.addSublayer(playerLayer)
                accessibilityIdentifier = "ui.danmakuSync.playerLayer"
            }
            required init?(coder: NSCoder) { nil }
            override func layoutSubviews() {
                super.layoutSubviews()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                playerLayer.frame = bounds
                CATransaction.commit()
            }
        }
        private struct PlayerLayerView: UIViewRepresentable {
            let player: AVPlayer
            func makeUIView(context: Context) -> PlayerLayerHostView { PlayerLayerHostView(player: player) }
            func updateUIView(_ uiView: PlayerLayerHostView, context: Context) { uiView.setNeedsLayout() }
        }
        private struct HostEmbeddingView: UIViewRepresentable {
            let host: DanmakuRendererHostView
            func makeUIView(context: Context) -> DanmakuRendererHostView { host }
            func updateUIView(_ uiView: DanmakuRendererHostView, context _: Context) {}
        }
    }

private struct UITestCommentActionFixtureView: View {
    let api: BiliAPIClient
    @State private var composerTarget: DynamicCommentComposerTarget?
    @State private var draft = RichCommentDraft()
    var body: some View {
        Button("打开评论操作") {}.accessibilityIdentifier("ui.commentAction.open").commentActionsMenu(
            longPressEnabled: true, text: "用于验证评论回复的内容", copyTitle: "复制评论", replyAction: { composerTarget = .dynamic }
        ).background {
            RichCommentComposerPresenter(
                target: $composerTarget, draft: { _ in $draft }, api: api, submit: { _, _, _ in }
            ).allowsHitTesting(false)
        }
    }
}

private struct UITestDynamicDetailFixtureView: View {
    let api: BiliAPIClient
    @State private var paths: [AppTab: NavigationPath] = [:]
    @State private var selectedTab: AppTab = .dynamic
    @State private var searchQuery = ""
    @State private var isSearchPresented = false
    @State private var preservesSearchResultsOnDismissal = false
    var body: some View {
        ZStack {
            Group { if UITestFixtureScenario.usesRootTabShell { rootTabShell } else { standaloneNavigationShell } }
        }.task {
            guard UITestFixtureScenario.autoOpensDynamicDetail, activeNavigationPath.wrappedValue.isEmpty else {
                return
            }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, activeNavigationPath.wrappedValue.isEmpty else { return }
            activeNavigationPath.wrappedValue.append(DynamicDetailTarget.loaded(Self.imageItem))
        }
    }
    private var rootTabShell: some View {
        TabView(selection: $selectedTab) {
            ForEach([AppTab.home, .dynamic, .live, .search, .mine]) { tab in
                let icon = tab == .dynamic ? "bolt.horizontal" : (tab == .mine ? "person" : tab.systemImage)
                Tab(tab.title, systemImage: icon, value: tab, role: tab == .search ? .search : nil) {
                    rootTabNavigationStack(for: tab, detailPath: navigationPathBinding(for: tab))
                }
            }
        }.tabBarMinimizeBehavior(.never).onChange(of: selectedTab) { _, tab in
            if tab != .search {
                preservesSearchResultsOnDismissal = true
                isSearchPresented = false
            }
        }
    }
    private func rootTabNavigationStack(for tab: AppTab, detailPath: Binding<NavigationPath>) -> some View {
        NavigationStack(path: detailPath) {
            rootTabContent(for: tab).toolbar {
                if tab == .home {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("推荐/热门") {}.accessibilityIdentifier("fixture.home.mode")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("账号消息", systemImage: "bell.fill") {}.accessibilityIdentifier("fixture.home.messages")
                    }
                }
            }.navigationTitle(tab.title).toolbarTitleDisplayMode(.inline).dynamicDetailDestinations(
                path: detailPath, api: api,
                preloadedOriginalDetails: [Self.originalDetailItem.idStr: Self.originalDetailItem]
            ).navigationDestination(for: VideoOwner.self) { owner in
                UploaderView(owner: owner).accessibilityIdentifier("fixture.uploader.root")
            }
        }.coordinatesRootTabBarTransitions(isDetailPresented: !detailPath.wrappedValue.isEmpty)
    }
    @ViewBuilder private func rootTabContent(for tab: AppTab) -> some View {
        switch tab {
        case .home, .favorites, .messages, .watchLater, .history, .live, .mine: Color.clear
        case .dynamic: dynamicFeed
        case .search:
            ScrollView {
                VStack(spacing: 20) {
                    Button("打开搜索结果详情") {
                        preservesSearchResultsOnDismissal = true
                        isSearchPresented = false
                        DispatchQueue.main.async {
                            activeNavigationPath.wrappedValue.append(DynamicDetailTarget.loaded(Self.imageItem))
                        }
                    }.accessibilityIdentifier("fixture.search.openDetail")
                    Text(searchQuery).accessibilityIdentifier("fixture.search.queryValue")
                }.padding(24)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).searchable(
                text: $searchQuery, isPresented: $isSearchPresented, prompt: "搜索"
            ).onChange(of: searchQuery) { oldQuery, query in
                if query.isEmpty && !isSearchPresented && preservesSearchResultsOnDismissal && !oldQuery.isEmpty {
                    DispatchQueue.main.async { searchQuery = oldQuery }
                }
            }.onChange(of: isSearchPresented) { _, isPresented in
                if isPresented { preservesSearchResultsOnDismissal = false }
            }
        }
    }
    private var standaloneNavigationShell: some View {
        let pathBinding = navigationPathBinding(for: .dynamic)
        return NavigationStack(path: pathBinding) {
            dynamicFeed.dynamicDetailDestinations(
                path: pathBinding, api: api,
                preloadedOriginalDetails: [Self.originalDetailItem.idStr: Self.originalDetailItem])
        }
    }
    private var dynamicFeed: some View {
        ScrollView {
            VStack(spacing: 0) {
                Button("打开 UP 个人页") { activeNavigationPath.wrappedValue.append(Self.uploaderOwner) }
                    .accessibilityIdentifier("fixture.dynamic.openUploader").padding(.vertical, 16)
                Divider()
                ForEach(Self.items) { item in
                    DynamicFeedCard(item: item, api: api).padding(.vertical, 16)
                    Divider()
                }
            }
        }.accessibilityIdentifier("dynamic.feed.scroll").nativeTopScrollEdgeEffect()
    }
    private var activeNavigationPath: Binding<NavigationPath> { navigationPathBinding(for: selectedTab) }
    private func navigationPathBinding(for tab: AppTab) -> Binding<NavigationPath> {
        Binding(get: { paths[tab, default: NavigationPath()] }, set: { paths[tab] = $0 })
    }
    private static let uploaderOwner = VideoOwner(mid: 1001, name: "动态测试用户", face: nil)
    private static let items = [imageItem, pureTextItem, forwardItem]
    private static func makeFixtureItem(
        id: String, type: String, mid: Int, name: String, face: String, pubTime: String, text: String, comments: Int,
        forwards: Int, likes: Int, major: [String: Any]? = nil, orig: [String: Any]? = nil
    ) -> DynamicFeedItem {
        var dynamicModule: [String: Any] = ["desc": ["text": text]]
        if let major { dynamicModule["major"] = major }
        var root: [String: Any] = [
            "id_str": id, "type": type, "basic": ["comment_id_str": id, "comment_type": 17],
            "modules": [
                "module_author": ["mid": mid, "name": name, "face": face, "pub_time": pubTime],
                "module_dynamic": dynamicModule,
                "module_stat": [
                    "comment": ["count": comments], "forward": ["count": forwards],
                    "like": ["count": likes, "status": false],
                ],
            ],
        ]
        if let orig { root["orig"] = orig }
        return FixtureSupport.decodeObject(root)
    }
    private static let imageItem: DynamicFeedItem = {
        let drawItems = (1...8).map { index -> [String: Any] in
            let suffix = index == 1 ? "" : "-\(index)"
            return ["src": "https://example.com/dynamic-image\(suffix).jpg", "width": 1200, "height": 800]
        }
        return makeFixtureItem(
            id: "123456789", type: "DYNAMIC_TYPE_DRAW", mid: 1001, name: "动态测试用户",
            face: "https://example.com/avatar.jpg", pubTime: "刚刚", text: "图文动态测试内容", comments: 2, forwards: 1, likes: 3,
            major: ["draw": ["items": drawItems]])
    }()
    private static let pureTextItem = makeFixtureItem(
        id: "223456789", type: "DYNAMIC_TYPE_WORD", mid: 1002, name: "纯文本测试用户",
        face: "https://example.com/avatar-2.jpg", pubTime: "1分钟前", text: "纯文本动态测试内容", comments: 4, forwards: 0, likes: 5
    )
    private static let forwardItem = makeFixtureItem(
        id: "323456789", type: "DYNAMIC_TYPE_FORWARD", mid: 1003, name: "转发测试用户",
        face: "https://example.com/avatar-3.jpg", pubTime: "2分钟前", text: "转发动态测试内容", comments: 6, forwards: 7, likes: 8,
        orig: [
            "id_str": "423456789", "type": "DYNAMIC_TYPE_WORD", "visible": true,
            "modules": [
                "module_author": ["mid": 1004, "name": "原动态测试用户", "face": "https://example.com/avatar-4.jpg"],
                "module_dynamic": ["desc": ["text": "被转发的原动态内容"]],
            ],
        ])
    private static let originalDetailItem = makeFixtureItem(
        id: "423456789", type: "DYNAMIC_TYPE_WORD", mid: 1004, name: "原动态测试用户",
        face: "https://example.com/avatar-4.jpg", pubTime: "3分钟前", text: "被转发的原动态内容", comments: 9, forwards: 10,
        likes: 11)
}

private struct UITestDanmakuFixtureView: View {
    let libraryStore: LibraryStore
    @State private var isShowingSettings = false
    @State private var fixturePlaybackTime: TimeInterval = 0
    @StateObject private var store = VideoDetailDanmakuSettingsRenderStore()
    private let fixtureSettings = DanmakuSettings(
        loadFactor: 1.0, hidesInPortrait: false,
        danmakuKit: DanmakuKitRenderSettings(displayArea: .full, fontScale: 1.0, fontWeight: .semibold, opacity: 0.95))
    private let fixtureItems = [
        DanmakuItem(id: "fixture-scroll-1", time: 0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "你好 DanmakuKit 🚀"),
        DanmakuItem(id: "fixture-top-1", time: 0.45, mode: 5, fontSize: 23, color: 0x55D6FF, text: "顶部固定 · SDF 字体"),
        DanmakuItem(
            id: "fixture-bottom-1", time: 0.9, mode: 4, fontSize: 23, color: 0xFFE36E, text: "底部固定 · GPU canvas"),
        DanmakuItem(id: "fixture-scroll-2", time: 1.35, mode: 1, fontSize: 25, color: 0xFF8BD1, text: "横竖屏切换保持时间连续"),
        DanmakuItem(
            id: "fixture-scroll-3", time: 2.2, mode: 2, fontSize: 24, color: 0xB7FF8A, text: "emoji 🐶 中文 English"),
    ]
    var body: some View {
        PlaybackDetailPageHost(hidesSystemChrome: .constant(false), background: .black, statusBarStyle: .lightContent) {
            ZStack {
                VStack(spacing: 20) {
                    Text("UI Test Video Detail").accessibilityIdentifier("ui.videoDetail.ready")
                    Text(libraryStore.danmakuSettings.danmakuKit.displayArea.title).accessibilityIdentifier(
                        "ui.videoDetail.danmakuSettings.persistedValue")
                    Button("Open Danmaku Settings") { isShowingSettings = true }.accessibilityIdentifier(
                        "ui.videoDetail.danmakuSettings")
                }.foregroundStyle(.white)
                DanmakuOverlayView(
                    items: fixtureItems, itemsRevision: fixtureItems.count, currentTime: fixturePlaybackTime,
                    isPlaying: true, playbackRate: 1, isEnabled: true, hasPresentedPlayback: true,
                    settings: fixtureSettings, topInset: 48, bottomInset: 72, isLayoutTransitioning: false,
                    playbackClock: nil, onPlaybackTime: nil, clockMode: .standalone
                ).accessibilityIdentifier("ui.videoDetail.danmakuOverlay").allowsHitTesting(false)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.task {
            if UITestFixtureScenario.resetsPersistedState {
                libraryStore.setDanmakuEnabled(true)
                libraryStore.setDanmakuSettings(.default)
            }
            synchronizeRenderStore()
        }.task {
            guard FixtureSupport.hasArg("--danmaku-settings-open") else { return }
            try? await Task.sleep(for: .milliseconds(500))
            isShowingSettings = true
        }.task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                fixturePlaybackTime += 0.05
                if fixturePlaybackTime >= 12 { fixturePlaybackTime = 0 }
            }
        }.onAppear { AppOrientationLock.update(to: .allButUpsideDown, in: nil) }.onDisappear {
            AppOrientationLock.restorePortrait()
        }.sheet(isPresented: $isShowingSettings) {
            DanmakuSettingsSheet(
                store: store,
                toggleDanmaku: {
                    libraryStore.setDanmakuEnabled(!store.isDanmakuEnabled)
                    synchronizeRenderStore()
                },
                updateDanmakuSettings: {
                    libraryStore.setDanmakuSettings($0)
                    synchronizeRenderStore()
                }
            ).presentationDetents([.medium])
        }
    }
    private func synchronizeRenderStore() {
        var snapshot = VideoDetailDanmakuSettingsRenderSnapshot()
        snapshot.isDanmakuEnabled = libraryStore.danmakuEnabled
        snapshot.danmakuSettings = libraryStore.danmakuSettings
        store.update(snapshot)
    }
}

private struct UITestPlayerFixtureView: View {
    @StateObject private var fixture = UITestPlayerFixtureController()
    @State private var isFullscreen = false
    @State private var hidesSystemChrome = false
    @State private var isShowingPlayer = true
    var body: some View {
        PlaybackDetailPageHost(hidesSystemChrome: $hidesSystemChrome, background: .black, statusBarStyle: .lightContent)
        {
            if isShowingPlayer {
                VStack(spacing: 16) {
                    ZStack {
                        BiliPlayerView(
                            viewModel: fixture.player, presentation: isFullscreen ? .fullScreen : .embedded,
                            showsNavigationChrome: false, showsStartupLoadingIndicator: false, pausesOnDisappear: true,
                            isSecondaryControlsPresented: true, embeddedAspectRatio: 16 / 9,
                            ignoresContainerSafeArea: isFullscreen, keepsPlayerSurfaceStable: true,
                            fullscreenMode: isFullscreen ? .landscape(.landscapeRight) : nil,
                            showsRotationTransitionSnapshot: false,
                            onRequestFullscreen: {
                                isFullscreen = true
                                hidesSystemChrome = true
                            },
                            onExitFullscreen: {
                                isFullscreen = false
                                hidesSystemChrome = false
                            })
                    }
                    Text(isFullscreen ? "Fullscreen Player" : "Player Ready").font(.caption2).accessibilityIdentifier(
                        isFullscreen ? "ui.player.fullscreenSurface" : "ui.player.ready")
                    if !isFullscreen {
                        Text(fixture.player.isTerminated ? "terminated" : "active").accessibilityIdentifier(
                            "ui.player.lifecycleState")
                        HStack {
                            Button("Simulate Failure") { fixture.simulateFailure() }.accessibilityIdentifier(
                                "ui.player.simulateFailure")
                            Button("Retry") { fixture.retry() }.accessibilityIdentifier("ui.player.retry")
                            Button("Close Player") { isShowingPlayer = false }.accessibilityIdentifier(
                                "ui.player.close")
                        }
                    }
                }.foregroundStyle(.white)
            } else {
                VStack(spacing: 12) {
                    Text("Player Closed").accessibilityIdentifier("ui.player.navigationReturned")
                    Text(fixture.didSuspendForNavigation ? "suspended" : "pending").accessibilityIdentifier(
                        "ui.player.navigationState")
                }.foregroundStyle(.white)
            }
        }
    }
}

struct UITestHistoryBackFixtureView: View {
    @State private var path = NavigationPath()
    private var mixed: Bool { FixtureSupport.hasArg("--history-mixed") }
    private var duplicate: Bool { FixtureSupport.hasArg("--history-duplicate") }
    var body: some View {
        NavigationStack(path: $path) {
            Button("打开") { if mixed { path.append(Route.searchResults) } else { openVideo(0) } }
                .accessibilityIdentifier("history.fixture.open").navigationTitle(mixed ? "搜索" : "首页")
                .navigationHistoryTitle(mixed ? "搜索" : "首页").navigationDestination(for: Route.self) { route in
                    switch route {
                    case .searchResults:
                        Button("打开 UP 主空间") { path.append(Route.owner) }.accessibilityIdentifier(
                            "history.fixture.owner"
                        ).navigationTitle("搜索结果").navigationHistoryTitle("搜索结果")
                    case .owner:
                        Button("打开视频") { openVideo(0) }.accessibilityIdentifier("history.fixture.video")
                            .navigationTitle("某 UP 主空间").navigationHistoryTitle("某 UP 主空间")
                    case .video(let index, let title):
                        VideoPage(index: index, title: title) { openVideo(index + 1) }.navigationHistoryTitle(title)
                    }
                }
        }.navigationHistoryStack(path: $path, rootTitle: mixed ? "搜索" : "首页")
    }
    private func openVideo(_ index: Int) {
        let title =
            (index == 0 && FixtureSupport.hasArg("--history-long-title"))
            ? String(repeating: "这是一个非常非常长的视频标题完整内容", count: 8)
            : (duplicate && index < 2 ? "同名视频" : "Video \(String(UnicodeScalar(65 + index)!))")
        path.append(Route.video(index, title))
    }
    private enum Route: Hashable {
        case searchResults, owner
        case video(Int, String)
    }
    private struct VideoPage: View {
        let index: Int
        let title: String
        let onNext: () -> Void
        @State private var instanceID = UUID()
        @State private var selection = VideoDetailContentTab.detail
        var body: some View {
            VStack {
                Text(title).accessibilityIdentifier("history.fixture.title")
                Text(instanceID.uuidString).accessibilityIdentifier("history.fixture.instance")
                Text(selection.rawValue).accessibilityIdentifier("history.fixture.selection")
                Button("下一个视频", action: onNext).accessibilityIdentifier("history.fixture.next")
                VideoDetailNativeContentTabView(
                    selection: $selection, layoutWidth: 390, topInset: 0, mountsSecondaryContent: true,
                    onScrollOffsetChange: nil, content: { tab, _ in Text(tab.title) })
            }
        }
    }
}

@MainActor final class UITestPlayerFixtureController: ObservableObject {
    let engine: UITestPlayerRenderingEngine
    let player: PlayerStateViewModel
    @Published private(set) var didSuspendForNavigation = false
    init() {
        let engine = UITestPlayerRenderingEngine()
        self.engine = engine
        self.player = PlayerStateViewModel(
            videoURL: URL(string: "https://ui-test.invalid/video.mp4"), audioURL: nil, title: "UI Test Player",
            referer: "https://ui-test.invalid", durationHint: 120, startupResumePolicy: .immediate, engine: engine)
        engine.onNavigationSuspended = { [weak self] in self?.didSuspendForNavigation = true }
    }
    func simulateFailure() { engine.simulateFailure() }
    func retry() { player.play() }
}

@MainActor final class UITestPlayerRenderingEngine: PlayerRenderingEngine {
    var onNavigationSuspended: (() -> Void)?
    private(set) var hasMedia = true
    private(set) var isPlaying = false
    private(set) var playbackErrorMessage: String?
    var needsMediaRecovery: Bool { false }
    var lastFailureReason: HLSBridgeFailureReason? { nil }
    var supportsPictureInPicture: Bool { false }
    var isPictureInPictureActive: Bool { false }
    var usesNativePlaybackControls: Bool { false }
    var diagnostics: PlayerEngineDiagnostics { .empty }
    var presentationSize: CGSize { CGSize(width: 1920, height: 1080) }
    private(set) var volume: Float = 1
    private(set) var isMuted = false
    var onPlaybackStateChange: (@MainActor (PlayerEnginePlaybackState) -> Void)?
    var onPlaybackIntentChange: (@MainActor (Bool) -> Void)?
    var onLoadingProgressChange: (@MainActor (Double) -> Void)?
    var onFirstFrame: (@MainActor (TimeInterval) -> Void)?
    func attachSurface(_: UIView) {}
    func detachSurface(_: UIView) {}
    func refreshSurfaceLayout() {}
    func recoverSurface() {}
    func setViewModel(_: PlayerStateViewModel?) {}
    func setVideoGravity(_: AVLayerVideoGravity) {}
    func attachNativePlaybackController(_: AVPlayerViewController) {}
    func detachNativePlaybackController(_: AVPlayerViewController) {}
    func prepare(source _: PlayerStreamSource) async throws {
        hasMedia = true
        onPlaybackStateChange?(.ready)
    }
    func play() {
        isPlaying = true
        playbackErrorMessage = nil
        onPlaybackIntentChange?(true)
        onPlaybackStateChange?(.playing)
        onFirstFrame?(0)
    }
    func pause() {
        isPlaying = false
        onPlaybackIntentChange?(false)
        onPlaybackStateChange?(.paused)
    }
    func pauseForNavigation() {
        onNavigationSuspended?()
        pause()
    }
    func stop() {
        isPlaying = false
        onPlaybackIntentChange?(false)
        onPlaybackStateChange?(.idle)
    }
    func setPlaybackRate(_: Double) {}
    func setPreferredPeakBitRate(_: Double?) {}
    func setVolume(_ volume: Float) { self.volume = volume }
    func setMuted(_ isMuted: Bool) { self.isMuted = isMuted }
    func seek(toTime time: TimeInterval) -> TimeInterval? { time }
    func seekToLiveEdge() -> TimeInterval? { nil }
    func seek(toProgress progress: Double, duration: TimeInterval?) -> TimeInterval? { duration.map { progress * $0 } }
    func seek(by interval: TimeInterval, from currentTime: TimeInterval, duration: TimeInterval?) -> TimeInterval? {
        min(max(currentTime + interval, 0), duration ?? .greatestFiniteMagnitude)
    }
    func seekAfterUserScrub(toProgress progress: Double, duration: TimeInterval?) async -> TimeInterval? {
        seek(toProgress: progress, duration: duration)
    }
    func snapshot(durationHint: TimeInterval?) -> PlayerPlaybackSnapshot {
        PlayerPlaybackSnapshot(
            currentTime: 0, duration: durationHint, isPlaying: isPlaying, isSeekable: true, bufferedRanges: [])
    }
    func pictureInPictureContentSource() -> AVPictureInPictureController.ContentSource? { nil }
    func togglePictureInPicture() {}
    func invalidatePictureInPicturePlaybackState() {}
    func simulateFailure() {
        isPlaying = false
        let message = "UI Test Playback Failed"
        playbackErrorMessage = message
        onPlaybackIntentChange?(false)
        onPlaybackStateChange?(.failed(message))
    }
}
#endif

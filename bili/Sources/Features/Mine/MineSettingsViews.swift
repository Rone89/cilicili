import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsRowIconBadge: View {
    nonisolated static let sideLength: CGFloat = 28
    nonisolated static let cornerRadius: CGFloat = 7
    nonisolated static let symbolPointSize: CGFloat = 14
    nonisolated static let backgroundOpacity: Double = 0.13
    nonisolated static let titleSpacing: CGFloat = 13

    let systemImage: String
    let color: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: Self.symbolPointSize, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: Self.sideLength, height: Self.sideLength)
            .background(
                color.opacity(Self.backgroundOpacity),
                in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

struct SettingsNavigationRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let title: String
    let subtitle, systemImage: String
    var iconBackgroundColor: Color? = nil
    var body: some View {
        HStack(spacing: SettingsRowIconBadge.titleSpacing) {
            if let iconBackgroundColor {
                SettingsRowIconBadge(systemImage: systemImage, color: iconBackgroundColor)
            } else {
                Image(systemName: systemImage).font(.system(size: 19, weight: .regular)).symbolRenderingMode(
                    .monochrome
                ).foregroundStyle(appTintColor).frame(width: 30, height: 30).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).appTypography(.settingsRow, fallback: .subheadline.weight(.semibold)).foregroundStyle(
                    .primary)
                if !subtitle.isEmpty {
                    Text(subtitle).appTypography(.settingsSubtitle, fallback: .caption).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

nonisolated enum MineSettingsPresentationPolicy {
    static let minimumControlHeight: CGFloat = 44
    static let showsManualFontSizePreview = true
    static func subtitleLineLimit(isAccessibilitySize: Bool) -> Int {
        isAccessibilitySize ? 2 : 1
    }
}

struct MineSettingsInfoTip: View {
    static let hitTargetSide: CGFloat = MineSettingsPresentationPolicy.minimumControlHeight
    let text: String
    var subject: String? = nil
    @State private var isPresented = false
    static func accessibilityLabel(subject: String?, text: String) -> String {
        let trimmedSubject = subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (trimmedSubject.isEmpty ? "说明：" : "\(trimmedSubject)的说明：") + text
    }
    var body: some View {
        let expansion = max((Self.hitTargetSide - 28) / 2, 0)
        Button {
            Haptics.light()
            isPresented = true
        } label: {
            Image(systemName: "questionmark.circle").font(.system(size: 15, weight: .regular)).foregroundStyle(
                .secondary
            ).frame(width: 28, height: 28).padding(expansion).contentShape(Rectangle()).padding(-expansion)
        }.buttonStyle(.borderless).accessibilityLabel(Self.accessibilityLabel(subject: subject, text: text))
            .accessibilityIdentifier("mine.settings.infoTip").popover(isPresented: $isPresented) {
                MineSettingsInfoBubble(text: text).presentationCompactAdaptation(.popover)
            }
    }
}

struct MineSettingsInfoBubble: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let text: String
    static let baseFontSize: CGFloat = 14
    static let maxTextWidth: CGFloat = 280
    static let horizontalPadding: CGFloat = 14
    static let verticalPadding: CGFloat = 12
    static func resolvedFont(for contentSizeCategory: UIContentSizeCategory = .large) -> UIFont {
        let base = UIFont.systemFont(ofSize: baseFontSize)
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        return UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: base, compatibleWith: traits)
    }
    static func textWidth(
        for text: String, contentSizeCategory: UIContentSizeCategory = .large, maxWidth: CGFloat = maxTextWidth
    ) -> CGFloat {
        let font = resolvedFont(for: contentSizeCategory)
        let measured = (text as NSString).boundingRect(
            with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
        ).width
        return min(maxWidth, max(1, ceil(measured) + 1))
    }
    var body: some View {
        let category = dynamicTypeSize.uiContentSizeCategory
        Text(text).font(Font(Self.resolvedFont(for: category))).foregroundStyle(.primary).multilineTextAlignment(
            .leading
        ).fixedSize(horizontal: false, vertical: true).frame(
            width: Self.textWidth(for: text, contentSizeCategory: category), alignment: .leading
        ).padding(.horizontal, Self.horizontalPadding).padding(.vertical, Self.verticalPadding)
    }
}

struct MineSettingsLabel: View {
    let title: String
    let info: String?
    init(_ title: String, systemImage _: String = "", info: String? = nil) {
        self.title = title
        self.info = info
    }
    var body: some View {
        if let info, !info.isEmpty {
            HStack(spacing: 0) {
                Text(title)
                MineSettingsInfoTip(text: info, subject: title)
            }
        } else {
            Text(title)
        }
    }
}

struct MineSettingsSectionHeader: View {
    let title: String
    let info: String?
    init(_ title: String, info: String? = nil) {
        self.title = title
        self.info = info
    }
    var body: some View {
        if let info, !info.isEmpty {
            HStack(spacing: 0) {
                Text(title)
                MineSettingsInfoTip(text: info, subject: title).textCase(nil)
            }
        } else {
            Text(title)
        }
    }
}

struct MineSettingsToggle: View {
    let title: String
    let info: String?
    @Binding var isOn: Bool
    init(_ title: String, info: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.info = info
        self._isOn = isOn
    }
    init(
        _ title: String, info: String? = nil, get: @escaping @MainActor () -> Bool,
        set: @escaping @MainActor (Bool) -> Void
    ) {
        self.init(title, info: info, isOn: Binding(get: get, set: set))
    }
    var body: some View { Toggle(isOn: $isOn) { MineSettingsLabel(title, info: info) } }
}

struct MineSettingsMenuPicker<SelectionValue: Hashable, Content: View>: View {
    let title: String
    let info: String?
    @Binding var selection: SelectionValue
    @ViewBuilder let content: () -> Content
    init(
        _ title: String, info: String? = nil, get: @escaping @MainActor () -> SelectionValue,
        set: @escaping @MainActor (SelectionValue) -> Void, @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.info = info
        self._selection = Binding(get: get, set: set)
        self.content = content
    }
    var body: some View {
        Picker(selection: $selection, content: content) { MineSettingsLabel(title, info: info) }.pickerStyle(.menu)
    }
}

extension View {
    func mineSettingsFormChrome(title: String? = nil, tint: Color) -> some View {
        Group {
            if let title {
                self.navigationTitle(title)
            } else {
                self
            }
        }.navigationBarTitleDisplayMode(.inline).tint(tint).formStyle(.grouped).standardPageHorizontalContentMargins()
            .nativeTopScrollEdgeEffect()
    }
}

struct PlainSettingsNavigationRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title, subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).appTypography(.settingsRow, fallback: .subheadline.weight(.semibold)).foregroundStyle(.primary)
            Text(subtitle).appTypography(.settingsSubtitle, fallback: .caption).monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(MineSettingsPresentationPolicy.subtitleLineLimit(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize))
        }
    }
}

struct MinePlaybackPreferenceChip: View {
    let title: String
    init(title: String, systemImage _: String = "") { self.title = title }
    var body: some View {
        Text(title).appTypography(.badge, fallback: .caption2.weight(.semibold)).monospacedDigit().lineLimit(1)
            .foregroundStyle(.primary).padding(.horizontal, 9).padding(.vertical, 5).background(
                Color(uiColor: .tertiarySystemFill), in: Capsule()
            ).overlay { Capsule().stroke(Color(uiColor: .separator).opacity(0.16), lineWidth: 0.5) }
    }
}

struct MineInterfaceSettingsView: View {
    let libraryStore: LibraryStore
    var body: some View {
        Form { MineDisplaySettingsSection(libraryStore: libraryStore) }.mineSettingsFormChrome(
            title: "显示与界面", tint: libraryStore.appTintColor)
    }
}

struct MineHomeAndSearchSettingsView: View {
    let libraryStore: LibraryStore
    var body: some View {
        Form {
            MineHomeSettingsSection(libraryStore: libraryStore)
            Section("搜索") {
                MineSettingsToggle(
                    "显示热门搜索", get: { libraryStore.showsHotSearches }, set: { libraryStore.setShowsHotSearches($0) })
            }
        }.mineSettingsFormChrome(title: "首页与搜索", tint: libraryStore.appTintColor)
    }
}

struct MineDetailAndCommentSettingsView: View {
    let libraryStore: LibraryStore
    var body: some View {
        Form { MineDetailAndCommentSettingsSection(libraryStore: libraryStore) }.mineSettingsFormChrome(
            title: "详情页与评论", tint: libraryStore.appTintColor)
    }
}

nonisolated enum MineSettingsVisibilityPolicy {
    static func showsDuoAxisSection(isDuoUnfolded: Bool, isDuoFolded: Bool, showsDeveloperEntries: Bool) -> Bool {
        isDuoUnfolded || isDuoFolded || showsDeveloperEntries
    }
    static func showsPadGridColumnDensityPicker(isPadIdiom: Bool) -> Bool {
        isPadIdiom
    }
}

struct MineDisplaySettingsSection: View {
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @Environment(\.isDuoFoldedCoverDisplay) private var isDuoFoldedCoverDisplay
    @AppStorage(PlaybackDeveloperMenuPolicy.showsPlayerDebugEntriesKey) private var showsDeveloperDebugEntries = false
    let libraryStore: LibraryStore
    var body: some View {
        Section("外观与主题") {
            MineSettingsMenuPicker(
                "外观", get: { libraryStore.appearanceMode }, set: { libraryStore.setAppearanceMode($0) }
            ) { ForEach(AppAppearanceMode.allCases) { mode in Text(mode.title).tag(mode) } }.tint(
                libraryStore.appTintColor)
            MineAppIconControl(libraryStore: libraryStore)
            MineThemeColorControl(libraryStore: libraryStore)
        }
        Section("文字与画质") {
            MineSettingsToggle(
                "使用系统字号", info: "关闭后可固定整个 App 的字号，不再随系统文字大小变化。", get: { libraryStore.followsSystemFontSize },
                set: { libraryStore.setFollowsSystemFontSize($0) })
            if !libraryStore.followsSystemFontSize {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        MineSettingsLabel("固定 App 字号")
                        Spacer(minLength: 8)
                        Text(libraryStore.manualFontSize.title).font(.caption.monospacedDigit()).foregroundStyle(
                            .secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(libraryStore.manualFontSize.rawValue) },
                            set: { value in
                                if let size = AppManualFontSize(rawValue: Int(value.rounded())) {
                                    libraryStore.setManualFontSize(size)
                                }
                            }), in: 0...Double(AppManualFontSize.allCases.count - 1), step: 1
                    ) {
                        Text("固定 App 字号")
                    } minimumValueLabel: {
                        Text("A").font(.caption2)
                    } maximumValueLabel: {
                        Text("A").font(.title3)
                    }.tint(libraryStore.appTintColor).accessibilityValue(libraryStore.manualFontSize.title)
                        .sensoryFeedback(.selection, trigger: libraryStore.manualFontSize)
                    if MineSettingsPresentationPolicy.showsManualFontSizePreview {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("示例视频标题 · iOS 27 与 Liquid Glass 流畅度实测")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Text("UP主示例 · 48.2万观看 · 14:28")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text("拖动滑块即可实时预览视频标题、元信息与评论正文大小。")
                                .font(.footnote)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(
                            Color(uiColor: .tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .environment(
                            \.dynamicTypeSize,
                            DynamicTypeSize(libraryStore.manualFontSize.contentSizeCategory) ?? .large
                        )
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("字号预览：当前为\(libraryStore.manualFontSize.title)")
                        .accessibilityIdentifier("settings.display.manualFontSize.preview")
                    }
                }
            }
            MineSettingsMenuPicker(
                "图片清晰度", info: libraryStore.remoteImageClarityPreset.detail,
                get: { libraryStore.remoteImageClarityPreset }, set: { libraryStore.setRemoteImageClarityPreset($0) }
            ) { ForEach(RemoteImageClarityPreset.allCases) { preset in Text(preset.title).tag(preset) } }
        }
        Section("导航与刷新") {
            MineSettingsToggle(
                "显示底部 Tab 文字", info: "默认仅显示图标；开启后会在底部 TabBar 图标下方显示页面名称。",
                get: { libraryStore.showsTabBarLabels },
                set: { libraryStore.setShowsTabBarLabels($0) }
            ).accessibilityIdentifier("settings.display.showsTabBarLabels")
            MineSettingsToggle(
                "滚动时最小化 TabBar", info: "关闭后底部 TabBar 会始终保持完整高度。", get: { libraryStore.minimizesTabBarOnScroll },
                set: { libraryStore.setMinimizesTabBarOnScroll($0) })
            MineSettingsToggle(
                "底部边缘模糊",
                info: "默认关闭，让内容直接穿过 Liquid Glass 底栏更清透；开启后在所有支持底部渐进模糊的页面启用 Soft 柔和雾化。",
                get: { libraryStore.bottomScrollEdgeBlurEnabled },
                set: { libraryStore.setBottomScrollEdgeBlurEnabled($0) }
            ).accessibilityIdentifier("settings.display.bottomScrollEdgeBlurEnabled")
            NavigationLink {
                RootTabSettingsView(libraryStore: libraryStore).bottomBarBackButton()
            } label: {
                let tabs = libraryStore.visibleRootTabs
                let hiddenByPortraitStream = RootDefaultPortraitStreamTabPolicy.hidesRootTabBar(
                    storedVisibleTabs: tabs,
                    defaultHomePage: libraryStore.defaultHomePageOption,
                    visibleHomeOptions: libraryStore.visibleHomePageOptions,
                    isPhoneIdiom: UIDevice.current.userInterfaceIdiom == .phone)
                let summary =
                    hiddenByPortraitStream
                    ? "默认页为「视频流」时已自动隐藏（左上角菜单切换）"
                    : "\(tabs.map(\.title).joined(separator: "、"))（\(tabs.count)/\(AppTab.maxVisibleTabCount)）"
                PlainSettingsNavigationRow(title: "底部 Tab 显示", subtitle: summary)
            }.accessibilityIdentifier("settings.rootTabs.entry")
            MineSettingsToggle(
                "强制 120Hz 滚动", info: "在支持高刷新率的 iPhone 上锁定 120Hz 滚动，可能增加耗电。",
                get: { libraryStore.force120HzScrollingEnabled },
                set: { libraryStore.setForce120HzScrollingEnabled($0) })
        }
        if MineSettingsVisibilityPolicy.showsDuoAxisSection(
            isDuoUnfolded: isDuoUnfoldedInnerDisplay, isDuoFolded: isDuoFoldedCoverDisplay,
            showsDeveloperEntries: showsDeveloperDebugEntries)
        {
            Section {
                MineSettingsMenuPicker(
                    "TabBar 与工具栏方向",
                    get: { libraryStore.duoBarAxis },
                    set: { libraryStore.setDuoBarAxis($0) }
                ) {
                    ForEach(DuoBarAxisPreference.allCases) { axis in Text(axis.title).tag(axis) }
                }.accessibilityIdentifier("settings.display.duoBarAxis")
                if libraryStore.duoBarAxis == .vertical {
                    MineSettingsToggle(
                        "隐藏视频页工具栏发弹幕按钮",
                        get: { libraryStore.hidesDuoVerticalRailDanmakuButton },
                        set: { libraryStore.setHidesDuoVerticalRailDanmakuButton($0) }
                    ).accessibilityIdentifier("settings.display.hidesDuoVerticalRailDanmakuButton")
                }
            } header: {
                Text("折叠屏栏位（iPhone Duo）")
            } footer: {
                if libraryStore.duoBarAxis == .vertical {
                    Text("开启“隐藏视频页工具栏发弹幕按钮”后，外屏与内屏横屏视频播放页右侧竖栏将不再显示发送弹幕按钮；隐藏后仍可使用视频控件中的发送弹幕按钮。")
                } else {
                    Text("统一控制 iPhone Duo 外屏与展开内屏横屏的 TabBar 及工具栏方向；内屏竖屏由系统固定采用底部横向栏。")
                }
            }
        }
    }
}

nonisolated enum SettingsResetStatePolicy {
    static func canResetRootTabs(_ visibleTabs: [AppTab]) -> Bool {
        visibleTabs != AppTab.defaultVisibleTabs
    }
    static func canResetDynamicFeedTabs(_ visibleKinds: [DynamicFeedKind]) -> Bool {
        visibleKinds != DynamicFeedKind.defaultOrder
    }
    static func canResetDynamicFeedLayouts(_ visibleModes: [DynamicFeedLayoutMode]) -> Bool {
        visibleModes != DynamicFeedLayoutMode.defaultOrder
    }
    static func canReorderDynamicFeedTabs(_ visibleKinds: [DynamicFeedKind]) -> Bool {
        visibleKinds.count >= 2
    }
    static func canResetHomePageCustomization(
        visibleOptions: [HomePageOption], defaultPage: HomePageOption
    ) -> Bool {
        visibleOptions != HomePageOption.defaultOrder || defaultPage != HomePageOption.defaultDefaultPage
    }
    static func canReorderHomePageOptions(_ visibleOptions: [HomePageOption]) -> Bool {
        visibleOptions.count >= 2
    }
}

struct RootTabSettingsView: View {
    let libraryStore: LibraryStore
    @Environment(\.editMode) private var editMode
    private var visibleTabs: [AppTab] { libraryStore.visibleRootTabs }
    private var reorderableVisibleTabs: [AppTab] { visibleTabs.filter(\.canReorderInRootTabBar) }
    private var hiddenTabs: [AppTab] { AppTab.configurableTabs.filter { !visibleTabs.contains($0) } }
    private var isAtTabLimit: Bool { visibleTabs.count >= AppTab.maxVisibleTabCount }
    private var isEditing: Bool { editMode?.wrappedValue.isEditing == true }
    var body: some View {
        Form {
            Section {
                ForEach(reorderableVisibleTabs) { tab in
                    if isEditing {
                        SwiftUI.Label(tab.settingsTitle, systemImage: tab.systemImage)
                            .accessibilityIdentifier("settings.rootTabs.row.\(tab.rawValue)")
                    } else {
                        Toggle(isOn: visibilityBinding(tab)) {
                            SwiftUI.Label(tab.settingsTitle, systemImage: tab.systemImage)
                        }
                        .disabled(visibleTabs.count <= 1)
                        .accessibilityIdentifier("settings.rootTabs.\(tab.rawValue)")
                    }
                }.onMove(perform: libraryStore.moveReorderableRootTabs)
                if visibleTabs.contains(.search) {
                    if isEditing {
                        HStack(spacing: 12) {
                            SwiftUI.Label(AppTab.search.settingsTitle, systemImage: AppTab.search.systemImage)
                            Spacer(minLength: 8)
                            Text("右侧独立搜索").font(.caption).foregroundStyle(.secondary)
                        }.accessibilityIdentifier("settings.rootTabs.row.search")
                    } else {
                        Toggle(isOn: visibilityBinding(.search)) {
                            SwiftUI.Label(AppTab.search.settingsTitle, systemImage: AppTab.search.systemImage)
                        }
                        .disabled(visibleTabs.count <= 1)
                        .accessibilityIdentifier("settings.rootTabs.search")
                    }
                }
            } header: {
                MineSettingsSectionHeader(
                    "已显示（\(visibleTabs.count)/\(AppTab.maxVisibleTabCount)）",
                    info: "底部 TabBar 至少保留 1 个、最多显示 \(AppTab.maxVisibleTabCount) 个页面，启动应用时默认打开首位页面。点右上角「编辑」可拖动调整顺序；搜索开启时固定在右侧独立搜索位。"
                )
            }
            if !hiddenTabs.isEmpty {
                Section {
                    ForEach(hiddenTabs) { tab in
                        Toggle(isOn: visibilityBinding(tab)) {
                            SwiftUI.Label(tab.settingsTitle, systemImage: tab.systemImage)
                        }.disabled(isAtTabLimit).accessibilityIdentifier("settings.rootTabs.\(tab.rawValue)")
                    }
                } header: {
                    MineSettingsSectionHeader(
                        "可添加的一级页面",
                        info: isAtTabLimit
                            ? "已达到底部 TabBar 最多 \(AppTab.maxVisibleTabCount) 个页面的上限，请先关闭上方任意页面后再开启新页面。"
                            : "开启后会添加到下方 TabBar；未显示的默认页面可从首页或首位页面左上角菜单进入，账号收藏、消息、稍后再看与观看记录也可从「我的」进入。"
                    )
                }
            }
            Section {
                Button("恢复默认") {
                    libraryStore.resetVisibleRootTabs()
                    Haptics.light()
                    AccessibilityNotification.Announcement("已恢复默认底部 Tab").post()
                }.disabled(!SettingsResetStatePolicy.canResetRootTabs(visibleTabs))
                    .accessibilityIdentifier("settings.rootTabs.reset")
            }
        }.labelStyle(.titleAndIcon).mineSettingsFormChrome(title: "底部 Tab 显示", tint: libraryStore.appTintColor)
            .navigationHistoryTitle("底部 Tab 显示").toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton().tint(.primary).foregroundStyle(.primary).disabled(reorderableVisibleTabs.count < 2)
                        .accessibilityIdentifier("settings.rootTabs.edit")
                }
            }
    }
    private func visibilityBinding(_ tab: AppTab) -> Binding<Bool> {
        Binding(get: { visibleTabs.contains(tab) }, set: { libraryStore.setRootTab(tab, isVisible: $0) })
    }
}

struct MineDetailAndCommentSettingsSection: View {
    let libraryStore: LibraryStore
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey) private var commentLongPressActionsEnabled =
        false
    var body: some View {
        Section("视频详情页") {
            MineSettingsMenuPicker(
                "操作按钮样式", info: "影响详情页与动态中的操作按钮，默认推荐使用普通样式，也可切换液态玻璃（自动适配系统降低透明度）。",
                get: { libraryStore.videoDetailActionButtonStyle },
                set: { libraryStore.setVideoDetailActionButtonStyle($0) }
            ) { ForEach(VideoDetailActionButtonStyle.allCases) { style in Text(style.title).tag(style) } }
            MineSettingsToggle(
                "显示互动数量",
                info: "开启后，视频播放页的点赞、投币、收藏按钮与视频流底栏的点赞、评论、投币、收藏按钮均展示互动数量（1000 以下显示具体数值，1000 以上按 1k、100k、1m 格式展示；视频流中数据为 0 时也会显示 0）。",
                get: { libraryStore.showsVideoDetailActionCounts },
                set: { libraryStore.setShowsVideoDetailActionCounts($0) }
            ).accessibilityIdentifier("settings.display.showsVideoDetailActionCounts")
            MineSettingsToggle(
                "显示视频标签",
                info: "开启后，在视频简介展开区显示视频、话题与音乐标签；点击可搜索或打开链接，长按可复制纯净标签名。",
                get: { libraryStore.showsVideoDetailTags },
                set: { libraryStore.setShowsVideoDetailTags($0) }
            ).accessibilityIdentifier("settings.display.showsVideoDetailTags")
            MineSettingsToggle(
                "默认展开视频页简介", info: "开启后，视频详情页始终展示完整标题与简介，不提供折叠功能。",
                get: { libraryStore.videoDetailDefaultExpandDescriptionEnabled },
                set: { libraryStore.setVideoDetailDefaultExpandDescriptionEnabled($0) }
            ).accessibilityIdentifier("settings.display.videoDetailDefaultExpandDescription")
            MineSettingsToggle(
                "左右滑切换简介和评论", info: "开启后，在视频详情页内容区可左右滑动切换简介与评论，且仅默认打开的首页签支持全局右滑返回。",
                get: { libraryStore.videoDetailSwipeTabSwitchEnabled },
                set: { libraryStore.setVideoDetailSwipeTabSwitchEnabled($0) }
            ).accessibilityIdentifier("settings.display.videoDetailSwipeTabSwitch")
            MineSettingsToggle(
                "竖屏视频默认 16:9 窗口",
                info: "开启后，竖屏视频进入时默认仅显示顶部 16:9 画面区域；在顶部下拉可放大视频窗口，上拉最小收缩至顶部 16:9 区域。",
                get: { libraryStore.videoDetailPortraitDefaultStandardAspectEnabled },
                set: { libraryStore.setVideoDetailPortraitDefaultStandardAspectEnabled($0) }
            ).accessibilityIdentifier("settings.display.videoDetailPortraitDefaultStandardAspect")
            MineSettingsToggle(
                "竖屏直播默认 16:9 窗口",
                info: "开启后，除 iPhone Duo 内屏横屏与 iPad 横屏分栏外，竖屏直播进入时默认仅显示顶部 16:9 画面区域；下拉可扩大视频窗口，上拉最小收缩至顶部 16:9 区域。",
                get: { libraryStore.liveRoomPortraitDefaultStandardAspectEnabled },
                set: { libraryStore.setLiveRoomPortraitDefaultStandardAspectEnabled($0) }
            ).accessibilityIdentifier("settings.display.liveRoomPortraitDefaultStandardAspect")
            MineSettingsMenuPicker(
                "进入视频页默认打开", info: "选择进入视频播放页时默认展示简介页还是评论页；默认打开评论页时，左滑切换简介页、右滑触发系统返回。",
                get: { libraryStore.videoDetailDefaultContentTab },
                set: { libraryStore.setVideoDetailDefaultContentTab($0) }
            ) { ForEach(VideoDetailContentTab.allCases) { tab in Text(tab.pickerTitle).tag(tab) } }
            .accessibilityIdentifier("settings.display.videoDetailDefaultContentTab")
        }
        Section("评论区") {
            MineSettingsToggle(
                "长按评论显示操作", info: "开启后，轻点评论不会打开输入框；长按可选择复制、回复、举报等操作。", isOn: $commentLongPressActionsEnabled)
            MineSettingsMenuPicker(
                "评论默认排序", get: { libraryStore.defaultCommentSort }, set: { libraryStore.setDefaultCommentSort($0) }
            ) { ForEach(CommentSort.allCases) { sort in Text(sort.title).tag(sort) } }
            MineSettingsMenuPicker(
                "楼中楼默认排序", get: { libraryStore.defaultCommentReplySort },
                set: { libraryStore.setDefaultCommentReplySort($0) }
            ) { ForEach(CommentSort.allCases) { sort in Text(sort.title).tag(sort) } }
            MineSettingsMenuPicker(
                "评论正文折叠行数", get: { libraryStore.commentBodyCollapseLineLimit },
                set: { libraryStore.setCommentBodyCollapseLineLimit($0) }
            ) {
                ForEach(LibraryStore.supportedCommentCollapseLineLimits, id: \.self) { limit in
                    Text(limit == 0 ? "不折叠" : "\(limit) 行").tag(limit)
                }
            }
            MineSettingsMenuPicker(
                "评论默认展示回复数", info: "控制主评论下方默认直接展示的前几条回复（1～3 条）；当回复全部展示时自动隐藏「共 xx 条回复」。",
                get: { libraryStore.commentInlineReplyExpandThreshold },
                set: { libraryStore.setCommentInlineReplyExpandThreshold($0) }
            ) {
                ForEach(LibraryStore.supportedCommentInlineReplyExpandThresholds, id: \.self) { threshold in
                    Text("前 \(threshold) 条").tag(threshold)
                }
            }.accessibilityIdentifier("settings.display.commentInlineReplyExpandThreshold")
            MineSettingsMenuPicker(
                "评论弹窗默认查看方式", info: "选择打开楼中楼评论弹窗时默认使用树状对话视图还是线性平铺视图。",
                get: { libraryStore.defaultCommentReplySheetViewMode },
                set: { libraryStore.setDefaultCommentReplySheetViewMode($0) }
            ) { ForEach(CommentReplySheetViewMode.allCases) { mode in Text(mode.title).tag(mode) } }
            .accessibilityIdentifier("settings.display.commentReplySheetDefaultViewMode")
        }
    }
}

nonisolated enum ThemeColorSettingsPolicy {
    static func swatchColumnCount(isAccessibilitySize: Bool) -> Int {
        isAccessibilitySize ? 2 : 4
    }
    static func hexValidationError(draft: String) -> String? {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return AppThemeTintColor.normalizedHex(trimmed) == nil
            ? "请输入 6 位十六进制色值，例如 \(AppThemeTintColor.defaultHex)" : nil
    }
    static func isDefaultColor(currentHex: String) -> Bool {
        currentHex.caseInsensitiveCompare(AppThemeTintColor.defaultHex) == .orderedSame
    }
}

private struct MineAppIconControl: View {
    let libraryStore: LibraryStore
    @Environment(\.colorScheme) private var colorScheme

    private let styleColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MineSettingsLabel("应用图标")

            LazyVGrid(columns: styleColumns, alignment: .center, spacing: 12) {
                ForEach(AppIconStyle.allCases) { style in
                    iconStyleOption(style)
                }
            }
            .sensoryFeedback(.selection, trigger: libraryStore.appIconStyle)

            Text("图标将自动跟随系统浅色、深色与着色模式切换。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private func iconStyleOption(_ style: AppIconStyle) -> some View {
        let isSelected = libraryStore.appIconStyle == style
        return Button {
            libraryStore.setAppIconStyle(style)
        } label: {
            Image(style.previewAssetName(isDark: colorScheme == .dark))
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(Color(.separator).opacity(0.32), lineWidth: 0.75)
                }
                .padding(3)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(libraryStore.appTintColor, lineWidth: 2.2)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, libraryStore.appTintColor)
                            .offset(x: 2, y: 2)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 68)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(style.title)应用图标")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("settings.appIcon.style.\(style.rawValue)")
    }
}

private struct MineThemeColorControl: View {
    let libraryStore: LibraryStore
    @State private var selectionMode: ThemeColorSelectionMode = .tone
    @State private var tintHexDraft = ""
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let swatchPresets = AppThemeTintColor.tonePresets
    private var swatchColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 10),
            count: ThemeColorSettingsPolicy.swatchColumnCount(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize))
    }
    private var hexValidationError: String? {
        ThemeColorSettingsPolicy.hexValidationError(draft: tintHexDraft)
    }
    private var isDefaultColor: Bool {
        ThemeColorSettingsPolicy.isDefaultColor(currentHex: libraryStore.appTintColorHex)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MineSettingsLabel("主色调", info: "影响 App 选中状态、系统控件高亮和首页轻点刷新颜色。")
            Picker("选择方式", selection: $selectionMode) {
                ForEach(ThemeColorSelectionMode.allCases) { mode in Text(mode.title).tag(mode) }
            }.pickerStyle(.segmented)
            switch selectionMode {
            case .tone:
                LazyVGrid(columns: swatchColumns, spacing: 12) {
                    ForEach(swatchPresets) { preset in
                        let isSelected = libraryStore.appTintColorHex == preset.hex
                        Button {
                            libraryStore.setAppTintColorHex(preset.hex)
                            tintHexDraft = libraryStore.appTintColorHex
                        } label: {
                            VStack(spacing: 4) {
                                colorSwatch(preset, isSelected: isSelected)
                                Text(preset.name).font(.caption2.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                                    .multilineTextAlignment(.center).lineLimit(2)
                            }.frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("主题色 \(preset.name)").accessibilityAddTraits(
                            isSelected ? .isSelected : [])
                    }
                }.frame(maxWidth: .infinity).sensoryFeedback(.selection, trigger: libraryStore.appTintColorHex)
            case .palette:
                VStack(alignment: .leading, spacing: 10) {
                    ColorPicker(
                        selection: Binding(
                            get: { libraryStore.appTintColor },
                            set: { color in
                                libraryStore.setAppTintColor(color)
                                tintHexDraft = libraryStore.appTintColorHex
                            }), supportsOpacity: false
                    ) { MineSettingsLabel("直接从色板选") }
                    HStack(spacing: 10) {
                        TextField(AppThemeTintColor.defaultHex, text: $tintHexDraft).font(.body.monospaced())
                            .textInputAutocapitalization(.characters).autocorrectionDisabled().keyboardType(
                                .asciiCapable
                            ).submitLabel(.done).onSubmit(commitDraftHex)
                        Button(action: commitDraftHex) {
                            MineSettingsLabel("应用")
                                .padding(.horizontal, 8)
                                .frame(minHeight: MineSettingsPresentationPolicy.minimumControlHeight)
                                .contentShape(Rectangle())
                        }.disabled(
                            AppThemeTintColor.normalizedHex(tintHexDraft) == nil
                        ).buttonStyle(.borderless)
                    }
                    if let hexValidationError {
                        Label(hexValidationError, systemImage: "exclamationmark.circle.fill").font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    currentColorSummary
                    resetDefaultColorButton
                }
            } else {
                HStack(spacing: 10) {
                    currentColorSummary
                    Spacer(minLength: 0)
                    resetDefaultColorButton
                }
            }
        }.onAppear {
            tintHexDraft = libraryStore.appTintColorHex
            selectionMode = swatchPresets.contains { $0.hex == libraryStore.appTintColorHex } ? .tone : .palette
        }.onChange(of: libraryStore.appTintColorHex) { _, hex in tintHexDraft = hex }
            .onChange(of: hexValidationError) { _, error in
                if let error { AccessibilityNotification.Announcement(error).post() }
            }
            .tint(libraryStore.appTintColor)
    }
    private var currentColorSummary: some View {
        HStack(spacing: 8) {
            Circle().fill(libraryStore.appTintColor).frame(width: 18, height: 18).overlay {
                Circle().stroke(Color(.separator).opacity(0.30), lineWidth: 0.8)
            }.accessibilityHidden(true)
            Text(AppThemeTintColor.displayName(for: libraryStore.appTintColorHex)).font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            Text(libraryStore.appTintColorHex).font(.footnote.monospaced()).foregroundStyle(.secondary)
        }
    }
    private var resetDefaultColorButton: some View {
        Button {
            libraryStore.resetAppTintColor()
            tintHexDraft = libraryStore.appTintColorHex
            selectionMode = .tone
            Haptics.light()
            AccessibilityNotification.Announcement("已恢复默认主题色").post()
        } label: {
            Text("恢复默认")
                .padding(.horizontal, 6)
                .frame(minHeight: MineSettingsPresentationPolicy.minimumControlHeight)
                .contentShape(Rectangle())
        }.buttonStyle(.borderless).disabled(isDefaultColor)
    }
    private func commitDraftHex() {
        guard let normalized = AppThemeTintColor.normalizedHex(tintHexDraft) else { return }
        libraryStore.setAppTintColorHex(normalized)
        tintHexDraft = libraryStore.appTintColorHex
        Haptics.light()
    }
    private func colorSwatch(_ preset: AppThemeTintColor.TonePreset, isSelected: Bool) -> some View {
        let swatchColor = AppThemeTintColor.color(for: preset.hex)
        let checkmarkColor = AppThemeTintColor.swatchCheckmarkColor(for: preset.hex)
        return Circle().fill(swatchColor).frame(width: 34, height: 34).overlay {
            if isSelected {
                Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(checkmarkColor)
                    .accessibilityHidden(true)
            }
        }.overlay {
            Circle().stroke(
                isSelected ? swatchColor : Color(.separator).opacity(0.30), lineWidth: isSelected ? 2 : 0.8
            ).padding(isSelected ? -3 : 0)
        }
    }
}

private enum ThemeColorSelectionMode: String, CaseIterable, Identifiable {
    case tone, palette
    var id: Self { self }
    var title: String { self == .tone ? "色调" : "色板" }
}

struct MineHomeSettingsSection: View {
    @Environment(\.restrictsHomeFeedLayoutToAdaptiveGrid) private var restrictsHomeFeedLayoutToAdaptiveGrid
    @EnvironmentObject private var homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore
    @EnvironmentObject private var sessionStore: SessionStore
    let libraryStore: LibraryStore
    var body: some View {
        let availableLayouts = AdaptiveLayoutPolicy.availableHomeFeedLayouts(
            restrictsToAdaptiveGrid: restrictsHomeFeedLayoutToAdaptiveGrid)
        let displayedLayout = AdaptiveLayoutPolicy.effectiveHomeFeedLayout(
            libraryStore.homeFeedLayout, restrictsToAdaptiveGrid: restrictsHomeFeedLayoutToAdaptiveGrid)
        Section("首页") {
            NavigationLink {
                HomeCustomizationSettingsView(libraryStore: libraryStore).bottomBarBackButton()
            } label: {
                let options = libraryStore.visibleHomePageOptions
                let defaultOption = libraryStore.defaultHomePageOption
                let summary = "\(options.map(\.title).joined(separator: "、")) · 默认\(defaultOption.title)"
                PlainSettingsNavigationRow(title: "首页自定义", subtitle: summary)
            }.accessibilityIdentifier("settings.home.customization.entry")
            MineSettingsMenuPicker("首页布局", get: { displayedLayout }, set: { libraryStore.setHomeFeedLayout($0) }) {
                ForEach(availableLayouts) { layout in Text(layout.title).tag(layout) }
            }
            MineSettingsMenuPicker(
                "首页推荐内容来源", info: recommendSourceHint, get: { libraryStore.homeRecommendFeedSourcePreference },
                set: { libraryStore.setHomeRecommendFeedSourcePreference($0) }
            ) { ForEach(HomeRecommendFeedSourcePreference.allCases) { source in Text(source.title).tag(source) } }
            MineSettingsMenuPicker(
                "视频流推荐来源", info: portraitFeedStreamSourceHint,
                get: { libraryStore.portraitFeedStreamSourcePreference },
                set: { libraryStore.setPortraitFeedStreamSourcePreference($0) }
            ) { ForEach(PortraitFeedStreamSourcePreference.allCases) { source in Text(source.title).tag(source) } }
                .accessibilityIdentifier("settings.home.portraitFeedStreamSource")
            MineSettingsMenuPicker(
                "视频播放模式", info: HomeVideoPlaybackMode.settingsInfo,
                get: { libraryStore.homeVideoPlaybackMode }, set: { libraryStore.setHomeVideoPlaybackMode($0) }
            ) { ForEach(HomeVideoPlaybackMode.allCases) { mode in Text(mode.title).tag(mode) } }
                .accessibilityIdentifier("settings.home.videoPlaybackMode")
            MineSettingsMenuPicker(
                "视频封面比例",
                info: "调整首页、搜索、动态、UP 主空间、相关推荐与个人列表的视频封面和加载占位比例。",
                get: { libraryStore.videoCoverAspectRatio },
                set: { libraryStore.setVideoCoverAspectRatio($0) }
            ) {
                ForEach(VideoCoverAspectRatio.allCases) { ratio in Text(ratio.title).tag(ratio) }
            }.accessibilityIdentifier("settings.display.videoCoverAspectRatio")
            if MineSettingsVisibilityPolicy.showsPadGridColumnDensityPicker(
                isPadIdiom: UIDevice.current.userInterfaceIdiom == .pad)
            {
                MineSettingsMenuPicker(
                    "iPad 网格列数",
                    info: "调整 iPad 上首页、直播、动态、搜索发现与 UP 主空间的视频卡片网格列数上限；窄分屏仍会自动适配宽度。",
                    get: { libraryStore.padGridColumnDensity },
                    set: { libraryStore.setPadGridColumnDensity($0) }
                ) {
                    ForEach(PadGridColumnDensity.allCases) { density in Text(density.title).tag(density) }
                }.accessibilityIdentifier("settings.display.padGridColumnDensity")
            }
            MineSettingsToggle(
                "显示视频封面时长", get: { libraryStore.showsVideoCoverDurationBadges },
                set: { libraryStore.setShowsVideoCoverDurationBadges($0) })
            MineSettingsToggle(
                "封面显示播放量", get: { libraryStore.showsVideoCoverStats }, set: { libraryStore.setShowsVideoCoverStats($0) }
            ).accessibilityIdentifier("settings.display.videoCoverStats")
            MineSettingsMenuPicker(
                "下拉刷新灵敏度", info: NativePullRefreshSensitivity.settingsInfo,
                get: { libraryStore.nativePullRefreshSensitivity },
                set: { libraryStore.setNativePullRefreshSensitivity($0) }
            ) {
                ForEach(NativePullRefreshSensitivity.allCases) { sensitivity in
                    Text(sensitivity.title).tag(sensitivity)
                }
            }.accessibilityIdentifier("settings.home.pullRefreshSensitivity")
        }
        Section("每日必看") {
            MineSettingsMenuPicker(
                "推荐风格",
                info: "调整「每日必看」在个人偏好、互动口碑与破圈探索之间的权重分配。",
                get: { libraryStore.dailyPicksRecommendationStyle },
                set: { libraryStore.setDailyPicksRecommendationStyle($0) }
            ) {
                ForEach(DailyPicksRecommendationStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }.accessibilityIdentifier("settings.dailyPicks.style")
            MineSettingsMenuPicker(
                "每个分区推荐条数",
                info: "控制「每日必看」中每个兴趣分区展示的视频条数（2–5 条）。",
                get: { libraryStore.dailyPicksPerRegionCount },
                set: { libraryStore.setDailyPicksPerRegionCount($0) }
            ) {
                ForEach(DailyPicksScoringConfiguration.validItemsPerRegionRange, id: \.self) { count in
                    Text("每区 \(count) 条").tag(count)
                }
            }.accessibilityIdentifier("settings.dailyPicks.itemsPerRegion")
        }
        Section("动态") {
            DynamicFeedDefaultLayoutPicker(libraryStore: libraryStore) {
                MineSettingsLabel("动态页默认样式", info: "每次打开或切回动态页时默认使用的布局（经典列表、瀑布流、等高网格）；页内右上角仍可临时切换。")
            }.accessibilityIdentifier("settings.display.dynamicDefaultLayoutMode")
            NavigationLink {
                DynamicFeedLayoutSettingsView(libraryStore: libraryStore).bottomBarBackButton()
            } label: {
                let modes = libraryStore.visibleDynamicFeedLayoutModes
                let summary = modes.count == 1 ? "仅显示\(modes[0].title)" : modes.map(\.title).joined(separator: "、")
                PlainSettingsNavigationRow(title: "动态页可选样式", subtitle: summary)
            }.accessibilityIdentifier("settings.dynamicFeedLayouts.entry")
            NavigationLink {
                DynamicFeedTabSettingsView(libraryStore: libraryStore).bottomBarBackButton()
            } label: {
                let kinds = libraryStore.visibleDynamicFeedKinds
                let summary = kinds.count == 1 ? "仅显示\(kinds[0].title)" : kinds.map(\.title).joined(separator: "、")
                PlainSettingsNavigationRow(title: "动态页顶部选项", subtitle: summary)
            }.accessibilityIdentifier("settings.dynamicFeedTabs.entry")
        }
    }
    private var recommendSourceHint: String {
        let recommendAccount = sessionStore.credentialSnapshot(
            for: .recommend, multiAccountEnabled: libraryStore.multiAccountEnabled)
        switch libraryStore.homeRecommendFeedSourcePreference {
        case .web:
            return switch recommendAccount.credentialKind {
            case .appQRCodeTV: "当前是扫码登录：按实测，网页端推荐会比 App 端更接近官方。"
            case .appSMS: "当前是短信登录：如果想更像官方 App，可尝试切到 App 端推荐。"
            case .web: "当前是网页登录：网页端推荐更稳定，App 端个性化会较弱。"
            case .unknown: "网页端更稳定；如果 App 端推荐不准，优先保留网页端。"
            }
        case .desktop:
            if libraryStore.guestModeEnabled {
                return "当前是桌面端游客推荐：隐私里的游客推荐模式已开启，不会使用你的账号画像。"
            }
            return "当前是桌面端账号推荐：与官方 Windows 客户端一致（V1 协议，每次 30 条），网页/扫码/短信登录均可稳定使用账号画像。"
        case .app:
            if libraryStore.guestModeEnabled {
                return "当前是 App 端游客推荐：隐私里的游客推荐模式已开启，不会使用你的账号画像。"
            }
            if recommendAccount.accessKey != nil {
                return switch recommendAccount.credentialKind {
                case .appSMS: "当前是 App 端账号推荐 + 短信登录：已带移动端凭证，这是目前最接近官方 App 推荐的组合。"
                case .appQRCodeTV: "当前是 App 端账号推荐 + 扫码登录：已带移动端凭证；如推荐不准，可改用短信登录或切网页端。"
                case .web, .unknown: "当前是 App 端账号推荐：已带移动端凭证，更接近官方客户端推荐。"
                }
            }
            let snapshot = homeRecommendDiagnosticsStore.snapshot
            if snapshot.source == .app, snapshot.status != .idle, snapshot.isLoggedIn, !snapshot.hasAccessKey {
                return "当前是 App 端账号推荐，但缺少移动端 access_key；已自动改用网页端账号推荐，如需原生 App 推荐请用短信/扫码登录。"
            }
            return switch recommendAccount.credentialKind {
            case .appSMS: "当前是 App 端账号推荐 + 短信登录：这是目前最接近官方 App 推荐的组合。"
            case .appQRCodeTV: "当前是 App 端账号推荐 + 扫码登录：扫码凭证偏 TV 端，如推荐不准请改用短信登录或切网页端。"
            case .web: "当前是 App 端账号推荐，但你是网页登录；请求会自动走网页端账号推荐，或改用短信验证码登录以启用原生 App 推荐。"
            case .unknown: "当前是 App 端账号推荐；如推荐不像官方，建议用 App 短信验证码重新登录。"
            }
        }
    }
    private var portraitFeedStreamSourceHint: String {
        if !sessionStore.isLoggedIn {
            return "未登录时视频流默认使用普通推荐内容；登录后将按此处选项切换为官方 Story 流或普通推荐。"
        }
        if libraryStore.guestModeEnabled {
            return "隐私中的游客推荐模式已开启，当前默认使用普通推荐内容；关闭游客推荐后将按此处选项生效。"
        }
        switch libraryStore.portraitFeedStreamSourcePreference {
        case .story:
            return "已登录时视频流优先使用官方 Story 推荐流（/x/v2/feed/index/story），接口异常时自动回退至普通推荐。"
        case .recommend:
            return "已登录时视频流使用与首页一致的普通推荐内容，不再请求 Story 推荐流。"
        }
    }
}

struct HomeCustomizationSettingsView: View {
    let libraryStore: LibraryStore
    @Environment(\.editMode) private var editMode
    private var visibleOptions: [HomePageOption] { libraryStore.visibleHomePageOptions }
    private var hiddenOptions: [HomePageOption] {
        HomePageOption.defaultOrder.filter { !visibleOptions.contains($0) }
    }
    private var visibleBaseCount: Int { visibleOptions.filter(\.isBaseFeedPage).count }
    private var isEditing: Bool { editMode?.wrappedValue.isEditing == true }
    var body: some View {
        Form {
            Section {
                MineSettingsMenuPicker(
                    "默认打开页面",
                    get: { libraryStore.defaultHomePageOption },
                    set: { libraryStore.setDefaultHomePageOption($0) }
                ) {
                    ForEach(visibleOptions) { option in
                        SwiftUI.Label(option.title, systemImage: option.systemImage).tag(option)
                    }
                }.accessibilityIdentifier("settings.homeCustomization.defaultPage")
            } header: {
                MineSettingsSectionHeader(
                    "启动默认页",
                    info: "控制进入首页时默认打开的子页面；当首页位于底部 Tab 首位且设为「视频流」时，竖屏 iPhone 启动后将直接进入视频流，并自动隐藏所有一级页面的底部 TabBar，统一通过左上角菜单切换推荐、每日必看、热门、直播、视频流以及动态、我的、搜索等页面。"
                )
            }
            Section {
                ForEach(visibleOptions) { option in
                    if isEditing {
                        SwiftUI.Label(option.title, systemImage: option.systemImage)
                            .accessibilityIdentifier("settings.homeCustomization.row.\(option.rawValue)")
                    } else {
                        Toggle(isOn: visibilityBinding(option)) {
                            SwiftUI.Label(option.title, systemImage: option.systemImage)
                        }
                        .disabled(option.isBaseFeedPage && visibleBaseCount <= 1)
                        .accessibilityIdentifier("settings.homeCustomization.toggle.\(option.rawValue)")
                    }
                }.onMove(perform: libraryStore.moveVisibleHomePageOptions)
            } header: {
                MineSettingsSectionHeader(
                    "显示的页面选项",
                    info: "控制首页左上角菜单显示的页面及其顺序。推荐、每日必看、热门、直播中至少保留一项；点右上角「编辑」可拖动调整显示顺序。"
                )
            }
            if !hiddenOptions.isEmpty {
                Section {
                    ForEach(hiddenOptions) { option in
                        Toggle(isOn: visibilityBinding(option)) {
                            SwiftUI.Label(option.title, systemImage: option.systemImage)
                        }.accessibilityIdentifier("settings.homeCustomization.toggle.\(option.rawValue)")
                    }
                } header: {
                    MineSettingsSectionHeader("已隐藏", info: "重新开启后，该页面会按默认顺序回到首页菜单中。")
                }
            }
            Section {
                Button("恢复默认") {
                    libraryStore.resetHomePageCustomization()
                    Haptics.light()
                    AccessibilityNotification.Announcement("已恢复默认首页自定义设置").post()
                }.disabled(
                    !SettingsResetStatePolicy.canResetHomePageCustomization(
                        visibleOptions: visibleOptions, defaultPage: libraryStore.defaultHomePageOption)
                ).accessibilityIdentifier("settings.homeCustomization.reset")
            }
        }.labelStyle(.titleAndIcon)
            .mineSettingsFormChrome(title: "首页自定义", tint: libraryStore.appTintColor)
            .navigationHistoryTitle("首页自定义")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton().tint(.primary).foregroundStyle(.primary)
                        .disabled(!SettingsResetStatePolicy.canReorderHomePageOptions(visibleOptions))
                        .accessibilityIdentifier("settings.homeCustomization.edit")
                }
            }
    }
    private func visibilityBinding(_ option: HomePageOption) -> Binding<Bool> {
        Binding(
            get: { visibleOptions.contains(option) },
            set: { libraryStore.setHomePageOption(option, isVisible: $0) })
    }
}

struct DynamicFeedTabSettingsView: View {
    let libraryStore: LibraryStore
    @Environment(\.editMode) private var editMode
    private var visibleKinds: [DynamicFeedKind] { libraryStore.visibleDynamicFeedKinds }
    private var hiddenKinds: [DynamicFeedKind] { DynamicFeedKind.defaultOrder.filter { !visibleKinds.contains($0) } }
    var body: some View {
        Form {
            Section {
                DynamicFeedDefaultLayoutPicker(libraryStore: libraryStore) { Text("动态页默认样式") }.accessibilityIdentifier(
                    "settings.dynamicFeedTabs.layoutMode")
            } header: {
                MineSettingsSectionHeader(
                    "打开时默认样式",
                    info:
                        "每次打开或切回动态页时默认使用此样式，页内右上角仍可临时切换。瀑布流与等高网格模式在 iPhone、iPhone Duo 与 iPad 上均可开启，会根据屏幕宽度自动调整为 2 至 5 列；等高网格统一按 16:9 视频卡片尺寸排布，超出比例的预览图居中裁切。"
                )
            }
            Section {
                ForEach(visibleKinds, id: \.self) { kind in
                    if editMode?.wrappedValue.isEditing == true {
                        Text(kind.title).accessibilityIdentifier("settings.dynamicFeedTabs.row.\(kind.rawValue)")
                    } else {
                        Toggle(kind.title, isOn: visibilityBinding(kind)).disabled(visibleKinds.count <= 1)
                            .accessibilityIdentifier("settings.dynamicFeedTabs.toggle.\(kind.rawValue)")
                    }
                }.onMove(perform: libraryStore.moveDynamicFeedKinds)
            } header: {
                MineSettingsSectionHeader(
                    "显示的选项", info: "顶部分段按此顺序显示，至少保留一个选项。点右上角“编辑”后拖动可调整顺序；只保留一个选项时，动态页顶部改为显示「动态」大标题。")
            }
            if !hiddenKinds.isEmpty {
                Section {
                    ForEach(hiddenKinds, id: \.self) { kind in
                        Toggle(kind.title, isOn: visibilityBinding(kind)).accessibilityIdentifier(
                            "settings.dynamicFeedTabs.toggle.\(kind.rawValue)")
                    }
                } header: {
                    MineSettingsSectionHeader("已隐藏", info: "重新开启后，该选项会按默认顺序回到顶部段中。")
                }
            }
            Section {
                Button("恢复默认") {
                    libraryStore.resetDynamicFeedTabs()
                    Haptics.light()
                    AccessibilityNotification.Announcement("已恢复默认动态页分类").post()
                }.disabled(!SettingsResetStatePolicy.canResetDynamicFeedTabs(visibleKinds))
                    .accessibilityIdentifier("settings.dynamicFeedTabs.reset")
            }
        }.mineSettingsFormChrome(title: "动态页分类标签", tint: libraryStore.appTintColor).toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton().tint(.primary).foregroundStyle(.primary)
                    .disabled(!SettingsResetStatePolicy.canReorderDynamicFeedTabs(visibleKinds))
                    .accessibilityIdentifier("settings.dynamicFeedTabs.edit")
            }
        }
    }
    private func visibilityBinding(_ kind: DynamicFeedKind) -> Binding<Bool> {
        Binding(get: { visibleKinds.contains(kind) }, set: { libraryStore.setDynamicFeedTab(kind, isVisible: $0) })
    }
}

struct DynamicFeedLayoutSettingsView: View {
    let libraryStore: LibraryStore
    private var visibleModes: [DynamicFeedLayoutMode] { libraryStore.visibleDynamicFeedLayoutModes }
    private var hiddenModes: [DynamicFeedLayoutMode] {
        DynamicFeedLayoutMode.defaultOrder.filter { !visibleModes.contains($0) }
    }
    var body: some View {
        Form {
            if visibleModes.count > 1 {
                Section {
                    DynamicFeedDefaultLayoutPicker(libraryStore: libraryStore) { Text("动态页默认样式") }
                        .accessibilityIdentifier("settings.dynamicFeedLayouts.defaultMode")
                } header: {
                    MineSettingsSectionHeader(
                        "打开时默认样式",
                        info: "存在多种可用样式时，每次打开或切回动态页默认使用此样式；页内右上角仍可临时切换。"
                    )
                }
            }
            Section {
                ForEach(visibleModes) { mode in
                    Toggle( isOn: visibilityBinding(mode)) {
                        Label(mode.title, systemImage: mode.systemImage)
                    }
                    .disabled(visibleModes.count <= 1)
                    .accessibilityIdentifier("settings.dynamicFeedLayouts.toggle.\(mode.rawValue)")
                }
            } header: {
                MineSettingsSectionHeader(
                    "显示的样式",
                    info: "至少保留一种样式。隐藏不需要的样式后，动态页右上角切换菜单将不再展示该项；只保留一种样式时，动态页右上角会自动隐藏样式切换按钮。"
                )
            }
            if !hiddenModes.isEmpty {
                Section {
                    ForEach(hiddenModes) { mode in
                        Toggle(isOn: visibilityBinding(mode)) {
                            Label(mode.title, systemImage: mode.systemImage)
                        }
                        .accessibilityIdentifier("settings.dynamicFeedLayouts.toggle.\(mode.rawValue)")
                    }
                } header: {
                    MineSettingsSectionHeader("已隐藏", info: "重新开启后，该样式会回到动态页切换菜单中。")
                }
            }
            Section {
                Button("恢复默认") {
                    libraryStore.resetDynamicFeedLayoutModes()
                    Haptics.light()
                    AccessibilityNotification.Announcement("已恢复默认动态页样式").post()
                }.disabled(!SettingsResetStatePolicy.canResetDynamicFeedLayouts(visibleModes))
                    .accessibilityIdentifier("settings.dynamicFeedLayouts.reset")
            }
        }
        .navigationTitle("动态页可选样式")
        .mineSettingsFormChrome(tint: libraryStore.appTintColor)
    }
    private func visibilityBinding(_ mode: DynamicFeedLayoutMode) -> Binding<Bool> {
        Binding(
            get: { visibleModes.contains(mode) },
            set: { libraryStore.setDynamicFeedLayoutMode(mode, isVisible: $0) }
        )
    }
}

struct DynamicFeedDefaultLayoutPicker<Label: View>: View {
    let libraryStore: LibraryStore
    @ViewBuilder let label: () -> Label
    var body: some View {
        let modes = libraryStore.visibleDynamicFeedLayoutModes
        Picker(
            selection: Binding(
                get: { libraryStore.dynamicFeedDefaultLayoutMode },
                set: { libraryStore.setDynamicFeedDefaultLayoutMode($0) })
        ) {
            ForEach(modes) { mode in
                SwiftUI.Label(mode.title, systemImage: mode.systemImage).tag(mode)
            }
        } label: {
            label()
        }.pickerStyle(.menu).disabled(modes.count <= 1)
    }
}

nonisolated struct MinePrivacyStatusSummary: Equatable, Sendable {
    let title: String
    let subtitle: String
    let systemImage: String
    let isProtected: Bool
}

nonisolated enum MinePrivacyPresentationPolicy {
    static let navigationTitle = "隐私设置"
    static let showsTopStatusSummary = true

    static func statusSummary(incognito: Bool, guestRecommend: Bool) -> MinePrivacyStatusSummary {
        switch (incognito, guestRecommend) {
        case (true, true):
            MinePrivacyStatusSummary(
                title: "无痕 + 游客推荐已开启",
                subtitle: "不上报云端观看历史，首页按未登录状态推荐。",
                systemImage: "lock.shield.fill",
                isProtected: true)
        case (true, false):
            MinePrivacyStatusSummary(
                title: "无痕模式已开启",
                subtitle: "观看视频不会上报进度到云端历史记录。",
                systemImage: "eye.slash.fill",
                isProtected: true)
        case (false, true):
            MinePrivacyStatusSummary(
                title: "游客推荐模式已开启",
                subtitle: "首页推荐不使用账号画像，互动操作不受影响。",
                systemImage: "safari.fill",
                isProtected: true)
        case (false, false):
            MinePrivacyStatusSummary(
                title: "标准模式",
                subtitle: "正常同步云端观看历史并使用账号画像推荐。",
                systemImage: "checkmark.shield.fill",
                isProtected: false)
        }
    }
}

struct MinePrivacySettingsView: View {
    let libraryStore: LibraryStore
    var body: some View {
        let summary = MinePrivacyPresentationPolicy.statusSummary(
            incognito: libraryStore.incognitoModeEnabled,
            guestRecommend: libraryStore.guestModeEnabled)
        Form {
            if MinePrivacyPresentationPolicy.showsTopStatusSummary {
                Section("当前保护状态") {
                    HStack(spacing: 12) {
                        Image(systemName: summary.systemImage)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(summary.isProtected ? libraryStore.appTintColor : .secondary)
                            .frame(width: 32, height: 32)
                            .background(
                                (summary.isProtected ? libraryStore.appTintColor : Color.secondary).opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(summary.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Text(summary.subtitle).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("mine.privacy.statusSummary")
                }
            }
            Section {
                MineSettingsToggle(
                    "无痕模式", info: "开启后，加载视频仍使用账号信息，但不会上报观看进度到云端历史。", get: { libraryStore.incognitoModeEnabled },
                    set: { libraryStore.setIncognitoModeEnabled($0) })
                MineSettingsToggle(
                    "游客推荐模式",
                    info: "只影响首页推荐：开启后按未登录状态请求，不使用账号画像；关闭后 App 端推荐会带登录状态请求。点赞、投币、收藏、关注等账号操作不受影响。多账号用途可在“账号管理”中调整。",
                    get: { libraryStore.guestModeEnabled }, set: { libraryStore.setGuestModeEnabled($0) })
            } header: {
                Text("浏览与推荐开关")
            } footer: {
                Text("无痕模式控制是否上报云端播放历史；游客推荐模式仅作用于首页推荐，不影响点赞、投币、收藏和关注。")
            }
        }.mineSettingsFormChrome(title: MinePrivacyPresentationPolicy.navigationTitle, tint: libraryStore.appTintColor)
    }
}

struct MineSettingsBackupView: View {
    let libraryStore: LibraryStore
    @State private var exportableEntryCount = SettingsBackupService.exportableEntryCount()
    @State private var localBackupFiles: [LocalBackupFileEntry] = []
    @State private var signingMismatchInfo: (bundleID: String, profileAppID: String)? =
        SettingsBackupService.provisioningBundleIDMismatchInfo()
    @State private var pendingImportArchive: SettingsBackupArchive?
    @State private var isConfirmingImport = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    var body: some View {
        Form {
            Section {
                LabeledContent("可导出设置项") {
                    Text("\(exportableEntryCount) 项").foregroundStyle(.secondary).monospacedDigit()
                }
            } header: {
                Text("备份范围")
            } footer: {
                Text("仅备份外观、播放偏好、弹幕、内容过滤、评论与隐私开关等本地设置；不包含登录 Cookie、账号凭证、私信草稿、缓存与播放进度，适合重装后快速恢复。")
            }
            Section {
                Button(action: prepareExport) {
                    Label("导出设置备份 (JSON)", systemImage: "square.and.arrow.up")
                }.accessibilityIdentifier("mine.settings.backup.export")
                Button(action: copyBackupToClipboard) {
                    Label("复制备份 JSON", systemImage: "doc.on.doc")
                }.accessibilityIdentifier("mine.settings.backup.copy")
                Button(action: openSystemFilePicker) {
                    Label("从「文件」选择恢复", systemImage: "square.and.arrow.down")
                }.accessibilityIdentifier("mine.settings.backup.import")
                Button(action: importFromClipboard) {
                    Label("从剪贴板恢复", systemImage: "doc.on.clipboard")
                }.accessibilityIdentifier("mine.settings.backup.importClipboard")
            } header: {
                Text("备份与恢复")
            } footer: {
                if let info = signingMismatchInfo {
                    Text(
                        "当前安装包为跨包名重签（\(info.bundleID)），iOS 系统「文件」选择器可能会拦截点选。请将备份 JSON 放入「文件 → 我的 iPhone → cilicili」目录后在下方直接点选恢复，或使用「从剪贴板恢复」。"
                    )
                } else {
                    Text("导出的备份会自动留存在「文件 → 我的 iPhone → cilicili → Backups」，也可将外部 JSON 备份放入该目录直接恢复。")
                }
            }
            if !localBackupFiles.isEmpty || signingMismatchInfo != nil {
                Section {
                    if localBackupFiles.isEmpty {
                        Text("暂无本地备份文件。可在系统「文件」App 将 .json 备份拖入「我的 iPhone → cilicili」，再返回此处刷新即可点选恢复。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(localBackupFiles) { entry in
                            Button {
                                importLocalBackup(entry)
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.filename)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        Text(
                                            "\(entry.modifiedAt.formatted(date: .abbreviated, time: .shortened)) · \(ByteCountFormatter.string(fromByteCount: entry.fileSizeBytes, countStyle: .file))"
                                        )
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing) {
                                Button("删除", role: .destructive) {
                                    deleteLocalBackup(entry)
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("应用「文件」目录中的备份")
                        Spacer()
                        Button("刷新", action: refreshLocalBackupFiles)
                            .font(.caption.weight(.medium))
                    }
                }
            }
            if let statusMessage {
                Section("状态") {
                    Label(
                        statusMessage,
                        systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                    ).font(.footnote.weight(.medium)).foregroundStyle(statusIsError ? Color.red : Color.green)
                }
            }
        }.mineSettingsFormChrome(title: "设置备份与恢复", tint: libraryStore.appTintColor).onAppear {
            exportableEntryCount = SettingsBackupService.exportableEntryCount()
            signingMismatchInfo = SettingsBackupService.provisioningBundleIDMismatchInfo()
            refreshLocalBackupFiles()
        }.onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            refreshLocalBackupFiles()
        }.onChange(of: statusMessage) { _, next in
            if let next, !next.isEmpty {
                AccessibilityNotification.Announcement(next).post()
            }
        }.alert("确认恢复设置备份", isPresented: $isConfirmingImport, presenting: pendingImportArchive) { archive in
            Button("取消", role: .cancel) { pendingImportArchive = nil }
            Button("覆盖并恢复", role: .destructive) { applyImport(archive) }
        } message: { archive in
            let exportedTime = archive.exportedAt.formatted(date: .abbreviated, time: .shortened)
            let eligibleCount = archive.entries.keys.filter(SettingsBackupKeyFilter.isEligibleKey).count
            Text(
                "备份时间：\(exportedTime)\n来源版本：v\(archive.appVersion) (\(archive.buildNumber))\n将覆盖当前 \(eligibleCount) 项本地设置（不会影响登录状态）。"
            )
        }
    }
    private func refreshLocalBackupFiles() {
        localBackupFiles = SettingsBackupService.listLocalBackupFiles(kind: .settings)
    }
    private func prepareExport() {
        do {
            let archive = SettingsBackupService.exportArchive()
            let data = try SettingsBackupService.encodeJSON(archive)
            let filename = SettingsBackupService.defaultExportFilename()
            let savedURL = try SettingsBackupService.saveLocalBackup(data: data, filename: filename)
            exportableEntryCount = archive.entries.count
            refreshLocalBackupFiles()
            statusIsError = false
            statusMessage = "已保存至「文件 → 我的 iPhone → cilicili → Backups」，共 \(archive.entries.count) 项设置。"
            Haptics.success()
            BackupDocumentPickerPresenter.shared.presentShareExport(fileURL: savedURL)
        } catch {
            statusIsError = true
            statusMessage = "生成备份失败：\(error.localizedDescription)"
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
    private func copyBackupToClipboard() {
        do {
            let archive = SettingsBackupService.exportArchive()
            let jsonText = try SettingsBackupService.encodeJSONString(archive)
            UIPasteboard.general.string = jsonText
            exportableEntryCount = archive.entries.count
            statusIsError = false
            statusMessage = "已复制 \(archive.entries.count) 项设置备份 JSON 到剪贴板。"
            Haptics.success()
        } catch {
            statusIsError = true
            statusMessage = "复制备份失败：\(error.localizedDescription)"
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
    private func openSystemFilePicker() {
        BackupDocumentPickerPresenter.shared.presentImportPicker { outcome in
            switch outcome {
            case .cancelled:
                break
            case .failed(let error):
                statusIsError = true
                statusMessage = "选择文件失败：\(error.localizedDescription)"
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            case .data(let data, _):
                decodeAndConfirmImport(data)
            }
        }
    }
    private func importFromClipboard() {
        do {
            let text = UIPasteboard.general.string ?? ""
            pendingImportArchive = try SettingsBackupService.decodeJSON(fromText: text)
            isConfirmingImport = true
            statusMessage = nil
        } catch {
            statusIsError = true
            statusMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
    private func importLocalBackup(_ entry: LocalBackupFileEntry) {
        do {
            let data = try Data(contentsOf: entry.url)
            decodeAndConfirmImport(data)
        } catch {
            statusIsError = true
            statusMessage = "读取备份失败：\(error.localizedDescription)"
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
    private func decodeAndConfirmImport(_ data: Data) {
        do {
            pendingImportArchive = try SettingsBackupService.decodeJSON(data)
            isConfirmingImport = true
            statusMessage = nil
        } catch {
            statusIsError = true
            statusMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
    private func deleteLocalBackup(_ entry: LocalBackupFileEntry) {
        do {
            try SettingsBackupService.deleteLocalBackup(at: entry.url)
            refreshLocalBackupFiles()
        } catch {
            statusIsError = true
            statusMessage = "删除备份失败：\(error.localizedDescription)"
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
    private func applyImport(_ archive: SettingsBackupArchive) {
        pendingImportArchive = nil
        do {
            let appliedCount = try SettingsBackupService.importArchive(archive)
            libraryStore.reloadPreferencesFromUserDefaults()
            exportableEntryCount = SettingsBackupService.exportableEntryCount()
            statusIsError = false
            statusMessage = "已恢复 \(appliedCount) 项设置并立即生效。"
            Haptics.success()
        } catch {
            statusIsError = true
            statusMessage = "恢复失败：\(error.localizedDescription)"
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
}

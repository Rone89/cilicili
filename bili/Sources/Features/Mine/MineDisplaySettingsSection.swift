import SwiftUI

struct MineDisplaySettingsSection: View {
    @ObservedObject var libraryStore: LibraryStore

    var body: some View {
        Section("外观与主题") {
            Picker(
                selection: Binding(
                    get: { libraryStore.appearanceMode },
                    set: { libraryStore.setAppearanceMode($0) }
                )
            ) {
                ForEach(AppAppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            } label: {
                MineSettingsLabel("外观", systemImage: "sun.max")
            }
            .tint(libraryStore.appTintColor)
            .pickerStyle(.menu)

            Picker(
                selection: Binding(
                    get: { libraryStore.appIconPreference },
                    set: { libraryStore.setAppIconPreference($0) }
                )
            ) {
                ForEach(AppIconPreference.allCases) { preference in
                    Text(preference.title).tag(preference)
                }
            } label: {
                MineSettingsLabel("应用图标", systemImage: "app")
            }
            .pickerStyle(.menu)

            MineThemeColorControl(libraryStore: libraryStore)
        }

        Section("文字与画质") {
            Toggle(
                isOn: Binding(
                    get: { libraryStore.followsSystemFontSize },
                    set: { libraryStore.setFollowsSystemFontSize($0) }
                )
            ) {
                MineSettingsLabel(
                    "使用系统字号",
                    systemImage: "textformat.size",
                    info: "关闭后可固定整个 App 的字号，不再随系统文字大小变化。"
                )
            }

            if !libraryStore.followsSystemFontSize {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        MineSettingsLabel("固定 App 字号", systemImage: "textformat")
                        Spacer(minLength: 8)
                        Text(libraryStore.manualFontSize.title)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Slider(
                        value: manualFontSizeBinding,
                        in: 0...Double(AppManualFontSize.allCases.count - 1),
                        step: 1
                    ) {
                        Text("固定 App 字号")
                    } minimumValueLabel: {
                        Text("A").font(.caption2)
                    } maximumValueLabel: {
                        Text("A").font(.title3)
                    }
                    .tint(libraryStore.appTintColor)
                    .accessibilityValue(libraryStore.manualFontSize.title)
                }
            }

            Picker(
                selection: Binding(
                    get: { libraryStore.remoteImageClarityPreset },
                    set: { libraryStore.setRemoteImageClarityPreset($0) }
                )
            ) {
                ForEach(RemoteImageClarityPreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            } label: {
                MineSettingsLabel(
                    "图片清晰度",
                    systemImage: "photo",
                    info: libraryStore.remoteImageClarityPreset.detail
                )
            }
            .pickerStyle(.menu)
        }

        Section("导航与刷新") {
            Toggle(
                isOn: Binding(
                    get: { libraryStore.minimizesTabBarOnScroll },
                    set: { libraryStore.setMinimizesTabBarOnScroll($0) }
                )
            ) {
                MineSettingsLabel(
                    "滚动时最小化 TabBar",
                    systemImage: "arrow.down.right.and.arrow.up.left",
                    info: "关闭后底部 TabBar 会始终保持完整高度。"
                )
            }

            DisclosureGroup {
                ForEach(AppTab.defaultVisibleTabs) { tab in
                    Toggle(tab.title, isOn: Binding(
                        get: { libraryStore.visibleRootTabs.contains(tab) },
                        set: { libraryStore.setRootTab(tab, isVisible: $0) }
                    ))
                    .disabled(!tab.canHideFromRootTabBar)
                    .accessibilityIdentifier("settings.rootTabs.\(tab.rawValue)")
                }

                Button("恢复全部显示") {
                    libraryStore.resetVisibleRootTabs()
                }
            } label: {
                MineSettingsLabel(
                    "底部 Tab 显示",
                    systemImage: "rectangle.bottomthird.inset.filled",
                    info: "首页始终显示。用右上角的切换菜单可以打开隐藏页面，也可以切回首页。"
                )
            }

            Toggle(
                isOn: Binding(
                    get: { libraryStore.force120HzScrollingEnabled },
                    set: { libraryStore.setForce120HzScrollingEnabled($0) }
                )
            ) {
                MineSettingsLabel(
                    "强制 120Hz 滚动",
                    systemImage: "speedometer",
                    info: "在支持高刷新率的 iPhone 上锁定 120Hz 滚动，可能增加耗电。"
                )
            }
        }
    }

    private var manualFontSizeBinding: Binding<Double> {
        Binding(
            get: { Double(libraryStore.manualFontSize.rawValue) },
            set: { value in
                guard let size = AppManualFontSize(rawValue: Int(value.rounded())) else { return }
                libraryStore.setManualFontSize(size)
            }
        )
    }
}

struct MineDetailAndCommentSettingsSection: View {
    @ObservedObject var libraryStore: LibraryStore
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey)
    private var commentLongPressActionsEnabled = false
    @AppStorage(CommentInteractionSettings.limitsSheetMaxHeightKey)
    private var limitsCommentSheetMaxHeight = CommentInteractionSettings.defaultLimitsSheetMaxHeight

    var body: some View {
        Section("视频详情页") {
            Picker(
                selection: Binding(
                    get: { libraryStore.videoDetailActionButtonStyle },
                    set: { libraryStore.setVideoDetailActionButtonStyle($0) }
                )
            ) {
                ForEach(VideoDetailActionButtonStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            } label: {
                MineSettingsLabel(
                    "操作按钮样式",
                    systemImage: "hand.tap",
                    info: "影响详情页与动态中的操作按钮，可选择普通或液态玻璃。"
                )
            }
            .pickerStyle(.menu)

            Toggle(
                isOn: Binding(
                    get: { libraryStore.videoDetailDefaultExpandDescriptionEnabled },
                    set: { libraryStore.setVideoDetailDefaultExpandDescriptionEnabled($0) }
                )
            ) {
                MineSettingsLabel(
                    "默认展开视频页简介",
                    systemImage: "text.alignleft",
                    info: "开启后，视频详情页始终展示完整标题与简介，不提供折叠功能。"
                )
            }
            .accessibilityIdentifier("settings.display.videoDetailDefaultExpandDescription")

            Toggle(
                isOn: Binding(
                    get: { libraryStore.videoDetailSwipeTabSwitchEnabled },
                    set: { libraryStore.setVideoDetailSwipeTabSwitchEnabled($0) }
                )
            ) {
                MineSettingsLabel(
                    "左右滑切换简介和评论",
                    systemImage: "hand.draw",
                    info: "开启后，在视频详情页内容区可左右滑动切换简介与评论，且仅简介页支持全局右滑返回。"
                )
            }
            .accessibilityIdentifier("settings.display.videoDetailSwipeTabSwitch")

            Picker(
                selection: Binding(
                    get: { libraryStore.videoDetailDefaultContentTab },
                    set: { libraryStore.setVideoDetailDefaultContentTab($0) }
                )
            ) {
                ForEach(VideoDetailContentTab.allCases) { tab in
                    Text(tab.pickerTitle).tag(tab)
                }
            } label: {
                MineSettingsLabel(
                    "进入视频页默认打开",
                    systemImage: "rectangle.split.2x1",
                    info: "选择进入视频播放页时默认展示简介页还是评论页，默认打开简介页。"
                )
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("settings.display.videoDetailDefaultContentTab")
        }

        Section("评论区") {
            Toggle(isOn: $commentLongPressActionsEnabled) {
                MineSettingsLabel(
                    "长按评论显示操作",
                    systemImage: "hand.point.up.left",
                    info: "开启后，轻点评论不会打开输入框；长按可选择复制、回复、举报等操作。"
                )
            }

            Picker(
                selection: Binding(
                    get: { libraryStore.defaultCommentSort },
                    set: { libraryStore.setDefaultCommentSort($0) }
                )
            ) {
                ForEach(CommentSort.allCases) { sort in
                    Text(sort.title).tag(sort)
                }
            } label: {
                MineSettingsLabel("评论默认排序", systemImage: "arrow.up.arrow.down")
            }
            .pickerStyle(.menu)

            Picker(
                selection: Binding(
                    get: { libraryStore.defaultCommentReplySort },
                    set: { libraryStore.setDefaultCommentReplySort($0) }
                )
            ) {
                ForEach(CommentSort.allCases) { sort in
                    Text(sort.title).tag(sort)
                }
            } label: {
                MineSettingsLabel("楼中楼默认排序", systemImage: "text.bubble")
            }
            .pickerStyle(.menu)

            Picker(
                selection: Binding(
                    get: { libraryStore.commentBodyCollapseLineLimit },
                    set: { libraryStore.setCommentBodyCollapseLineLimit($0) }
                )
            ) {
                ForEach(LibraryStore.supportedCommentCollapseLineLimits, id: \.self) { limit in
                    Text(commentCollapseLineTitle(limit)).tag(limit)
                }
            } label: {
                MineSettingsLabel("评论正文折叠行数", systemImage: "line.3.horizontal.decrease")
            }
            .pickerStyle(.menu)

            Picker(
                selection: Binding(
                    get: { libraryStore.commentInlineReplyExpandThreshold },
                    set: { libraryStore.setCommentInlineReplyExpandThreshold($0) }
                )
            ) {
                ForEach(LibraryStore.supportedCommentInlineReplyExpandThresholds, id: \.self) { threshold in
                    Text(commentInlineReplyExpandTitle(threshold)).tag(threshold)
                }
            } label: {
                MineSettingsLabel(
                    "评论默认展示回复数",
                    systemImage: "text.bubble.rtl",
                    info: "控制主评论下方默认直接展示的前几条回复（1～3 条）；当回复全部展示时自动隐藏「共 xx 条回复」。"
                )
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("settings.display.commentInlineReplyExpandThreshold")

            Picker(
                selection: Binding(
                    get: { libraryStore.defaultCommentReplySheetViewMode },
                    set: { libraryStore.setDefaultCommentReplySheetViewMode($0) }
                )
            ) {
                ForEach(CommentReplySheetViewMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            } label: {
                MineSettingsLabel(
                    "评论弹窗默认查看方式",
                    systemImage: "list.bullet.indent",
                    info: "选择打开楼中楼评论弹窗时默认使用树状对话视图还是线性平铺视图。"
                )
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("settings.display.commentReplySheetDefaultViewMode")

            Toggle(isOn: $limitsCommentSheetMaxHeight) {
                MineSettingsLabel(
                    "评论弹窗不展开到最大高度",
                    systemImage: "rectangle.bottomhalf.inset.filled",
                    info: "开启后，视频页弹窗高度自动限制在视频区域下方不遮挡画面，动态页评论弹窗固定在 70% 高度并直接滚动内容。"
                )
            }
            .accessibilityIdentifier("mine.display.commentSheetLimitsMaxHeight")
        }
    }

    private func commentCollapseLineTitle(_ limit: Int) -> String {
        limit == 0 ? "不折叠" : "\(limit) 行"
    }

    private func commentInlineReplyExpandTitle(_ threshold: Int) -> String {
        "前 \(threshold) 条"
    }
}

private struct MineThemeColorControl: View {
    @ObservedObject var libraryStore: LibraryStore
    @State private var selectionMode: ThemeColorSelectionMode = .tone
    @State private var tintHexDraft = ""

    private let swatchHexes = AppThemeTintColor.toneHexes

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MineSettingsLabel(
                "主色调",
                systemImage: "paintpalette",
                info: "影响 App 选中状态、系统控件高亮和首页点击刷新颜色。"
            )

            Picker("选择方式", selection: $selectionMode) {
                ForEach(ThemeColorSelectionMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            selectedModeContent

            currentSelectionFooter
        }
        .onAppear {
            tintHexDraft = libraryStore.appTintColorHex
            selectionMode = mode(for: libraryStore.appTintColorHex)
        }
        .onChange(of: libraryStore.appTintColorHex) { _, hex in
            tintHexDraft = hex
        }
        .tint(libraryStore.appTintColor)
    }

    @ViewBuilder
    private var selectedModeContent: some View {
        switch selectionMode {
        case .tone:
            HStack(spacing: 0) {
                ForEach(Array(swatchHexes.enumerated()), id: \.element) { index, hex in
                    if index > 0 {
                        Spacer(minLength: 6)
                    }
                    Button {
                        libraryStore.setAppTintColorHex(hex)
                        tintHexDraft = libraryStore.appTintColorHex
                    } label: {
                        colorSwatch(hex)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("选择颜色 \(hex)")
                }
            }
            .frame(maxWidth: .infinity)
        case .palette:
            VStack(alignment: .leading, spacing: 10) {
                ColorPicker(
                    selection: Binding(
                        get: { libraryStore.appTintColor },
                        set: { color in
                            libraryStore.setAppTintColor(color)
                            tintHexDraft = libraryStore.appTintColorHex
                        }
                    ),
                    supportsOpacity: false
                ) {
                    MineSettingsLabel("直接从色板选", systemImage: "eyedropper")
                }

                HStack(spacing: 10) {
                    TextField(AppThemeTintColor.defaultHex, text: $tintHexDraft)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .submitLabel(.done)
                        .onSubmit(commitDraftHex)

                    Button {
                        commitDraftHex()
                    } label: {
                        MineSettingsLabel("应用", systemImage: "checkmark.circle")
                    }
                    .disabled(normalizedDraftHex == nil)
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private var currentSelectionFooter: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(libraryStore.appTintColor)
                .frame(width: 18, height: 18)
                .overlay {
                    Circle()
                        .stroke(Color(.separator).opacity(0.30), lineWidth: 0.8)
                }

            Text(libraryStore.appTintColorHex)
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            Button("恢复默认") {
                libraryStore.resetAppTintColor()
                tintHexDraft = libraryStore.appTintColorHex
                selectionMode = .tone
            }
            .buttonStyle(.borderless)
        }
    }

    private var normalizedDraftHex: String? {
        AppThemeTintColor.normalizedHex(tintHexDraft)
    }

    private func commitDraftHex() {
        guard let normalizedDraftHex else { return }
        libraryStore.setAppTintColorHex(normalizedDraftHex)
        tintHexDraft = libraryStore.appTintColorHex
    }

    private func mode(for hex: String) -> ThemeColorSelectionMode {
        swatchHexes.contains(hex) ? .tone : .palette
    }

    private func colorSwatch(_ hex: String) -> some View {
        let color = AppThemeTintColor.color(for: hex)
        let isSelected = libraryStore.appTintColorHex == hex
        return Circle()
            .fill(color)
            .frame(width: 26, height: 26)
            .overlay {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .overlay {
                Circle()
                    .stroke(Color(.separator).opacity(0.30), lineWidth: 0.8)
            }
    }
}

private enum ThemeColorSelectionMode: String, CaseIterable, Identifiable {
    case tone
    case palette

    var id: Self { self }

    var title: String {
        switch self {
        case .tone:
            "色调"
        case .palette:
            "色板"
        }
    }
}

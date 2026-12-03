import SwiftUI

struct DanmakuSettingsSheetContent: View {
    @ObservedObject var store: VideoDetailDanmakuSettingsRenderStore
    let summary: String
    let hidesDanmakuInPortraitBinding: Binding<Bool>
    let toggleDanmaku: () -> Void
    let updateDanmakuSettings: (DanmakuSettings) -> Void

    var body: some View {
        ScrollView {
            DanmakuSettingsUnifiedContent(
                isDanmakuEnabled: store.isDanmakuEnabled,
                settings: store.danmakuSettings,
                hidesDanmakuInPortrait: hidesDanmakuInPortraitBinding,
                style: .sheet,
                toggleDanmaku: toggleDanmaku,
                updateSettings: updateDanmakuSettings
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }
}

/// 横屏设置抽屉里的弹幕设置子页：复用 iOS HIG 统一弹幕设置卡片。
struct DanmakuSettingsLandscapePanelContent: View {
    @ObservedObject var store: VideoDetailDanmakuSettingsRenderStore
    let summary: String
    let hidesDanmakuInPortraitBinding: Binding<Bool>
    let toggleDanmaku: () -> Void
    let updateDanmakuSettings: (DanmakuSettings) -> Void

    var body: some View {
        ScrollView {
            DanmakuSettingsUnifiedContent(
                isDanmakuEnabled: store.isDanmakuEnabled,
                settings: store.danmakuSettings,
                hidesDanmakuInPortrait: hidesDanmakuInPortraitBinding,
                style: .landscapeGlass,
                toggleDanmaku: toggleDanmaku,
                updateSettings: updateDanmakuSettings
            )
            .padding(12)
        }
    }
}

struct DanmakuSettingsUnifiedContent: View {
    let isDanmakuEnabled: Bool
    let settings: DanmakuSettings
    @Binding var hidesDanmakuInPortrait: Bool
    let style: PlaybackSettingsSurfaceStyle
    let toggleDanmaku: () -> Void
    let updateSettings: (DanmakuSettings) -> Void

    @State private var showsAdvancedTrackLayout = false

    private var kit: DanmakuKitRenderSettings {
        settings.danmakuKit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DanmakuSettingsLivePreviewCard(
                isDanmakuEnabled: isDanmakuEnabled,
                kitSettings: kit
            )

            card {
                VStack(spacing: 0) {
                    Toggle(
                        "弹幕总开关",
                        isOn: Binding(
                            get: { isDanmakuEnabled },
                            set: { enabled in
                                if isDanmakuEnabled != enabled {
                                    toggleDanmaku()
                                }
                            }
                        )
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)

                    divider

                    Toggle("竖屏时隐藏弹幕", isOn: $hidesDanmakuInPortrait)
                        .accessibilityIdentifier("ui.videoDetail.sheet.danmakuSettings.hidesInPortrait")
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                }
            }

            DanmakuKitSettingsContent(
                settings: settings,
                style: style,
                showsAdvancedTrackLayout: $showsAdvancedTrackLayout,
                updateSettings: updateSettings
            )
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(style.dividerColor)
            .frame(height: 0.5)
            .padding(.leading, 14)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return content()
            .background(style.cardBackground, in: shape)
            .overlay {
                shape.strokeBorder(style.cardBorder, lineWidth: 0.6)
            }
    }
}

private struct DanmakuSettingsLivePreviewCard: View {
    let isDanmakuEnabled: Bool
    let kitSettings: DanmakuKitRenderSettings

    private var previewFontWeight: Font.Weight {
        switch kitSettings.fontWeight {
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        }
    }

    private var previewFontSize: CGFloat {
        max(11, min(20, 14 * kitSettings.fontScale))
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            LinearGradient(
                colors: [Color(red: 0.11, green: 0.16, blue: 0.24), Color(red: 0.06, green: 0.09, blue: 0.16)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if isDanmakuEnabled {
                VStack(alignment: .leading, spacing: 5) {
                    if kitSettings.enablesTop {
                        Text("顶部固定弹幕 · 实时预览")
                            .font(.system(size: previewFontSize * 0.9, weight: previewFontWeight))
                            .foregroundStyle(.white.opacity(kitSettings.opacity))
                            .frame(maxWidth: .infinity, alignment: .center)
                    }

                    if kitSettings.enablesFloating {
                        Text("前方高能！这段太帅了 🔥")
                            .font(.system(size: previewFontSize, weight: previewFontWeight))
                            .foregroundStyle(.white.opacity(kitSettings.opacity))

                        Text("2333333 梦回开篇")
                            .font(.system(size: previewFontSize, weight: previewFontWeight))
                            .foregroundStyle(
                                (kitSettings.blocksColorful ? Color.white : Color(red: 1.0, green: 0.84, blue: 0.04))
                                    .opacity(kitSettings.opacity)
                            )
                            .padding(.leading, 44)
                    }

                    if !kitSettings.enablesFloating && !kitSettings.enablesTop && kitSettings.enablesBottom {
                        Text("底部弹幕已开启")
                            .font(.system(size: previewFontSize * 0.9, weight: previewFontWeight))
                            .foregroundStyle(.white.opacity(kitSettings.opacity))
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .shadow(color: .black.opacity(0.85), radius: 1.5, y: 1)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                Text("弹幕已关闭")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Text("实时预览 · \(kitSettings.displayArea.title)")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        }
        .frame(height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct DanmakuKitSettingsSection: View {
    let settings: DanmakuSettings
    let updateSettings: (DanmakuSettings) -> Void
    @State private var showsAdvanced = false

    var body: some View {
        Section("DanmakuKit 渲染设置") {
            DanmakuKitSettingsContent(
                settings: settings,
                style: .sheet,
                showsAdvancedTrackLayout: $showsAdvanced,
                updateSettings: updateSettings
            )
            .listRowBackground(Color.clear)
        }
    }
}

struct DanmakuKitSettingsContent: View {
    let settings: DanmakuSettings
    var style: PlaybackSettingsSurfaceStyle = .sheet
    var showsAdvancedTrackLayout: Binding<Bool>? = nil
    let updateSettings: (DanmakuSettings) -> Void

    @State private var internalShowsAdvanced = false

    private var advancedExpandedBinding: Binding<Bool> {
        showsAdvancedTrackLayout ?? $internalShowsAdvanced
    }

    private let areaPresets: [(title: String, area: DanmakuDisplayArea)] = [
        ("1/4 屏", .topQuarter),
        ("半屏", .topHalf),
        ("3/4 屏", .topThreeQuarters),
        ("全屏", .full)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("显示区域")
                                .font(.subheadline)
                            Spacer()
                            Text(settings.danmakuKit.displayArea.title)
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.accentColor)
                        }

                        HStack(spacing: 6) {
                            ForEach(areaPresets, id: \.title) { preset in
                                let isSelected = abs(settings.danmakuKit.displayArea.fraction - preset.area.fraction) < 0.06
                                Button {
                                    updateKitSettings { $0.displayArea = preset.area }
                                } label: {
                                    Text(preset.title)
                                        .font(.caption.weight(isSelected ? .semibold : .regular))
                                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 30)
                                        .background(
                                            isSelected ? style.activePillBackground : style.pillBackground,
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)

                    divider

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("同屏上限")
                                .font(.subheadline)
                            Spacer()
                            Text(settings.danmakuKit.maxVisibleCountTitle)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Button("重置") {
                                updateKitSettings {
                                    $0.maxVisibleCount = DanmakuKitRenderSettings.defaultMaxVisibleCount
                                }
                            }
                            .font(.caption)
                            .accessibilityLabel("重置同屏弹幕上限为 \(DanmakuKitRenderSettings.defaultMaxVisibleCount) 条")
                        }
                        Slider(
                            value: Binding(
                                get: { Double(settings.danmakuKit.normalizedMaxVisibleCount) },
                                set: { value in
                                    updateKitSettings {
                                        $0.maxVisibleCount = DanmakuKitRenderSettings.clampedMaxVisibleCount(
                                            Int(value.rounded())
                                        )
                                    }
                                }
                            ),
                            in: Double(DanmakuKitRenderSettings.minimumVisibleCount)...Double(DanmakuKitRenderSettings.unlimitedVisibleCountValue),
                            step: 10
                        )
                        .accessibilityIdentifier("ui.danmakuKit.settings.maxVisibleCount")
                        .accessibilityLabel("同屏弹幕上限")
                    }
                    .padding(14)

                    divider

                    Toggle("海量弹幕（轨道满时仍显示）", isOn: boolBinding(\.allowsDanmakuOverlap))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                }
            }

            card {
                VStack(alignment: .leading, spacing: 0) {
                    DanmakuSettingsSlider(
                        title: "字体大小",
                        systemImage: "textformat.size",
                        value: doubleBinding(\.fontScale),
                        range: 0.7...1.45,
                        step: 0.05,
                        valueText: "\(Int((settings.danmakuKit.fontScale * 100).rounded()))%"
                    )
                    .padding(14)

                    divider

                    VStack(alignment: .leading, spacing: 8) {
                        Label("字体粗细", systemImage: "bold")
                            .font(.subheadline)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(DanmakuFontWeightOption.allCases) { weight in
                                    let isSelected = settings.danmakuKit.fontWeight == weight
                                    Button {
                                        updateKitSettings { $0.fontWeight = weight }
                                    } label: {
                                        Text(weight.title)
                                            .font(.caption.weight(isSelected ? .semibold : .regular))
                                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                                            .padding(.horizontal, 12)
                                            .frame(height: 30)
                                            .background(
                                                isSelected ? style.activePillBackground : style.pillBackground,
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .accessibilityIdentifier("ui.danmakuKit.settings.fontWeight")
                    }
                    .padding(14)

                    divider

                    DanmakuSettingsSlider(
                        title: "不透明度",
                        systemImage: "circle.lefthalf.filled",
                        value: doubleBinding(\.opacity),
                        range: 0.25...1.0,
                        step: 0.05,
                        valueText: "\(Int((settings.danmakuKit.opacity * 100).rounded()))%"
                    )
                    .padding(14)
                }
            }

            card {
                let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
                LazyVGrid(columns: columns, spacing: 8) {
                    typeFilterChip(
                        title: "滚动弹幕",
                        isOn: boolBinding(\.enablesFloating),
                        identifier: "ui.danmakuKit.settings.floating"
                    )
                    typeFilterChip(
                        title: "顶部弹幕",
                        isOn: boolBinding(\.enablesTop),
                        identifier: "ui.danmakuKit.settings.top"
                    )
                    typeFilterChip(
                        title: "底部弹幕",
                        isOn: boolBinding(\.enablesBottom),
                        identifier: "ui.danmakuKit.settings.bottom"
                    )
                    typeFilterChip(
                        title: "屏蔽彩色",
                        isOn: boolBinding(\.blocksColorful),
                        identifier: "ui.danmakuKit.settings.blockColorful"
                    )
                }
                .padding(12)
            }

            card {
                VStack(spacing: 0) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            advancedExpandedBinding.wrappedValue.toggle()
                        }
                    } label: {
                        HStack {
                            Text("高级轨道布局")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(advancedExpandedBinding.wrappedValue ? 90 : 0))
                        }
                        .padding(14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if advancedExpandedBinding.wrappedValue {
                        divider

                        DanmakuSettingsSlider(
                            title: "轨道高度",
                            systemImage: "rectangle.stack",
                            value: doubleBinding(\.trackHeight),
                            range: 22...60,
                            step: 2,
                            valueText: "\(Int(settings.danmakuKit.trackHeight.rounded())) pt"
                        )
                        .accessibilityIdentifier("ui.danmakuKit.settings.trackHeight")
                        .padding(14)

                        divider

                        DanmakuSettingsSlider(
                            title: "顶部轨道留白",
                            systemImage: "arrow.up.to.line",
                            value: doubleBinding(\.topPadding),
                            range: 0...100,
                            step: 4,
                            valueText: "\(Int(settings.danmakuKit.topPadding.rounded())) pt"
                        )
                        .accessibilityIdentifier("ui.danmakuKit.settings.topPadding")
                        .padding(14)

                        divider

                        DanmakuSettingsSlider(
                            title: "底部轨道留白",
                            systemImage: "arrow.down.to.line",
                            value: doubleBinding(\.bottomPadding),
                            range: 0...100,
                            step: 4,
                            valueText: "\(Int(settings.danmakuKit.bottomPadding.rounded())) pt"
                        )
                        .accessibilityIdentifier("ui.danmakuKit.settings.bottomPadding")
                        .padding(14)
                    }
                }
            }
        }
    }

    private func typeFilterChip(
        title: String,
        isOn: Binding<Bool>,
        identifier: String
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let active = isOn.wrappedValue
        return Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack {
                Text(title)
                    .font(.footnote.weight(active ? .semibold : .regular))
                    .foregroundStyle(active ? Color.accentColor : Color.primary)
                Spacer()
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(active ? style.activeTileBackground : style.pillBackground, in: shape)
            .overlay {
                shape.strokeBorder(active ? style.activeTileBorder : .clear, lineWidth: 0.7)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private var divider: some View {
        Rectangle()
            .fill(style.dividerColor)
            .frame(height: 0.5)
            .padding(.leading, 14)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return content()
            .background(style.cardBackground, in: shape)
            .overlay {
                shape.strokeBorder(style.cardBorder, lineWidth: 0.6)
            }
    }

    private func boolBinding(
        _ keyPath: WritableKeyPath<DanmakuKitRenderSettings, Bool>
    ) -> Binding<Bool> {
        Binding(
            get: { settings.danmakuKit[keyPath: keyPath] },
            set: { newValue in updateKitSettings { $0[keyPath: keyPath] = newValue } }
        )
    }

    private func doubleBinding(
        _ keyPath: WritableKeyPath<DanmakuKitRenderSettings, Double>
    ) -> Binding<Double> {
        Binding(
            get: { settings.danmakuKit[keyPath: keyPath] },
            set: { newValue in updateKitSettings { $0[keyPath: keyPath] = newValue } }
        )
    }

    private func updateKitSettings(_ update: (inout DanmakuKitRenderSettings) -> Void) {
        var nextSettings = settings
        var kitSettings = nextSettings.danmakuKit
        update(&kitSettings)
        nextSettings.danmakuKit = kitSettings
        updateSettings(nextSettings)
    }
}

struct DanmakuSettingsPortraitVisibilitySection: View {
    @Binding var hidesDanmakuInPortrait: Bool

    var body: some View {
        Section("竖屏播放") {
            DanmakuSettingsPortraitVisibilityContent(hidesDanmakuInPortrait: $hidesDanmakuInPortrait)
                .listRowBackground(Color.clear)
        }
    }
}

struct DanmakuSettingsPortraitVisibilityContent: View {
    @Binding var hidesDanmakuInPortrait: Bool

    var body: some View {
        Toggle("竖屏时隐藏弹幕", isOn: $hidesDanmakuInPortrait)
            .accessibilityIdentifier("ui.videoDetail.sheet.danmakuSettings.hidesInPortrait")
    }
}

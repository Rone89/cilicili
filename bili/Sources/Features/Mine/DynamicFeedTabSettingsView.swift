import SwiftUI

/// 动态页顶部分段选项的显隐与排序设置。
/// 仅使用系统原生控件：List/Form 行、Toggle、原生编辑（拖动）模式。
struct DynamicFeedTabSettingsView: View {
    @ObservedObject var libraryStore: LibraryStore
    @Environment(\.editMode) private var editMode

    private var visibleKinds: [DynamicFeedKind] {
        libraryStore.visibleDynamicFeedKinds
    }

    private var hiddenKinds: [DynamicFeedKind] {
        DynamicFeedKind.defaultOrder.filter { !visibleKinds.contains($0) }
    }

    private var isEditingOrder: Bool {
        editMode?.wrappedValue.isEditing == true
    }

    var body: some View {
        Form {
            Section {
                DynamicFeedDefaultLayoutPicker(libraryStore: libraryStore) {
                    Text("动态页默认样式")
                }
                .accessibilityIdentifier("settings.dynamicFeedTabs.layoutMode")
            } header: {
                MineSettingsSectionHeader(
                    "打开时默认样式",
                    info: "每次打开或切回动态页时默认使用此样式，页内右上角仍可临时切换。瀑布流与等高网格模式在 iPhone、iPhone Duo 与 iPad 上均可开启，会根据屏幕宽度自动调整为 2 至 5 列；等高网格统一按 16:9 视频卡片尺寸排布，超出比例的预览图居中裁切。"
                )
            }

            Section {
                ForEach(visibleKinds, id: \.self) { kind in
                    if isEditingOrder {
                        Text(kind.title)
                            .accessibilityIdentifier("settings.dynamicFeedTabs.row.\(kind.rawValue)")
                    } else {
                        Toggle(
                            kind.title,
                            isOn: visibilityBinding(kind)
                        )
                        .disabled(visibleKinds.count <= 1)
                        .accessibilityIdentifier("settings.dynamicFeedTabs.toggle.\(kind.rawValue)")
                    }
                }
                .onMove(perform: libraryStore.moveDynamicFeedKinds)
            } header: {
                MineSettingsSectionHeader(
                    "显示的选项",
                    info: "顶部分段按此顺序显示，至少保留一个选项。点右上角“编辑”后拖动可调整顺序；只保留一个选项时，动态页顶部改为显示「动态」大标题。"
                )
            }

            if !hiddenKinds.isEmpty {
                Section {
                    ForEach(hiddenKinds, id: \.self) { kind in
                        Toggle(
                            kind.title,
                            isOn: visibilityBinding(kind)
                        )
                        .accessibilityIdentifier("settings.dynamicFeedTabs.toggle.\(kind.rawValue)")
                    }
                } header: {
                    MineSettingsSectionHeader(
                        "已隐藏",
                        info: "重新开启后，该选项会按默认顺序回到顶部段中。"
                    )
                }
            }

            Section {
                Button("恢复默认") {
                    libraryStore.resetDynamicFeedTabs()
                }
                .accessibilityIdentifier("settings.dynamicFeedTabs.reset")
            }
        }
        .tint(libraryStore.appTintColor)
        .formStyle(.grouped)
        .standardPageHorizontalContentMargins(libraryStore.standardPageHorizontalInset)
        .nativeTopScrollEdgeEffect()
        .hiddenInlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
                    .accessibilityIdentifier("settings.dynamicFeedTabs.edit")
            }
        }
    }

    private func visibilityBinding(_ kind: DynamicFeedKind) -> Binding<Bool> {
        Binding(
            get: { visibleKinds.contains(kind) },
            set: { libraryStore.setDynamicFeedTab(kind, isVisible: $0) }
        )
    }
}

/// Shared menu picker for configuring the Dynamic page's default-on-open layout style.
struct DynamicFeedDefaultLayoutPicker<Label: View>: View {
    @ObservedObject var libraryStore: LibraryStore
    @ViewBuilder let label: () -> Label

    var body: some View {
        Picker(
            selection: Binding(
                get: { libraryStore.dynamicFeedDefaultLayoutMode },
                set: { libraryStore.setDynamicFeedDefaultLayoutMode($0) }
            )
        ) {
            ForEach(DynamicFeedLayoutMode.allCases) { mode in
                SwiftUI.Label(mode.title, systemImage: mode.systemImage)
                    .tag(mode)
            }
        } label: {
            label()
        }
        .pickerStyle(.menu)
    }
}

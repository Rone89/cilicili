import SwiftUI
import UIKit

/// Custom title row used when the root toolbar is hidden (one visible kind)
/// and on pushed pages. Multi-kind root pages render the same title and menu
/// in the native navigation toolbar instead.
struct DynamicTopBar: View {
    @ObservedObject var titleState: FeedChromeTitleState
    let kinds: [DynamicFeedKind]
    let currentKind: DynamicFeedKind
    var layoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    let onSelect: (DynamicFeedKind) -> Void
    var onSelectLayoutMode: ((DynamicFeedLayoutMode) -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            if titleState.progress <= 0.9 {
                DynamicTopBarTitle(title: currentKind.pageTitle, state: titleState)
            }
            Spacer(minLength: 8)
            if let onSelectLayoutMode {
                Menu {
                    Picker(
                        "信息流布局",
                        selection: Binding(
                            get: { layoutMode },
                            set: { onSelectLayoutMode($0) }
                        )
                    ) {
                        ForEach(DynamicFeedLayoutMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.systemImage)
                                .tag(mode)
                        }
                    }
                } label: {
                    Image(systemName: layoutMode.systemImage)
                        .frame(width: DynamicTopBarLayout.controlHeight, height: DynamicTopBarLayout.controlHeight)
                }
                .tint(.primary)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel("切换信息流布局")
                .accessibilityValue(layoutMode.title)
                .accessibilityIdentifier("dynamic.layoutMode.toggle")
            }
            if kinds.count > 1 {
                DynamicFeedKindMenu(kinds: kinds, current: currentKind, onSelect: onSelect)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: DynamicTopBarLayout.controlHeight)
        .frame(maxWidth: .infinity)
    }
}

enum DynamicTopBarLayout {
    static let controlHeight: CGFloat = 44
}

struct DynamicTopBarTitle: View {
    let title: String
    @ObservedObject var state: FeedChromeTitleState

    var body: some View {
        let progress = state.progress
        Text(title)
            .appTypography(.pageTitle, fallback: .largeTitle.bold())
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .fixedSize(horizontal: true, vertical: false)
            .offset(y: -progress * FeedChromeTitleState.slideDistance)
            .opacity(1 - progress)
            .accessibilityIdentifier("dynamic.feed.title")
            .accessibilityAddTraits(.isHeader)
            .allowsHitTesting(false)
    }
}

/// Liquid-glass circular icon button showing the current feed kind; tapping opens
/// a native menu whose selected kind carries a trailing checkmark.
private struct DynamicFeedKindMenu: View {
    let kinds: [DynamicFeedKind]
    let current: DynamicFeedKind
    let onSelect: (DynamicFeedKind) -> Void

    var body: some View {
        Menu {
            Picker(
                "切换动态选项",
                selection: Binding(
                    get: { current },
                    set: { nextKind in
                        guard nextKind != current else { return }
                        onSelect(nextKind)
                    }
                )
            ) {
                ForEach(kinds, id: \.self) { kind in
                    Label(kind.title, systemImage: kind.systemImage)
                        .tag(kind)
                }
            }
        } label: {
            Image(systemName: current.systemImage)
                .frame(width: DynamicTopBarLayout.controlHeight, height: DynamicTopBarLayout.controlHeight)
        }
        .tint(.primary)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel("切换动态选项")
        .accessibilityValue(current.title)
        .accessibilityIdentifier("dynamic.feedPicker")
    }
}

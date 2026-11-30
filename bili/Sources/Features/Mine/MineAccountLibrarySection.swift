import SwiftUI

struct MineAccountLibrarySection: View {
    let viewModel: MineViewModel
    let accountMessageViewModel: AccountMessageCenterViewModel
    let isLoggedIn: Bool
    let onOpenRoute: (MineOverlayRoute) -> Void

    var body: some View {
        Section {
            if isLoggedIn {
                MineAccountMessagesNavigationRow(
                    accountMessageViewModel: accountMessageViewModel,
                    onOpenMessages: { onOpenRoute(.accountMessages) }
                )
            }

            MineOverlayNavigationButton {
                onOpenRoute(.history)
            } label: {
                AccountLibraryButtonRow(
                    title: "观看记录",
                    systemImage: "clock.arrow.circlepath",
                    iconBackgroundColor: .teal
                )
            }

            MineOverlayNavigationButton {
                onOpenRoute(.favorites)
            } label: {
                AccountLibraryButtonRow(
                    title: "账号收藏",
                    systemImage: "star.fill",
                    iconBackgroundColor: .orange
                )
            }

            MineOverlayNavigationButton {
                onOpenRoute(.watchLater)
            } label: {
                AccountLibraryButtonRow(
                    title: "稍后再看",
                    systemImage: "clock.badge.checkmark",
                    iconBackgroundColor: .indigo
                )
            }
        } header: {
            Text("账号内容")
        }
    }
}

private struct MineAccountMessagesNavigationRow: View {
    @ObservedObject var accountMessageViewModel: AccountMessageCenterViewModel
    let onOpenMessages: () -> Void

    var body: some View {
        MineOverlayNavigationButton {
            onOpenMessages()
        } label: {
            AccountLibraryButtonRow(
                title: "账号消息",
                systemImage: "bell.badge",
                badgeText: accountMessageViewModel.totalUnreadBadgeText,
                iconBackgroundColor: .red
            )
        }
    }
}

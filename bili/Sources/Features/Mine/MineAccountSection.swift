import SwiftUI

struct MineAccountSection: View {
    let viewModel: MineViewModel
    @ObservedObject var sessionStore: SessionStore
    let onQRCodeLogin: () -> Void
    let onSMSLogin: () -> Void
    let onWebLogin: () -> Void
    let onOpenRoute: (MineOverlayRoute) -> Void

    var body: some View {
        Section {
            if sessionStore.isLoggedIn {
                MineAccountSwitcherMenu(
                    sessionStore: sessionStore,
                    onOpenRoute: onOpenRoute,
                    onLogoutAll: { viewModel.logout() }
                )

                MineOverlayNavigationButton {
                    onOpenRoute(.accountManagement)
                } label: {
                    SettingsNavigationRow(
                        title: "账号管理与分流",
                        subtitle: accountManagementSummary,
                        systemImage: "person.2.fill",
                        iconBackgroundColor: .blue
                    )
                }
                .accessibilityIdentifier("mine.account.management")
            } else {
                MineLoggedOutPanelContainer(
                    viewModel: viewModel,
                    onQRCodeLogin: onQRCodeLogin,
                    onSMSLogin: onSMSLogin,
                    onWebLogin: onWebLogin
                )
            }
        }
    }

    private var accountManagementSummary: String {
        let count = sessionStore.accounts.count
        return count > 1 ? "已登录 \(count) 个账号 · 切换与身份分配" : "添加账号或分配取流与互动身份"
    }

}

private struct MineLoggedOutPanelContainer: View {
    @ObservedObject var viewModel: MineViewModel
    let onQRCodeLogin: () -> Void
    let onSMSLogin: () -> Void
    let onWebLogin: () -> Void

    var body: some View {
        MineLoginPanelView(
            message: viewModel.loginMessage,
            onQRCodeLogin: onQRCodeLogin,
            onSMSLogin: onSMSLogin,
            onWebLogin: onWebLogin
        )
    }
}

private struct MineAccountSwitcherMenu: View {
    @ObservedObject var sessionStore: SessionStore
    let onOpenRoute: (MineOverlayRoute) -> Void
    let onLogoutAll: () -> Void

    @State private var errorMessage: String?

    var body: some View {
        Menu {
            Section("切换主账号") {
                ForEach(sessionStore.accounts) { account in
                    Button {
                        selectMainAccount(account.mid)
                    } label: {
                        Label {
                            Text(account.displayName)
                        } icon: {
                            Image(systemName: account.mid == sessionStore.mainAccountMID ? "checkmark.circle.fill" : "person.circle")
                        }
                    }
                }
            }

            Divider()

            Button {
                onOpenRoute(.accountManagement)
            } label: {
                Label("账号管理", systemImage: "person.2")
            }

            Button(role: .destructive) {
                onLogoutAll()
            } label: {
                Label(
                    sessionStore.accounts.count > 1 ? "退出所有账号" : "退出登录",
                    systemImage: "rectangle.portrait.and.arrow.right"
                )
            }
        } label: {
            HStack(spacing: 8) {
                MineLoggedInHeaderView(
                    avatarURLString: sessionStore.user?.face,
                    username: sessionStore.user?.uname ?? "Logged in",
                    uidText: "UID \(sessionStore.user?.mid ?? 0)"
                )

                Spacer(minLength: 8)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .alert("账号操作失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "请稍后重试")
        }
    }

    private func selectMainAccount(_ mid: Int) {
        do {
            try sessionStore.selectMainAccount(mid: mid)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

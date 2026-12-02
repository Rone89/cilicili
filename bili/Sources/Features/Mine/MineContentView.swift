import SwiftUI

struct MineContentView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let viewModel: MineViewModel
    let accountMessageViewModel: AccountMessageCenterViewModel
    @ObservedObject var sessionStore: SessionStore
    let libraryStore: LibraryStore
    let onQRCodeLogin: () -> Void
    let onSMSLogin: () -> Void
    let onWebLogin: () -> Void
    let onOpenRoute: (MineOverlayRoute) -> Void
    @Binding var searchText: String
    var isSearchFocused: FocusState<Bool>.Binding
    var titleState: FeedChromeTitleState? = nil

    var body: some View {
        Form {
            inlineSearchSection

            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                normalSections
            } else {
                MineSearchResultsSection(
                    query: searchText,
                    onOpenRoute: onOpenRoute
                )
            }
        }
        .tint(appTintColor)
        .formStyle(.grouped)
        .contentMargins(.top, 0, for: .scrollContent)
        .standardPageHorizontalContentMargins(LibraryStore.standardPageHorizontalInset)
        .formScrollsToTopOnRootTabReselection()
        .onScrollGeometryChange(for: MineTitleScrollSample.self) { geometry in
            MineTitleScrollSample(
                sum: geometry.contentOffset.y + geometry.contentInsets.top,
                insetsTop: geometry.contentInsets.top
            )
        } action: { _, sample in
            titleState?.update(scrollSum: sample.sum, insetsTop: sample.insetsTop)
        }
        .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
        .scrollDismissesKeyboard(.interactively)
    }

    private var inlineSearchSection: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("搜索我的页功能", text: $searchText)
                    .focused(isSearchFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit {
                        isSearchFocused.wrappedValue = false
                    }
                    .accessibilityIdentifier("mine.search.field")

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                    .accessibilityIdentifier("mine.search.clear")
                }

                if isSearchFocused.wrappedValue || !searchText.isEmpty {
                    Button("取消") {
                        searchText = ""
                        isSearchFocused.wrappedValue = false
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("mine.search.cancel")
                }
            }
            .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
            .listRowBackground(Color(.tertiarySystemFill))
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private var normalSections: some View {
        if let error = sessionStore.credentialStorageError {
            Section("账号读取暂不可用") {
                Text(error).foregroundStyle(.secondary)
                Button("重试读取账号") { sessionStore.retryCredentialStorage() }
                    .accessibilityIdentifier("mine.account.retryStorage")
            }
        }
        MineAccountSection(
            viewModel: viewModel,
            sessionStore: sessionStore,
            onQRCodeLogin: onQRCodeLogin,
            onSMSLogin: onSMSLogin,
            onWebLogin: onWebLogin,
            onOpenRoute: onOpenRoute
        )

        MineAccountLibrarySection(
            viewModel: viewModel,
            accountMessageViewModel: accountMessageViewModel,
            isLoggedIn: sessionStore.isLoggedIn,
            onOpenRoute: onOpenRoute
        )

        MineSettingsSection(
            libraryStore: libraryStore,
            onOpenRoute: onOpenRoute
        )
        MineAboutSection()

        if sessionStore.isLoggedIn {
            Section {
                Button(role: .destructive) {
                    viewModel.logout()
                } label: {
                    Text(sessionStore.accounts.count > 1 ? "退出所有账号" : "退出登录")
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .accessibilityIdentifier("mine.account.logout")
            }
        }
    }
}

struct MineTabBottomSearchAccessory: View {
    @Binding var text: String
    let onActivate: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        Button(action: onActivate) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)

                Text(displayText)
                    .foregroundStyle(text.isEmpty ? .secondary : .primary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: placement == .inline ? 40 : 44)
            .padding(.horizontal, placement == .inline ? 12 : 16)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mine.search.field")
    }

    private var displayText: String {
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
        return placement == .inline ? "搜索" : "搜索我的页功能"
    }
}

struct MineKeyboardSearchAccessory: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)

            TextField("搜索我的页功能", text: $text)
                .focused(isFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("mine.search.field")

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .padding(.horizontal, 16)
        .biliRegularGlassEffect(interactive: true, in: Capsule())
        .task {
            await Task.yield()
            isFocused.wrappedValue = true
        }
    }
}

private struct MineTitleScrollSample: Equatable {
    let sum: CGFloat
    let insetsTop: CGFloat
}

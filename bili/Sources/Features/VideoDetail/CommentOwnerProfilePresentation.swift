import SwiftUI

private struct CommentOwnerProfileRoute: Identifiable {
    let owner: VideoOwner

    var id: Int { owner.mid }
}

struct CommentOwnerProfileNavigationContainer<Content: View>: View {
    @Environment(\.commentSheetToolbarConfiguration) private var toolbarConfiguration
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    @Environment(\.openAppURLAction) private var openAppURL
    @State private var profileRoute: CommentOwnerProfileRoute?
    @ViewBuilder let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        Group {
            if splitSheetDismiss != nil {
                // Hosted inline inside the landscape split right column: avoid embedding a nested
                // NavigationStack inside the parent VideoDetail NavigationStack destination.
                commentContent
                    .scrollContentBackground(.hidden)
                    .background(.clear)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        inlineSplitHeader
                    }
                    .scrollEdgeEffectStyle(.soft, for: .top)
                    .background(.clear)
            } else {
                NavigationStack {
                    commentContent
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("返回", systemImage: "chevron.left", action: toolbarConfiguration.onDismiss)
                                    .tint(.primary)
                                    .accessibilityLabel("返回")
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("刷新", systemImage: "arrow.clockwise", action: toolbarConfiguration.onRefresh)
                                    .tint(.primary)
                                    .accessibilityLabel("刷新评论")
                            }
                        }
                }
                .toolbar(.visible, for: .navigationBar)
            }
        }
        .nativeBottomScrollEdgeBlurVisibility(isHidden: true)
        .sheet(item: $profileRoute) { route in
            NavigationStack {
                UploaderView(owner: route.owner, horizontalInset: 20)
                    .environment(\.openVideoOwnerRouteAction, nil)
                    .environment(\.openVideoAction, nil)
                    .environment(\.openLiveRoomAction, nil)
                    .environment(\.openPgcSeasonRouteAction, nil)
                    .videoDestinations()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭", systemImage: "xmark") {
                                profileRoute = nil
                            }
                            .tint(.primary)
                            .accessibilityIdentifier("comment.profile.close")
                        }
                    }
            }
            .softTopScrollEdgeContainer()
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .accessibilityIdentifier("comment.profile.sheet")
        }
    }

    private var commentContent: some View {
        content()
            .environment(\.openVideoOwnerRouteAction, openProfile)
            .environment(\.openAppURLAction, openCommentURL)
            .environment(\.openVideoAction, nil)
            .environment(\.openLiveRoomAction, nil)
            .environment(\.openPgcSeasonRouteAction, nil)
    }

    private var inlineSplitHeader: some View {
        HStack {
            Button(action: toolbarConfiguration.onDismiss) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("返回")

            Spacer()

            Button(action: toolbarConfiguration.onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("刷新评论")
        }
        .padding(.horizontal, VideoDetailSplitSheetHeaderMetrics.floatingHeaderHorizontalPadding)
        .padding(.top, VideoDetailSplitSheetHeaderMetrics.floatingHeaderTopPadding)
        .padding(.bottom, VideoDetailSplitSheetHeaderMetrics.floatingHeaderBottomPadding)
    }

    private func openProfile(_ owner: VideoOwner) {
        guard owner.mid > 0 else { return }

        profileRoute = CommentOwnerProfileRoute(owner: owner)
    }

    private func openCommentURL(_ url: URL) {
        if let owner = AppLinkRouter.userOwner(from: url) {
            openProfile(owner)
        } else {
            openAppURL?(url)
        }
    }
}

struct CommentThreadNavigationContainer<Destination: Hashable, RootContent: View, DestinationContent: View>: View {
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    @Environment(\.openAppURLAction) private var openAppURL
    @Binding var path: [Destination]
    let onDismiss: () -> Void
    let onRefreshRoot: () -> Void
    let onRefreshDestination: (Destination) -> Void
    @ViewBuilder let rootContent: () -> RootContent
    @ViewBuilder let destinationContent: (Destination) -> DestinationContent
    @State private var profileRoute: CommentOwnerProfileRoute?

    var body: some View {
        Group {
            if splitSheetDismiss != nil {
                Group {
                    if let activeDestination = path.last {
                        wrappedContent(destinationContent(activeDestination))
                    } else {
                        wrappedContent(rootContent())
                    }
                }
                .scrollContentBackground(.hidden)
                .background(.clear)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .top, spacing: 0) {
                    inlineSplitHeader
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
                .background(.clear)
            } else {
                NavigationStack(path: $path) {
                    wrappedContent(rootContent())
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("返回", systemImage: "chevron.left", action: onDismiss)
                                    .tint(.primary)
                                    .accessibilityLabel("返回")
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("刷新", systemImage: "arrow.clockwise", action: onRefreshRoot)
                                    .tint(.primary)
                                    .accessibilityLabel("刷新评论")
                            }
                        }
                        .navigationDestination(for: Destination.self) { destination in
                            wrappedContent(destinationContent(destination))
                                .toolbar {
                                    ToolbarItem(placement: .topBarTrailing) {
                                        Button("刷新", systemImage: "arrow.clockwise") {
                                            onRefreshDestination(destination)
                                        }
                                        .tint(.primary)
                                        .accessibilityLabel("刷新对话")
                                    }
                                }
                        }
                }
                .toolbar(.visible, for: .navigationBar)
            }
        }
        .nativeBottomScrollEdgeBlurVisibility(isHidden: true)
        .sheet(item: $profileRoute) { route in
            NavigationStack {
                UploaderView(owner: route.owner, horizontalInset: 20)
                    .environment(\.openVideoOwnerRouteAction, nil)
                    .environment(\.openVideoAction, nil)
                    .environment(\.openLiveRoomAction, nil)
                    .environment(\.openPgcSeasonRouteAction, nil)
                    .videoDestinations()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭", systemImage: "xmark") {
                                profileRoute = nil
                            }
                            .tint(.primary)
                            .accessibilityIdentifier("comment.profile.close")
                        }
                    }
            }
            .softTopScrollEdgeContainer()
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .accessibilityIdentifier("comment.profile.sheet")
        }
    }

    private func wrappedContent<Page: View>(_ page: Page) -> some View {
        page
            .environment(\.openVideoOwnerRouteAction, openProfile)
            .environment(\.openAppURLAction, openCommentURL)
            .environment(\.openVideoAction, nil)
            .environment(\.openLiveRoomAction, nil)
            .environment(\.openPgcSeasonRouteAction, nil)
    }

    private var inlineSplitHeader: some View {
        HStack {
            Button(action: handleSplitBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("返回")

            Spacer()

            Button(action: handleSplitRefresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(path.isEmpty ? "刷新评论" : "刷新对话")
        }
        .padding(.horizontal, VideoDetailSplitSheetHeaderMetrics.floatingHeaderHorizontalPadding)
        .padding(.top, VideoDetailSplitSheetHeaderMetrics.floatingHeaderTopPadding)
        .padding(.bottom, VideoDetailSplitSheetHeaderMetrics.floatingHeaderBottomPadding)
    }

    private func handleSplitBack() {
        if !path.isEmpty {
            withAnimation(.smooth(duration: 0.22)) {
                _ = path.popLast()
            }
        } else {
            onDismiss()
        }
    }

    private func handleSplitRefresh() {
        if let activeDestination = path.last {
            onRefreshDestination(activeDestination)
        } else {
            onRefreshRoot()
        }
    }

    private func openProfile(_ owner: VideoOwner) {
        guard owner.mid > 0 else { return }

        profileRoute = CommentOwnerProfileRoute(owner: owner)
    }

    private func openCommentURL(_ url: URL) {
        if let owner = AppLinkRouter.userOwner(from: url) {
            openProfile(owner)
        } else {
            openAppURL?(url)
        }
    }
}

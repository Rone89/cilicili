import SwiftUI

/// 将直播详情正式接入与视频详情一致的 UIKit 播放外壳。
struct LiveRoomShellRepresentable: UIViewControllerRepresentable {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.navigationHistoryContext) private var navigationHistory
    @ObservedObject var viewModel: LiveRoomViewModel
    let usesTransparentNavigationBar: Bool
    @Binding var hidesSystemChrome: Bool

    func makeUIViewController(context _: Context) -> LiveRoomShellViewController {
        let chromeVisibility = $hidesSystemChrome
        return LiveRoomShellViewController(
            viewModel: viewModel,
            dependencies: dependencies,
            usesTransparentNavigationBar: usesTransparentNavigationBar,
            onSystemChromeVisibilityChange: { isHidden in
                chromeVisibility.wrappedValue = isHidden
            },
            onOpenAnchorProfile: { owner in
                if let openVideoOwnerRoute {
                    openVideoOwnerRoute(owner)
                } else {
                    navigationHistory?.path.wrappedValue.append(owner)
                }
            }
        )
    }

    func updateUIViewController(_: LiveRoomShellViewController, context _: Context) {}

    static func dismantleUIViewController(_ controller: LiveRoomShellViewController, coordinator _: Void) {
        controller.dismantleSurfaceHostIfNeeded()
        controller.restoreNavigationBarInteraction()
    }
}

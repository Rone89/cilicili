import SwiftUI

@MainActor
struct VideoDetailViewCloseActions {
    let holder: VideoDetailViewModelHolder
    let dismiss: DismissAction
    let onRequestClose: (() -> Void)?
    let onPopOne: (() -> Void)?

    func dismissVideoDetail(
        presentationState: Binding<VideoDetailViewPresentationState>
    ) {
        performExit(presentationState: presentationState) {
            if let onRequestClose {
                onRequestClose()
            } else {
                dismiss()
            }
        }
    }

    /// 返回按钮：只 pop 一层（回到上一个详情页或来源页）。复用与
    /// dismissVideoDetail 相同的播放清理，但走 onPopOne（removeLast）而非清空整栈。
    func popOneVideoLevel(
        presentationState: Binding<VideoDetailViewPresentationState>
    ) {
        performExit(presentationState: presentationState) {
            if let onPopOne {
                onPopOne()
            } else if let onRequestClose {
                onRequestClose()
            } else {
                dismiss()
            }
        }
    }

    private func performExit(
        presentationState: Binding<VideoDetailViewPresentationState>,
        navigate: () -> Void
    ) {
        guard !presentationState.wrappedValue.isClosingDetail else { return }
        presentationState.wrappedValue.isClosingDetail = true
        PlayerMetricsLog.diagnostic("detailClose performExit id=\(holder.viewModel?.detail.bvid ?? "-")")
        holder.viewModel?.markExitingVideoDetailRoute()
        holder.viewModel?.stopPlaybackForNavigation()
        navigate()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            presentationState.wrappedValue.isClosingDetail = false
        }
    }
}

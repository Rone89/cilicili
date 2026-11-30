import Foundation

@MainActor
struct CommentDialogStateContentActions {
    let reloadDialog: () async -> Void
    let loadMoreDialog: () async -> Void

    init(
        reloadDialog: @escaping () async -> Void,
        loadMoreDialog: @escaping () async -> Void = {}
    ) {
        self.reloadDialog = reloadDialog
        self.loadMoreDialog = loadMoreDialog
    }

    func reloadDialogAction() {
        Task { await reloadDialog() }
    }

    func loadMoreDialogAction() {
        Task { await loadMoreDialog() }
    }
}

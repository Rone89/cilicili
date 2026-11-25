import SwiftUI

struct MineTopBar: ToolbarContent {
    @Environment(\.rootHiddenPageSwitcher) private var rootHiddenPageSwitcher
    let titleState: FeedChromeTitleState
    let isRootTabContent: Bool

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        if isRootTabContent, let rootHiddenPageSwitcher {
            ToolbarItem(placement: .topBarTrailing) {
                RootHiddenPageSwitcherButton(switcher: rootHiddenPageSwitcher)
            }
        }
    }
}

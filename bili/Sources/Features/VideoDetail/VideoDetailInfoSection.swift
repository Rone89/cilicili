import SwiftUI

struct VideoDetailInfoBlock: View {
    @ObservedObject var store: VideoDetailDescriptionRenderStore
    let defaultExpanded: Bool
    @State private var isExpanded: Bool

    init(
        store: VideoDetailDescriptionRenderStore,
        defaultExpanded: Bool = LibraryStore.defaultVideoDetailDefaultExpandDescriptionEnabled
    ) {
        self.store = store
        self.defaultExpanded = defaultExpanded
        _isExpanded = State(initialValue: defaultExpanded)
    }

    var body: some View {
        Group {
            if store.hasResolvedDetailMetadata {
                VideoDetailResolvedInfoContent(
                    store: store,
                    isExpanded: defaultExpanded ? .constant(true) : $isExpanded,
                    allowsCollapse: !defaultExpanded
                )
            } else {
                VideoDetailInfoLoadingPlaceholder(
                    titleText: store.titleText,
                    isExpanded: defaultExpanded
                )
            }
        }
        .onChange(of: store.videoIdentity) { oldValue, newValue in
            guard !oldValue.isEmpty, oldValue != newValue else { return }
            isExpanded = defaultExpanded
        }
        .onChange(of: defaultExpanded) { _, newValue in
            isExpanded = newValue
        }
    }
}

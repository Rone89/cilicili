import Combine

struct VideoDetailLifecycleSubscriptionState {
    var filterCancellable: AnyCancellable?
    var sponsorBlockCancellable: AnyCancellable?
}

extension VideoDetailViewModel {
    var filterCancellable: AnyCancellable? {
        get { lifecycleSubscriptionState.filterCancellable }
        set { lifecycleSubscriptionState.filterCancellable = newValue }
    }

    var sponsorBlockCancellable: AnyCancellable? {
        get { lifecycleSubscriptionState.sponsorBlockCancellable }
        set { lifecycleSubscriptionState.sponsorBlockCancellable = newValue }
    }
}

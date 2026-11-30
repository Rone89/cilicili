import SwiftUI

struct HomeFeedVideoCardButton: View, Equatable {
    let metrics: HomeFeedLayoutMetrics
    let video: VideoItem
    let display: VideoCardDisplayModel
    let actions: HomeFeedContentActions

    static func == (lhs: HomeFeedVideoCardButton, rhs: HomeFeedVideoCardButton) -> Bool {
        lhs.metrics == rhs.metrics
            && lhs.video == rhs.video
            && lhs.display == rhs.display
            && lhs.actions.recommendationFeedback?.canSubmit == rhs.actions.recommendationFeedback?.canSubmit
            && lhs.actions.recommendationFeedback?.canSynchronizeBlock == rhs.actions.recommendationFeedback?.canSynchronizeBlock
            && lhs.actions.recommendationFeedback?.isBusy == rhs.actions.recommendationFeedback?.isBusy
    }

    var body: some View {
        cardButton.modifier(HomeRecommendationFeedbackMenu(
            video: video,
            metrics: metrics,
            actions: actions.recommendationFeedback,
            onTap: { (actions.onVideoSelect ?? actions.onVideoTap)(video) },
            onPress: { actions.onVideoPress(video) }
        ))
    }

    @ViewBuilder
    private var cardButton: some View {
        if let onVideoSelect = actions.onVideoSelect {
            Button {
                onVideoSelect(video)
            } label: {
                HomeFeedVideoCardLabel(
                    metrics: metrics,
                    display: display
                )
            }
            .buttonStyle(.plain)
            .buttonStyle(PressPreloadButtonStyle {
                actions.onVideoPress(video)
            })
        } else {
            Button {
                actions.onVideoTap(video)
            } label: {
                HomeFeedVideoCardLabel(
                    metrics: metrics,
                    display: display
                )
            }
            .buttonStyle(PressPreloadButtonStyle {
                actions.onVideoPress(video)
            })
        }
    }
}

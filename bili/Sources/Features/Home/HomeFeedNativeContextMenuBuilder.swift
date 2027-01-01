import SwiftUI
import UIKit

@MainActor enum HomeFeedNativeContextMenuBuilder {
    static func blockTitle(for video: VideoItem) -> String {
        let name = video.owner?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty || name == "Unknown" || name == "未知用户" ? "屏蔽该 UP？" : "屏蔽「\(name)」？"
    }

    static func makeMenu(
        for video: VideoItem,
        cardMenuActions: HomeVideoCardMenuActions?,
        recommendationFeedback: HomeRecommendationFeedbackActions?
    ) -> UIMenu? {
        guard
            HomeVideoCardContextMenuPolicy.hasAnyMenuAction(
                for: video, cardMenuActions: cardMenuActions, recommendationFeedback: recommendationFeedback)
        else { return nil }

        var sections = [UIMenuElement]()
        if let cardMenuActions {
            var primaryItems = [UIMenuElement]()
            if cardMenuActions.canAddWatchLater, (video.aid ?? 0) > 0 {
                primaryItems.append(
                    UIAction(title: "添加到稍后再看", image: UIImage(systemName: "clock.badge.plus")) { _ in
                        Task { await cardMenuActions.addToWatchLater(video) }
                    })
            }
            if let owner = video.owner, owner.mid > 0 {
                primaryItems.append(
                    UIAction(title: "查看 UP 主空间", image: UIImage(systemName: "person.crop.rectangle")) { _ in
                        cardMenuActions.openOwnerSpace(owner)
                    })
            }
            if !primaryItems.isEmpty {
                sections.append(UIMenu(options: .displayInline, children: primaryItems))
            }

            var copyItems = [UIMenuElement]()
            if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                copyItems.append(
                    UIAction(title: "复制视频链接", image: UIImage(systemName: "link")) { _ in
                        cardMenuActions.onCopyText(shareURL.absoluteString, "已复制视频链接")
                    })
            }
            if let bvid = HomeVideoCardContextMenuPolicy.normalizedBVID(for: video) {
                copyItems.append(
                    UIAction(title: "复制 BV 号", image: UIImage(systemName: "number")) { _ in
                        cardMenuActions.onCopyText(bvid, "已复制 \(bvid)")
                    })
            }
            if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                copyItems.append(
                    UIAction(title: "分享视频", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                        Haptics.light()
                        if let onShare = cardMenuActions.onShareVideo {
                            onShare(shareURL, video.title)
                        } else {
                            HomeVideoActivitySharePresenter.present(url: shareURL, title: video.title)
                        }
                    })
            }
            if !copyItems.isEmpty {
                sections.append(UIMenu(options: .displayInline, children: copyItems))
            }

            if recommendationFeedback == nil, let localFeedback = cardMenuActions.localNegativeFeedback {
                var localItems = [UIMenuElement]()
                if let explain = localFeedback.explainRecommendation {
                    localItems.append(
                        UIAction(title: "查看推荐依据", image: UIImage(systemName: "sparkles")) { _ in
                            explain(video)
                        })
                }
                localItems.append(
                    UIAction(title: "不感兴趣", image: UIImage(systemName: "hand.thumbsdown")) { _ in
                        localFeedback.dislikeVideo(video)
                    })
                if let regionTitle = localFeedback.reduceRegionTitle?(video),
                    let reduceRegion = localFeedback.reduceRegion
                {
                    localItems.append(
                        UIAction(title: "减少推荐「\(regionTitle)」分区", image: UIImage(systemName: "minus.circle")) { _ in
                            reduceRegion(video)
                        })
                }
                if let owner = video.owner, owner.mid > 0, let blockOwner = localFeedback.blockOwnerLocally {
                    localItems.append(
                        UIAction(
                            title: "仅在本机屏蔽该 UP",
                            image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                            attributes: [.destructive]
                        ) { _ in blockOwner(owner) })
                }
                if !localItems.isEmpty {
                    sections.append(UIMenu(options: .displayInline, children: localItems))
                }
            }
        }

        if let actions = recommendationFeedback {
            var negativeItems = [UIMenuElement]()
            let attributes: UIMenuElement.Attributes = actions.isBusy ? [.disabled] : []
            if actions.canSubmit, let feedback = video.recommendationFeedback, feedback.hasReasons {
                let groups = [RecommendationFeedbackKind.dislike, .feedback].compactMap { kind -> UIMenu? in
                    let reasons = feedback.reasons(for: kind).map { reason in
                        UIAction(title: reason.name!, attributes: attributes) { _ in
                            Task { await actions.submit(video, kind, reason) }
                        }
                    }
                    guard !reasons.isEmpty else { return nil }
                    return UIMenu(title: kind == .dislike ? "不想看" : "反馈", options: .displayInline, children: reasons)
                }
                negativeItems.append(
                    UIMenu(title: "不感兴趣", image: UIImage(systemName: "hand.thumbsdown"), children: groups))
            } else if actions.canSubmit, (video.aid ?? 0) > 0, let fallbackDislike = actions.submitFallbackDislike {
                negativeItems.append(
                    UIAction(
                        title: "不感兴趣", image: UIImage(systemName: "hand.thumbsdown"), attributes: attributes
                    ) { _ in Task { await fallbackDislike(video) } })
            } else if let hideLocally = actions.hideLocally {
                negativeItems.append(
                    UIAction(
                        title: "不感兴趣（仅本机隐藏）", image: UIImage(systemName: "hand.thumbsdown"),
                        attributes: attributes
                    ) { _ in hideLocally(video) })
            }
            if let owner = video.owner, owner.mid > 0 {
                var blockActions: [UIMenuElement] = [
                    UIAction(
                        title: "仅在本机屏蔽", image: UIImage(systemName: "iphone"),
                        attributes: attributes.union(.destructive)
                    ) { _ in Task { await actions.block(owner, false) } }
                ]
                if actions.canSynchronizeBlock {
                    blockActions.append(
                        UIAction(
                            title: "拉黑并同步到 Bilibili", image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                            attributes: attributes.union(.destructive)
                        ) { _ in Task { await actions.block(owner, true) } })
                }
                let blockSubmenu = UIMenu(
                    title: blockTitle(for: video) + "\n之后首页推荐将不再显示该 UP 的内容。",
                    options: .displayInline,
                    children: blockActions)
                negativeItems.append(
                    UIMenu(
                        title: "屏蔽该 UP", image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                        children: [blockSubmenu]))
            }
            if !negativeItems.isEmpty {
                sections.append(UIMenu(options: .displayInline, children: negativeItems))
            }
        }
        return sections.isEmpty ? nil : UIMenu(children: sections)
    }

    static func makeAccessibilityActions(
        for video: VideoItem,
        cardMenuActions: HomeVideoCardMenuActions?,
        recommendationFeedback: HomeRecommendationFeedbackActions?
    ) -> [UIAccessibilityCustomAction] {
        var result: [UIAccessibilityCustomAction] = []
        if let cardMenuActions {
            if cardMenuActions.canAddWatchLater, (video.aid ?? 0) > 0 {
                result.append(
                    UIAccessibilityCustomAction(name: "添加到稍后再看") { _ in
                        Task { await cardMenuActions.addToWatchLater(video) }
                        return true
                    })
            }
            if let owner = video.owner, owner.mid > 0 {
                result.append(
                    UIAccessibilityCustomAction(name: "查看 UP 主空间") { _ in
                        cardMenuActions.openOwnerSpace(owner)
                        return true
                    })
            }
            if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                result.append(
                    UIAccessibilityCustomAction(name: "复制视频链接") { _ in
                        cardMenuActions.onCopyText(shareURL.absoluteString, "已复制视频链接")
                        return true
                    })
            }
            if let bvid = HomeVideoCardContextMenuPolicy.normalizedBVID(for: video) {
                result.append(
                    UIAccessibilityCustomAction(name: "复制 BV 号") { _ in
                        cardMenuActions.onCopyText(bvid, "已复制 \(bvid)")
                        return true
                    })
            }
            if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                result.append(
                    UIAccessibilityCustomAction(name: "分享视频") { _ in
                        Haptics.light()
                        if let onShare = cardMenuActions.onShareVideo {
                            onShare(shareURL, video.title)
                        } else {
                            HomeVideoActivitySharePresenter.present(url: shareURL, title: video.title)
                        }
                        return true
                    })
            }
        }
        if let actions = recommendationFeedback, !actions.isBusy {
            if actions.canSubmit, let feedback = video.recommendationFeedback,
                let firstReason = feedback.reasons(for: .dislike).first ?? feedback.reasons(for: .feedback).first
            {
                let kind: RecommendationFeedbackKind =
                    feedback.reasons(for: .dislike).isEmpty ? .feedback : .dislike
                result.append(
                    UIAccessibilityCustomAction(name: "不感兴趣") { _ in
                        Task { await actions.submit(video, kind, firstReason) }
                        return true
                    })
            } else if actions.canSubmit, (video.aid ?? 0) > 0, let fallbackDislike = actions.submitFallbackDislike {
                result.append(
                    UIAccessibilityCustomAction(name: "不感兴趣") { _ in
                        Task { await fallbackDislike(video) }
                        return true
                    })
            } else if let hideLocally = actions.hideLocally {
                result.append(
                    UIAccessibilityCustomAction(name: "不感兴趣（仅本机隐藏）") { _ in
                        hideLocally(video)
                        return true
                    })
            }
            if let owner = video.owner, owner.mid > 0 {
                result.append(
                    UIAccessibilityCustomAction(name: "仅在本机屏蔽该 UP") { _ in
                        Task { await actions.block(owner, false) }
                        return true
                    })
            }
        }
        return result
    }
}

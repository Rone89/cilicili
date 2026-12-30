import Foundation
import SwiftUI
import UIKit

nonisolated enum VideoDetailNoticePresentationPolicy {
    static let standardDisplaySeconds: Double = 4.0
    static let assistiveDisplaySeconds: Double = 7.0
    static let supportsTapToDismiss = true
    static let minimumNoticeHeight: CGFloat = 44

    static func displayDurationSeconds(isVoiceOverRunning: Bool, isSwitchControlRunning: Bool) -> Double {
        (isVoiceOverRunning || isSwitchControlRunning) ? assistiveDisplaySeconds : standardDisplaySeconds
    }

    static func isPositiveConfirmation(_ message: String) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("已完成")
            || trimmed.hasPrefix("已更新")
            || trimmed.hasPrefix("已添加")
            || trimmed.hasPrefix("已从稍后再看移除")
            || trimmed.hasPrefix("已取消")
            || trimmed.hasPrefix("已复制")
            || (trimmed.hasPrefix("已转发") && !trimmed.contains("失败"))
            || trimmed.hasPrefix("本视频已完成")
    }
}

nonisolated enum VideoDetailTripleActionPolicy {
    static let actionTitle = "一键三连"
    static let completedMessage = "已完成一键三连"
    static let alreadyCompletedMessage = "本视频已完成三连支持"

    static func isAlreadyFullyTripled(isLiked: Bool, coinCount: Int, isFavorited: Bool) -> Bool {
        isLiked && coinCount >= 2 && isFavorited
    }

    static func targetCoinDelta(currentCoinCount: Int, maxCoinCount: Int = 2) -> Int {
        max(0, maxCoinCount - max(0, currentCoinCount))
    }

    static func defaultFavoriteFolder(in folders: [FavoriteFolder]) -> FavoriteFolder? {
        folders.first(where: \.isDefaultFolder)
            ?? folders.first(where: { $0.displayTitle == "默认收藏夹" })
            ?? folders.first
    }
}

struct VideoDetailInteractionNotice: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var store: VideoDetailInteractionRenderStore
    var topSpacing: CGFloat = VideoDetailSummarySpacingPolicy.noticeTopSpacing
    @State private var visibleFallbackMessage: String?
    @State private var dismissedInteractionMessage: String?
    private var activeFallbackMessage: String? {
        guard let message = visibleFallbackMessage, !message.isEmpty else { return nil }
        return message
    }
    private var activeInteractionMessage: String? {
        guard let message = store.interactionMessage, !message.isEmpty, dismissedInteractionMessage != message
        else { return nil }
        return message
    }
    var body: some View {
        Group {
            if activeFallbackMessage != nil || activeInteractionMessage != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if let message = activeFallbackMessage {
                        Button(action: dismissFallbackMessage) {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles.tv")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(appTintColor)
                                    .accessibilityHidden(true)
                                Text(message)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(minHeight: VideoDetailNoticePresentationPolicy.minimumNoticeHeight)
                            .background(
                                appTintColor.opacity(0.11),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(appTintColor.opacity(0.24), lineWidth: 0.6)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(message)
                        .accessibilityHint("轻点关闭提示")
                        .accessibilityAction(named: "关闭提示") { dismissFallbackMessage() }
                        .transition(.opacity)
                    }
                    if let message = activeInteractionMessage {
                        let isPositive = VideoDetailNoticePresentationPolicy.isPositiveConfirmation(message)
                        Button {
                            if reduceMotion {
                                dismissedInteractionMessage = message
                            } else {
                                withAnimation(.easeOut(duration: 0.18)) { dismissedInteractionMessage = message }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: isPositive ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isPositive ? appTintColor : .orange)
                                    .accessibilityHidden(true)
                                Text(message)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(minHeight: VideoDetailNoticePresentationPolicy.minimumNoticeHeight)
                            .background(
                                (isPositive ? appTintColor : Color.orange).opacity(0.11),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(message)
                        .accessibilityHint("轻点关闭提示")
                        .accessibilityAction(named: "关闭提示") { dismissedInteractionMessage = message }
                        .transition(.opacity)
                    }
                }
                .padding(.top, topSpacing)
            }
        }
        .onAppear { updateVisibleFallbackMessage(store.playbackFallbackMessage) }
        .onChange(of: store.playbackFallbackMessage) { _, message in
            updateVisibleFallbackMessage(message)
        }
        .onChange(of: store.interactionMessage) { _, message in
            dismissedInteractionMessage = nil
            if let message, !message.isEmpty {
                AccessibilityNotification.Announcement(message).post()
            }
        }
        .task(id: visibleFallbackMessage) {
            guard let message = visibleFallbackMessage, !message.isEmpty else { return }
            AccessibilityNotification.Announcement(message).post()
            let seconds = VideoDetailNoticePresentationPolicy.displayDurationSeconds(
                isVoiceOverRunning: UIAccessibility.isVoiceOverRunning,
                isSwitchControlRunning: UIAccessibility.isSwitchControlRunning)
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, visibleFallbackMessage == message else { return }
            dismissFallbackMessage()
        }
    }
    private func dismissFallbackMessage() {
        if reduceMotion {
            visibleFallbackMessage = nil
        } else {
            withAnimation(.easeOut(duration: 0.18)) { visibleFallbackMessage = nil }
        }
    }
    private func updateVisibleFallbackMessage(_ message: String?) {
        guard let message, !message.isEmpty else {
            visibleFallbackMessage = nil
            return
        }
        if reduceMotion {
            visibleFallbackMessage = message
        } else {
            withAnimation(.easeIn(duration: 0.18)) { visibleFallbackMessage = message }
        }
    }
}

extension VideoDetailViewModel {
    @discardableResult func toggleLike() async -> Bool {
        guard let aid = detail.aid else {
            interactionMessage = "视频信息未就绪，暂时无法点赞"
            return false
        }
        let bvid = detail.bvid
        let targetState = !interactionState.isLiked
        return await performInteractionMutation(.like, isCurrent: { isCurrentVideoContext(aid: aid, bvid: bvid) }) {
            do {
                try await api.toggleVideoLike(aid: aid, liked: targetState)
                guard isCurrentVideoContext(aid: aid, bvid: bvid) else { throw CancellationError() }
                interactionState.isLiked = targetState
            } catch {
                guard isCurrentVideoContext(aid: aid, bvid: bvid) else { throw CancellationError() }
                if let biliError = error as? BiliAPIError, case .api(let code, _) = biliError, code == 65004 {
                    interactionState.isLiked = targetState
                    interactionMessage = nil
                    return
                }
                guard
                    let verified = await verifiedInteractionStateAfterAmbiguousMutation(
                        error, aid: aid, bvid: bvid, matches: { $0.isLiked == targetState })
                else { throw error }
                interactionState = verified
                interactionMessage = nil
            }
        }
    }
    @discardableResult func addCoin(count requestedCount: Int = 1, like: Bool = true) async -> Bool {
        guard let aid = detail.aid else {
            interactionMessage = "视频信息未就绪，暂时无法投币"
            return false
        }
        let remainingCoinCount = max(0, 2 - interactionState.coinCount)
        guard remainingCoinCount > 0 else {
            interactionMessage = "这个视频已经投过 2 枚币了"
            return false
        }
        guard (1...remainingCoinCount).contains(requestedCount) else {
            interactionMessage = "当前最多还能投 \(remainingCoinCount) 枚币"
            return false
        }
        let bvid = detail.bvid
        let expectedCoinCount = interactionState.coinCount + requestedCount
        var confirmedLike = interactionState.isLiked
        let succeeded = await performInteractionMutation(
            .coin, isCurrent: { isCurrentVideoContext(aid: aid, bvid: bvid) }
        ) {
            do {
                let likedByCoin = try await api.addVideoCoin(aid: aid, multiply: requestedCount, selectLike: like)
                guard isCurrentVideoContext(aid: aid, bvid: bvid) else { throw CancellationError() }
                confirmedLike = confirmedLike || likedByCoin == true
                interactionState.coinCount = min(2, max(interactionState.coinCount, expectedCoinCount))
                if confirmedLike { interactionState.isLiked = true }
            } catch {
                guard isCurrentVideoContext(aid: aid, bvid: bvid) else { throw CancellationError() }
                guard
                    let verified = await verifiedInteractionStateAfterAmbiguousMutation(
                        error, aid: aid, bvid: bvid, matches: { $0.coinCount >= expectedCoinCount })
                else { throw error }
                interactionState = verified
                interactionMessage = nil
                confirmedLike = confirmedLike || interactionState.isLiked
            }
        }
        if succeeded, confirmedLike, isCurrentVideoContext(aid: aid, bvid: bvid) { interactionState.isLiked = true }
        return succeeded
    }
    @discardableResult func performTripleAction() async -> Bool {
        guard let aid = detail.aid else {
            interactionMessage = "视频信息未就绪，暂时无法一键三连"
            return false
        }
        if VideoDetailTripleActionPolicy.isAlreadyFullyTripled(
            isLiked: interactionState.isLiked,
            coinCount: interactionState.coinCount,
            isFavorited: interactionState.isFavorited)
        {
            interactionMessage = VideoDetailTripleActionPolicy.alreadyCompletedMessage
            return true
        }
        let bvid = detail.bvid
        let coinDelta = VideoDetailTripleActionPolicy.targetCoinDelta(currentCoinCount: interactionState.coinCount)
        let succeeded = await performInteractionMutation(
            .triple, isCurrent: { isCurrentVideoContext(aid: aid, bvid: bvid) }
        ) {
            if coinDelta > 0 {
                let likedByCoin = try await api.addVideoCoin(aid: aid, multiply: coinDelta, selectLike: true)
                guard isCurrentVideoContext(aid: aid, bvid: bvid) else { throw CancellationError() }
                interactionState.coinCount = min(2, interactionState.coinCount + coinDelta)
                if likedByCoin == true || interactionState.isLiked {
                    interactionState.isLiked = true
                } else {
                    try? await api.toggleVideoLike(aid: aid, liked: true)
                    guard isCurrentVideoContext(aid: aid, bvid: bvid) else { throw CancellationError() }
                    interactionState.isLiked = true
                }
            } else if !interactionState.isLiked {
                try await api.toggleVideoLike(aid: aid, liked: true)
                guard isCurrentVideoContext(aid: aid, bvid: bvid) else { throw CancellationError() }
                interactionState.isLiked = true
            }
            if !interactionState.isFavorited {
                let folders: [FavoriteFolder]
                if !favoriteFolders.isEmpty {
                    folders = favoriteFolders
                } else {
                    folders = try await api.fetchFavoriteFolders(for: aid)
                }
                guard isCurrentVideoContext(aid: aid, bvid: bvid) else { throw CancellationError() }
                if let defaultFolder = VideoDetailTripleActionPolicy.defaultFavoriteFolder(in: folders) {
                    do {
                        try await api.setVideoFavorite(aid: aid, addFolderIDs: [defaultFolder.id], removeFolderIDs: [])
                    } catch {
                        guard isCurrentVideoContext(aid: aid, bvid: bvid) else { throw CancellationError() }
                        guard
                            await verifiedInteractionStateAfterAmbiguousMutation(
                                error, aid: aid, bvid: bvid, matches: { $0.isFavorited }) != nil
                        else { throw error }
                    }
                    guard isCurrentVideoContext(aid: aid, bvid: bvid) else { throw CancellationError() }
                    interactionState.isFavorited = true
                    recordFavoriteFolderMutation(
                        aid: aid, addedFolderIDs: [defaultFolder.id], removedFolderIDs: [], baseFolders: folders)
                    if let refreshed = try? await api.fetchFavoriteFolders(for: aid),
                        isCurrentVideoContext(aid: aid, bvid: bvid)
                    {
                        applyFetchedFavoriteFolders(refreshed, aid: aid)
                    }
                }
            }
        }
        if succeeded, isCurrentVideoContext(aid: aid, bvid: bvid) {
            interactionMessage = VideoDetailTripleActionPolicy.completedMessage
        }
        return succeeded
    }
    @discardableResult func toggleFollow() async -> Bool {
        guard let mid = detail.owner?.mid, mid > 0 else {
            interactionMessage = "暂时无法关注该 UP 主"
            return false
        }
        return await toggleFollow(mid: mid)
    }
    @discardableResult func toggleFollow(mid targetMID: Int) async -> Bool {
        guard targetMID > 0 else {
            interactionMessage = "暂时无法关注该 UP 主"
            return false
        }
        let currentUserMID = sessionStore.user?.mid ?? sessionStore.mainAccountMID
        guard currentUserMID != targetMID else { return false }
        let bvid = detail.bvid
        let primaryOwnerMID = detail.owner?.mid
        let isPrimaryOwner = (primaryOwnerMID == targetMID)
        let targetState = !interactionState.isFollowing(mid: targetMID, primaryOwnerMID: primaryOwnerMID)
        if isPrimaryOwner {
            mutatingFollowMIDs.insert(targetMID)
            defer { mutatingFollowMIDs.remove(targetMID) }
            return await performInteractionMutation(
                .follow, isCurrent: { isCurrentVideoContext(bvid: bvid, ownerMID: primaryOwnerMID) }
            ) {
                try await api.setUploaderFollowing(mid: targetMID, following: targetState)
                guard isCurrentVideoContext(bvid: bvid, ownerMID: primaryOwnerMID) else { throw CancellationError() }
                interactionState.isFollowing = targetState
                interactionState.staffFollowingByMID[targetMID] = targetState
            }
        }
        guard !isPlaybackInvalidatedForNavigation, !mutatingFollowMIDs.contains(targetMID) else { return false }
        mutatingFollowMIDs.insert(targetMID)
        interactionMutationRevision += 1
        interactionMessage = nil
        defer {
            if !isPlaybackInvalidatedForNavigation {
                mutatingFollowMIDs.remove(targetMID)
            }
        }
        do {
            try await api.setUploaderFollowing(mid: targetMID, following: targetState)
            guard !isPlaybackInvalidatedForNavigation, isCurrentVideoContext(bvid: bvid) else { return false }
            interactionState.staffFollowingByMID[targetMID] = targetState
            return true
        } catch {
            guard !isPlaybackInvalidatedForNavigation, isCurrentVideoContext(bvid: bvid) else { return false }
            if case BiliAPIError.missingSESSDATA = error {
                interactionMessage = "请先登录后再进行互动操作"
            } else {
                interactionMessage = error.localizedDescription
            }
            return false
        }
    }
    @discardableResult func performInteractionMutation(
        _ kind: VideoDetailInteractionMutationKind, isCurrent: () -> Bool = { true }, operation: () async throws -> Void
    ) async -> Bool {
        guard !isPlaybackInvalidatedForNavigation, !isMutatingInteraction else { return false }
        let previousState = interactionState
        let previousStat = detail.stat
        setInteractionMutationActive(true, for: kind)
        interactionMutationRevision += 1
        interactionMessage = nil
        defer { if !isPlaybackInvalidatedForNavigation { setInteractionMutationActive(false, for: kind) } }
        do {
            try await operation()
            guard !isPlaybackInvalidatedForNavigation, isCurrent() else { return false }
            let likeDelta =
                (interactionState.isLiked == previousState.isLiked) ? 0 : (interactionState.isLiked ? 1 : -1)
            let coinDelta = max(0, interactionState.coinCount - previousState.coinCount)
            let favoriteDelta =
                (interactionState.isFavorited == previousState.isFavorited) ? 0 : (interactionState.isFavorited ? 1 : -1)
            if likeDelta != 0 || coinDelta != 0 || favoriteDelta != 0 {
                detail = detail.updatingInteractionCounts(
                    likeDelta: likeDelta, coinDelta: coinDelta, favoriteDelta: favoriteDelta)
            }
            let optimisticStat = detail.stat
            await refreshDetailMetadata(
                preserving: VideoDetailInteractionMutationConfirmation(
                    kind: kind, state: interactionState, previousStat: previousStat, optimisticStat: optimisticStat))
            return true
        } catch {
            guard !isPlaybackInvalidatedForNavigation, isCurrent() else { return false }
            if case BiliAPIError.missingSESSDATA = error {
                interactionMessage = "请先登录后再进行互动操作"
            } else {
                interactionMessage = error.localizedDescription
            }
            return false
        }
    }
    func refreshInteractionMutationAggregate() {
        let nextValue = isMutatingLike || isMutatingCoin || isMutatingFavorite || isMutatingFollow
        if isMutatingInteraction != nextValue { isMutatingInteraction = nextValue }
    }
    func setInteractionMutationActive(_ active: Bool, for kind: VideoDetailInteractionMutationKind) {
        switch kind {
        case .like: isMutatingLike = active
        case .coin: isMutatingCoin = active
        case .favorite: isMutatingFavorite = active
        case .follow: isMutatingFollow = active
        case .triple:
            isMutatingLike = active
            isMutatingCoin = active
            isMutatingFavorite = active
        }
    }
    private func verifiedInteractionStateAfterAmbiguousMutation(
        _ error: Error, aid: Int, bvid: String, matches: (VideoInteractionState) -> Bool
    ) async -> VideoInteractionState? {
        guard VideoDetailInteractionReliabilityPolicy.shouldVerifyAmbiguousMutationResult(after: error) else {
            return nil
        }
        for delay in [250_000_000, 650_000_000] as [UInt64] {
            do { try await Task.sleep(nanoseconds: delay) } catch { return nil }
            guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation, isCurrentVideoContext(aid: aid, bvid: bvid)
            else { return nil }
            guard var state = try? await api.fetchVideoInteractionState(aid: aid, bvid: bvid) else { continue }
            guard isCurrentVideoContext(aid: aid, bvid: bvid) else { return nil }
            if let isFollowing = uploaderProfile?.following { state.isFollowing = isFollowing }
            if matches(state) { return state }
        }
        return nil
    }
    func refreshDetailMetadata(preserving confirmation: VideoDetailInteractionMutationConfirmation? = nil) async {
        let bvid = detail.bvid
        let aid = detail.aid
        do {
            let updated: VideoItem
            if detail.bvid.hasPrefix("av"), let aid = detail.aid, aid > 0 {
                updated = try await api.fetchVideoDetail(aid: aid)
            } else if !detail.bvid.isEmpty {
                updated = try await api.fetchVideoDetail(bvid: detail.bvid)
            } else if let aid = detail.aid, aid > 0 {
                updated = try await api.fetchVideoDetail(aid: aid)
            } else {
                throw BiliAPIError.missingPayload
            }
            guard isCurrentVideoContext(aid: aid, bvid: bvid) else { return }
            if let confirmation {
                detail = updated.updatingStat(confirmation.reconcilingStat(updated.stat))
            } else {
                detail = updated
            }
            syncCommentsRenderStore()
            if selectedCID == nil { selectedCID = updated.pages?.first?.cid ?? updated.cid }
        } catch {}
        guard isCurrentVideoContext(aid: aid, bvid: bvid) else { return }
        if !isPortraitFeedPresentationActive {
            await loadUploaderProfile(bvid: bvid, aid: aid)
            guard isCurrentVideoContext(aid: aid, bvid: bvid) else { return }
        }
        await loadInteractionState(aid: aid, bvid: bvid, preserving: confirmation)
        guard isCurrentVideoContext(aid: aid, bvid: bvid) else { return }
        if detail.isCoAuthored {
            await loadStaffFollowRelations(for: detail.effectiveStaffMembers, bvid: bvid, aid: aid)
        }
    }
    func loadInteractionState(
        aid capturedAID: Int? = nil, bvid capturedBVID: String? = nil,
        preserving confirmation: VideoDetailInteractionMutationConfirmation? = nil
    ) async {
        let bvid = capturedBVID ?? detail.bvid
        guard let aid = capturedAID ?? detail.aid else { return }
        let capturedRevision = interactionMutationRevision
        do {
            var state = try await api.fetchVideoInteractionState(aid: aid, bvid: bvid)
            guard !Task.isCancelled, capturedRevision == interactionMutationRevision,
                isCurrentVideoContext(aid: aid, bvid: bvid)
            else { return }
            if let isFollowing = uploaderProfile?.following { state.isFollowing = isFollowing }
            var mergedStaffFollowing = interactionState.staffFollowingByMID
            if let primaryMID = detail.owner?.mid, primaryMID > 0 {
                mergedStaffFollowing[primaryMID] = state.isFollowing
            }
            state.staffFollowingByMID = mergedStaffFollowing
            if let confirmation { state = confirmation.reconciling(state) }
            interactionState = state
            if state.isFavorited {
                trackBackgroundTask(
                    Task { @MainActor [weak self, aid, bvid = detail.bvid] in
                        guard let self, !self.isPlaybackInvalidatedForNavigation,
                            self.isCurrentVideoContext(aid: aid, bvid: bvid)
                        else { return }
                        await self.loadFavoriteFoldersForCurrentVideo()
                    })
            }
            interactionMessage = nil
        } catch BiliAPIError.missingSESSDATA {
            guard !Task.isCancelled, capturedRevision == interactionMutationRevision,
                isCurrentVideoContext(aid: aid, bvid: bvid)
            else { return }
            interactionState.isFollowing = uploaderProfile?.following == true
        } catch {
            guard !Task.isCancelled, capturedRevision == interactionMutationRevision,
                isCurrentVideoContext(aid: aid, bvid: bvid)
            else { return }
            interactionMessage = "互动状态同步失败：\(error.localizedDescription)"
        }
    }
    func loadUploaderProfile(mid capturedMID: Int? = nil, bvid capturedBVID: String? = nil, aid capturedAID: Int? = nil)
        async
    {
        let mid = capturedMID ?? detail.owner?.mid
        let bvid = capturedBVID ?? detail.bvid
        let aid = capturedAID ?? detail.aid
        guard let mid, mid > 0 else {
            guard isCurrentVideoContext(aid: aid, bvid: bvid) else { return }
            uploaderProfile = nil
            interactionState.isFollowing = false
            return
        }
        do {
            let profile = try await api.fetchUploaderProfile(mid: mid)
            guard !Task.isCancelled, isCurrentVideoContext(aid: aid, bvid: bvid, ownerMID: mid) else { return }
            uploaderProfile = profile
            let isFollowing = profile.following == true
            interactionState.isFollowing = isFollowing
            interactionState.staffFollowingByMID[mid] = isFollowing
        } catch {
            guard !Task.isCancelled, isCurrentVideoContext(aid: aid, bvid: bvid, ownerMID: mid) else { return }
            uploaderProfile = nil
            interactionState.isFollowing = false
        }
    }
    func loadStaffFollowRelations(
        for capturedStaff: [VideoStaffMember]? = nil, bvid capturedBVID: String? = nil, aid capturedAID: Int? = nil
    ) async {
        let staff = capturedStaff ?? detail.effectiveStaffMembers
        guard staff.count >= 2 else { return }
        let bvid = capturedBVID ?? detail.bvid
        let aid = capturedAID ?? detail.aid
        let capturedRevision = interactionMutationRevision
        do {
            let relations = try await api.fetchUploaderViewerRelations(mids: staff.map(\.mid))
            guard !Task.isCancelled, capturedRevision == interactionMutationRevision,
                isCurrentVideoContext(aid: aid, bvid: bvid)
            else { return }
            var merged = interactionState.staffFollowingByMID
            for (mid, following) in relations {
                merged[mid] = following
            }
            interactionState.staffFollowingByMID = merged
            if let primaryMID = detail.owner?.mid, let primaryFollowing = relations[primaryMID] {
                interactionState.isFollowing = primaryFollowing
            }
        } catch {
            // Non-fatal: keep existing primary owner follow state when unauthenticated or transient error occurs.
        }
    }
    var currentUploaderInteractionIdentity: String? {
        let mid = detail.owner?.mid ?? 0
        let aid = detail.aid ?? 0
        return (mid > 0 || aid > 0) ? "\(mid)-\(aid)" : nil
    }
    func scheduleUploaderAndInteractionLoadIfNeeded() {
        guard !detail.isPGCEpisode, !isPlaybackInvalidatedForNavigation, uploaderInteractionTask == nil,
            let identity = currentUploaderInteractionIdentity, uploaderInteractionLoadIdentity != identity,
            uploaderProfile == nil || interactionState == VideoInteractionState()
        else { return }
        uploaderInteractionLoadIdentity = identity
        let (bvid, aid, ownerMID) = (detail.bvid, detail.aid, detail.owner?.mid)
        uploaderInteractionLoadGeneration += 1
        let generation = uploaderInteractionLoadGeneration
        uploaderInteractionTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer {
                if self.uploaderInteractionLoadIdentity == identity,
                    self.uploaderInteractionLoadGeneration == generation
                {
                    self.uploaderInteractionTask = nil
                }
            }
            let isStillValid = {
                !Task.isCancelled && self.isCurrentVideoContext(aid: aid, bvid: bvid, ownerMID: ownerMID)
                    && self.currentUploaderInteractionIdentity == identity
                    && self.uploaderInteractionLoadGeneration == generation
            }
            if self.libraryStore.videoDetailAutoplayEnabled {
                guard let release = await self.waitForPlaybackStartupRelease(acceptsFailure: true), isStillValid()
                else {
                    if self.uploaderInteractionLoadIdentity == identity,
                        self.uploaderInteractionLoadGeneration == generation
                    {
                        self.uploaderInteractionLoadIdentity = nil
                    }
                    return
                }
                if case .firstFrame = release {
                    let delayNanoseconds: UInt64 =
                        PlaybackEnvironment.current.shouldPreferConservativePlayback ? 200_000_000 : 100_000_000
                    if delayNanoseconds > 0 { try? await Task.sleep(nanoseconds: delayNanoseconds) }
                }
            }
            guard isStillValid() else {
                if self.uploaderInteractionLoadIdentity == identity,
                    self.uploaderInteractionLoadGeneration == generation
                {
                    self.uploaderInteractionLoadIdentity = nil
                }
                return
            }
            async let uploader: Void = self.loadUploaderProfile(mid: ownerMID, bvid: bvid, aid: aid)
            async let interaction: Void = self.loadInteractionState(aid: aid, bvid: bvid)
            async let staffRelations: Void = self.loadStaffFollowRelations(
                for: self.detail.effectiveStaffMembers, bvid: bvid, aid: aid)
            _ = await (uploader, interaction, staffRelations)
            if !isStillValid(), self.uploaderInteractionLoadIdentity == identity,
                self.uploaderInteractionLoadGeneration == generation
            {
                self.uploaderInteractionLoadIdentity = nil
            }
        }
    }
    func cancelUploaderInteractionTask(advancesGeneration: Bool = true) {
        uploaderInteractionTask?.cancel()
        uploaderInteractionTask = nil
        if advancesGeneration { uploaderInteractionLoadGeneration += 1 }
    }

    private static func isPGCRoutePlaceholder(_ value: String) -> Bool {
        let lower = value.lowercased()
        return lower.hasPrefix("ep") || lower.hasPrefix("ss")
    }

    var currentTagsLoadIdentity: String? {
        if detail.isPGCEpisode, let seasonID = detail.pgcSeasonID, seasonID > 0 {
            return "pgc-season:\(seasonID)"
        }
        let raw = detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty, !Self.isPGCRoutePlaceholder(raw) {
            let idParam = BiliVideoID.webViewIdentifierQueryItem(for: raw)
            return "\(idParam.key):\(idParam.value)"
        }
        if let aid = detail.aid, aid > 0 {
            return "aid:\(aid)"
        }
        return nil
    }

    private var fetchableTagsVideoID: String? {
        let raw = detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty, !Self.isPGCRoutePlaceholder(raw) {
            return BiliVideoID.parseSyntheticAVID(raw) != nil
                ? BiliVideoID.canonicalPlayableID(raw) : raw
        }
        if let aid = detail.aid, aid > 0 {
            return BiliVideoID.canonicalPlayableID("av\(aid)")
        }
        return nil
    }

    func scheduleTagsLoadIfNeeded(fromPgcSeason season: PgcSeasonInfo) {
        let matched = season.selectableEpisodes.first(where: { episode in
            if let episodeID = detail.pgcEpisodeID, episode.epID == episodeID || episode.idValue == episodeID {
                return true
            }
            if let cid = detail.cid, episode.cid == cid { return true }
            if let bvid = episode.bvid?.trimmingCharacters(in: .whitespacesAndNewlines), !bvid.isEmpty,
                bvid == detail.bvid
            {
                return true
            }
            return false
        })
        guard let episode = matched ?? season.selectableEpisodes.first(where: {
            guard let bvid = $0.bvid?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
            return !bvid.isEmpty && !Self.isPGCRoutePlaceholder(bvid)
        }),
        let bvid = episode.bvid?.trimmingCharacters(in: .whitespacesAndNewlines),
        !bvid.isEmpty, !Self.isPGCRoutePlaceholder(bvid)
        else { return }
        let resolvedCID = (episode.cid ?? selectedCID ?? detail.cid).map(Int64.init)
        scheduleTagsLoadIfNeeded(bvid: bvid, cid: resolvedCID)
    }

    func scheduleTagsLoadIfNeeded(bvid explicitBVID: String? = nil, cid explicitCID: Int64? = nil) {
        guard !isPlaybackInvalidatedForNavigation else { return }
        let resolvedVideoID: String? = {
            if let explicit = explicitBVID?.trimmingCharacters(in: .whitespacesAndNewlines),
                !explicit.isEmpty, !Self.isPGCRoutePlaceholder(explicit)
            {
                return BiliVideoID.parseSyntheticAVID(explicit) != nil
                    ? BiliVideoID.canonicalPlayableID(explicit) : explicit
            }
            return fetchableTagsVideoID
        }()
        guard let targetID = resolvedVideoID else { return }
        let identity: String = {
            if let current = currentTagsLoadIdentity { return current }
            let param = BiliVideoID.webViewIdentifierQueryItem(for: targetID)
            return "\(param.key):\(param.value)"
        }()
        if tagsLoadingTask != nil, tagsLoadIdentity == identity { return }
        guard tagsLoadIdentity != identity else { return }
        if tagsLoadingTask != nil { cancelTagsLoadTask() }
        let resolvedCID = explicitCID ?? (selectedCID ?? detail.cid).map(Int64.init)
        let capturedSeasonID = detail.isPGCEpisode ? detail.pgcSeasonID : nil
        let capturedEpisodeID = detail.isPGCEpisode ? detail.pgcEpisodeID : nil
        let isExplicitPgcFallback = currentTagsLoadIdentity == nil && detail.isPGCEpisode
        tagsLoadIdentity = identity
        tagsLoadGeneration += 1
        let generation = tagsLoadGeneration
        tagsLoadingTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer {
                if self.tagsLoadGeneration == generation {
                    self.tagsLoadingTask = nil
                }
            }
            let isStillValid = {
                guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                    self.tagsLoadGeneration == generation
                else { return false }
                if let capturedSeasonID, capturedSeasonID > 0 {
                    return self.currentTagsLoadIdentity == identity && self.detail.pgcSeasonID == capturedSeasonID
                }
                if isExplicitPgcFallback {
                    return self.detail.isPGCEpisode && self.detail.pgcEpisodeID == capturedEpisodeID
                }
                return self.currentTagsLoadIdentity == identity
            }
            if self.libraryStore.videoDetailAutoplayEnabled {
                let release = await self.waitForPlaybackStartupRelease(acceptsFailure: true)
                guard isStillValid() else {
                    if self.tagsLoadIdentity == identity, self.tagsLoadGeneration == generation {
                        self.tagsLoadIdentity = nil
                    }
                    return
                }
                if case .firstFrame = release {
                    let delayNanoseconds: UInt64 =
                        PlaybackEnvironment.current.shouldPreferConservativePlayback ? 200_000_000 : 100_000_000
                    if delayNanoseconds > 0 { try? await Task.sleep(nanoseconds: delayNanoseconds) }
                }
            }
            guard isStillValid() else {
                if self.tagsLoadIdentity == identity, self.tagsLoadGeneration == generation {
                    self.tagsLoadIdentity = nil
                }
                return
            }
            let fetchedTags = await self.api.fetchVideoTags(videoID: targetID, cid: resolvedCID)
            guard isStillValid() else {
                if self.tagsLoadIdentity == identity, self.tagsLoadGeneration == generation {
                    self.tagsLoadIdentity = nil
                }
                return
            }
            guard let fetchedTags else {
                if self.tagsLoadIdentity == identity, self.tagsLoadGeneration == generation {
                    self.tagsLoadIdentity = nil
                }
                return
            }
            if self.videoTags != fetchedTags {
                self.videoTags = fetchedTags
            }
        }
    }

    func cancelTagsLoadTask(advancesGeneration: Bool = true) {
        tagsLoadingTask?.cancel()
        tagsLoadingTask = nil
        if advancesGeneration { tagsLoadGeneration += 1 }
    }

    func presentRepostComposer() {
        guard !isPlaybackInvalidatedForNavigation else { return }
        guard let aid = detail.aid, aid > 0,
            let target = BiliRepostTarget.video(
                aid: aid,
                bvid: detail.bvid,
                title: detail.title,
                authorName: detail.owner?.name,
                coverURLString: detail.pic,
                shareURL: descriptionRenderStore.shareURL
            )
        else {
            interactionMessage = "视频信息加载中，请稍后再试"
            return
        }
        repostComposerTarget = target
    }

    func recordVideoRepostSucceeded(result: DynamicRepostExecutionResult) {
        guard !isPlaybackInvalidatedForNavigation else { return }
        detail = detail.updatingInteractionCounts(shareDelta: 1)
        interactionMessage = result.toastMessage
        transientFeedbackToast = VideoDetailTransientToast(message: result.toastMessage)
    }
}

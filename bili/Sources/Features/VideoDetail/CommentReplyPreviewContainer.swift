import SwiftUI

nonisolated enum CommentInlineReplyExpandPolicy {
    static let defaultPreviewLimit = 2
    static let maximumEmbeddedPreviewCount = 3
    static let supportedThresholds = [1, 2, 3]
    static let defaultThreshold = 2

    struct Resolution: Equatable {
        let visibleReplies: [Comment]
        let isFullyExpandedInline: Bool
        let showsReplyCountAction: Bool
    }

    static func normalizedThreshold(_ value: Int?) -> Int {
        guard let value, supportedThresholds.contains(value) else {
            return defaultThreshold
        }
        return value
    }

    static func resolve(
        embeddedReplies: [Comment],
        visibleReplyCount: Int,
        threshold: Int
    ) -> Resolution {
        let previewLimit = normalizedThreshold(threshold)
        let clampedCount = max(visibleReplyCount, 0)
        let visibleReplies = Array(embeddedReplies.prefix(previewLimit))
        let isFullyExpandedInline = clampedCount > 0
            && clampedCount <= previewLimit
            && !embeddedReplies.isEmpty
            && embeddedReplies.count >= clampedCount

        return Resolution(
            visibleReplies: visibleReplies,
            isFullyExpandedInline: isFullyExpandedInline,
            showsReplyCountAction: !isFullyExpandedInline && clampedCount > 0
        )
    }

    static func needsPreviewHydration(
        embeddedReplyCount: Int,
        visibleReplyCount: Int,
        threshold: Int
    ) -> Bool {
        let targetCount = min(normalizedThreshold(threshold), max(visibleReplyCount, 0))
        return targetCount > 0 && embeddedReplyCount < targetCount
    }
}

/// Throttles on-demand reply-preview hydration for visible root comments so
/// scrolling a long comment list never fires a burst of concurrent DetailList requests.
@MainActor
final class CommentReplyPreviewHydrator {
    let maxConcurrent: Int
    let maxQueuedCount: Int
    let minRequestInterval: Duration

    private var generation: Int = 0
    private var attemptedIDs: Set<Int> = []
    private var pendingQueue: [(id: Int, work: @MainActor () async -> Void)] = []
    private var activeTasks: [Int: Task<Void, Never>] = [:]
    private var lastLaunchInstant: ContinuousClock.Instant?

    init(
        maxConcurrent: Int = 2,
        maxQueuedCount: Int = 8,
        minRequestInterval: Duration = .milliseconds(120)
    ) {
        self.maxConcurrent = max(1, maxConcurrent)
        self.maxQueuedCount = max(1, maxQueuedCount)
        self.minRequestInterval = minRequestInterval
    }

    deinit {
        for task in activeTasks.values {
            task.cancel()
        }
    }

    func enqueue(rootID: Int, work: @escaping @MainActor () async -> Void) {
        guard rootID > 0, !attemptedIDs.contains(rootID) else { return }
        if pendingQueue.count >= maxQueuedCount {
            let dropped = pendingQueue.removeFirst()
            attemptedIDs.remove(dropped.id)
        }
        attemptedIDs.insert(rootID)
        pendingQueue.append((id: rootID, work: work))
        drainIfNeeded()
    }

    func reset() {
        generation &+= 1
        for task in activeTasks.values {
            task.cancel()
        }
        activeTasks.removeAll()
        pendingQueue.removeAll()
        attemptedIDs.removeAll()
        lastLaunchInstant = nil
    }

    private func drainIfNeeded() {
        let clock = ContinuousClock()
        while activeTasks.count < maxConcurrent, !pendingQueue.isEmpty {
            let entry = pendingQueue.removeFirst()
            let currentGeneration = generation
            let now = clock.now
            let delay: Duration
            if let lastLaunchInstant {
                let earliestNext = lastLaunchInstant + minRequestInterval
                delay = earliestNext > now ? (earliestNext - now) : .zero
            } else {
                delay = .zero
            }
            lastLaunchInstant = now + delay

            activeTasks[entry.id] = Task { @MainActor [weak self] in
                defer {
                    if let self, self.generation == currentGeneration {
                        self.activeTasks[entry.id] = nil
                        self.drainIfNeeded()
                    }
                }
                if delay > .zero {
                    try? await Task.sleep(for: delay)
                }
                guard let self, self.generation == currentGeneration, !Task.isCancelled else {
                    return
                }
                await entry.work()
            }
        }
    }
}

private struct CommentInlineReplyExpandThresholdKey: EnvironmentKey {
    static let defaultValue = CommentInlineReplyExpandPolicy.defaultThreshold
}

extension EnvironmentValues {
    var commentInlineReplyExpandThreshold: Int {
        get { self[CommentInlineReplyExpandThresholdKey.self] }
        set { self[CommentInlineReplyExpandThresholdKey.self] = newValue }
    }
}

struct CommentReplyPreviewContainer<Content: View>: View {
    let replyCount: Int
    let isUpReplied: Bool
    let showsPreview: Bool
    let showsReplyCountAction: Bool
    let showReplies: (() -> Void)?
    let content: Content

    init(
        replyCount: Int,
        isUpReplied: Bool = false,
        showsPreview: Bool,
        showsReplyCountAction: Bool = true,
        showReplies: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.replyCount = replyCount
        self.isUpReplied = isUpReplied
        self.showsPreview = showsPreview
        self.showsReplyCountAction = showsReplyCountAction
        self.showReplies = showReplies
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsPreview {
                VStack(alignment: .leading, spacing: 4) {
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 10)
                .background(alignment: .leading) {
                    Capsule()
                        .fill(Color(uiColor: .separator).opacity(0.65))
                        .frame(width: 2)
                        .padding(.vertical, 2)
                }
            }

            if showsReplyCountAction {
                replyCountAction
            }
        }
        .padding(.horizontal, 0)
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    @ViewBuilder
    private var replyCountAction: some View {
        let label = CommentInlineActionLabel(
            title: replyCountTitle,
            systemImage: "bubble.left.and.bubble.right"
        )
        if let showReplies {
            Button(action: showReplies) {
                label.foregroundStyle(CommentPalette.replyAction)
            }
            .buttonStyle(.plain)
        } else {
            label.foregroundStyle(CommentPalette.replyAction)
        }
    }

    private var replyCountTitle: String {
        Self.replyCountTitle(replyCount: replyCount, isUpReplied: isUpReplied)
    }

    nonisolated static func replyCountTitle(replyCount: Int, isUpReplied: Bool) -> String {
        if isUpReplied {
            return replyCount > 1 ? "UP主等人 · 共 \(replyCount) 条回复" : "UP主 · 共 1 条回复"
        }
        return "共 \(replyCount) 条回复"
    }
}

struct CommentInlineActionLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.footnote.weight(.medium))
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .minimumScaleFactor(0.82)
            .frame(minHeight: 22, alignment: .leading)
    }
}

import Combine
import Foundation

private nonisolated func writePrettyJSONSnapshot<T: Encodable>(_ value: T, directoryURL: URL, fileURL: URL) {
    do {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: fileURL, options: [.atomic])
    } catch {}
}

private nonisolated func readJSONSnapshot<T: Decodable>(_ type: T.Type, from fileURL: URL) -> T? {
    guard let data = try? Data(contentsOf: fileURL) else { return nil }
    return try? JSONDecoder().decode(type, from: data)
}

@MainActor final class HomeRecommendDiagnosticsStore: ObservableObject {
    static let shared = HomeRecommendDiagnosticsStore()
    @Published private(set) var snapshot: HomeRecommendDiagnosticsSnapshot
    @Published private(set) var storySnapshot: StoryFeedDiagnosticsSnapshot
    private var mutationGeneration: UInt64 = 0
    private var storyMutationGeneration: UInt64 = 0
    private let persistenceQueue = CoalescedDiskPersistenceQueue(
        label: "cc.bili.home-recommend-diagnostics", delay: 0.3)
    private static let directoryURL = URL.cachesDirectory.appending(
        path: "HomeRecommendDiagnostics", directoryHint: .isDirectory)
    static let latestSnapshotURL = directoryURL.appending(path: "latest.json")
    static let latestStorySnapshotURL = directoryURL.appending(path: "story_latest.json")
    private init() {
        snapshot = .empty
        storySnapshot = .empty
        let latestURL = Self.latestSnapshotURL
        let latestStoryURL = Self.latestStorySnapshotURL
        persistenceQueue.enqueueRead(
            { readJSONSnapshot(HomeRecommendDiagnosticsSnapshot.self, from: latestURL) },
            completion: { [weak self] persisted in
                guard let persisted else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.mutationGeneration == 0 else { return }
                    self.snapshot = persisted
                }
            })
        persistenceQueue.enqueueRead(
            { readJSONSnapshot(StoryFeedDiagnosticsSnapshot.self, from: latestStoryURL) },
            completion: { [weak self] persisted in
                guard let persisted else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.storyMutationGeneration == 0 else { return }
                    self.storySnapshot = persisted
                }
            })
    }
    func recordRequest(_ update: HomeRecommendDiagnosticsSnapshot) {
        mutationGeneration &+= 1
        var updated = update
        updated.keyCounts = HomeRecommendDiagnosticsCounterPolicy.recordingRequest(previous: snapshot.keyCounts)
        snapshot = updated
        schedulePersist()
    }
    func recordResponse(
        status: HomeRecommendDiagnosticsStatus, nextIndex: Int?, nextIndexSource: String?, rawCount: Int?,
        videoCardCount: Int?, videoCount: Int?, liveCardCount: Int?, droppedCardCount: Int?, recommendReasonCount: Int?,
        errorMessage: String? = nil, requestID: UUID? = nil
    ) {
        guard
            HomeRecommendDiagnosticsRequestPolicy.acceptsResponse(
                currentRequestID: snapshot.requestID, responseRequestID: requestID)
        else { return }
        mutationGeneration &+= 1
        var updated = snapshot.response(
            status: status, nextIndex: nextIndex, nextIndexSource: nextIndexSource, rawCount: rawCount,
            videoCardCount: videoCardCount, videoCount: videoCount, liveCardCount: liveCardCount,
            droppedCardCount: droppedCardCount, recommendReasonCount: recommendReasonCount, errorMessage: errorMessage)
        updated.keyCounts = HomeRecommendDiagnosticsCounterPolicy.recordingResponse(
            previous: updated.keyCounts, status: status)
        snapshot = updated
        schedulePersist()
    }
    func recordStoryRequest(
        endpoint: String, profile: String, authMode: String, isLoggedIn: Bool, guestModeEnabled: Bool,
        hasAccessKey: Bool, hasBuvid: Bool, displayID: Int, requestID: UUID
    ) {
        storyMutationGeneration &+= 1
        var updated = storySnapshot
        updated.status = .requesting
        updated.endpoint = endpoint
        updated.profile = profile
        updated.authMode = authMode
        updated.isLoggedIn = isLoggedIn
        updated.guestModeEnabled = guestModeEnabled
        updated.hasAccessKey = hasAccessKey
        updated.hasBuvid = hasBuvid
        updated.displayID = displayID
        updated.requestStartedAt = Date()
        updated.responseFinishedAt = nil
        updated.errorMessage = nil
        updated.requestCount += 1
        updated.requestID = requestID
        storySnapshot = updated
        scheduleStoryPersist()
    }
    func recordStoryResponse(
        status: HomeRecommendDiagnosticsStatus, profile: String, displayID: Int, rawCount: Int?, organicCount: Int?,
        errorMessage: String? = nil, requestID: UUID? = nil
    ) {
        guard
            HomeRecommendDiagnosticsRequestPolicy.acceptsResponse(
                currentRequestID: storySnapshot.requestID, responseRequestID: requestID)
        else { return }
        storyMutationGeneration &+= 1
        var updated = storySnapshot
        updated.status = status
        updated.profile = profile
        updated.displayID = displayID
        updated.rawCount = rawCount
        updated.organicCount = organicCount
        updated.filteredAdCount = rawCount.map { max(0, $0 - (organicCount ?? 0)) }
        updated.responseFinishedAt = Date()
        updated.errorMessage = errorMessage
        if status == .succeeded {
            updated.successCount += 1
            updated.fallbackTriggered = false
            updated.fallbackReason = nil
            updated.fallbackAt = nil
        } else if status == .failed {
            updated.failureCount += 1
        }
        storySnapshot = updated
        scheduleStoryPersist()
    }
    func recordStoryFallback(reason: String, at date: Date = Date()) {
        storyMutationGeneration &+= 1
        var updated = storySnapshot
        updated.fallbackTriggered = true
        updated.fallbackReason = reason
        updated.fallbackAt = date
        storySnapshot = updated
        scheduleStoryPersist()
    }
    func reset() {
        mutationGeneration &+= 1
        storyMutationGeneration &+= 1
        snapshot = .empty
        storySnapshot = .empty
        schedulePersist()
        scheduleStoryPersist()
    }
    func flushPendingSaves() { persistenceQueue.flush() }
    private func schedulePersist() {
        let toWrite = snapshot
        let dirURL = Self.directoryURL
        let fileURL = Self.latestSnapshotURL
        persistenceQueue.scheduleWrite { writePrettyJSONSnapshot(toWrite, directoryURL: dirURL, fileURL: fileURL) }
    }
    private func scheduleStoryPersist() {
        let toWrite = storySnapshot
        let dirURL = Self.directoryURL
        let fileURL = Self.latestStorySnapshotURL
        persistenceQueue.scheduleWrite { writePrettyJSONSnapshot(toWrite, directoryURL: dirURL, fileURL: fileURL) }
    }
}

nonisolated struct StoryFeedDiagnosticsSnapshot: Codable, Equatable, Sendable {
    var status: HomeRecommendDiagnosticsStatus
    var endpoint: String
    var profile: String
    var authMode: String
    var isLoggedIn, guestModeEnabled, hasAccessKey, hasBuvid: Bool
    var displayID: Int?
    var rawCount, organicCount, filteredAdCount: Int?
    var requestStartedAt, responseFinishedAt: Date?
    var errorMessage: String?
    var fallbackTriggered: Bool
    var fallbackReason: String?
    var fallbackAt: Date?
    var requestCount, successCount, failureCount: Int
    var requestID: UUID?
    static let empty = StoryFeedDiagnosticsSnapshot(
        status: .idle, endpoint: "/x/v2/feed/index/story", profile: "", authMode: "unknown", isLoggedIn: false,
        guestModeEnabled: false, hasAccessKey: false, hasBuvid: false, displayID: nil, rawCount: nil,
        organicCount: nil, filteredAdCount: nil, requestStartedAt: nil, responseFinishedAt: nil, errorMessage: nil,
        fallbackTriggered: false, fallbackReason: nil, fallbackAt: nil, requestCount: 0, successCount: 0,
        failureCount: 0, requestID: nil)
}

nonisolated enum HomeRecommendDiagnosticsStatus: String, Codable, Sendable {
    case idle, requesting, succeeded, failed
    var title: String {
        switch self {
        case .idle: "暂无"
        case .requesting: "请求中"
        case .succeeded: "成功"
        case .failed: "失败"
        }
    }
}

nonisolated struct HomeRecommendDiagnosticsSnapshot: Codable, Equatable, Sendable {
    var status: HomeRecommendDiagnosticsStatus
    var source: HomeRecommendFeedSourcePreference
    var fallbackFromSource: HomeRecommendFeedSourcePreference? = nil
    var fallbackReason: String? = nil
    var fallbackErrorMessage: String? = nil
    var fallbackAt: Date? = nil
    var endpoint, profile, authMode: String
    var isLoggedIn, guestModeEnabled, hasAccessKey, hasSESSDATA, hasDedeUserID, hasBuvid, hasBuvidFP: Bool
    var identityKey: String
    var requestedIndex, nextIndex: Int?
    var nextIndexSource, fingerprintSource, sessionSource: String?
    var appKeyHeader: String? = nil
    var signedAppKey: String? = nil
    var appVersion: String? = nil
    var build: String? = nil
    var network: String? = nil
    var requestProfile: String? = nil
    var requestStartedAt, responseFinishedAt: Date?
    var rawCount, videoCardCount, videoCount, liveCardCount, droppedCardCount, recommendReasonCount: Int?
    var errorMessage: String?
    var keyCounts: [String: Int]? = nil
    var requestID: UUID? = nil
    static let empty = HomeRecommendDiagnosticsSnapshot(
        status: .idle, source: .app, endpoint: "", profile: "", authMode: "unknown", isLoggedIn: false,
        guestModeEnabled: false, hasAccessKey: false, hasSESSDATA: false, hasDedeUserID: false, hasBuvid: false,
        hasBuvidFP: false, identityKey: "", requestedIndex: nil, nextIndex: nil, nextIndexSource: nil,
        fingerprintSource: nil, sessionSource: nil, requestStartedAt: nil, responseFinishedAt: nil, rawCount: nil,
        videoCardCount: nil, videoCount: nil, liveCardCount: nil, droppedCardCount: nil, recommendReasonCount: nil,
        errorMessage: nil)
    func response(
        status: HomeRecommendDiagnosticsStatus, nextIndex: Int?, nextIndexSource: String?, rawCount: Int?,
        videoCardCount: Int?, videoCount: Int?, liveCardCount: Int?, droppedCardCount: Int?, recommendReasonCount: Int?,
        errorMessage: String?, finishedAt: Date = Date()
    ) -> Self {
        var copy = self
        copy.status = status
        copy.responseFinishedAt = finishedAt
        copy.nextIndex = nextIndex
        copy.nextIndexSource = nextIndexSource
        copy.rawCount = rawCount
        copy.videoCardCount = videoCardCount
        copy.videoCount = videoCount
        copy.liveCardCount = liveCardCount
        copy.droppedCardCount = droppedCardCount
        copy.recommendReasonCount = recommendReasonCount
        copy.errorMessage = errorMessage
        return copy
    }
}

nonisolated enum HomeRecommendDiagnosticsCounterPolicy {
    static func recordingRequest(previous: [String: Int]?) -> [String: Int] {
        incrementing("request_count", in: previous)
    }
    static func recordingResponse(previous: [String: Int]?, status: HomeRecommendDiagnosticsStatus) -> [String: Int] {
        var counts = incrementing("response_count", in: previous)
        if status == .failed { counts["failure_count", default: 0] += 1 }
        return counts
    }
    private static func incrementing(_ key: String, in previous: [String: Int]?) -> [String: Int] {
        var counts = previous ?? [:]
        counts[key, default: 0] += 1
        return counts
    }
}

nonisolated enum HomeRecommendDiagnosticsRequestPolicy {
    static func acceptsResponse(currentRequestID: UUID?, responseRequestID: UUID?) -> Bool {
        responseRequestID == nil || currentRequestID == responseRequestID
    }
}

@MainActor final class HomeRecommendFeedbackCenter: ObservableObject {
    static let shared = HomeRecommendFeedbackCenter()
    @Published private(set) var snapshot: HomeRecommendFeedbackSnapshot
    private static let directoryURL = URL.cachesDirectory.appending(
        path: "HomeRecommendFeedback", directoryHint: .isDirectory)
    static let latestSnapshotURL = directoryURL.appending(path: "latest.json")
    private let maxEventCount = 240
    private let exposureDedupeWindow: TimeInterval = 8 * 60
    private let clickPlaybackWindow: TimeInterval = 2 * 60 * 60
    private var recentExposureTimes: [String: Date] = [:]
    private var recentHomeClickTimes: [String: Date] = [:]
    private var recentPlayProgressTimes: [String: Date] = [:]
    private var resetGeneration: UInt64 = 0
    private let persistenceQueue = CoalescedDiskPersistenceQueue(label: "cc.bili.home-recommend-feedback", delay: 0.4)
    private init() {
        snapshot = .empty
        let latestURL = Self.latestSnapshotURL
        persistenceQueue.enqueueRead(
            { readJSONSnapshot(HomeRecommendFeedbackSnapshot.self, from: latestURL) },
            completion: { [weak self] persisted in
                guard let persisted else { return }
                Task { @MainActor [weak self] in self?.mergeLoadedSnapshot(persisted) }
            })
    }
    private func mergeLoadedSnapshot(_ persisted: HomeRecommendFeedbackSnapshot) {
        guard resetGeneration == 0 else { return }
        let combined = Array((persisted.events + snapshot.events).suffix(maxEventCount))
        let latestUpdatedAt = [persisted.updatedAt, snapshot.updatedAt].compactMap { $0 }.max()
        snapshot = HomeRecommendFeedbackSnapshot(updatedAt: latestUpdatedAt, events: combined)
        let now = Date()
        for event in persisted.events {
            switch event.kind {
            case .exposure:
                recentExposureTimes[event.bvid] = max(recentExposureTimes[event.bvid] ?? .distantPast, event.occurredAt)
            case .click:
                if now.timeIntervalSince(event.occurredAt) < clickPlaybackWindow {
                    recentHomeClickTimes[event.bvid] = max(
                        recentHomeClickTimes[event.bvid] ?? .distantPast, event.occurredAt)
                }
            case .playProgress:
                if now.timeIntervalSince(event.occurredAt) < clickPlaybackWindow {
                    recentPlayProgressTimes[event.bvid] = max(
                        recentPlayProgressTimes[event.bvid] ?? .distantPast, event.occurredAt)
                }
            }
        }
    }
    func recordExposure(video: VideoItem, index: Int, source: HomeRecommendFeedSourcePreference) {
        let now = Date()
        if let last = recentExposureTimes[video.bvid], now.timeIntervalSince(last) < exposureDedupeWindow { return }
        recentExposureTimes[video.bvid] = now
        append(.init(kind: .exposure, source: source, video: video, index: index, occurredAt: now))
    }
    func recordClick(video: VideoItem, source: HomeRecommendFeedSourcePreference) {
        let now = Date()
        recentHomeClickTimes[video.bvid] = now
        recentPlayProgressTimes[video.bvid] = nil
        append(.init(kind: .click, source: source, video: video, index: nil, occurredAt: now))
    }
    func recordPlayProgress(video: VideoItem, progress: TimeInterval, duration: TimeInterval?) {
        guard progress.isFinite, progress >= 5 else { return }
        let now = Date()
        guard let clickedAt = recentHomeClickTimes[video.bvid], now.timeIntervalSince(clickedAt) < clickPlaybackWindow
        else { return }
        if let lastProgressAt = recentPlayProgressTimes[video.bvid], lastProgressAt >= clickedAt { return }
        recentPlayProgressTimes[video.bvid] = now
        append(
            .init(
                kind: .playProgress, source: nil, video: video, index: nil, occurredAt: now, progress: progress,
                duration: duration))
    }
    func reset() {
        resetGeneration &+= 1
        recentExposureTimes.removeAll()
        recentHomeClickTimes.removeAll()
        recentPlayProgressTimes.removeAll()
        snapshot = .empty
        schedulePersist()
    }
    func flushPendingSaves() { persistenceQueue.flush() }
    private func append(_ event: HomeRecommendFeedbackEvent) {
        snapshot = HomeRecommendFeedbackSnapshot(
            updatedAt: Date(), events: Array((snapshot.events + [event]).suffix(maxEventCount)))
        schedulePersist()
    }
    private func schedulePersist() {
        let toWrite = snapshot
        let dirURL = Self.directoryURL
        let fileURL = Self.latestSnapshotURL
        persistenceQueue.scheduleWrite { writePrettyJSONSnapshot(toWrite, directoryURL: dirURL, fileURL: fileURL) }
    }
}

nonisolated enum HomeRecommendFeedbackKind: String, Codable, Sendable { case exposure, click, playProgress }

nonisolated struct HomeRecommendFeedbackSnapshot: Codable, Equatable, Sendable {
    let updatedAt: Date?
    let events: [HomeRecommendFeedbackEvent]
    static let empty = HomeRecommendFeedbackSnapshot(updatedAt: nil, events: [])
    var exposureCount: Int { events.filter { $0.kind == .exposure }.count }
    var clickCount: Int { events.filter { $0.kind == .click }.count }
    var playProgressCount: Int { events.filter { $0.kind == .playProgress }.count }
}

nonisolated struct HomeRecommendFeedbackEvent: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let kind: HomeRecommendFeedbackKind
    let source: HomeRecommendFeedSourcePreference?
    let bvid: String
    let aid: Int?
    let title: String
    let index: Int?
    let occurredAt: Date
    let progress, duration: TimeInterval?
    init(
        kind: HomeRecommendFeedbackKind, source: HomeRecommendFeedSourcePreference?, video: VideoItem, index: Int?,
        occurredAt: Date, progress: TimeInterval? = nil, duration: TimeInterval? = nil
    ) {
        id = UUID()
        self.kind = kind
        self.source = source
        bvid = video.bvid
        aid = video.aid
        title = video.title
        self.index = index
        self.occurredAt = occurredAt
        self.progress = progress
        self.duration = duration
    }
}

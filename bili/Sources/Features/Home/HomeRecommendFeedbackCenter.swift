import Foundation
import Combine

@MainActor
final class HomeRecommendFeedbackCenter: ObservableObject {
    static let shared = HomeRecommendFeedbackCenter()

    @Published private(set) var snapshot: HomeRecommendFeedbackSnapshot

    private static let directoryURL = URL.cachesDirectory.appending(
        path: "HomeRecommendFeedback",
        directoryHint: .isDirectory
    )
    static let latestSnapshotURL = directoryURL.appending(path: "latest.json")

    private let maxEventCount = 240
    private let exposureDedupeWindow: TimeInterval = 8 * 60
    private let clickPlaybackWindow: TimeInterval = 2 * 60 * 60
    private var recentExposureTimes: [String: Date] = [:]
    private var recentHomeClickTimes: [String: Date] = [:]
    private var recentPlayProgressTimes: [String: Date] = [:]
    private var resetGeneration: UInt64 = 0
    private let persistenceQueue = CoalescedDiskPersistenceQueue(
        label: "cc.bili.home-recommend-feedback",
        delay: 0.4
    )

    private init() {
        snapshot = .empty
        let latestURL = Self.latestSnapshotURL
        persistenceQueue.enqueueRead({
            Self.loadPersistedSnapshot(from: latestURL)
        }, completion: { [weak self] persistedSnapshot in
            guard let persistedSnapshot else { return }
            Task { @MainActor [weak self] in
                self?.mergeLoadedSnapshot(persistedSnapshot)
            }
        })
    }

    private func mergeLoadedSnapshot(_ persistedSnapshot: HomeRecommendFeedbackSnapshot) {
        guard resetGeneration == 0 else { return }
        let combinedEvents = Array((persistedSnapshot.events + snapshot.events).suffix(maxEventCount))
        let latestUpdatedAt = [persistedSnapshot.updatedAt, snapshot.updatedAt]
            .compactMap { $0 }
            .max()
        snapshot = HomeRecommendFeedbackSnapshot(updatedAt: latestUpdatedAt, events: combinedEvents)

        let now = Date()
        for event in persistedSnapshot.events {
            switch event.kind {
            case .exposure:
                recentExposureTimes[event.bvid] = max(recentExposureTimes[event.bvid] ?? .distantPast, event.occurredAt)
            case .click:
                if now.timeIntervalSince(event.occurredAt) < clickPlaybackWindow {
                    recentHomeClickTimes[event.bvid] = max(recentHomeClickTimes[event.bvid] ?? .distantPast, event.occurredAt)
                }
            case .playProgress:
                if now.timeIntervalSince(event.occurredAt) < clickPlaybackWindow {
                    recentPlayProgressTimes[event.bvid] = max(recentPlayProgressTimes[event.bvid] ?? .distantPast, event.occurredAt)
                }
            }
        }
    }

    func recordExposure(
        video: VideoItem,
        index: Int,
        source: HomeRecommendFeedSourcePreference
    ) {
        let now = Date()
        if let last = recentExposureTimes[video.bvid],
           now.timeIntervalSince(last) < exposureDedupeWindow {
            return
        }
        recentExposureTimes[video.bvid] = now
        append(
            .init(
                kind: .exposure,
                source: source,
                video: video,
                index: index,
                occurredAt: now
            )
        )
    }

    func recordClick(
        video: VideoItem,
        source: HomeRecommendFeedSourcePreference
    ) {
        let now = Date()
        recentHomeClickTimes[video.bvid] = now
        recentPlayProgressTimes[video.bvid] = nil
        append(
            .init(
                kind: .click,
                source: source,
                video: video,
                index: nil,
                occurredAt: now
            )
        )
    }

    func recordPlayProgress(
        video: VideoItem,
        progress: TimeInterval,
        duration: TimeInterval?
    ) {
        guard progress.isFinite, progress >= 5 else { return }
        let now = Date()
        guard let clickedAt = recentHomeClickTimes[video.bvid],
              now.timeIntervalSince(clickedAt) < clickPlaybackWindow else {
            return
        }
        if let lastProgressAt = recentPlayProgressTimes[video.bvid],
           lastProgressAt >= clickedAt {
            return
        }
        recentPlayProgressTimes[video.bvid] = now
        append(
            .init(
                kind: .playProgress,
                source: nil,
                video: video,
                index: nil,
                occurredAt: now,
                progress: progress,
                duration: duration
            )
        )
    }

    func reset() {
        resetGeneration &+= 1
        recentExposureTimes.removeAll()
        recentHomeClickTimes.removeAll()
        recentPlayProgressTimes.removeAll()
        snapshot = .empty
        schedulePersist()
    }

    func flushPendingSaves() {
        persistenceQueue.flush()
    }

    private func append(_ event: HomeRecommendFeedbackEvent) {
        var events = snapshot.events
        events.append(event)
        events = Array(events.suffix(maxEventCount))
        snapshot = HomeRecommendFeedbackSnapshot(updatedAt: Date(), events: events)
        schedulePersist()
    }

    private func schedulePersist() {
        let snapshotToWrite = snapshot
        let directoryURL = Self.directoryURL
        let latestURL = Self.latestSnapshotURL
        persistenceQueue.scheduleWrite {
            Self.writePersistedSnapshot(snapshotToWrite, directoryURL: directoryURL, latestURL: latestURL)
        }
    }

    private nonisolated static func writePersistedSnapshot(
        _ snapshot: HomeRecommendFeedbackSnapshot,
        directoryURL: URL,
        latestURL: URL
    ) {
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: latestURL, options: [.atomic])
        } catch {
            return
        }
    }

    private nonisolated static func loadPersistedSnapshot(from latestURL: URL) -> HomeRecommendFeedbackSnapshot? {
        guard let data = try? Data(contentsOf: latestURL) else { return nil }
        return try? JSONDecoder().decode(HomeRecommendFeedbackSnapshot.self, from: data)
    }
}

nonisolated enum HomeRecommendFeedbackKind: String, Codable, Sendable {
    case exposure
    case click
    case playProgress
}

nonisolated struct HomeRecommendFeedbackSnapshot: Codable, Equatable, Sendable {
    let updatedAt: Date?
    let events: [HomeRecommendFeedbackEvent]

    static let empty = HomeRecommendFeedbackSnapshot(updatedAt: nil, events: [])

    var exposureCount: Int {
        events.filter { $0.kind == .exposure }.count
    }

    var clickCount: Int {
        events.filter { $0.kind == .click }.count
    }

    var playProgressCount: Int {
        events.filter { $0.kind == .playProgress }.count
    }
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
    let progress: TimeInterval?
    let duration: TimeInterval?

    init(
        kind: HomeRecommendFeedbackKind,
        source: HomeRecommendFeedSourcePreference?,
        video: VideoItem,
        index: Int?,
        occurredAt: Date,
        progress: TimeInterval? = nil,
        duration: TimeInterval? = nil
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

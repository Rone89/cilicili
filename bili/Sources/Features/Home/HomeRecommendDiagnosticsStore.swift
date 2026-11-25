import Foundation
import Combine

@MainActor
final class HomeRecommendDiagnosticsStore: ObservableObject {
    static let shared = HomeRecommendDiagnosticsStore()

    @Published private(set) var snapshot: HomeRecommendDiagnosticsSnapshot
    private var mutationGeneration: UInt64 = 0
    private let persistenceQueue = CoalescedDiskPersistenceQueue(
        label: "cc.bili.home-recommend-diagnostics",
        delay: 0.3
    )

    private static let directoryURL = URL.cachesDirectory.appending(
        path: "HomeRecommendDiagnostics",
        directoryHint: .isDirectory
    )
    static let latestSnapshotURL = directoryURL.appending(path: "latest.json")

    private init() {
        snapshot = .empty
        let latestURL = Self.latestSnapshotURL
        persistenceQueue.enqueueRead({
            Self.loadPersistedSnapshot(from: latestURL)
        }, completion: { [weak self] persistedSnapshot in
            guard let persistedSnapshot else { return }
            Task { @MainActor [weak self] in
                guard let self, self.mutationGeneration == 0 else { return }
                self.snapshot = persistedSnapshot
            }
        })
    }

    func recordRequest(_ update: HomeRecommendDiagnosticsSnapshot) {
        mutationGeneration &+= 1
        var updated = update
        updated.keyCounts = HomeRecommendDiagnosticsCounterPolicy.recordingRequest(
            previous: snapshot.keyCounts
        )
        snapshot = updated
        schedulePersist()
    }

    func recordResponse(
        status: HomeRecommendDiagnosticsStatus,
        nextIndex: Int?,
        nextIndexSource: String?,
        rawCount: Int?,
        videoCardCount: Int?,
        videoCount: Int?,
        liveCardCount: Int?,
        droppedCardCount: Int?,
        recommendReasonCount: Int?,
        errorMessage: String? = nil,
        requestID: UUID? = nil
    ) {
        guard HomeRecommendDiagnosticsRequestPolicy.acceptsResponse(
            currentRequestID: snapshot.requestID,
            responseRequestID: requestID
        ) else { return }
        mutationGeneration &+= 1
        var updated = snapshot.response(
            status: status,
            nextIndex: nextIndex,
            nextIndexSource: nextIndexSource,
            rawCount: rawCount,
            videoCardCount: videoCardCount,
            videoCount: videoCount,
            liveCardCount: liveCardCount,
            droppedCardCount: droppedCardCount,
            recommendReasonCount: recommendReasonCount,
            errorMessage: errorMessage
        )
        updated.keyCounts = HomeRecommendDiagnosticsCounterPolicy.recordingResponse(
            previous: updated.keyCounts,
            status: status
        )
        snapshot = updated
        schedulePersist()
    }

    func reset() {
        mutationGeneration &+= 1
        snapshot = .empty
        schedulePersist()
    }

    func flushPendingSaves() {
        persistenceQueue.flush()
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
        _ snapshot: HomeRecommendDiagnosticsSnapshot,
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

    private nonisolated static func loadPersistedSnapshot(from latestURL: URL) -> HomeRecommendDiagnosticsSnapshot? {
        guard let data = try? Data(contentsOf: latestURL) else { return nil }
        return try? JSONDecoder().decode(HomeRecommendDiagnosticsSnapshot.self, from: data)
    }
}

nonisolated enum HomeRecommendDiagnosticsStatus: String, Codable, Sendable {
    case idle
    case requesting
    case succeeded
    case failed

    var title: String {
        switch self {
        case .idle:
            return "暂无"
        case .requesting:
            return "请求中"
        case .succeeded:
            return "成功"
        case .failed:
            return "失败"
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
    var endpoint: String
    var profile: String
    var authMode: String
    var isLoggedIn: Bool
    var guestModeEnabled: Bool
    var hasAccessKey: Bool
    var hasSESSDATA: Bool
    var hasDedeUserID: Bool
    var hasBuvid: Bool
    var hasBuvidFP: Bool
    var identityKey: String
    var requestedIndex: Int?
    var nextIndex: Int?
    var nextIndexSource: String?
    var fingerprintSource: String?
    var sessionSource: String?
    var appKeyHeader: String? = nil
    var signedAppKey: String? = nil
    var appVersion: String? = nil
    var build: String? = nil
    var network: String? = nil
    var requestProfile: String? = nil
    var requestStartedAt: Date?
    var responseFinishedAt: Date?
    var rawCount: Int?
    var videoCardCount: Int?
    var videoCount: Int?
    var liveCardCount: Int?
    var droppedCardCount: Int?
    var recommendReasonCount: Int?
    var errorMessage: String?

    var keyCounts: [String: Int]? = nil
    var requestID: UUID? = nil

    static let empty = HomeRecommendDiagnosticsSnapshot(
        status: .idle,
        source: .app,
        fallbackFromSource: nil,
        fallbackReason: nil,
        fallbackErrorMessage: nil,
        fallbackAt: nil,
        endpoint: "",
        profile: "",
        authMode: "unknown",
        isLoggedIn: false,
        guestModeEnabled: false,
        hasAccessKey: false,
        hasSESSDATA: false,
        hasDedeUserID: false,
        hasBuvid: false,
        hasBuvidFP: false,
        identityKey: "",
        requestedIndex: nil,
        nextIndex: nil,
        nextIndexSource: nil,
        fingerprintSource: nil,
        sessionSource: nil,
        appKeyHeader: nil,
        signedAppKey: nil,
        appVersion: nil,
        build: nil,
        network: nil,
        requestProfile: nil,
        requestStartedAt: nil,
        responseFinishedAt: nil,
        rawCount: nil,
        videoCardCount: nil,
        videoCount: nil,
        liveCardCount: nil,
        droppedCardCount: nil,
        recommendReasonCount: nil,
        errorMessage: nil
    )

    func response(
        status: HomeRecommendDiagnosticsStatus,
        nextIndex: Int?,
        nextIndexSource: String?,
        rawCount: Int?,
        videoCardCount: Int?,
        videoCount: Int?,
        liveCardCount: Int?,
        droppedCardCount: Int?,
        recommendReasonCount: Int?,
        errorMessage: String?,
        finishedAt: Date = Date()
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

    static func recordingResponse(
        previous: [String: Int]?,
        status: HomeRecommendDiagnosticsStatus
    ) -> [String: Int] {
        var counts = incrementing("response_count", in: previous)
        if status == .failed {
            counts["failure_count", default: 0] += 1
        }
        return counts
    }

    private static func incrementing(
        _ key: String,
        in previous: [String: Int]?
    ) -> [String: Int] {
        var counts = previous ?? [:]
        counts[key, default: 0] += 1
        return counts
    }
}

nonisolated enum HomeRecommendDiagnosticsRequestPolicy {
    static func acceptsResponse(
        currentRequestID: UUID?,
        responseRequestID: UUID?
    ) -> Bool {
        responseRequestID == nil || currentRequestID == responseRequestID
    }
}

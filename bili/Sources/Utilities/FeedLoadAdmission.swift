import Foundation

nonisolated struct FeedPaginationWindow: Sendable {
    let size: Int

    init(_ size: Int) { self.size = max(1, size) }

    func contains(index: Int, count: Int) -> Bool {
        index >= max(0, count - size) && index < count
    }

    func contains<Item: Identifiable>(_ item: Item, in items: [Item]) -> Bool {
        let id = item.id
        return items.suffix(size).contains { $0.id == id }
    }
}

nonisolated enum FeedLoadKind: Hashable, Sendable {
    case initial
    case refresh
    case loadMore(cursor: String)

    var deduplicationKey: String {
        switch self {
        case .initial: "initial"
        case .refresh: "refresh"
        case .loadMore(let cursor): "loadMore:\(cursor)"
        }
    }

    var paginationCursor: String? {
        switch self {
        case .loadMore(let cursor): cursor
        case .initial, .refresh: nil
        }
    }
}

nonisolated struct FeedLoadToken: Hashable, Sendable {
    let generation: Int
    let kind: FeedLoadKind
}

nonisolated struct FeedLoadAdmission: Sendable {
    private(set) var generation: Int = 0
    private var inFlightKeys: Set<String> = []
    private var completedPaginationCursors: Set<String> = []
    private(set) var duplicateSuppressionCount: Int = 0

    var hasInFlightLoads: Bool { !inFlightKeys.isEmpty }

    func isInFlight(_ kind: FeedLoadKind) -> Bool {
        inFlightKeys.contains(kind.deduplicationKey)
    }

    func isCurrent(_ token: FeedLoadToken) -> Bool {
        token.generation == generation
    }

    @discardableResult
    mutating func supersede() -> Int {
        generation &+= 1
        inFlightKeys.removeAll()
        completedPaginationCursors.removeAll()
        return generation
    }

    mutating func supersedeAndAdmit(_ kind: FeedLoadKind) -> FeedLoadToken {
        _ = supersede()
        inFlightKeys.insert(kind.deduplicationKey)
        return FeedLoadToken(generation: generation, kind: kind)
    }

    mutating func admit(_ kind: FeedLoadKind) -> FeedLoadToken? {
        let key = kind.deduplicationKey
        guard !inFlightKeys.contains(key) else {
            duplicateSuppressionCount &+= 1
            return nil
        }
        if let cursor = kind.paginationCursor, completedPaginationCursors.contains(cursor) {
            duplicateSuppressionCount &+= 1
            return nil
        }
        inFlightKeys.insert(key)
        return FeedLoadToken(generation: generation, kind: kind)
    }

    mutating func finish(_ token: FeedLoadToken, succeeded: Bool) {
        guard token.generation == generation else { return }
        inFlightKeys.remove(token.kind.deduplicationKey)
        if succeeded, let cursor = token.kind.paginationCursor {
            completedPaginationCursors.insert(cursor)
        }
    }
}

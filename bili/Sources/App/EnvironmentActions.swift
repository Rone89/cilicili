import Foundation
import SwiftUI

nonisolated enum EnvironmentHandlerIdentity: Equatable, Sendable {
    case stable(ObjectIdentifier)
    case adHoc(UUID)
}

/// Mutable closure slot owned via `@State` / `@StateObject` so `@Environment` action handles keep
/// a stable `ObjectIdentifier` across parent `body` re-evaluations while always running the latest handler.
@MainActor final class EnvironmentActionSlot<Input, Output> {
    var handler: (Input) -> Output

    init(_ handler: @escaping (Input) -> Output) {
        self.handler = handler
    }

    convenience init(_ handler: @escaping () -> Output) where Input == Void {
        self.init { _ in handler() }
    }

    func update(_ handler: @escaping (Input) -> Output) {
        self.handler = handler
    }

    func update(_ handler: @escaping () -> Output) where Input == Void {
        self.handler = { _ in handler() }
    }

    func handle(fallback: Output) -> EnvironmentHandler<Input, Output> {
        EnvironmentHandler(slot: self, fallback: fallback)
    }
}

extension EnvironmentActionSlot where Output == Void {
    var handle: EnvironmentHandler<Input, Void> {
        EnvironmentHandler(slot: self)
    }
}

/// `Equatable`, callable wrapper for closure-typed SwiftUI `@Entry` environment values.
///
/// - `init(slot:)` gives a stable identity tied to the slot instance so updating the slot's
///   handler never invalidates descendant views while avoiding stale closures.
/// - `init(_:)` assigns a fresh `UUID` token so ad-hoc inline closures propagate updated captures.
@MainActor struct EnvironmentHandler<Input, Output>: Equatable {
    nonisolated let identity: EnvironmentHandlerIdentity
    private let invoke: (Input) -> Output

    init(_ handler: @escaping (Input) -> Output) {
        identity = .adHoc(UUID())
        invoke = handler
    }

    init(_ handler: @escaping () -> Output) where Input == Void {
        identity = .adHoc(UUID())
        invoke = { _ in handler() }
    }

    init(slot: EnvironmentActionSlot<Input, Output>) where Output == Void {
        identity = .stable(ObjectIdentifier(slot))
        invoke = { [weak slot] input in
            slot?.handler(input)
        }
    }

    init(slot: EnvironmentActionSlot<Input, Output>, fallback: Output) {
        identity = .stable(ObjectIdentifier(slot))
        invoke = { [weak slot] input in
            guard let slot else { return fallback }
            return slot.handler(input)
        }
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identity == rhs.identity
    }

    static func wrapping(_ handler: ((Input) -> Output)?) -> Self? {
        handler.map(Self.init)
    }

    static func wrapping(_ handler: (() -> Output)?) -> Self? where Input == Void {
        handler.map(Self.init)
    }

    func callAsFunction(_ input: Input) -> Output {
        invoke(input)
    }

    func callAsFunction() -> Output where Input == Void {
        invoke(())
    }

    var closure: (Input) -> Output {
        let invoke = invoke
        return { input in invoke(input) }
    }
}

extension EnvironmentHandler where Input == Void {
    var action: () -> Output {
        let invoke = invoke
        return { invoke(()) }
    }
}

typealias EnvironmentAction<Input> = EnvironmentHandler<Input, Void>
typealias EnvironmentVoidAction = EnvironmentHandler<Void, Void>
typealias EnvironmentQuery<Output> = EnvironmentHandler<Void, Output>

extension EnvironmentValues {
    @Entry var openSearchKeywordAction: EnvironmentAction<String>? = nil
}

/// Stable holder for root-level routing handlers injected by `RootTabView`.
@MainActor final class RootRoutingActionRegistry {
    private let openVideoSlot = EnvironmentActionSlot<VideoItem, Void> { _ in }
    private let openLiveRoomSlot = EnvironmentActionSlot<LiveRoom, Void> { _ in }
    private let prewarmLiveRoomSlot = EnvironmentActionSlot<LiveRoom, Void> { _ in }
    private let prewarmVideoRouteSlot = EnvironmentActionSlot<VideoItem, Void> { _ in }
    private let openPgcSeasonRouteSlot = EnvironmentActionSlot<PgcSeasonRoute, Void> { _ in }
    private let openVideoOwnerRouteSlot = EnvironmentActionSlot<VideoOwner, Void> { _ in }
    private let openAppURLSlot = EnvironmentActionSlot<URL, Void> { _ in }
    private let openSearchKeywordSlot = EnvironmentActionSlot<String, Void> { _ in }

    let openVideo: EnvironmentAction<VideoItem>
    let openLiveRoom: EnvironmentAction<LiveRoom>
    let prewarmLiveRoom: EnvironmentAction<LiveRoom>
    let prewarmVideoRoute: EnvironmentAction<VideoItem>
    let openPgcSeasonRoute: EnvironmentAction<PgcSeasonRoute>
    let openVideoOwnerRoute: EnvironmentAction<VideoOwner>
    let openAppURL: EnvironmentAction<URL>
    let openSearchKeyword: EnvironmentAction<String>

    init() {
        openVideo = openVideoSlot.handle
        openLiveRoom = openLiveRoomSlot.handle
        prewarmLiveRoom = prewarmLiveRoomSlot.handle
        prewarmVideoRoute = prewarmVideoRouteSlot.handle
        openPgcSeasonRoute = openPgcSeasonRouteSlot.handle
        openVideoOwnerRoute = openVideoOwnerRouteSlot.handle
        openAppURL = openAppURLSlot.handle
        openSearchKeyword = openSearchKeywordSlot.handle
    }

    func update(
        openVideo: @escaping (VideoItem) -> Void,
        openLiveRoom: @escaping (LiveRoom) -> Void,
        prewarmLiveRoom: @escaping (LiveRoom) -> Void,
        prewarmVideoRoute: @escaping (VideoItem) -> Void,
        openPgcSeasonRoute: @escaping (PgcSeasonRoute) -> Void,
        openVideoOwnerRoute: @escaping (VideoOwner) -> Void,
        openAppURL: @escaping (URL) -> Void,
        openSearchKeyword: @escaping (String) -> Void
    ) {
        openVideoSlot.update(openVideo)
        openLiveRoomSlot.update(openLiveRoom)
        prewarmLiveRoomSlot.update(prewarmLiveRoom)
        prewarmVideoRouteSlot.update(prewarmVideoRoute)
        openPgcSeasonRouteSlot.update(openPgcSeasonRoute)
        openVideoOwnerRouteSlot.update(openVideoOwnerRoute)
        openAppURLSlot.update(openAppURL)
        openSearchKeywordSlot.update(openSearchKeyword)
    }
}

/// The registry must live outside RootTabView because its handlers capture that view.
struct RootRoutingEnvironment: ViewModifier {
    @State private var routingActions = RootRoutingActionRegistry()
    let configure: (RootRoutingActionRegistry) -> Void

    func body(content: Content) -> some View {
        configure(routingActions)
        return content.environment(\.openVideoAction, routingActions.openVideo).environment(
            \.openLiveRoomAction, routingActions.openLiveRoom
        ).environment(
            \.prewarmLiveRoomAction, routingActions.prewarmLiveRoom
        ).environment(
            \.prewarmVideoRouteAction, routingActions.prewarmVideoRoute
        ).environment(\.openPgcSeasonRouteAction, routingActions.openPgcSeasonRoute).environment(
            \.openVideoOwnerRouteAction, routingActions.openVideoOwnerRoute
        ).environment(\.openAppURLAction, routingActions.openAppURL).environment(
            \.openSearchKeywordAction, routingActions.openSearchKeyword)
    }
}

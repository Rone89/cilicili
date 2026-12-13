import Foundation
import XCTest

@testable import bili

final class PortraitCommentPresentationTests: XCTestCase {
    @MainActor func testDismissAndVideoSwitchInvalidateSubjectButMetadataRefreshKeepsIt() throws {
        let suite = "PortraitCommentPresentationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let api = BiliAPIClient(
            session: URLSession(configuration: .ephemeral),
            sessionStore: SessionStore(keychain: KeychainStore.inMemory(service: suite)),
            libraryStore: LibraryStore(userDefaults: defaults), homeRecommendDiagnosticsStore: .shared)
        func video(_ bvid: String, aid: Int, title: String = "Video") -> VideoItem {
            VideoItem(
                bvid: bvid, aid: aid, title: title, pic: nil, desc: nil, duration: 60, pubdate: nil,
                owner: nil, stat: nil, cid: 17, pages: nil, dimension: nil)
        }
        let model = VideoDetailViewModel(
            seedVideo: video("BVfirst", aid: 101), api: api, libraryStore: api.libraryStore,
            sessionStore: api.sessionStore, sponsorBlockService: SponsorBlockService())
        let presentation = model.portraitComments
        model.showPortraitFeedComments()
        let first = try XCTUnwrap(presentation.subject)
        XCTAssertEqual(first.commentOID, "101")
        XCTAssertEqual(first.commentType, 1)
        model.detail = video("BVfirst", aid: 101, title: "Updated")
        XCTAssertTrue(presentation.matches(first, target: model.commentTarget))
        presentation.subject = nil
        XCTAssertFalse(presentation.matches(first, target: model.commentTarget))

        model.showPortraitFeedComments()
        model.detail = video("BVsecond", aid: 202)
        XCTAssertNil(presentation.subject)
        XCTAssertFalse(presentation.matches(first, target: model.commentTarget))
        model.showPortraitFeedComments()
        XCTAssertEqual(presentation.subject?.commentOID, "202")
        XCTAssertFalse(presentation.matches(first, target: model.commentTarget))
        model.detail = video("BVsecond", aid: 203)
        XCTAssertNil(presentation.subject)
    }
}

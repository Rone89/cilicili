import CryptoKit
import Foundation
import Security
import XCTest
import os

@testable import bili

final class RiskControlAndCookieWritebackTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "cc.bili.tests.riskcontrol.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    private func makeSession(handler: @escaping @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)) -> URLSession {
        RiskControlTestURLProtocol.setHandler(handler)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.protocolClasses = [RiskControlTestURLProtocol.self]
        return URLSession(configuration: config)
    }

    @MainActor func testGeneratedBuvid3MatchesStandardFormatAndUpgradesLegacyValue() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacy = "123e4567-e89b-12d3-a456-426614174000infoc"
        XCTAssertFalse(SessionStore.isStandardBuvid3(legacy))
        XCTAssertTrue(SessionStore.isLegacyGeneratedBuvid3(legacy))
        XCTAssertFalse(SessionStore.isStandardBuvid3("buvid-placeholder"))

        defaults.set(legacy, forKey: "buvid3")
        let keychain = KeychainStore.inMemory(service: "cc.bili.tests.buvid.\(UUID().uuidString)")
        let store = SessionStore(keychain: keychain, defaults: defaults)
        defer { try? store.logout() }

        let generated = store.buvid3()
        XCTAssertTrue(SessionStore.isStandardBuvid3(generated), "Expected standard buvid3, got \(generated)")
        XCTAssertNotEqual(generated, legacy)
        XCTAssertEqual(defaults.string(forKey: "buvid3"), generated)
    }

    func testAuroraEidMatchesBilibiliXORBase64Algorithm() {
        XCTAssertEqual(BiliRiskControlIdentity.auroraEid(for: ""), "")
        XCTAssertEqual(BiliRiskControlIdentity.auroraEid(for: "0"), "")
        XCTAssertEqual(BiliRiskControlIdentity.auroraEid(for: "   "), "")

        let mid = "12345678"
        let key = Array("ad1va46a7lza".utf8)
        let xored = Array(mid.utf8).enumerated().map { $0.element ^ key[$0.offset % key.count] }
        var expected = Data(xored).base64EncodedString()
        while expected.hasSuffix("=") { expected.removeLast() }

        XCTAssertEqual(BiliRiskControlIdentity.auroraEid(for: mid), expected)
        XCTAssertFalse(expected.hasSuffix("="))
    }

    func testWebTicketHexSignMatchesHMACSHA256() {
        let timestamp: Int64 = 1_700_000_000
        let key = SymmetricKey(data: Data("XgwSnGZ1p".utf8))
        let expected = BiliFormatters.lowercaseHex(
            HMAC<SHA256>.authenticationCode(for: Data("ts\(timestamp)".utf8), using: key))
        let actual = BiliRiskControlIdentity.webTicketHexSign(timestamp: timestamp)
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(actual.count, 64)
        XCTAssertEqual(actual, actual.lowercased())
    }

    func testExClimbWuzhiPayloadJSONStructureIsValidAndDeterministic() throws {
        let bytes = Array(UInt8(1)...UInt8(36))
        let json1 = BiliRiskControlIdentity.makeExClimbWuzhiPayloadJSON(randomBytes: bytes)
        let json2 = BiliRiskControlIdentity.makeExClimbWuzhiPayloadJSON(randomBytes: bytes)
        XCTAssertEqual(json1, json2)

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json1.utf8)) as? [String: Any])
        XCTAssertEqual(object["3064"] as? Int, 1)
        XCTAssertEqual(object["39c8"] as? String, "333.1387.fp.risk")
        let inner = try XCTUnwrap(object["3c43"] as? [String: Any])
        XCTAssertEqual(inner["adca"] as? String, "Win32")
        let bfe9 = try XCTUnwrap(inner["bfe9"] as? String)
        XCTAssertEqual(bfe9.count, 50)
    }

    func testGenerateAppBuvidMatchesXY37Format() {
        let seed = Array(UInt8(0)...UInt8(15))
        let buvid = BiliRiskControlIdentity.generateAppBuvid(randomBytes: seed)
        XCTAssertTrue(BiliRiskControlIdentity.isValidAppBuvid(buvid), "Unexpected App buvid: \(buvid)")
        XCTAssertEqual(buvid.count, 37)
        let md5Str = BiliFormatters.lowercaseHex(Insecure.MD5.hash(data: Data(seed))).uppercased()
        let chars = Array(md5Str)
        XCTAssertEqual(buvid, "XY\(chars[2])\(chars[12])\(chars[22])\(md5Str)")
        XCTAssertFalse(BiliRiskControlIdentity.isValidAppBuvid("11111111-2222-3333-4444-55555555555567890infoc"))
        XCTAssertFalse(BiliRiskControlIdentity.isValidAppBuvid(buvid.lowercased()))
    }

    func testGenerateWebUUIDAndBLSIDMatchExpectedFormats() {
        let now = Date(timeIntervalSince1970: 1_700_000_123.456)
        let bytes = Array(UInt8(0)...UInt8(15))
        let webUUID = BiliRiskControlIdentity.generateWebUUID(now: now, randomBytes: bytes)
        XCTAssertTrue(BiliRiskControlIdentity.isValidWebUUID(webUUID), "Unexpected _uuid: \(webUUID)")
        XCTAssertTrue(webUUID.hasSuffix("23456infoc"))
        XCTAssertFalse(BiliRiskControlIdentity.isValidWebUUID("not-a-uuid"))

        let bLSID = BiliRiskControlIdentity.generateBLSID(now: now, randomHex: "deadbeef")
        XCTAssertTrue(BiliRiskControlIdentity.isValidBLSID(bLSID), "Unexpected b_lsid: \(bLSID)")
        XCTAssertEqual(bLSID, "DEADBEEF_\(String(Int64(now.timeIntervalSince1970 * 1000), radix: 16, uppercase: true))")
        XCTAssertFalse(BiliRiskControlIdentity.isValidBLSID("bad"))
    }

    func testStableFingerprintHexAndAppHeadersPopulateAuroraEidAndMid() {
        let fp = BiliRiskControlIdentity.stableFingerprintHex(seed: "ABCDE", length: 64)
        XCTAssertEqual(fp.count, 64)
        XCTAssertEqual(fp.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil, true)
        XCTAssertNotEqual(String(fp.prefix(16)), String(fp.dropFirst(16).prefix(16)))

        let ctx = BiliAPIClient.piliPodStyleAppRecommendHeaders(
            cookieHeader: "SESSDATA=s; DedeUserID=12345678; buvid3=AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE12345infoc",
            profile: .androidHD)
        XCTAssertEqual(ctx.headers["x-bili-mid"], "12345678")
        XCTAssertEqual(ctx.headers["x-bili-aurora-eid"], BiliRiskControlIdentity.auroraEid(for: "12345678"))
        XCTAssertEqual(ctx.headers["x-bili-aurora-zone"], "sh001")
        XCTAssertTrue(BiliRiskControlIdentity.isValidAppBuvid(ctx.headers["buvid"] ?? ""))
        XCTAssertEqual(ctx.headers["fp_local"]?.count, 64)
        XCTAssertEqual(ctx.headers["session_id"]?.count, 8)
    }

    @MainActor func testEnsureRiskControlSessionReadyBootstrapsAndDeduplicatesSingleFlight() async throws {
        defer { RiskControlTestURLProtocol.reset() }
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = KeychainStore.inMemory(service: "cc.bili.tests.rc.\(UUID().uuidString)")
        let store = SessionStore(keychain: keychain, defaults: defaults)
        defer { try? store.logout() }
        try store.saveLoginCookies([
            "SESSDATA": "sess-1001", "DedeUserID": "1001", "bili_jct": "csrf-1001",
        ])
        let versionBefore = store.playbackCredentialVersion

        let officialBuvid3 = "11111111-2222-3333-4444-55555555555567890infoc"
        let officialBuvid4 = "BUVID4-OFFICIAL-TOKEN"
        let expiresBase = Int64(Date().timeIntervalSince1970)
        let counters = RiskControlRequestCounters()
        let recordedRequests = OSAllocatedUnfairLock(initialState: [URLRequest]())

        let session = makeSession { request in
            let path = request.url?.path ?? ""
            counters.record(path)
            recordedRequests.withLock { $0.append(request) }
            if path == "/x/frontend/finger/spi" {
                Thread.sleep(forTimeInterval: 0.05)
                let body = """
                    {"code":0,"data":{"b_3":"\(officialBuvid3)","b_4":"\(officialBuvid4)"}}
                    """
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                    headerFields: ["Set-Cookie": "b_nut=1700000123; Domain=.bilibili.com; Path=/"])!
                return (response, Data(body.utf8))
            }
            if path == "/bapis/bilibili.api.ticket.v1.Ticket/GenWebTicket" {
                let body = """
                    {"code":0,"data":{"ticket":"ticket-xyz","created_at":\(expiresBase),"ttl":259200}}
                    """
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!
                return (response, Data(body.utf8))
            }
            if path == "/x/internal/gaia-gateway/ExClimbWuzhi" {
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!
                return (response, Data(#"{"code":0,"data":{}}"#.utf8))
            }
            XCTFail("Unexpected path: \(path)")
            return (
                HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!,
                Data())
        }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let api = BiliAPIClient(
            session: session, sessionStore: store, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared,
            autoEnsureRiskControlBeforeWrite: true)

        async let first: Void = api.ensureRiskControlSessionReady(force: false)
        async let second: Void = api.ensureRiskControlSessionReady(force: false)
        async let third: Void = api.ensureRiskControlSessionReady(force: false)
        _ = await (first, second, third)

        XCTAssertEqual(counters.count(for: "/x/frontend/finger/spi"), 1)
        XCTAssertEqual(counters.count(for: "/bapis/bilibili.api.ticket.v1.Ticket/GenWebTicket"), 1)
        XCTAssertEqual(counters.count(for: "/x/internal/gaia-gateway/ExClimbWuzhi"), 1)

        // Verify GenWebTicket sends parameters in URL query with empty POST body and refreshed SPI cookies.
        let ticketRequest = try XCTUnwrap(
            recordedRequests.withLock { $0.first { $0.url?.path == "/bapis/bilibili.api.ticket.v1.Ticket/GenWebTicket" } })
        XCTAssertEqual(ticketRequest.httpMethod, "POST")
        XCTAssertTrue((ticketRequest.httpBody ?? Data()).isEmpty, "GenWebTicket POST body must be empty")
        let ticketURL = try XCTUnwrap(ticketRequest.url)
        let ticketQueryItems = URLComponents(url: ticketURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let ticketQuery = Dictionary(uniqueKeysWithValues: ticketQueryItems.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(ticketQuery["key_id"], "ec02")
        XCTAssertEqual(ticketQuery["hexsign"]?.count, 64)
        XCTAssertFalse((ticketQuery["context[ts]"] ?? "").isEmpty)
        XCTAssertEqual(ticketQuery["csrf"], "csrf-1001")
        let ticketCookieHeader = ticketRequest.value(forHTTPHeaderField: "Cookie") ?? ""
        XCTAssertTrue(ticketCookieHeader.contains("buvid3=\(officialBuvid3)"))
        XCTAssertTrue(ticketCookieHeader.contains("buvid4=\(officialBuvid4)"))
        XCTAssertTrue(ticketCookieHeader.contains("b_nut=1700000123"))

        let snapshot = store.threadSafeCookieSnapshot(forAccountMID: "1001")
        XCTAssertEqual(snapshot["buvid3"], officialBuvid3)
        XCTAssertEqual(snapshot["buvid4"], officialBuvid4)
        XCTAssertEqual(snapshot["b_nut"], "1700000123")
        XCTAssertEqual(snapshot["bili_ticket"], "ticket-xyz")
        XCTAssertEqual(snapshot["bili_ticket_expires"], String(expiresBase + 259_200))
        XCTAssertTrue(BiliRiskControlIdentity.isValidWebUUID(snapshot["_uuid"] ?? ""))
        XCTAssertTrue(BiliRiskControlIdentity.isValidBLSID(snapshot["b_lsid"] ?? ""))
        XCTAssertEqual(store.playbackCredentialVersion, versionBefore, "Must not bump playbackCredentialVersion")

        // Write guard should now be a zero-request fast path.
        await api.ensureRiskControlSessionReadyIfNeededForWrite()
        XCTAssertEqual(counters.count(for: "/x/frontend/finger/spi"), 1)
        XCTAssertEqual(counters.count(for: "/bapis/bilibili.api.ticket.v1.Ticket/GenWebTicket"), 1)
        XCTAssertEqual(counters.count(for: "/x/internal/gaia-gateway/ExClimbWuzhi"), 1)
    }

    @MainActor func testSetCookieWritebackRoutesByRequestMIDAndNeverCrossContaminatesOrOverwritesAuth() async throws {
        defer { RiskControlTestURLProtocol.reset() }
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = KeychainStore.inMemory(service: "cc.bili.tests.writeback.\(UUID().uuidString)")
        let store = SessionStore(keychain: keychain, defaults: defaults)
        defer { try? store.logout() }

        let initialBuvidA = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA11111infoc"
        let initialBuvidB = "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB22222infoc"
        let updatedBuvidA = "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC33333infoc"

        try store.saveLoginCookies([
            "SESSDATA": "sess-1001", "DedeUserID": "1001", "bili_jct": "csrf-1001", "buvid3": initialBuvidA,
        ])
        _ = try store.saveAdditionalAccount(
            [
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "SESSDATA", .value: "sess-2002"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "DedeUserID", .value: "2002"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "bili_jct", .value: "csrf-2002"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "buvid3", .value: initialBuvidB])!,
            ],
            credentialKind: .web)
        // Switch active main account to 2002 BEFORE account 1001's response arrives.
        try store.selectMainAccount(mid: 2002)
        let versionAfterSwitch = store.playbackCredentialVersion

        let session = makeSession { request in
            let header: String
            if request.url?.path == "/x/test/account-a" {
                header =
                    "buvid3=\(updatedBuvidA); Domain=.bilibili.com; Path=/, b_lsid=LSID_A; Domain=.bilibili.com; Path=/, bili_ticket=TICKET_A; Domain=.bilibili.com; Path=/, SESSDATA=EVIL_OVERRIDE; Domain=.bilibili.com; Path=/, bili_jct=EVIL_CSRF; Domain=.bilibili.com; Path=/"
            } else {
                header =
                    "buvid4=ANON_BUVID4; Domain=.bilibili.com; Path=/, b_nut=1700009999; Domain=.bilibili.com; Path=/, bili_ticket=ANON_TICKET; Domain=.bilibili.com; Path=/"
            }
            let response = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Set-Cookie": header])!
            return (response, Data(#"{"code":0,"data":{}}"#.utf8))
        }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let api = BiliAPIClient(
            session: session, sessionStore: store, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared,
            autoEnsureRiskControlBeforeWrite: false)

        // Request originates from account 1001 while main account is already 2002.
        let reqA = try await api.makeRequest(
            base: api.baseURL, path: "/x/test/account-a", query: [:],
            cookieHeader: "SESSDATA=sess-1001; DedeUserID=1001; bili_jct=csrf-1001; buvid3=\(initialBuvidA)")
        _ = try await api.data(for: reqA)

        // Anonymous request with no DedeUserID should only write device-level cookies.
        let reqAnon = try await api.makeRequest(
            base: api.baseURL, path: "/x/test/anon", query: [:], cookieHeader: "")
        _ = try await api.data(for: reqAnon)

        XCTAssertEqual(store.playbackCredentialVersion, versionAfterSwitch)

        let snapA = store.threadSafeCookieSnapshot(forAccountMID: "1001")
        XCTAssertEqual(snapA["buvid3"], updatedBuvidA)
        XCTAssertEqual(snapA["b_lsid"], "LSID_A")
        XCTAssertEqual(snapA["bili_ticket"], "TICKET_A")
        XCTAssertEqual(snapA["SESSDATA"], "sess-1001", "Response Set-Cookie must not overwrite SESSDATA")
        XCTAssertEqual(snapA["bili_jct"], "csrf-1001", "Response Set-Cookie must not overwrite bili_jct")

        let snapB = store.threadSafeCookieSnapshot(forAccountMID: "2002")
        XCTAssertEqual(snapB["buvid3"], initialBuvidB, "Account 2002 must not receive Account 1001 cookies")
        XCTAssertNil(snapB["b_lsid"])
        XCTAssertNotEqual(snapB["bili_ticket"], "TICKET_A")
        XCTAssertNotEqual(snapB["bili_ticket"], "ANON_TICKET", "Anonymous response must not write bili_ticket to accounts")
        XCTAssertEqual(snapB["SESSDATA"], "sess-2002")

        // Verify anonymous device cookies received ANON_BUVID4 / b_nut and non-standard buvid3 cannot downgrade standard.
        XCTAssertTrue(store.anonymousCookieHeader().contains("buvid4=ANON_BUVID4"))
        XCTAssertTrue(store.anonymousCookieHeader().contains("b_nut=1700009999"))
        store.mergeResponseCookies(["buvid3": "lowercase-nonstandard"], forAccountMID: "1001")
        XCTAssertEqual(store.threadSafeCookieSnapshot(forAccountMID: "1001")["buvid3"], updatedBuvidA)
    }

    @MainActor func testWriteGuardRespectsDisabledFlag() async throws {
        defer { RiskControlTestURLProtocol.reset() }
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let counters = RiskControlRequestCounters()
        let session = makeSession { request in
            counters.record(request.url?.path ?? "")
            let response = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!
            return (response, Data(#"{"code":0,"data":{}}"#.utf8))
        }
        let keychain = KeychainStore.inMemory(service: "cc.bili.tests.guard.\(UUID().uuidString)")
        let store = SessionStore(keychain: keychain, defaults: defaults)
        let api = BiliAPIClient(
            session: session, sessionStore: store, libraryStore: LibraryStore(userDefaults: defaults),
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared,
            autoEnsureRiskControlBeforeWrite: false)
        await api.ensureRiskControlSessionReadyIfNeededForWrite()
        XCTAssertEqual(counters.total(), 0)
    }

    @MainActor func testPrewarmStartupResourcesTriggersRiskControlWhenEnabled() async throws {
        defer { RiskControlTestURLProtocol.reset() }
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = KeychainStore.inMemory(service: "cc.bili.tests.prewarm.\(UUID().uuidString)")
        let store = SessionStore(keychain: keychain, defaults: defaults)
        defer { try? store.logout() }
        try store.saveLoginCookies([
            "SESSDATA": "sess-1001", "DedeUserID": "1001", "bili_jct": "csrf-1001",
        ])

        let officialBuvid3 = "DDDDDDDD-EEEE-FFFF-0000-11111111111154321infoc"
        let expiresBase = Int64(Date().timeIntervalSince1970)
        let counters = RiskControlRequestCounters()
        let session = makeSession { request in
            let path = request.url?.path ?? ""
            counters.record(path)
            switch path {
            case "/x/web-interface/nav":
                let body = """
                    {"code":0,"data":{"isLogin":true,"mid":1001,"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png","sub_url":"https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png"}}}
                    """
                return (
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!,
                    Data(body.utf8))
            case "/x/frontend/finger/spi":
                let body = """
                    {"code":0,"data":{"b_3":"\(officialBuvid3)","b_4":"BUVID4-PREWARM"}}
                    """
                return (
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!,
                    Data(body.utf8))
            case "/bapis/bilibili.api.ticket.v1.Ticket/GenWebTicket":
                let body = """
                    {"code":0,"data":{"ticket":"ticket-prewarm","created_at":\(expiresBase),"ttl":259200}}
                    """
                return (
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!,
                    Data(body.utf8))
            case "/x/internal/gaia-gateway/ExClimbWuzhi":
                return (
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!,
                    Data(#"{"code":0,"data":{}}"#.utf8))
            default:
                return (
                    HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!,
                    Data())
            }
        }

        let api = BiliAPIClient(
            session: session, sessionStore: store, libraryStore: LibraryStore(userDefaults: defaults),
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared,
            autoEnsureRiskControlBeforeWrite: true)
        await api.prewarmStartupResources()

        XCTAssertEqual(counters.count(for: "/x/web-interface/nav"), 1)
        XCTAssertEqual(counters.count(for: "/x/frontend/finger/spi"), 1)
        XCTAssertEqual(counters.count(for: "/bapis/bilibili.api.ticket.v1.Ticket/GenWebTicket"), 1)
        XCTAssertEqual(counters.count(for: "/x/internal/gaia-gateway/ExClimbWuzhi"), 1)
        let snapshot = store.threadSafeCookieSnapshot(forAccountMID: "1001")
        XCTAssertEqual(snapshot["buvid3"], officialBuvid3)
        XCTAssertEqual(snapshot["bili_ticket"], "ticket-prewarm")
    }

    @MainActor func testPrewarmStartupResourcesSkipsRiskControlWhenLoggedOut() async throws {
        defer { RiskControlTestURLProtocol.reset() }
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let counters = RiskControlRequestCounters()
        let session = makeSession { request in
            let path = request.url?.path ?? ""
            counters.record(path)
            if path == "/x/web-interface/nav" {
                let body = """
                    {"code":0,"data":{"isLogin":false,"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png","sub_url":"https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png"}}}
                    """
                return (
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!,
                    Data(body.utf8))
            }
            return (
                HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!,
                Data())
        }
        let store = SessionStore(
            keychain: KeychainStore.inMemory(service: "cc.bili.tests.prewarm.anon.\(UUID().uuidString)"),
            defaults: defaults)
        let api = BiliAPIClient(
            session: session, sessionStore: store, libraryStore: LibraryStore(userDefaults: defaults),
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared,
            autoEnsureRiskControlBeforeWrite: true)
        await api.prewarmStartupResources()

        XCTAssertEqual(counters.count(for: "/x/web-interface/nav"), 1)
        XCTAssertEqual(counters.count(for: "/x/frontend/finger/spi"), 0)
        XCTAssertEqual(counters.count(for: "/bapis/bilibili.api.ticket.v1.Ticket/GenWebTicket"), 0)
        XCTAssertEqual(counters.count(for: "/x/internal/gaia-gateway/ExClimbWuzhi"), 0)
    }

    @MainActor func testSMSCodeAndLoginUseIndependentXYBuvidWithoutWebHeadersOrCookies() async throws {
        defer { RiskControlTestURLProtocol.reset() }
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = KeychainStore.inMemory(service: "cc.bili.tests.sms.\(UUID().uuidString)")
        let store = SessionStore(keychain: keychain, defaults: defaults)
        store.mergeDeviceFingerprintCookies([
            "buvid3": "11111111-2222-3333-4444-55555555555567890infoc",
            "buvid4": "WEB-BUVID4",
            "b_nut": "1700000123",
        ])

        let recordedLock = OSAllocatedUnfairLock(initialState: [URLRequest]())
        let session = makeSession { request in
            recordedLock.withLock { $0.append(request) }
            let path = request.url?.path ?? ""
            if path == "/x/passport-login/sms/send" {
                return (
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!,
                    Data(#"{"code":0,"data":{"captcha_key":"cap-123"}}"#.utf8))
            }
            if path == "/x/passport-login/web/key" {
                let pem = try Self.makeTestRSAPublicKeyPEM()
                let escaped = pem.replacingOccurrences(of: "\n", with: "\\n")
                return (
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!,
                    Data(#"{"code":0,"data":{"hash":"h","key":"\#(escaped)"}}"#.utf8))
            }
            if path == "/x/passport-login/login/sms" {
                return (
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!,
                    Data(
                        #"{"code":0,"data":{"token_info":{"access_token":"ak"},"cookie_info":{"cookies":[{"name":"SESSDATA","value":"s"},{"name":"DedeUserID","value":"1001"}]}}}"#
                            .utf8))
            }
            return (
                HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!,
                Data())
        }

        let api = BiliAPIClient(
            session: session, sessionStore: store, libraryStore: LibraryStore(userDefaults: defaults),
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared,
            autoEnsureRiskControlBeforeWrite: true)

        _ = try await api.sendAppSMSCode(phone: "13800138000", countryCode: "86")
        _ = try await api.loginWithAppSMS(phone: "13800138000", countryCode: "86", code: "123456", captchaKey: "cap-123")

        let requests = recordedLock.withLock { $0 }
        let sendReq = try XCTUnwrap(requests.first { $0.url?.path == "/x/passport-login/sms/send" })
        let keyReq = try XCTUnwrap(requests.first { $0.url?.path == "/x/passport-login/web/key" })
        let loginReq = try XCTUnwrap(requests.first { $0.url?.path == "/x/passport-login/login/sms" })

        for req in [sendReq, loginReq] {
            let buvid = try XCTUnwrap(req.value(forHTTPHeaderField: "buvid"))
            XCTAssertTrue(BiliRiskControlIdentity.isValidAppBuvid(buvid))
            XCTAssertNil(req.value(forHTTPHeaderField: "Cookie"))
            XCTAssertNil(req.value(forHTTPHeaderField: "Referer"))
            XCTAssertNil(req.value(forHTTPHeaderField: "Origin"))
            XCTAssertEqual(req.value(forHTTPHeaderField: "app-key"), "android_hd")
            XCTAssertEqual(req.value(forHTTPHeaderField: "env"), "prod")
            XCTAssertEqual(req.value(forHTTPHeaderField: "bili-http-engine"), "cronet")
        }
        XCTAssertEqual(sendReq.value(forHTTPHeaderField: "buvid"), loginReq.value(forHTTPHeaderField: "buvid"))
        XCTAssertTrue((keyReq.value(forHTTPHeaderField: "Cookie") ?? "").isEmpty)
        XCTAssertEqual(requests.filter { $0.url?.path.contains("finger/spi") == true || $0.url?.path.contains("ExClimbWuzhi") == true || $0.url?.path.contains("GenWebTicket") == true }.count, 0)
    }

    private static func makeTestRSAPublicKeyPEM() throws -> String {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 1024,
        ]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
            let publicKey = SecKeyCopyPublicKey(privateKey),
            let keyData = SecKeyCopyExternalRepresentation(publicKey, &error) as Data?
        else {
            throw NSError(domain: "TestRSA", code: -1)
        }
        let base64 = keyData.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN PUBLIC KEY-----\n\(base64)\n-----END PUBLIC KEY-----"
    }
}

private final class RiskControlRequestCounters: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: [String: Int]())
    func record(_ path: String) {
        lock.withLock { $0[path, default: 0] += 1 }
    }
    func count(for path: String) -> Int {
        lock.withLock { $0[path] ?? 0 }
    }
    func total() -> Int {
        lock.withLock { $0.values.reduce(0, +) }
    }
}

private final class RiskControlTestURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    private static let handlerLock = OSAllocatedUnfairLock<Handler?>(initialState: nil)

    static func setHandler(_ handler: @escaping Handler) {
        handlerLock.withLock { $0 = handler }
    }
    static func reset() {
        handlerLock.withLock { $0 = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handlerLock.withLock({ $0 }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

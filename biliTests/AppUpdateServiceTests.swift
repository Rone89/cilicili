import XCTest

@testable import bili

final class AppUpdateServiceTests: XCTestCase {
    private actor MockAppUpdateFetcher: AppUpdateFetching {
        var outcomes: [Result<AppUpdateFetchOutcome, Error>]
        private(set) var receivedETags: [String?] = []

        init(outcomes: [Result<AppUpdateFetchOutcome, Error>]) {
            self.outcomes = outcomes
        }

        func fetchLatestRelease(cachedETag: String?) async throws -> AppUpdateFetchOutcome {
            receivedETags.append(cachedETag)
            let next = outcomes.isEmpty ? .success(.noPublishedRelease) : outcomes.removeFirst()
            return try next.get()
        }

        func fetchCount() -> Int { receivedETags.count }
        func recordedETags() -> [String?] { receivedETags }
    }

    private func makeIsolatedDefaults(suffix: String = UUID().uuidString) -> (UserDefaults, String) {
        let suiteName = "cc.bili.tests.appUpdate.\(suffix)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    private func makeRelease(
        tag: String = "v2.0.4",
        version: String = "2.0.4",
        notes: String = "## 更新内容\n- 修复问题\n- 优化性能",
        ipaURL: URL? = URL(string: "https://github.com/Rone89/cilicili/releases/download/v2.0.4/bili-release-unsigned.ipa")
    ) -> AppUpdateRelease {
        AppUpdateRelease(
            tagName: tag,
            version: version,
            title: tag,
            releaseNotes: notes,
            releasePageURL: URL(string: "https://github.com/Rone89/cilicili/releases/tag/\(tag)")!,
            ipaAssetName: ipaURL == nil ? nil : "bili-release-unsigned.ipa",
            ipaDownloadURL: ipaURL,
            ipaFileSizeBytes: ipaURL == nil ? nil : 27_564_242,
            publishedAt: Date(timeIntervalSince1970: 1_765_000_000),
            isPrerelease: false
        )
    }

    func testSemanticVersionParsingAndComparison() {
        XCTAssertEqual(AppSemanticVersion("v2.0.3"), AppSemanticVersion("2.0.3"))
        XCTAssertEqual(AppSemanticVersion("V2.1"), AppSemanticVersion("2.1.0"))
        XCTAssertTrue(AppUpdatePolicy.isNewer(remoteVersion: "v2.0.10", than: "2.0.3"))
        XCTAssertTrue(AppUpdatePolicy.isNewer(remoteVersion: "2.1.0", than: "2.0.99"))
        XCTAssertFalse(AppUpdatePolicy.isNewer(remoteVersion: "v2.0.3", than: "2.0.3"))
        XCTAssertFalse(AppUpdatePolicy.isNewer(remoteVersion: "v2.0.2", than: "2.0.3"))
        XCTAssertTrue(AppUpdatePolicy.isNewer(remoteVersion: "2.0.4", than: "2.0.4-beta.1"))
        XCTAssertTrue(AppUpdatePolicy.isNewer(remoteVersion: "2.0.4-beta.2", than: "2.0.4-beta.1"))
        XCTAssertNil(AppSemanticVersion(""))
        XCTAssertNil(AppSemanticVersion("invalid-tag"))
    }

    func testGitHubReleaseDecodingPrefersReleaseIPAAssetAndFiltersDraftOrPrerelease() throws {
        let json = """
        {
          "tag_name": "v2.0.4",
          "name": "v2.0.4",
          "body": "## 更新内容\\n- 新增 GitHub 更新提醒",
          "html_url": "https://github.com/Rone89/cilicili/releases/tag/v2.0.4",
          "draft": false,
          "prerelease": false,
          "published_at": "2026-12-07T07:00:00Z",
          "assets": [
            {
              "name": "bili-release-unsigned.ipa.sha256",
              "size": 92,
              "browser_download_url": "https://github.com/Rone89/cilicili/releases/download/v2.0.4/bili-release-unsigned.ipa.sha256"
            },
            {
              "name": "bili-release-unsigned.ipa",
              "size": 27564242,
              "browser_download_url": "https://github.com/Rone89/cilicili/releases/download/v2.0.4/bili-release-unsigned.ipa"
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(GitHubReleaseAPIResponse.self, from: Data(json.utf8))
        let release = try XCTUnwrap(decoded.toAppUpdateRelease(fallbackPageURL: AppUpdatePolicy.releasesFallbackPageURL))
        XCTAssertEqual(release.tagName, "v2.0.4")
        XCTAssertEqual(release.version, "2.0.4")
        XCTAssertEqual(release.ipaAssetName, "bili-release-unsigned.ipa")
        XCTAssertEqual(release.ipaFileSizeBytes, 27_564_242)
        XCTAssertEqual(
            release.ipaDownloadURL?.absoluteString,
            "https://github.com/Rone89/cilicili/releases/download/v2.0.4/bili-release-unsigned.ipa"
        )
        XCTAssertNotNil(release.publishedAt)

        let draftJSON = """
        {"tag_name": "v2.0.5", "draft": true, "prerelease": false}
        """
        let draftPayload = try JSONDecoder().decode(GitHubReleaseAPIResponse.self, from: Data(draftJSON.utf8))
        XCTAssertNil(draftPayload.toAppUpdateRelease(fallbackPageURL: AppUpdatePolicy.releasesFallbackPageURL))

        let prereleaseJSON = """
        {"tag_name": "v2.0.5-beta.1", "draft": false, "prerelease": true}
        """
        let prereleasePayload = try JSONDecoder().decode(GitHubReleaseAPIResponse.self, from: Data(prereleaseJSON.utf8))
        XCTAssertNil(prereleasePayload.toAppUpdateRelease(fallbackPageURL: AppUpdatePolicy.releasesFallbackPageURL))
    }

    @MainActor func testAutomaticLaunchCheckRespectsCooldownETagAndIgnoreVersion() async {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let release = makeRelease(tag: "v2.0.4", version: "2.0.4")
        let fetcher = MockAppUpdateFetcher(outcomes: [
            .success(.updated(release: release, eTag: "\"etag-204\"")),
            .success(.notModified),
            .success(.notModified),
        ])
        let store = AppUpdateStore(
            fetcher: fetcher,
            userDefaults: defaults,
            currentVersion: "2.0.3",
            currentBuild: "526",
            cooldownInterval: 6 * 3600,
            allowsAutomaticCheckInProcess: { true }
        )

        let t0 = Date(timeIntervalSince1970: 1_765_100_000)
        await store.checkForUpdatesIfNeededOnLaunch(now: t0)
        var count = await fetcher.fetchCount()
        XCTAssertEqual(count, 1)
        XCTAssertEqual(store.availableUpdate, release)
        XCTAssertEqual(store.presentedUpdate, release)
        XCTAssertTrue(store.hasUnignoredAvailableUpdate)

        // Dismiss sheet and re-check within 6 hours -> cooldown skips network fetch.
        store.dismissPresentedUpdate()
        XCTAssertNil(store.presentedUpdate)
        await store.checkForUpdatesIfNeededOnLaunch(now: t0.addingTimeInterval(3600))
        count = await fetcher.fetchCount()
        XCTAssertEqual(count, 1)
        XCTAssertNil(store.presentedUpdate)

        // After 6 hours -> sends cached ETag, handles 304 Not Modified, reuses cached release and presents sheet.
        await store.checkForUpdatesIfNeededOnLaunch(now: t0.addingTimeInterval(6 * 3600 + 5))
        let eTags = await fetcher.recordedETags()
        XCTAssertEqual(eTags, [nil, "\"etag-204\""])
        XCTAssertEqual(store.presentedUpdate, release)

        // Ignoring this version suppresses automatic popup after next cooldown, while keeping availableUpdate badge.
        store.ignoreVersion(release)
        XCTAssertNil(store.presentedUpdate)
        XCTAssertEqual(store.ignoredTag, "v2.0.4")
        XCTAssertFalse(store.hasUnignoredAvailableUpdate)
        XCTAssertTrue(store.hasAvailableUpdate)

        await store.checkForUpdatesIfNeededOnLaunch(now: t0.addingTimeInterval(13 * 3600))
        count = await fetcher.fetchCount()
        XCTAssertEqual(count, 3)
        XCTAssertNil(store.presentedUpdate)
    }

    @MainActor func testManualCheckBypassesCooldownShowsIgnoredUpdateAndSurfacesErrors() async {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let release = makeRelease(tag: "v2.0.4", version: "2.0.4")
        let fetcher = MockAppUpdateFetcher(outcomes: [
            .success(.updated(release: release, eTag: "\"etag-1\"")),
            .success(.notModified),
            .failure(AppUpdateFetchError.rateLimited),
        ])
        let store = AppUpdateStore(
            fetcher: fetcher,
            userDefaults: defaults,
            currentVersion: "2.0.3",
            cooldownInterval: 6 * 3600,
            allowsAutomaticCheckInProcess: { true }
        )

        let t0 = Date(timeIntervalSince1970: 1_765_200_000)
        await store.checkForUpdatesIfNeededOnLaunch(now: t0)
        store.ignoreVersion(release)
        XCTAssertNil(store.presentedUpdate)

        // Manual check within cooldown still fetches and opens the sheet even for an ignored version.
        await store.checkForUpdatesManually(now: t0.addingTimeInterval(60))
        XCTAssertEqual(store.presentedUpdate, release)
        store.dismissPresentedUpdate()

        // Manual check failure reports user-facing error message.
        await store.checkForUpdatesManually(now: t0.addingTimeInterval(120))
        XCTAssertEqual(store.state, .failed("GitHub 请求频率受限，请稍后再试"))
    }

    @MainActor func testAutoCheckToggleDisabledSkipsLaunchCheckAndUpgradedLocalVersionClearsStaleCache() async {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let release = makeRelease(tag: "v2.0.4", version: "2.0.4")
        let firstFetcher = MockAppUpdateFetcher(outcomes: [
            .success(.updated(release: release, eTag: "\"etag-204\"")),
        ])
        let firstStore = AppUpdateStore(
            fetcher: firstFetcher,
            userDefaults: defaults,
            currentVersion: "2.0.3",
            allowsAutomaticCheckInProcess: { true }
        )
        await firstStore.checkForUpdatesManually()
        firstStore.ignoreVersion(release)
        firstStore.autoCheckEnabled = false

        // Re-initializing at same version restores cached update & disabled autoCheck preference.
        let disabledFetcher = MockAppUpdateFetcher(outcomes: [])
        let restoredStore = AppUpdateStore(
            fetcher: disabledFetcher,
            userDefaults: defaults,
            currentVersion: "2.0.3",
            allowsAutomaticCheckInProcess: { true }
        )
        XCTAssertFalse(restoredStore.autoCheckEnabled)
        XCTAssertEqual(restoredStore.availableUpdate, release)
        await restoredStore.checkForUpdatesIfNeededOnLaunch(now: Date().addingTimeInterval(24 * 3600))
        let count = await disabledFetcher.fetchCount()
        XCTAssertEqual(count, 0)

        // Once user upgrades local app to 2.0.4, stale cached release and ignored tag are cleared.
        let upgradedStore = AppUpdateStore(
            fetcher: disabledFetcher,
            userDefaults: defaults,
            currentVersion: "2.0.4",
            allowsAutomaticCheckInProcess: { true }
        )
        XCTAssertNil(upgradedStore.availableUpdate)
        XCTAssertNil(upgradedStore.ignoredTag)
    }

    private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
        typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
        private static let lock = NSLock()
        nonisolated(unsafe) private static var handler: Handler?

        static func setHandler(_ next: Handler?) {
            lock.withLock { handler = next }
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let activeHandler = Self.lock.withLock { Self.handler }
            guard let activeHandler else {
                client?.urlProtocol(self, didFailWithError: URLError(.unknown))
                return
            }
            do {
                let (response, data) = try activeHandler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}
    }

    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testFetcherFallsBackToGitHubWebWhenAPIIsRateLimited() async throws {
        defer { StubURLProtocol.setHandler(nil) }
        let expandedAssetsHTML = """
        <ul>
          <li class="Box-row">
            <a href="/Rone89/cilicili/releases/download/v2.2/bili-release-unsigned.ipa">
              <span>bili-release-unsigned.ipa</span>
            </a>
            <span class="color-fg-muted">22.3 MB</span>
          </li>
          <li class="Box-row">
            <a href="/Rone89/cilicili/releases/download/v2.2/cilicili-v2.2-source.zip">
              <span>cilicili-v2.2-source.zip</span>
            </a>
            <span class="color-fg-muted">17.8 MB</span>
          </li>
        </ul>
        """
        let atomXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <id>tag:github.com,2008:Repository/1260245065/v2.2</id>
            <updated>2026-12-14T22:20:41Z</updated>
            <link rel="alternate" type="text/html" href="https://github.com/Rone89/cilicili/releases/tag/v2.2"/>
            <title>v2.2</title>
            <content type="html">&lt;h2&gt;v2.2 更新说明&lt;/h2&gt;&lt;ul&gt;&lt;li&gt;&lt;strong&gt;视频流&lt;/strong&gt; 升级 &lt;code&gt;清透玻璃&lt;/code&gt;&lt;/li&gt;&lt;/ul&gt;</content>
          </entry>
        </feed>
        """
        StubURLProtocol.setHandler { request in
            let url = try XCTUnwrap(request.url)
            switch url.absoluteString {
            case AppUpdatePolicy.latestReleaseAPIURL.absoluteString:
                let resp = HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!
                return (resp, Data("{\"message\":\"API rate limit exceeded\"}".utf8))
            case AppUpdatePolicy.releasesFallbackPageURL.absoluteString:
                let finalURL = URL(string: "https://github.com/Rone89/cilicili/releases/tag/v2.2")!
                let resp = HTTPURLResponse(url: finalURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data("{\"id\":482379758,\"tag_name\":\"v2.2\"}".utf8))
            case "https://github.com/Rone89/cilicili/releases/expanded_assets/v2.2":
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(expandedAssetsHTML.utf8))
            case "https://github.com/Rone89/cilicili/releases.atom":
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(atomXML.utf8))
            default:
                XCTFail("Unexpected request URL: \(url)")
                throw URLError(.badURL)
            }
        }

        let fetcher = GitHubReleaseUpdateFetcher(session: makeMockSession(), appVersion: "2.1.1")
        let outcome = try await fetcher.fetchLatestRelease(cachedETag: "\"old-etag\"")
        guard case .updated(let release, let eTag) = outcome else {
            return XCTFail("Expected .updated from web fallback, got \(outcome)")
        }
        XCTAssertNil(eTag)
        XCTAssertEqual(release.tagName, "v2.2")
        XCTAssertEqual(release.version, "2.2")
        XCTAssertEqual(release.title, "v2.2")
        XCTAssertEqual(release.releasePageURL.absoluteString, "https://github.com/Rone89/cilicili/releases/tag/v2.2")
        XCTAssertEqual(release.ipaAssetName, "bili-release-unsigned.ipa")
        XCTAssertEqual(
            release.ipaDownloadURL?.absoluteString,
            "https://github.com/Rone89/cilicili/releases/download/v2.2/bili-release-unsigned.ipa"
        )
        XCTAssertEqual(release.ipaFileSizeBytes, Int64((22.3 * 1_024 * 1_024).rounded()))
        XCTAssertNotNil(release.publishedAt)
        XCTAssertTrue(release.releaseNotes.contains("## v2.2 更新说明"))
        XCTAssertTrue(release.releaseNotes.contains("- **视频流** 升级 `清透玻璃`"))
    }

    func testFetcherWebFallbackStillSucceedsFromRedirectURLWhenOptionalMetadataFails() async throws {
        defer { StubURLProtocol.setHandler(nil) }
        StubURLProtocol.setHandler { request in
            let url = try XCTUnwrap(request.url)
            switch url.absoluteString {
            case AppUpdatePolicy.latestReleaseAPIURL.absoluteString:
                let resp = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            case AppUpdatePolicy.releasesFallbackPageURL.absoluteString:
                let finalURL = URL(string: "https://github.com/Rone89/cilicili/releases/tag/v2.3")!
                let resp = HTTPURLResponse(url: finalURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data("<html><body>Release page</body></html>".utf8))
            default:
                let resp = HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            }
        }

        let fetcher = GitHubReleaseUpdateFetcher(session: makeMockSession(), appVersion: "2.2")
        let outcome = try await fetcher.fetchLatestRelease(cachedETag: nil)
        guard case .updated(let release, _) = outcome else {
            return XCTFail("Expected .updated even when optional web endpoints fail")
        }
        XCTAssertEqual(release.tagName, "v2.3")
        XCTAssertEqual(release.version, "2.3")
        XCTAssertNil(release.ipaDownloadURL)
        XCTAssertEqual(release.releaseNotes, "")
    }

    func testFetcherThrowsRateLimitedWhenBothAPIAndWebFallbackFail() async {
        defer { StubURLProtocol.setHandler(nil) }
        StubURLProtocol.setHandler { request in
            let url = try XCTUnwrap(request.url)
            let resp = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: nil)!
            return (resp, Data())
        }

        let fetcher = GitHubReleaseUpdateFetcher(session: makeMockSession(), appVersion: "2.2")
        do {
            _ = try await fetcher.fetchLatestRelease(cachedETag: nil)
            XCTFail("Expected rateLimited error when both API and web fallback are rate limited")
        } catch let error as AppUpdateFetchError {
            XCTAssertEqual(error, .rateLimited)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testAutomaticCheckBlockedInTestAndUITestProcesses() {
        XCTAssertFalse(
            AppUpdatePolicy.allowsAutomaticCheckInCurrentProcess(
                arguments: ["bili"],
                environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"]
            )
        )
        XCTAssertFalse(
            AppUpdatePolicy.allowsAutomaticCheckInCurrentProcess(
                arguments: ["bili", "--ui-test-fixture", "home"],
                environment: [:]
            )
        )
        XCTAssertTrue(
            AppUpdatePolicy.allowsAutomaticCheckInCurrentProcess(
                arguments: ["bili"],
                environment: [:]
            )
        )
    }
}

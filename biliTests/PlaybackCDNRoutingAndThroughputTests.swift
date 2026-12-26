import XCTest

@testable import bili

final class PlaybackCDNRoutingAndThroughputTests: XCTestCase {
    private let cosov = URL(
        string: "https://upos-sz-mirrorcosov.bilivideo.com/upgcxcode/01/video.m4s?os=cosovbv&upsig=cosov-signature")!
    private let akamai = URL(
        string:
            "https://upos-hz-mirrorakam.akamaized.net/upgcxcode/01/video.m4s?os=akam&upsig=akamai-signature&hdnts=exp%3D123~hmac%3Dabc&x=one%2btwo"
    )!
    private let mcdnResource = URL(
        string: "https://xy11x22x33x44xy.mcdn.bilivideo.cn:4483/v1/resource/video.m4s?token=abc")!
    private let mcdnQueryMirror = URL(
        string: "https://upos-sz-mirrorcoso1.bilivideo.com/upgcxcode/01/video.m4s?os=mcdn&upsig=mcdn-sig")!
    private let mountainToysPCDN = URL(string: "https://node01.edge.mountaintoys.cn/v1/resource/video.m4s")!
    private let szbdyd = URL(
        string: "https://abc.szbdyd.com:8443/upgcxcode/01/video.m4s?xy_usource=upos-sz-mirrorhw.bilivideo.com")!
    private let hwMirror = URL(
        string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/01/video.m4s?os=hw&upsig=hw-signature")!
    func testAkamaiSelectsIntactSignedURLWithoutRewritingOrReencoding() {
        let fromBackup = PlaybackCDNPreference.akamai.preferredURLs(primary: cosov, backups: [akamai])
        XCTAssertEqual(fromBackup.primary?.absoluteString, akamai.absoluteString)
        XCTAssertEqual(fromBackup.backups.map(\.absoluteString), [cosov.absoluteString])
        let fromPrimary = PlaybackCDNPreference.akamai.preferredURLs(primary: akamai, backups: [cosov])
        XCTAssertEqual(fromPrimary.primary?.absoluteString, akamai.absoluteString)
        let afterMCDN = PlaybackCDNPreference.akamai.preferredURLs(primary: mcdnResource, backups: [cosov, akamai])
        XCTAssertEqual(afterMCDN.primary?.absoluteString, akamai.absoluteString)
        // Explicit Akamai choice must remain primary even on cellular networks,
        // while automatic/backup modes continue prioritizing Bili domains on cellular.
        let akamaiOnCellular = PlaybackCDNPreference.akamai.preferredURLs(
            primary: cosov, backups: [akamai], isCellularNetwork: true)
        XCTAssertEqual(akamaiOnCellular.primary?.absoluteString, akamai.absoluteString)
        XCTAssertEqual(akamaiOnCellular.backups.map(\.absoluteString), [cosov.absoluteString])
        let autoOnCellular = PlaybackCDNPreference.automatic.preferredURLs(
            primary: akamai, backups: [cosov], isCellularNetwork: true)
        XCTAssertEqual(autoOnCellular.primary?.absoluteString, cosov.absoluteString)
    }
    func testAkamaiWithoutSignedBackupPreservesOriginalURLAndRejectsLookalikeHost() {
        let lookalike = URL(string: "https://upos-hz-mirrorakam.akamaized.net.example.com/upgcxcode/01/video.m4s")!
        let noAkamai = PlaybackCDNPreference.akamai.preferredURLs(primary: cosov, backups: [lookalike])
        XCTAssertEqual(noAkamai.primary?.absoluteString, cosov.absoluteString)
        XCTAssertFalse(
            ([noAkamai.primary].compactMap { $0 } + noAkamai.backups).contains {
                $0.host == PlaybackCDNPreference.akamai.host
            })
        let withRealAkamai = PlaybackCDNPreference.akamai.preferredURLs(primary: cosov, backups: [lookalike, akamai])
        XCTAssertEqual(withRealAkamai.primary?.absoluteString, akamai.absoluteString)
    }
    func testManualDomesticMirrorPrefersNonAkamaiSourceBeforeRewriting() {
        let result = PlaybackCDNPreference.ali.preferredURLs(primary: akamai, backups: [cosov])
        XCTAssertEqual(result.primary?.host, "upos-sz-mirrorali.bilivideo.com")
        XCTAssertTrue(result.primary?.absoluteString.contains("upsig=cosov-signature") == true)
    }
    func testBackupURLSkipsPCDNAndPrefersCleanOfficialMirror() {
        let mcdnPrimary = PlaybackCDNPreference.backupURL.preferredURLs(
            primary: mcdnResource, backups: [mcdnQueryMirror, cosov, akamai])
        XCTAssertEqual(mcdnPrimary.primary, cosov)
        XCTAssertEqual(mcdnPrimary.backups.first, akamai)
        let mcdnBackup = PlaybackCDNPreference.backupURL.preferredURLs(
            primary: cosov, backups: [mcdnResource, mountainToysPCDN])
        XCTAssertEqual(mcdnBackup.primary, cosov)
        let twoCleanMirrors = PlaybackCDNPreference.backupURL.preferredURLs(primary: cosov, backups: [hwMirror])
        XCTAssertEqual(twoCleanMirrors.primary, hwMirror)
        XCTAssertEqual(twoCleanMirrors.backups, [cosov])
    }
    func testBackupURLRescuesWhenAllCandidatesArePCDNOrMCDN() {
        let onlyMCDNResource = PlaybackCDNPreference.backupURL.preferredURLs(primary: mcdnResource, backups: [])
        XCTAssertEqual(onlyMCDNResource.primary?.host, "proxy-tf-all-ws.bilivideo.com")
        XCTAssertTrue(onlyMCDNResource.backups.contains(mcdnResource))
        let onlyMCDNQuery = PlaybackCDNPreference.backupURL.preferredURLs(primary: mcdnQueryMirror, backups: [])
        XCTAssertEqual(onlyMCDNQuery.primary?.host, "upos-sz-mirrorali.bilivideo.com")
        let onlySZBDYD = PlaybackCDNPreference.backupURL.preferredURLs(primary: szbdyd, backups: [])
        XCTAssertEqual(onlySZBDYD.primary?.host, "upos-sz-mirrorhw.bilivideo.com")
        XCTAssertEqual(onlySZBDYD.primary?.port, 443)
    }
    func testAutomaticDemotesPCDNAndRescuesAllPCDNOnFirstPlay() {
        let mixed = PlaybackCDNPreference.automatic.preferredURLs(
            primary: mcdnResource, backups: [mcdnQueryMirror, hwMirror])
        XCTAssertEqual(mixed.primary, hwMirror)
        XCTAssertTrue(mixed.backups.contains(mcdnResource))
        let onlyPCDN = PlaybackCDNPreference.automatic.preferredURLs(primary: mcdnResource, backups: [])
        XCTAssertEqual(onlyPCDN.primary?.host, "proxy-tf-all-ws.bilivideo.com")
        XCTAssertTrue(onlyPCDN.backups.contains(mcdnResource))
    }
    func testBaseURLRetainsRawOrderEvenWhenPrimaryIsMCDN() {
        let base = PlaybackCDNPreference.baseURL.preferredURLs(primary: mcdnResource, backups: [cosov, akamai])
        XCTAssertEqual(base.primary, mcdnResource)
    }
    func testThroughputAwareSortingDemotesThrottledNodeAndPrefersHighBandwidth() {
        let throttledLowRTT = PlaybackCDNProbeResult(
            preference: .cos, elapsedMilliseconds: 25, didSucceed: true, errorDescription: nil,
            probeMode: .realPlaybackURL, measuredBytes: 262_144, downloadKilobytesPerSecond: 320)
        let fastThroughput = PlaybackCDNProbeResult(
            preference: .hw, elapsedMilliseconds: 55, didSucceed: true, errorDescription: nil,
            probeMode: .realPlaybackURL, measuredBytes: 262_144, downloadKilobytesPerSecond: 10_240)
        let moderateThroughput = PlaybackCDNProbeResult(
            preference: .ali, elapsedMilliseconds: 35, didSucceed: true, errorDescription: nil,
            probeMode: .realPlaybackURL, measuredBytes: 262_144, downloadKilobytesPerSecond: 1_200)
        let sorted = PlaybackCDNProbeService.sortedResults([throttledLowRTT, moderateThroughput, fastThroughput])
        XCTAssertEqual(sorted.map(\.preference), [.hw, .ali, .cos])
        XCTAssertEqual(fastThroughput.formattedMetricsSummary, "55 ms · 10.0 MB/s")
        XCTAssertEqual(throttledLowRTT.formattedMetricsSummary, "25 ms · 320 KB/s")
        XCTAssertTrue(throttledLowRTT.isThrottledThroughput)
        XCTAssertFalse(fastThroughput.isThrottledThroughput)
    }
    func testMixedProbeRankingIsIndependentOfCompletionOrder() {
        func result(_ preference: PlaybackCDNPreference, _ elapsed: Int, _ kbps: Double?) -> PlaybackCDNProbeResult {
            PlaybackCDNProbeResult(preference: preference, elapsedMilliseconds: elapsed, didSucceed: true,
                errorDescription: nil, probeMode: .realPlaybackURL, downloadKilobytesPerSecond: kbps)
        }
        let a = result(.ali, 35, 1_200), b = result(.cos, 45, nil), c = result(.hw, 55, 10_240)
        for input in [[a, b, c], [a, c, b], [b, a, c], [b, c, a], [c, a, b], [c, b, a]] {
            XCTAssertEqual(PlaybackCDNProbeService.sortedResults(input).map(\.preference), [.hw, .ali, .cos])
        }
        let tied = [result(.cos, 45, nil), result(.hw, 45, nil)]
        XCTAssertEqual(PlaybackCDNProbeService.sortedResults(tied),
            PlaybackCDNProbeService.sortedResults(Array(tied.reversed())))
    }

    func testPartialProbeKeepsUntestedRoutesAndReplacesDuplicateSamples() {
        func result(_ preference: PlaybackCDNPreference, _ elapsed: Int) -> PlaybackCDNProbeResult {
            PlaybackCDNProbeResult(preference: preference, elapsedMilliseconds: elapsed, didSucceed: true,
                errorDescription: nil, probeMode: .realPlaybackURL)
        }
        let cached = [result(.ali, 1), result(.cos, 32), result(.cos, 40)]
        let updates = [result(.ali, 10), result(.hw, 30), result(.ali, 50)]
        XCTAssertEqual(PlaybackCDNProbeService.mergedResults(cached, updates: updates),
            [result(.hw, 30), result(.cos, 40), result(.ali, 50)])
    }

    func testGroupsCoverEveryPreferenceWithoutDuplicates() {
        let grouped = PlaybackCDNGroup.allCases.flatMap { PlaybackCDNPreference.preferences(in: $0) }
        XCTAssertEqual(Set(grouped), Set(PlaybackCDNPreference.allCases))
        XCTAssertEqual(grouped.count, PlaybackCDNPreference.allCases.count)
        XCTAssertTrue(
            PlaybackCDNPreference.quickProbeCandidates.count < PlaybackCDNPreference.manualProbeCandidates.count)
        XCTAssertTrue(PlaybackCDNPreference.domesticProbeCandidates.allSatisfy { !$0.isOverseas })
    }
}

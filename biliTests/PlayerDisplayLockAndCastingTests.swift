import AVFoundation
import AVKit
import CoreGraphics
import SwiftUI
import UIKit
import XCTest

@testable import bili

final class PlayerDisplayLockAndCastingTests: XCTestCase {
    // MARK: - 1. 画面尺寸选择

    func testAspectModeVideoGravityRoundTrip() {
        XCTAssertEqual(PlayerVideoAspectMode.fit.videoGravity, .resizeAspect)
        XCTAssertEqual(PlayerVideoAspectMode.stretch.videoGravity, .resize)
        XCTAssertEqual(PlayerVideoAspectMode.fill.videoGravity, .resizeAspectFill)

        XCTAssertEqual(PlayerVideoAspectMode(videoGravity: .resizeAspect), .fit)
        XCTAssertEqual(PlayerVideoAspectMode(videoGravity: .resize), .stretch)
        XCTAssertEqual(PlayerVideoAspectMode(videoGravity: .resizeAspectFill), .fill)
        XCTAssertEqual(PlayerVideoAspectMode.allCases.map(\.title), ["适应", "拉伸", "填充"])
    }

    // MARK: - 2. 播放画面镜像

    func testMirrorTransformStatesAndAffineMatrices() {
        var transform = PlayerVideoMirrorTransform.identity
        XCTAssertFalse(transform.isActive)
        XCTAssertEqual(transform.affineTransform, .identity)
        XCTAssertEqual(transform.summaryTitle, "正常")

        transform.toggleHorizontal()
        XCTAssertTrue(transform.isActive)
        XCTAssertEqual(transform.scaleX, -1)
        XCTAssertEqual(transform.scaleY, 1)
        XCTAssertEqual(transform.affineTransform, CGAffineTransform(scaleX: -1, y: 1))
        XCTAssertEqual(transform.summaryTitle, "左右镜像")

        transform.toggleVertical()
        XCTAssertEqual(transform.scaleX, -1)
        XCTAssertEqual(transform.scaleY, -1)
        XCTAssertEqual(transform.affineTransform, CGAffineTransform(scaleX: -1, y: -1))
        XCTAssertEqual(transform.summaryTitle, "左右 + 上下")

        transform.toggleHorizontal()
        XCTAssertEqual(transform.scaleX, 1)
        XCTAssertEqual(transform.scaleY, -1)
        XCTAssertEqual(transform.summaryTitle, "上下镜像")

        transform.reset()
        XCTAssertFalse(transform.isActive)
        XCTAssertEqual(transform.affineTransform, .identity)
    }

    @MainActor
    func testVideoSurfaceContainerPreservesAspectGravityAndMirrorBoundsDuringLayout() {
        let container = VideoSurfaceContainerView(frame: CGRect(x: 0, y: 0, width: 400, height: 225))
        container.setVideoGravity(.resizeAspectFill)
        container.setMirrorTransform(PlayerVideoMirrorTransform(isMirroredHorizontally: true, isMirroredVertically: false))
        container.layoutIfNeeded()

        XCTAssertEqual(container.nativePlayerViewController.videoGravity, .resizeAspectFill)
        XCTAssertEqual(container.drawableView.transform, CGAffineTransform(scaleX: -1, y: 1))
        XCTAssertEqual(container.drawableView.bounds.size, CGSize(width: 400, height: 225))
        XCTAssertEqual(container.drawableView.center, CGPoint(x: 200, y: 112.5))

        // Relayout after size change must keep mirror transform & gravity intact without corrupting bounds.
        container.frame = CGRect(x: 0, y: 0, width: 844, height: 390)
        container.setVideoGravity(.resize)
        container.setMirrorTransform(PlayerVideoMirrorTransform(isMirroredHorizontally: true, isMirroredVertically: true))
        container.layoutIfNeeded()

        XCTAssertEqual(container.nativePlayerViewController.videoGravity, .resize)
        XCTAssertEqual(container.drawableView.transform, CGAffineTransform(scaleX: -1, y: -1))
        XCTAssertEqual(container.drawableView.bounds.size, CGSize(width: 844, height: 390))
        XCTAssertEqual(container.drawableView.center, CGPoint(x: 422, y: 195))
    }

    // MARK: - 3. 全屏锁屏防误触

    func testFullscreenScreenLockPolicyBlocksGesturesAndAutoDismissWhenLocked() {
        XCTAssertTrue(PlayerFullscreenScreenLockPolicy.allowsSurfaceControlGestures(isLocked: false))
        XCTAssertFalse(PlayerFullscreenScreenLockPolicy.allowsSurfaceControlGestures(isLocked: true))

        XCTAssertTrue(PlayerFullscreenScreenLockPolicy.allowsFullscreenInteractiveDismiss(isLocked: false))
        XCTAssertFalse(PlayerFullscreenScreenLockPolicy.allowsFullscreenInteractiveDismiss(isLocked: true))

        XCTAssertTrue(PlayerFullscreenScreenLockPolicy.allowsAutoOrientationExit(isLocked: false))
        XCTAssertFalse(PlayerFullscreenScreenLockPolicy.allowsAutoOrientationExit(isLocked: true))

        XCTAssertFalse(PlayerFullscreenScreenLockPolicy.shouldResetLock(isFullscreenActive: true, isAudioOnlyPlayback: false))
        XCTAssertTrue(PlayerFullscreenScreenLockPolicy.shouldResetLock(isFullscreenActive: false, isAudioOnlyPlayback: false))
        XCTAssertTrue(PlayerFullscreenScreenLockPolicy.shouldResetLock(isFullscreenActive: true, isAudioOnlyPlayback: true))
    }

    @MainActor
    func testFullscreenScreenLockModelToggleAndReset() {
        let model = PlayerFullscreenScreenLockModel()
        XCTAssertFalse(model.isUnlockButtonVisible)

        model.showUnlockButtonAndScheduleAutoHide(animated: false)
        XCTAssertTrue(model.isUnlockButtonVisible)

        model.toggleUnlockButtonVisibility()
        XCTAssertFalse(model.isUnlockButtonVisible)

        model.toggleUnlockButtonVisibility()
        XCTAssertTrue(model.isUnlockButtonVisible)

        model.reset()
        XCTAssertFalse(model.isUnlockButtonVisible)
    }

    @MainActor
    func testOrientationLeaseTracksScreenLockFlag() {
        defer { VideoFullscreenOrientationLease.shared.setOrientationLocked(false) }
        VideoFullscreenOrientationLease.shared.setOrientationLocked(true)
        XCTAssertTrue(VideoFullscreenOrientationLease.shared.isOrientationLocked)
        let lockedMask = VideoFullscreenOrientationLease.shared.supportedInterfaceOrientations(for: nil)
        XCTAssertNotNil(lockedMask)
        XCTAssertNotEqual(lockedMask, .allButUpsideDown)
        VideoFullscreenOrientationLease.shared.setOrientationLocked(false)
        XCTAssertFalse(VideoFullscreenOrientationLease.shared.isOrientationLocked)
        XCTAssertNil(VideoFullscreenOrientationLease.shared.supportedInterfaceOrientations(for: nil))
    }

    func testFullscreenLockButtonTrailingInsetStaysInsideCentered16By9VideoArea() {
        // iPhone 18 Pro Max landscape (~956x440): 16:9 video width = 782.22pt, side letterbox = 86.89pt.
        let iPhoneLandscape = CGSize(width: 956, height: 440)
        let videoSideInset = (iPhoneLandscape.width - iPhoneLandscape.height * (16.0 / 9.0)) / 2
        let insetWithIslandRight = PlayerFullscreenScreenLockPolicy.trailingInset(
            containerSize: iPhoneLandscape,
            trailingSafeInset: 62,
            isLandscape: true
        )
        let insetWithIslandLeft = PlayerFullscreenScreenLockPolicy.trailingInset(
            containerSize: iPhoneLandscape,
            trailingSafeInset: 0,
            isLandscape: true
        )
        XCTAssertGreaterThan(insetWithIslandRight, videoSideInset)
        XCTAssertEqual(insetWithIslandRight, insetWithIslandLeft, accuracy: 0.01)

        // Portrait fullscreen keeps comfortable right-edge margin.
        let portraitInset = PlayerFullscreenScreenLockPolicy.trailingInset(
            containerSize: CGSize(width: 440, height: 956),
            trailingSafeInset: 0,
            isLandscape: false
        )
        XCTAssertEqual(portraitInset, 20, accuracy: 0.01)
    }

    func testBiliVideoIDBVToAVRoundTripAndDirectStreamSource() {
        let sampleAID = 170001
        let bv = BiliVideoID.avToBV(sampleAID)
        XCTAssertNotNil(bv)
        XCTAssertEqual(bv.flatMap(BiliVideoID.bvToAV), sampleAID)
        XCTAssertNil(BiliVideoID.bvToAV("invalid"))

        let directURL = URL(string: "https://cdn.example.com/direct.mp4")!
        let dashSource = PlayerStreamSource(
            metricsID: "BV1test",
            videoURL: URL(string: "https://cdn.example.com/video.m4s"),
            audioURL: URL(string: "https://cdn.example.com/audio.m4s"),
            videoStream: nil,
            audioStream: nil,
            alternateVideoRenditions: [],
            referer: "https://www.bilibili.com/video/BV1test",
            httpHeaders: ["Referer": "https://www.bilibili.com/video/BV1test"],
            title: "Test",
            durationHint: 300,
            isLiveStream: false,
            isLiveHLS: false,
            liveHLSFormat: nil,
            resumeTime: 42,
            dynamicRange: .sdr,
            cdnPreference: .automatic
        )
        let directSource = dashSource.withDirectExternalStream(url: directURL, isLive: false)
        XCTAssertEqual(directSource.videoURL, directURL)
        XCTAssertNil(directSource.audioURL)
        XCTAssertTrue(directSource.httpHeaders.isEmpty)
        XCTAssertEqual(directSource.resumeTime, 42)
    }

    // MARK: - 4. DLNA 协议解析与 SOAP 构造

    func testSSDPSearchPayloadsContainRequiredUPnPHeaders() {
        let payloads = DLNACastingProtocolHelpers.ssdpSearchPayloads()
        XCTAssertEqual(payloads.count, 3)
        let strings = payloads.compactMap { String(data: $0, encoding: .utf8) }
        XCTAssertTrue(strings.allSatisfy { $0.hasPrefix("M-SEARCH * HTTP/1.1\r\n") })
        XCTAssertTrue(strings.allSatisfy { $0.contains("HOST: 239.255.255.250:1900\r\n") })
        XCTAssertTrue(strings.contains { $0.contains("ST: urn:schemas-upnp-org:device:MediaRenderer:1") })
        XCTAssertTrue(strings.contains { $0.contains("ST: urn:schemas-upnp-org:service:AVTransport:1") })
    }

    func testParseSSDPResponseExtractsLocationAndHeadersCaseInsensitively() {
        let raw = """
        HTTP/1.1 200 OK\r
        CACHE-CONTROL: max-age=1800\r
        location: http://192.168.1.88:49152/description.xml\r
        ST: urn:schemas-upnp-org:device:MediaRenderer:1\r
        USN: uuid:living-room-tv::urn:schemas-upnp-org:device:MediaRenderer:1\r
        \r
        """
        let parsed = DLNACastingProtocolHelpers.parseSSDPResponse(Data(raw.utf8))
        XCTAssertEqual(parsed?.location.absoluteString, "http://192.168.1.88:49152/description.xml")
        XCTAssertEqual(parsed?.st, "urn:schemas-upnp-org:device:MediaRenderer:1")
        XCTAssertEqual(parsed?.usn, "uuid:living-room-tv::urn:schemas-upnp-org:device:MediaRenderer:1")

        let invalid = Data("HTTP/1.1 200 OK\r\nLOCATION: ftp://192.168.1.88/desc.xml\r\n\r\n".utf8)
        XCTAssertNil(DLNACastingProtocolHelpers.parseSSDPResponse(invalid))
    }

    func testResolveControlURLHandlesLegacyLeboRelativeAndRootPaths() {
        let base = URL(string: "http://192.168.1.66:49152/upnp/desc.xml")!

        let rootRelative = DLNACastingProtocolHelpers.resolveControlURL("/upnp/control/AVTransport1", baseURL: base)
        XCTAssertEqual(rootRelative?.absoluteString, "http://192.168.1.66:49152/upnp/control/AVTransport1")

        let leboLegacy = DLNACastingProtocolHelpers.resolveControlURL(
            "_urn:schemas-upnp-org:service:AVTransport_control", baseURL: base
        )
        XCTAssertEqual(
            leboLegacy?.absoluteString,
            "http://192.168.1.66:49152/upnp/_urn:schemas-upnp-org:service:AVTransport_control"
        )

        let absolute = DLNACastingProtocolHelpers.resolveControlURL("http://192.168.1.66:8080/avt", baseURL: base)
        XCTAssertEqual(absolute?.absoluteString, "http://192.168.1.66:8080/avt")
    }

    func testParseUPnPDeviceDescriptionXMLWithLeboControlURL() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <root xmlns="urn:schemas-upnp-org:device-1-0">
          <device>
            <friendlyName>客厅电视 (Lebo)</friendlyName>
            <manufacturer>Xiaomi</manufacturer>
            <modelName>MiTV-S65</modelName>
            <UDN>uuid:1234-5678-tv</UDN>
            <serviceList>
              <service>
                <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
                <controlURL>_urn:schemas-upnp-org:service:AVTransport_control</controlURL>
              </service>
              <service>
                <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
                <controlURL>/upnp/control/RenderingControl1</controlURL>
              </service>
            </serviceList>
          </device>
        </root>
        """
        let location = URL(string: "http://192.168.1.50:49152/dlna/description.xml")!
        let device = DLNACastingProtocolHelpers.parseDeviceDescriptionXML(Data(xml.utf8), locationURL: location)

        XCTAssertEqual(device?.id, "uuid:1234-5678-tv")
        XCTAssertEqual(device?.friendlyName, "客厅电视 (Lebo)")
        XCTAssertEqual(device?.modelName, "MiTV-S65")
        XCTAssertEqual(
            device?.avTransportControlURL.absoluteString,
            "http://192.168.1.50:49152/dlna/_urn:schemas-upnp-org:service:AVTransport_control"
        )
        XCTAssertEqual(
            device?.renderingControlURL?.absoluteString,
            "http://192.168.1.50:49152/upnp/control/RenderingControl1"
        )
    }

    func testDLNATimeFormattingAndSOAPResponseParsing() {
        XCTAssertEqual(DLNACastingProtocolHelpers.formatDLNATime(0), "00:00:00")
        XCTAssertEqual(DLNACastingProtocolHelpers.formatDLNATime(3665.9), "01:01:05")
        XCTAssertEqual(DLNACastingProtocolHelpers.parseDLNATime("01:02:03"), 3723)
        XCTAssertNil(DLNACastingProtocolHelpers.parseDLNATime("NOT_IMPLEMENTED"))

        let posXML = Data("""
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
          <s:Body>
            <u:GetPositionInfoResponse xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
              <TrackDuration>00:10:00</TrackDuration>
              <RelTime>00:02:30</RelTime>
            </u:GetPositionInfoResponse>
          </s:Body>
        </s:Envelope>
        """.utf8)
        let pos = DLNACastingProtocolHelpers.parsePositionInfoXML(posXML)
        XCTAssertEqual(pos?.duration, 600)
        XCTAssertEqual(pos?.relativeTime, 150)
        XCTAssertEqual(pos?.progress ?? 0, 0.25, accuracy: 0.001)

        let transportXML = Data("<Body><CurrentTransportState>PAUSED_PLAYBACK</CurrentTransportState></Body>".utf8)
        XCTAssertEqual(DLNACastingProtocolHelpers.parseTransportInfoXML(transportXML), .paused)

        let volXML = Data("<Body><CurrentVolume>72</CurrentVolume></Body>".utf8)
        XCTAssertEqual(DLNACastingProtocolHelpers.parseVolumeXML(volXML), 72)

        let escaped = DLNACastingProtocolHelpers.xmlEscape("A&B <1> \"test\" 'ok'")
        XCTAssertEqual(escaped, "A&amp;B &lt;1&gt; &quot;test&quot; &apos;ok&apos;")
    }

    // MARK: - 5. 音乐播放器风格投屏控台策略

    func testCastConsoleActiveRoutePrecedence() {
        let none = PlayerCastConsolePolicy.activeRoute(dlnaDeviceName: nil, airPlayRouteName: "   ")
        XCTAssertEqual(none, .none)
        XCTAssertFalse(none.isActive)
        XCTAssertNil(none.protocolBadge)

        let airPlay = PlayerCastConsolePolicy.activeRoute(dlnaDeviceName: nil, airPlayRouteName: "客厅 Apple TV")
        XCTAssertEqual(airPlay, .airPlay(routeName: "客厅 Apple TV"))
        XCTAssertTrue(airPlay.isActive)
        XCTAssertTrue(airPlay.isAirPlay)
        XCTAssertFalse(airPlay.isDLNA)
        XCTAssertEqual(airPlay.protocolBadge, "AirPlay")

        let dlnaPreferred = PlayerCastConsolePolicy.activeRoute(
            dlnaDeviceName: "客厅小米电视",
            airPlayRouteName: "客厅 Apple TV"
        )
        XCTAssertEqual(dlnaPreferred, .dlna(deviceName: "客厅小米电视"))
        XCTAssertTrue(dlnaPreferred.isDLNA)
        XCTAssertEqual(dlnaPreferred.protocolBadge, "DLNA")
    }

    func testCastConsoleSingleFullHeightDetentAndDeduplicatedRouteHeader() {
        XCTAssertEqual(PlayerCastConsolePolicy.portraitSheetDetents, [.large])
        XCTAssertEqual(PlayerCastConsolePolicy.portraitDragIndicatorVisibility, .hidden)
        XCTAssertEqual(PlayerCastConsolePolicy.maxConsoleContentWidth, 460)
        XCTAssertEqual(PlayerCastConsolePolicy.sliderTouchHeight, 40)
        XCTAssertEqual(PlayerCastConsolePolicy.topBarTrailingSpacing, 16)

        let duplicateAirPlay = PlayerCastConsolePolicy.routeHeaderPresentation(
            for: .airPlay(routeName: "AirPlay")
        )
        XCTAssertEqual(
            duplicateAirPlay,
            PlayerCastRouteHeaderPresentation(
                iconSystemName: "airplayvideo",
                title: "AirPlay",
                trailingBadge: nil
            )
        )

        let namedAirPlay = PlayerCastConsolePolicy.routeHeaderPresentation(
            for: .airPlay(routeName: "客厅 Apple TV")
        )
        XCTAssertEqual(
            namedAirPlay,
            PlayerCastRouteHeaderPresentation(
                iconSystemName: "airplayvideo",
                title: "客厅 Apple TV",
                trailingBadge: "AirPlay"
            )
        )

        let dlnaHeader = PlayerCastConsolePolicy.routeHeaderPresentation(
            for: .dlna(deviceName: "客厅小米电视")
        )
        XCTAssertEqual(
            dlnaHeader,
            PlayerCastRouteHeaderPresentation(
                iconSystemName: "tv",
                title: "客厅小米电视",
                trailingBadge: "DLNA"
            )
        )
        XCTAssertNil(PlayerCastConsolePolicy.routeHeaderPresentation(for: .none))
    }

    @MainActor func testAirPlayFullAreaContainerCoversEntireCardAndFindsRouteButton() {
        let container = PlayerAirPlayFullAreaContainerView(frame: CGRect(x: 0, y: 0, width: 340, height: 64))
        container.showsTrailingNativePicker = true
        container.accessibilityLabel = "隔空播放，未连接"
        container.accessibilityValue = "未连接"
        container.layoutIfNeeded()

        XCTAssertTrue(container.isAccessibilityElement)
        XCTAssertEqual(container.accessibilityTraits, .button)
        XCTAssertFalse(container.routePickerView.isAccessibilityElement)
        XCTAssertTrue(container.routePickerView.accessibilityElementsHidden)
        XCTAssertEqual(container.routePickerView.alpha, 1.0, accuracy: 0.001)
        XCTAssertGreaterThan(container.routePickerView.frame.minX, 250)
        XCTAssertNotNil(container.hitTest(CGPoint(x: 18, y: 32), with: nil))
        XCTAssertNotNil(container.hitTest(CGPoint(x: 170, y: 32), with: nil))
        XCTAssertNotNil(container.hitTest(CGPoint(x: 322, y: 32), with: nil))
        XCTAssertNotNil(PlayerAirPlayFullAreaContainerView.findRouteButton(in: container.routePickerView))
    }

    func testDLNAMismatchedMediaBufferingAndSearchBannerLifecyclePolicies() {
        let dlnaRoute = PlayerCastActiveRoute.dlna(deviceName: "客厅小米电视")
        let airPlayRoute = PlayerCastActiveRoute.airPlay(routeName: "客厅 Apple TV")

        // 1. 跨视频 DLNA 防错配判断与真实在投元数据保留
        XCTAssertTrue(
            PlayerCastConsolePolicy.isMismatchedDLNAMedia(
                activeRoute: dlnaRoute,
                activeMediaKey: "video:BV1old:1001",
                currentRequestMediaKey: "video:BV1new:2002"
            )
        )
        XCTAssertFalse(
            PlayerCastConsolePolicy.isMismatchedDLNAMedia(
                activeRoute: dlnaRoute,
                activeMediaKey: "video:BV1new:2002",
                currentRequestMediaKey: "video:BV1new:2002"
            )
        )
        XCTAssertFalse(
            PlayerCastConsolePolicy.isMismatchedDLNAMedia(
                activeRoute: airPlayRoute,
                activeMediaKey: "video:BV1old:1001",
                currentRequestMediaKey: "video:BV1new:2002"
            )
        )

        let activeMedia = DLNAActiveCastMedia(
            mediaKey: "video:BV1old:1001",
            title: "旧视频标题",
            authorName: "旧UP主",
            qualityTitle: "1080P 高清",
            coverURL: URL(string: "https://example.com/old.jpg"),
            coverFallbackURL: nil,
            isLive: false
        )
        let displayed = PlayerCastConsolePolicy.resolvedConsoleMedia(
            activeRoute: dlnaRoute,
            activeCastMedia: activeMedia,
            currentMediaKey: "video:BV1new:2002",
            currentTitle: "新视频标题",
            currentAuthorName: "新UP主",
            currentQualityTitle: "4K 超清",
            currentCoverURL: URL(string: "https://example.com/new.jpg"),
            currentCoverFallbackURL: nil,
            currentIsLive: false
        )
        XCTAssertTrue(displayed.isDifferentFromCurrentPage)
        XCTAssertEqual(displayed.title, "旧视频标题")
        XCTAssertEqual(displayed.metadataSubtitle, "旧UP主 · 1080P 高清")
        XCTAssertEqual(displayed.coverURL?.absoluteString, "https://example.com/old.jpg")

        // 2. DLNA 缓冲态映射
        XCTAssertTrue(
            PlayerCastConsolePolicy.dlnaShowsBufferingIndicator(
                activeRoute: dlnaRoute,
                transportState: .transitioning
            )
        )
        XCTAssertFalse(
            PlayerCastConsolePolicy.dlnaShowsBufferingIndicator(
                activeRoute: dlnaRoute,
                transportState: .playing
            )
        )
        XCTAssertFalse(
            PlayerCastConsolePolicy.dlnaShowsBufferingIndicator(
                activeRoute: airPlayRoute,
                transportState: .transitioning
            )
        )

        // 3. 搜索状态条在搜索结束后自动清零（不再永久滞留）
        let searchingBanner = PlayerCastConsolePolicy.resolvedStatusBannerText(
            isResolvingStream: false,
            isPreparingAirPlayStream: false,
            airPlayErrorMessage: nil,
            isSearchingDLNA: true,
            showsSearchBanner: true,
            localFeedbackMessage: nil,
            managerStatusMessage: nil,
            transportState: .playing,
            activeRoute: dlnaRoute
        )
        XCTAssertEqual(searchingBanner, "正在搜索局域网投屏设备…")

        let finishedSearchBanner = PlayerCastConsolePolicy.resolvedStatusBannerText(
            isResolvingStream: false,
            isPreparingAirPlayStream: false,
            airPlayErrorMessage: nil,
            isSearchingDLNA: false,
            showsSearchBanner: true,
            localFeedbackMessage: nil,
            managerStatusMessage: nil,
            transportState: .playing,
            activeRoute: dlnaRoute
        )
        XCTAssertNil(finishedSearchBanner)

        let bufferingBanner = PlayerCastConsolePolicy.resolvedStatusBannerText(
            isResolvingStream: false,
            isPreparingAirPlayStream: false,
            airPlayErrorMessage: nil,
            isSearchingDLNA: false,
            showsSearchBanner: false,
            localFeedbackMessage: nil,
            managerStatusMessage: nil,
            transportState: .transitioning,
            activeRoute: dlnaRoute
        )
        XCTAssertEqual(bufferingBanner, "电视缓冲中…")
    }

    func testDLNACastErrorCopyIsUserFacingAndFreeOfProtocolJargon() {
        let errors: [DLNACastError] = [
            .unsupportedDevice,
            .soapFault(statusCode: 500, detail: "Action Failed"),
            .localNetworkRestricted,
            .noLocalWiFiInterface,
            .proxyStartFailed("bind failed"),
        ]
        for error in errors {
            let text = error.errorDescription ?? ""
            XCTAssertFalse(text.isEmpty)
            XCTAssertFalse(text.contains("AVTransport"))
            XCTAssertFalse(text.contains("HTTP 500"))
            XCTAssertFalse(text.contains("组播"))
        }
    }

    func testCastConsoleArtworkBreathingAndAccessibilityPolicy() {
        XCTAssertEqual(PlayerCastConsolePolicy.artworkScale(isPlaying: true, reduceMotion: false), 1.0, accuracy: 0.0001)
        XCTAssertEqual(
            PlayerCastConsolePolicy.artworkScale(isPlaying: false, reduceMotion: false),
            PlayerCastConsolePolicy.pausedArtworkScale,
            accuracy: 0.0001
        )
        XCTAssertEqual(PlayerCastConsolePolicy.artworkScale(isPlaying: false, reduceMotion: true), 1.0, accuracy: 0.0001)

        XCTAssertFalse(
            PlayerCastConsolePolicy.prefersOpaqueAccessibilitySurface(
                reduceTransparency: false,
                colorSchemeContrast: .standard
            )
        )
        XCTAssertTrue(
            PlayerCastConsolePolicy.prefersOpaqueAccessibilitySurface(
                reduceTransparency: true,
                colorSchemeContrast: .standard
            )
        )
        XCTAssertTrue(
            PlayerCastConsolePolicy.prefersOpaqueAccessibilitySurface(
                reduceTransparency: false,
                colorSchemeContrast: .increased
            )
        )
    }

    func testCastConsoleMetadataAndTimestampFormatting() {
        XCTAssertEqual(
            PlayerCastConsolePolicy.formattedMetadataSubtitle(
                authorName: "国球汇官方",
                qualityTitle: "1080P+",
                isLive: false
            ),
            "国球汇官方 · 1080P+"
        )
        XCTAssertEqual(
            PlayerCastConsolePolicy.formattedMetadataSubtitle(authorName: "主播A", qualityTitle: nil, isLive: true),
            "主播A · 直播中"
        )
        XCTAssertEqual(
            PlayerCastConsolePolicy.formattedMetadataSubtitle(authorName: nil, qualityTitle: nil, isLive: false),
            "哔哩哔哩视频"
        )

        let shortTimes = PlayerCastConsolePolicy.formattedElapsedAndRemaining(current: 134, duration: 325)
        XCTAssertEqual(shortTimes.elapsed, "02:14")
        XCTAssertEqual(shortTimes.remaining, "-03:11")

        let longTimes = PlayerCastConsolePolicy.formattedElapsedAndRemaining(current: 3665, duration: 4000)
        XCTAssertEqual(longTimes.elapsed, "1:01:05")
        XCTAssertEqual(longTimes.remaining, "-05:35")
    }

    // MARK: - 6. 独立全屏投屏页、本机暂停与 16:9 占位策略 (Build 811)

    func testCastEntryPauseAirPlayTakeoverAutoResumeAndExitResumePolicies() {
        // 1. 正常本地播放中进入投屏页（未连任何设备）-> 自动暂停本机并标记进页暂停
        let entryPlaying = PlayerCastLocalPlaybackSessionPolicy.shouldPauseOnCastEntry(
            wasLocallyPlaying: true,
            isExternalPlaybackActive: false,
            isDLNAActive: false
        )
        XCTAssertTrue(entryPlaying.shouldPauseLocalPlayer)
        XCTAssertTrue(entryPlaying.pausedLocallyForCastEntry)

        // 2. 进页前原本就是暂停态 -> 不额外暂停，退出也不自动播放
        let entryPaused = PlayerCastLocalPlaybackSessionPolicy.shouldPauseOnCastEntry(
            wasLocallyPlaying: false,
            isExternalPlaybackActive: false,
            isDLNAActive: false
        )
        XCTAssertFalse(entryPaused.shouldPauseLocalPlayer)
        XCTAssertFalse(entryPaused.pausedLocallyForCastEntry)

        // 3. AirPlay 外部播放激活中进入投屏页 -> 绝不调用 player.pause()，防止把电视停掉
        let entryAirPlay = PlayerCastLocalPlaybackSessionPolicy.shouldPauseOnCastEntry(
            wasLocallyPlaying: true,
            isExternalPlaybackActive: true,
            isDLNAActive: false
        )
        XCTAssertFalse(entryAirPlay.shouldPauseLocalPlayer)
        XCTAssertFalse(entryAirPlay.pausedLocallyForCastEntry)

        // 4. 进页暂停后用户选择了 AirPlay -> 自动恢复 AVPlayer 防止电视定格
        XCTAssertTrue(
            PlayerCastLocalPlaybackSessionPolicy.shouldResumeLocalPlayerOnAirPlayTakeover(
                pausedLocallyForCastEntry: true,
                userManuallyPausedInCastPage: false,
                isAirPlayActive: true,
                isDLNAActive: false
            )
        )
        XCTAssertFalse(
            PlayerCastLocalPlaybackSessionPolicy.shouldResumeLocalPlayerOnAirPlayTakeover(
                pausedLocallyForCastEntry: true,
                userManuallyPausedInCastPage: true,
                isAirPlayActive: true,
                isDLNAActive: false
            )
        )

        // 5. 未连接任何设备退出投屏页 -> 恢复本机播放
        XCTAssertTrue(
            PlayerCastLocalPlaybackSessionPolicy.shouldResumeLocalPlayerOnCastExit(
                pausedLocallyForCastEntry: true,
                userManuallyPausedInCastPage: false,
                isDLNAActive: false,
                isAirPlayActive: false
            )
        )

        // 6. DLNA 投屏中退出投屏页 -> 本机保持暂停（避免双端出声）
        XCTAssertFalse(
            PlayerCastLocalPlaybackSessionPolicy.shouldResumeLocalPlayerOnCastExit(
                pausedLocallyForCastEntry: true,
                userManuallyPausedInCastPage: false,
                isDLNAActive: true,
                isAirPlayActive: false
            )
        )

        // 7. AirPlay 外部播放期间切后台/锁屏豁免停播
        XCTAssertFalse(PlayerCastLocalPlaybackSessionPolicy.shouldAllowAppBackgroundPause(isExternalPlaybackActive: true))
        XCTAssertTrue(PlayerCastLocalPlaybackSessionPolicy.shouldAllowAppBackgroundPause(isExternalPlaybackActive: false))
    }

    func testCastPlaceholderOverlayBackNavigationAndLocalProxyNoticePolicies() {
        let dlnaRoute = PlayerCastActiveRoute.dlna(deviceName: "客厅电视")
        let airPlayNamed = PlayerCastActiveRoute.airPlay(routeName: "客厅 Apple TV")
        let airPlayGeneric = PlayerCastActiveRoute.airPlay(routeName: "AirPlay")

        let dlnaPlaying = PlayerCastPlaceholderOverlayPolicy.resolve(
            activeRoute: dlnaRoute,
            dlnaTransportState: .playing,
            isFullscreen: false,
            isAudioOnly: false,
            isCastPagePresented: false
        )
        XCTAssertEqual(dlnaPlaying?.statusHeadline, "正在 客厅电视 投屏")
        XCTAssertEqual(dlnaPlaying?.statusSubtitle, "播放中")
        XCTAssertEqual(dlnaPlaying?.showsAirPlayRoutePickerForExit, false)

        let dlnaBuffering = PlayerCastPlaceholderOverlayPolicy.resolve(
            activeRoute: dlnaRoute,
            dlnaTransportState: .transitioning,
            isFullscreen: false,
            isAudioOnly: false,
            isCastPagePresented: false
        )
        XCTAssertEqual(dlnaBuffering?.statusSubtitle, "设备缓冲中…")

        let airPlayGenericPlaceholder = PlayerCastPlaceholderOverlayPolicy.resolve(
            activeRoute: airPlayGeneric,
            dlnaTransportState: .unknown,
            isFullscreen: false,
            isAudioOnly: false,
            isCastPagePresented: false
        )
        XCTAssertEqual(airPlayGenericPlaceholder?.statusHeadline, "正在通过隔空播放投屏")
        XCTAssertEqual(airPlayGenericPlaceholder?.showsAirPlayRoutePickerForExit, true)

        let airPlayNamedPlaceholder = PlayerCastPlaceholderOverlayPolicy.resolve(
            activeRoute: airPlayNamed,
            dlnaTransportState: .unknown,
            isFullscreen: false,
            isAudioOnly: false,
            isCastPagePresented: false
        )
        XCTAssertEqual(airPlayNamedPlaceholder?.statusHeadline, "正在 客厅 Apple TV 投屏")

        // 全屏 / 音频模式 / 投屏页已打开 / 未投屏 -> 不显示 16:9 占位层
        XCTAssertNil(
            PlayerCastPlaceholderOverlayPolicy.resolve(
                activeRoute: dlnaRoute, dlnaTransportState: .playing,
                isFullscreen: true, isAudioOnly: false, isCastPagePresented: false
            )
        )
        XCTAssertNil(
            PlayerCastPlaceholderOverlayPolicy.resolve(
                activeRoute: dlnaRoute, dlnaTransportState: .playing,
                isFullscreen: false, isAudioOnly: true, isCastPagePresented: false
            )
        )
        XCTAssertNil(
            PlayerCastPlaceholderOverlayPolicy.resolve(
                activeRoute: dlnaRoute, dlnaTransportState: .playing,
                isFullscreen: false, isAudioOnly: false, isCastPagePresented: true
            )
        )
        XCTAssertNil(
            PlayerCastPlaceholderOverlayPolicy.resolve(
                activeRoute: .none, dlnaTransportState: .unknown,
                isFullscreen: false, isAudioOnly: false, isCastPagePresented: false
            )
        )

        // 左上角 < 逐级返回策略
        XCTAssertEqual(
            PlayerCastConsolePolicy.backNavigationAction(isShowingDeviceSwitcher: true, isRouteActive: true),
            .returnToConsole
        )
        XCTAssertEqual(
            PlayerCastConsolePolicy.backNavigationAction(isShowingDeviceSwitcher: false, isRouteActive: true),
            .dismissCastPage
        )
        XCTAssertEqual(
            PlayerCastConsolePolicy.backNavigationAction(isShowingDeviceSwitcher: true, isRouteActive: false),
            .dismissCastPage
        )

        // DLNA 本机中转前台亮屏提示仅在 DLNA + usesLocalProxy 时展示
        XCTAssertTrue(PlayerCastConsolePolicy.showsLocalProxyForegroundNotice(activeRoute: dlnaRoute, usesLocalProxy: true))
        XCTAssertFalse(PlayerCastConsolePolicy.showsLocalProxyForegroundNotice(activeRoute: dlnaRoute, usesLocalProxy: false))
        XCTAssertFalse(PlayerCastConsolePolicy.showsLocalProxyForegroundNotice(activeRoute: airPlayNamed, usesLocalProxy: true))
    }

    @MainActor func testOverFullScreenCastContainerConfiguresPresentationStyleAndEdgeSwipe() {
        let bridge = PlayerCastNavigationBridge()
        let container = PlayerCastFullScreenContainerViewController(
            rootView: AnyView(Color.black),
            navigationBridge: bridge,
            onDismissed: {}
        )
        container.loadViewIfNeeded()

        XCTAssertEqual(container.modalPresentationStyle, .overFullScreen)
        XCTAssertTrue(container.modalPresentationCapturesStatusBarAppearance)
        XCTAssertEqual(container.preferredStatusBarStyle, .default)
        XCTAssertEqual(container.overrideUserInterfaceStyle, .unspecified)
        XCTAssertEqual(container.view.backgroundColor, .systemGroupedBackground)
        XCTAssertEqual(container.contentHostingView.backgroundColor, .systemGroupedBackground)
        XCTAssertFalse(container.view.clipsToBounds)
        XCTAssertTrue(container.contentHostingView.clipsToBounds)

        container.view.frame = CGRect(x: 0, y: 0, width: 440, height: 956)
        container.view.layoutIfNeeded()
        XCTAssertEqual(container.view.layer.shadowOpacity, 0, accuracy: 0.001)
        XCTAssertNil(container.view.layer.shadowPath)

        container.setTransitionLeadingShadowVisible(true)
        XCTAssertTrue(container.contentHostingView.clipsToBounds)
        XCTAssertGreaterThan(container.view.layer.shadowOpacity, 0)
        XCTAssertNotNil(container.view.layer.shadowPath)

        container.setTransitionLeadingShadowVisible(false)
        XCTAssertEqual(container.view.layer.shadowOpacity, 0, accuracy: 0.001)
        XCTAssertNil(container.view.layer.shadowPath)

        let edgePan = container.view.gestureRecognizers?.compactMap { $0 as? UIScreenEdgePanGestureRecognizer }.first
        XCTAssertNotNil(edgePan)
        XCTAssertEqual(edgePan?.edges, .left)

        bridge.isRouteActive = true
        bridge.isShowingDeviceSwitcher = true
        XCTAssertTrue(bridge.canPopToConsole)
        bridge.isShowingDeviceSwitcher = false
        XCTAssertFalse(bridge.canPopToConsole)
    }

    @MainActor func testPlayerStateViewModelSkipsAppBackgroundPauseWhenExternalPlaybackIsActive() {
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        engine.isExternalPlaybackActive = true
        let viewModel = PlayerStateViewModel(
            videoURL: nil,
            audioURL: nil,
            title: "AirPlay 锁屏保护测试",
            referer: "https://www.bilibili.com",
            engine: engine
        )
        viewModel.setBackgroundPlaybackEnabled(false)
        ActivePlaybackCoordinator.shared.activate(viewModel)
        defer { viewModel.stop() }

        let didPause = viewModel.pauseForAppBackground()
        XCTAssertFalse(didPause)
        XCTAssertEqual(engine.backgroundPauseCallCount, 0)
        XCTAssertEqual(engine.pauseCallCount, 0)
        XCTAssertEqual(engine.backgroundPlaybackEnabledValues.last, true)
    }

    // MARK: - 7. 跟随系统深浅色纯色底 & 全链路清晰度选择策略 (Build 813)

    @MainActor func testAirPlayFullAreaContainerUsesAdaptiveSemanticTintColors() {
        let container = PlayerAirPlayFullAreaContainerView(frame: CGRect(x: 0, y: 0, width: 320, height: 64))
        container.showsTrailingNativePicker = true
        container.layoutIfNeeded()

        XCTAssertEqual(container.routePickerView.tintColor, .label)
        XCTAssertEqual(container.routePickerView.activeTintColor, .tintColor)
    }

    func testCastQualityOptionVODParsingDeduplicatesSortsAndFallsBack() throws {
        let json = """
        {
            "quality": 80,
            "accept_quality": [64, 120, 80, 80, 32, 16],
            "accept_description": ["720P 高清", "4K 超清", "1080P 高清", "1080P 高清", "480P 清晰", "360P 流畅"],
            "support_formats": [
                { "quality": 120, "new_description": "4K 超清", "superscript": "VIP" },
                { "quality": 80, "new_description": "1080P 高清" }
            ]
        }
        """
        let data = try JSONDecoder().decode(PlayURLData.self, from: Data(json.utf8))
        let options = CastQualityOption.vodOptions(from: data, fallbackQuality: 80, fallbackTitle: "1080P 高清")

        XCTAssertEqual(options.map(\.qn), [120, 80, 64, 32, 16])
        XCTAssertEqual(options.first?.title, "4K 超清")
        XCTAssertEqual(options.first?.badge, "VIP")
        XCTAssertEqual(BiliAPIClient.castQualityTitle(for: 80, data: data), "1080P 高清")

        // Fallback when accept_quality is absent
        let minimalJSON = """
        { "quality": 64 }
        """
        let minimalData = try JSONDecoder().decode(PlayURLData.self, from: Data(minimalJSON.utf8))
        let fallbackOptions = CastQualityOption.vodOptions(from: minimalData, fallbackQuality: 64, fallbackTitle: nil)
        XCTAssertEqual(fallbackOptions, [CastQualityOption(qn: 64, title: "720P 高清")])
    }

    func testCastQualityPolicyEvaluatesDowngradeFeedbackAndBannerStates() {
        let vodOptions = [
            CastQualityOption(qn: 120, title: "4K 超清", badge: "VIP"),
            CastQualityOption(qn: 80, title: "1080P 高清"),
            CastQualityOption(qn: 64, title: "720P 高清"),
        ]

        // 1. Server downgraded 4K -> 1080P
        let downgraded = PlayerCastQualityPolicy.evaluateSwitchResult(
            requestedQuality: 120,
            actualQuality: 80,
            actualTitle: "1080P 高清",
            availableQualities: vodOptions,
            isLive: false
        )
        XCTAssertTrue(downgraded.wasDowngraded)
        XCTAssertEqual(downgraded.effectiveQuality, 80)
        XCTAssertEqual(downgraded.effectiveTitle, "1080P 高清")
        XCTAssertEqual(downgraded.feedbackMessage, "当前片源/账号实际已切换为 1080P 高清")

        // 2. Exact match produces no downgrade notice
        let matched = PlayerCastQualityPolicy.evaluateSwitchResult(
            requestedQuality: 80,
            actualQuality: 80,
            actualTitle: "1080P 高清",
            availableQualities: vodOptions,
            isLive: false
        )
        XCTAssertFalse(matched.wasDowngraded)
        XCTAssertNil(matched.feedbackMessage)

        // 3. Live stream downgrade fallback title lookup
        let liveDowngraded = PlayerCastQualityPolicy.evaluateSwitchResult(
            requestedQuality: 10000,
            actualQuality: 400,
            actualTitle: nil,
            availableQualities: [],
            isLive: true
        )
        XCTAssertTrue(liveDowngraded.wasDowngraded)
        XCTAssertEqual(liveDowngraded.effectiveTitle, "蓝光")
        XCTAssertEqual(liveDowngraded.feedbackMessage, "当前片源/账号实际已切换为 蓝光")

        // 4. Banner shows switching state and downgrade notice cleanly
        let dlnaRoute = PlayerCastActiveRoute.dlna(deviceName: "客厅电视")
        let switchingBanner = PlayerCastConsolePolicy.resolvedStatusBannerText(
            isResolvingStream: false,
            isSwitchingQuality: true,
            isPreparingAirPlayStream: false,
            airPlayErrorMessage: nil,
            isSearchingDLNA: false,
            showsSearchBanner: false,
            qualityFeedbackMessage: nil,
            localFeedbackMessage: nil,
            managerStatusMessage: nil,
            transportState: .playing,
            activeRoute: dlnaRoute
        )
        XCTAssertEqual(switchingBanner, "正在切换清晰度…")

        let downgradeBanner = PlayerCastConsolePolicy.resolvedStatusBannerText(
            isResolvingStream: false,
            isSwitchingQuality: false,
            isPreparingAirPlayStream: false,
            airPlayErrorMessage: nil,
            isSearchingDLNA: false,
            showsSearchBanner: false,
            qualityFeedbackMessage: downgraded.feedbackMessage,
            localFeedbackMessage: nil,
            managerStatusMessage: nil,
            transportState: .playing,
            activeRoute: dlnaRoute
        )
        XCTAssertEqual(downgradeBanner, "当前片源/账号实际已切换为 1080P 高清")
    }

    @MainActor func testAirPlayInPlaceQualitySwitchUpdatesStateWithoutStoppingPlayer() async throws {
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        engine.hasMedia = true
        engine.isExternalPlaybackActive = true
        let viewModel = PlayerStateViewModel(
            videoURL: nil,
            audioURL: nil,
            title: "AirPlay 切画质测试",
            referer: "https://www.bilibili.com",
            engine: engine
        )
        defer { viewModel.stop() }

        let targetURL = URL(string: "https://example.com/cast-80.mp4")!
        let options = [
            CastQualityOption(qn: 120, title: "4K 超清", badge: "VIP"),
            CastQualityOption(qn: 80, title: "1080P 高清"),
        ]
        var receivedRequestedQuality: Int?
        let resolved = try await viewModel.switchAirPlayDirectStreamQuality(preferredQuality: 120) { qn in
            receivedRequestedQuality = qn
            return BiliAPIClient.CastResolvedMedia(
                url: targetURL,
                backupURLs: [],
                title: "AirPlay 切画质测试",
                mimeType: "video/mp4",
                headers: ["Referer": "https://www.bilibili.com"],
                requiresHeaderProxyByDefault: false,
                isLive: false,
                qualityTitle: "1080P 高清",
                actualQuality: 80,
                availableQualities: options
            )
        }

        XCTAssertEqual(receivedRequestedQuality, 120)
        XCTAssertEqual(resolved.actualQuality, 80)
        XCTAssertEqual(engine.switchedExternalDirectStreamURLs, [targetURL])
        XCTAssertEqual(engine.switchedExternalDirectStreamHeaders, [[:]])
        XCTAssertEqual(engine.stopCallCount, 0)
        XCTAssertEqual(engine.pauseCallCount, 0)
        XCTAssertTrue(viewModel.isUsingAirPlayDirectStream)
        XCTAssertEqual(viewModel.airPlayDirectStreamQuality, 80)
        XCTAssertEqual(viewModel.airPlayDirectStreamQualityTitle, "1080P 高清")
        XCTAssertEqual(viewModel.airPlayAvailableQualities, options)
    }

    func testDLNAActiveCastMediaPreservesActualQualityAndAvailableQualities() {
        let options = [
            CastQualityOption(qn: 10000, title: "原画"),
            CastQualityOption(qn: 400, title: "蓝光"),
            CastQualityOption(qn: 150, title: "高清"),
        ]
        let activeMedia = DLNAActiveCastMedia(
            mediaKey: "live:12345",
            title: "直播间测试",
            authorName: "主播A",
            qualityTitle: "蓝光",
            actualQuality: 400,
            availableQualities: options,
            coverURL: nil,
            coverFallbackURL: nil,
            isLive: true
        )
        let displayed = PlayerCastConsolePolicy.resolvedConsoleMedia(
            activeRoute: .dlna(deviceName: "客厅电视"),
            activeCastMedia: activeMedia,
            currentMediaKey: "live:12345",
            currentTitle: "直播间测试",
            currentAuthorName: "主播A",
            currentQualityTitle: "原画",
            currentActualQuality: 10000,
            currentAvailableQualities: options,
            currentCoverURL: nil,
            currentCoverFallbackURL: nil,
            currentIsLive: true
        )
        XCTAssertFalse(displayed.isDifferentFromCurrentPage)
        XCTAssertEqual(displayed.actualQuality, 400)
        XCTAssertEqual(displayed.qualityTitle, "蓝光")
        XCTAssertEqual(displayed.availableQualities, options)
    }

    @MainActor func testLiveRoomFetchCastLiveStreamDoesNotReplaceOrWakePausedLocalPlayer() async throws {
        let defaultsName = "PlayerCastLiveQualityTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CastLiveStreamStubURLProtocol.self]
        CastLiveStreamStubURLProtocol.requestHandler = { request in
            let url = request.url ?? URL(string: "https://api.live.bilibili.com")!
            let payload = """
            {
                "code": 0,
                "message": "0",
                "data": {
                    "playurl_info": {
                        "playurl": {
                            "g_qn_desc": [
                                { "qn": 10000, "desc": "原画" },
                                { "qn": 400, "desc": "蓝光" },
                                { "qn": 150, "desc": "高清" }
                            ],
                            "stream": [
                                {
                                    "protocol_name": "http_hls",
                                    "format": [
                                        {
                                            "format_name": "fmp4",
                                            "codec": [
                                                {
                                                    "codec_name": "avc",
                                                    "current_qn": 400,
                                                    "accept_qn": [10000, 400, 150],
                                                    "base_url": "/live-bvc/cast_400.m3u8",
                                                    "url_info": [
                                                        { "host": "https://d1--cn-gotcha01.bilivideo.com", "extra": "?token=ok" }
                                                    ]
                                                }
                                            ]
                                        }
                                    ]
                                }
                            ]
                        }
                    }
                }
            }
            """
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(payload.utf8))
        }
        defer { CastLiveStreamStubURLProtocol.requestHandler = nil }

        let libraryStore = LibraryStore(userDefaults: defaults)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: defaultsName))
        let api = BiliAPIClient(
            session: URLSession(configuration: config),
            sessionStore: sessionStore,
            libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared
        )
        let liveViewModel = LiveRoomViewModel(
            seedRoom: LiveRoom(
                roomID: 9988, title: "投屏直播间", uname: "主播B", uid: 2,
                face: nil, cover: nil, keyframe: nil, online: nil,
                areaName: nil, parentAreaName: nil, liveStatus: 1
            ),
            api: api,
            libraryStore: libraryStore
        )
        let engine = PlayerLifecycleEngineSpy(isPlaying: false)
        let localPlayer = PlayerStateViewModel(
            videoURL: nil,
            audioURL: nil,
            title: "投屏直播间",
            referer: "https://live.bilibili.com/9988",
            isLiveStream: true,
            engine: engine
        )
        defer { localPlayer.stop() }
        liveViewModel.playerViewModel = localPlayer

        let resolved = try await liveViewModel.fetchCastLiveStream(quality: 10000)

        XCTAssertTrue(resolved.isLive)
        XCTAssertEqual(resolved.actualQuality, 400)
        XCTAssertEqual(resolved.qualityTitle, "蓝光")
        XCTAssertEqual(resolved.availableQualities.map(\.qn), [10000, 400, 150])
        XCTAssertTrue(liveViewModel.playerViewModel === localPlayer)
        XCTAssertEqual(engine.playCallCount, 0)
        XCTAssertEqual(engine.stopCallCount, 0)
    }

    // MARK: - 8. 退出投屏页即断投、投屏态防左缘误滑与占位层收紧 (Build 814)

    func testUnifiedCastPageExitPolicyHandlesDLNAAirPlayAndDisconnectedStates() {
        // 1. DLNA VOD snapshots current remote position before disconnect -> resume local at position
        let dlnaVOD = PlayerCastLocalPlaybackSessionPolicy.resolveCastPageExitAction(
            isDLNAActive: true,
            isDLNALive: false,
            dlnaPositionSeconds: 185.5,
            isAirPlayVideoExternalActive: false,
            isAirPlayRouteActive: false,
            pausedLocallyForCastEntry: false,
            userManuallyPausedInCastPage: false
        )
        XCTAssertEqual(dlnaVOD, .disconnectDLNAAndResumeLocal(resumeTime: 185.5))

        // 2. DLNA Live disconnects and resumes local without VOD seek time
        let dlnaLive = PlayerCastLocalPlaybackSessionPolicy.resolveCastPageExitAction(
            isDLNAActive: true,
            isDLNALive: true,
            dlnaPositionSeconds: 42,
            isAirPlayVideoExternalActive: false,
            isAirPlayRouteActive: false,
            pausedLocallyForCastEntry: false,
            userManuallyPausedInCastPage: false
        )
        XCTAssertEqual(dlnaLive, .disconnectDLNAAndResumeLocal(resumeTime: nil))

        // 3. AirPlay external video with lingering system audio route -> recall paused + show notice
        let airPlayWithResidualAudio = PlayerCastLocalPlaybackSessionPolicy.resolveCastPageExitAction(
            isDLNAActive: false,
            isDLNALive: false,
            dlnaPositionSeconds: nil,
            isAirPlayVideoExternalActive: true,
            isAirPlayRouteActive: true,
            pausedLocallyForCastEntry: false,
            userManuallyPausedInCastPage: false
        )
        XCTAssertEqual(airPlayWithResidualAudio, .recallAirPlayToLocalPaused(showsResidualAudioNotice: true))

        // 4. AirPlay external video when audio route already back on phone -> recall paused without redundant notice
        let airPlayNoResidualAudio = PlayerCastLocalPlaybackSessionPolicy.resolveCastPageExitAction(
            isDLNAActive: false,
            isDLNALive: false,
            dlnaPositionSeconds: nil,
            isAirPlayVideoExternalActive: true,
            isAirPlayRouteActive: false,
            pausedLocallyForCastEntry: false,
            userManuallyPausedInCastPage: false
        )
        XCTAssertEqual(airPlayNoResidualAudio, .recallAirPlayToLocalPaused(showsResidualAudioNotice: false))

        // 5. Disconnected exit resumes local playback if auto-paused on entry and not manually paused
        let disconnectedResume = PlayerCastLocalPlaybackSessionPolicy.resolveCastPageExitAction(
            isDLNAActive: false,
            isDLNALive: false,
            dlnaPositionSeconds: nil,
            isAirPlayVideoExternalActive: false,
            isAirPlayRouteActive: false,
            pausedLocallyForCastEntry: true,
            userManuallyPausedInCastPage: false
        )
        XCTAssertEqual(disconnectedResume, .keepLocalState(shouldResumeLocalPlayer: true))

        let disconnectedStayPaused = PlayerCastLocalPlaybackSessionPolicy.resolveCastPageExitAction(
            isDLNAActive: false,
            isDLNALive: false,
            dlnaPositionSeconds: nil,
            isAirPlayVideoExternalActive: false,
            isAirPlayRouteActive: false,
            pausedLocallyForCastEntry: true,
            userManuallyPausedInCastPage: true
        )
        XCTAssertEqual(disconnectedStayPaused, .keepLocalState(shouldResumeLocalPlayer: false))
    }

    @MainActor func testAirPlayExitToLocalDisablesExternalPlaybackPausesSuppressesAutoReconnectAndReenablesOnReentry() async throws {
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        engine.hasMedia = true
        engine.isExternalPlaybackActive = true
        let viewModel = PlayerStateViewModel(
            videoURL: nil,
            audioURL: nil,
            title: "AirPlay 退出撤回测试",
            referer: "https://www.bilibili.com",
            engine: engine
        )
        defer { viewModel.stop() }

        let directURL = URL(string: "https://example.com/airplay-80.mp4")!
        XCTAssertTrue(viewModel.switchToExternalDirectStream(url: directURL, headers: [:]))
        XCTAssertTrue(viewModel.isUsingAirPlayDirectStream)
        XCTAssertFalse(viewModel.suppressesAutomaticAirPlayExternalPlayback)

        // Exit cast page -> recall AirPlay video in-place, pause local playback, suppress auto-reconnect
        viewModel.exitAirPlayExternalPlaybackToLocal()
        XCTAssertEqual(engine.externalPlaybackAllowedValues.last, false)
        XCTAssertEqual(engine.pauseCallCount, 1)
        XCTAssertEqual(engine.stopCallCount, 0)
        XCTAssertTrue(viewModel.isUsingAirPlayDirectStream)
        XCTAssertTrue(viewModel.suppressesAutomaticAirPlayExternalPlayback)
        XCTAssertFalse(viewModel.isExternalPlaybackActive)
        XCTAssertFalse(viewModel.isExternalPlaybackActivePublished)

        // Re-entering cast page lifts suppression and re-enables external playback in-place on direct MP4
        viewModel.resumeAirPlayExternalPlaybackEligibility()
        XCTAssertFalse(viewModel.suppressesAutomaticAirPlayExternalPlayback)
        XCTAssertEqual(engine.externalPlaybackAllowedValues.last, true)
    }

    @MainActor func testLeftEdgeSwipeBlockedWhileCastingOnConsoleButAllowedOnSwitcherAndDisconnected() {
        XCTAssertTrue(
            PlayerCastConsolePolicy.allowsLeftEdgeSwipeDismiss(
                isShowingDeviceSwitcher: false,
                isDLNAActive: false,
                isAirPlayVideoExternalActive: false
            )
        )
        XCTAssertFalse(
            PlayerCastConsolePolicy.allowsLeftEdgeSwipeDismiss(
                isShowingDeviceSwitcher: false,
                isDLNAActive: true,
                isAirPlayVideoExternalActive: false
            )
        )
        XCTAssertFalse(
            PlayerCastConsolePolicy.allowsLeftEdgeSwipeDismiss(
                isShowingDeviceSwitcher: false,
                isDLNAActive: false,
                isAirPlayVideoExternalActive: true
            )
        )
        XCTAssertTrue(
            PlayerCastConsolePolicy.allowsLeftEdgeSwipeDismiss(
                isShowingDeviceSwitcher: true,
                isDLNAActive: true,
                isAirPlayVideoExternalActive: false
            )
        )
        XCTAssertTrue(
            PlayerCastConsolePolicy.allowsLeftEdgeSwipeDismiss(
                isShowingDeviceSwitcher: true,
                isDLNAActive: false,
                isAirPlayVideoExternalActive: true
            )
        )

        let bridge = PlayerCastNavigationBridge()
        let container = PlayerCastFullScreenContainerViewController(
            rootView: AnyView(Color.clear),
            navigationBridge: bridge,
            onDismissed: {}
        )
        container.loadViewIfNeeded()
        let edgePan = try? XCTUnwrap(
            container.view.gestureRecognizers?.compactMap { $0 as? UIScreenEdgePanGestureRecognizer }.first
        )
        XCTAssertNotNil(edgePan)

        bridge.isRouteActive = true
        bridge.isDLNAActive = true
        bridge.isShowingDeviceSwitcher = false
        XCTAssertFalse(bridge.allowsLeftEdgeSwipe)
        if let edgePan {
            XCTAssertFalse(container.gestureRecognizerShouldBegin(edgePan))
        }

        bridge.isShowingDeviceSwitcher = true
        XCTAssertTrue(bridge.allowsLeftEdgeSwipe)
        XCTAssertTrue(bridge.canPopToConsole)
    }

    func testPlaceholderOverlayIgnoresResidualAudioOnlyAirPlayRoute() {
        let airPlayRoute = PlayerCastActiveRoute.airPlay(routeName: "客厅 Apple TV")
        let dlnaRoute = PlayerCastActiveRoute.dlna(deviceName: "客厅电视")

        // Audio-only AirPlay route lingering after video recall (isExternalPlaybackActive == false) -> MUST be nil
        XCTAssertNil(
            PlayerCastPlaceholderOverlayPolicy.resolve(
                activeRoute: airPlayRoute,
                dlnaTransportState: .unknown,
                isExternalPlaybackActive: false,
                isFullscreen: false,
                isAudioOnly: false,
                isCastPagePresented: false
            )
        )

        // Genuine AirPlay external video active -> shows placeholder
        XCTAssertNotNil(
            PlayerCastPlaceholderOverlayPolicy.resolve(
                activeRoute: airPlayRoute,
                dlnaTransportState: .unknown,
                isExternalPlaybackActive: true,
                isFullscreen: false,
                isAudioOnly: false,
                isCastPagePresented: false
            )
        )

        // DLNA active does not depend on AVPlayer.isExternalPlaybackActive
        XCTAssertNotNil(
            PlayerCastPlaceholderOverlayPolicy.resolve(
                activeRoute: dlnaRoute,
                dlnaTransportState: .playing,
                isExternalPlaybackActive: false,
                isFullscreen: false,
                isAudioOnly: false,
                isCastPagePresented: false
            )
        )
    }
}

private final class CastLiveStreamStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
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

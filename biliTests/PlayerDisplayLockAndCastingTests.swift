import AVFoundation
import AVKit
import CoreGraphics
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
        VideoFullscreenOrientationLease.shared.setOrientationLocked(false)
        XCTAssertFalse(VideoFullscreenOrientationLease.shared.isOrientationLocked)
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
}

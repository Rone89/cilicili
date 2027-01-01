import Foundation
import XCTest

@testable import bili

@MainActor final class PhaseElevenFormattersStartupAndHLSPipelineOptimizationTests: XCTestCase {
    func testBiliFormattersZeroBridgeOutputsMatchFoundationFormattingAcrossEdgeCases() {
        XCTAssertEqual(BiliFormatters.compactCount(nil), "-")
        XCTAssertEqual(BiliFormatters.compactCount(0), "0")
        XCTAssertEqual(BiliFormatters.compactCount(9_999), "9999")
        let posix = Locale(identifier: "en_US_POSIX")
        for value in [10_000, 12_345, 12_350, 12_450, 99_949, 99_999_999] {
            XCTAssertEqual(
                BiliFormatters.compactCount(value),
                String(format: "%.1f万", locale: posix, Double(value) / 10_000),
                "Mismatch for \(value)")
        }
        for value in [100_000_000, 123_456_789, 250_000_000, 999_950_000] {
            XCTAssertEqual(
                BiliFormatters.compactCount(value),
                String(format: "%.1f亿", locale: posix, Double(value) / 100_000_000),
                "Mismatch for \(value)")
        }

        XCTAssertEqual(BiliFormatters.duration(nil), "--:--")
        XCTAssertEqual(BiliFormatters.duration(0), "--:--")
        XCTAssertEqual(BiliFormatters.duration(-12), "--:--")
        XCTAssertEqual(BiliFormatters.duration(5), "00:05")
        XCTAssertEqual(BiliFormatters.duration(59), "00:59")
        XCTAssertEqual(BiliFormatters.duration(60), "01:00")
        XCTAssertEqual(BiliFormatters.duration(65), "01:05")
        XCTAssertEqual(BiliFormatters.duration(3599), "59:59")
        XCTAssertEqual(BiliFormatters.duration(3600), "1:00:00")
        XCTAssertEqual(BiliFormatters.duration(3661), "1:01:01")
        XCTAssertEqual(BiliFormatters.duration(36_005), "10:00:05")

        let formattedDate = BiliFormatters.accountMessageDateTime(Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertNotNil(formattedDate)
        XCTAssertEqual(formattedDate?.count, 16)
    }

    func testHLSFormatDurationAndFrameRateAndSingleBufferPlaylistMatchByteForByte() throws {
        let posix = Locale(identifier: "en_US_POSIX")
        for duration in [0.0, 0.0001, 0.001, 0.012345, 1.5, 4.0, 4.000001, 4.1234567, 4.9999999, 123.456789] {
            XCTAssertEqual(
                LocalHLSBridge.formatDuration(duration),
                String(format: "%.6f", locale: posix, max(duration, 0.001)),
                "Duration mismatch for \(duration)")
        }

        XCTAssertEqual(HLSPlaylistAttributeFormatter.frameRateAttribute(for: nil), "")
        XCTAssertEqual(HLSPlaylistAttributeFormatter.frameRateAttribute(for: 0), "")
        XCTAssertEqual(HLSPlaylistAttributeFormatter.frameRateAttribute(for: -5), "")
        XCTAssertEqual(HLSPlaylistAttributeFormatter.frameRateAttribute(for: .nan), "")
        XCTAssertEqual(HLSPlaylistAttributeFormatter.frameRateAttribute(for: 24.0), ",FRAME-RATE=24")
        XCTAssertEqual(HLSPlaylistAttributeFormatter.frameRateAttribute(for: 29.97), ",FRAME-RATE=29.97")
        XCTAssertEqual(HLSPlaylistAttributeFormatter.frameRateAttribute(for: 59.94), ",FRAME-RATE=59.94")
        XCTAssertEqual(HLSPlaylistAttributeFormatter.frameRateAttribute(for: 23.976), ",FRAME-RATE=23.976")
        XCTAssertEqual(HLSPlaylistAttributeFormatter.frameRateAttribute(for: 30.005), ",FRAME-RATE=30.005")
        XCTAssertEqual(HLSPlaylistAttributeFormatter.frameRateAttribute(for: 60.0), ",FRAME-RATE=60")

        let sourceURL = try XCTUnwrap(URL(string: "https://cdn.example.com/video.m4s"))
        let baseURL = try XCTUnwrap(URL(string: "http://127.0.0.1:42424"))
        let references: [SIDXParser.Reference] = (0..<50).map { idx in
            let start = Int64(1024 + idx * 4096)
            return SIDXParser.Reference(
                range: HTTPByteRange(start: start, endInclusive: start + 4095), duration: 4.004,
                startTime: Double(idx) * 4.004, startTimeTicks: UInt64(idx) * 4004, timescale: 1000)
        }
        let rendition = HLSRendition(
            sourceURL: sourceURL, fallbackSourceURLs: [], mediaType: .video, quality: 80,
            initialization: HTTPByteRange(start: 0, endInclusive: 1023), initializationData: nil,
            references: references, targetDuration: 4.004, bandwidth: 2_000_000, codec: "avc1.640028",
            mediaTimeOffset: 0, baseMediaDecodeTimeOffsetTicks: 0, dynamicRange: .sdr,
            dolbyVisionConfiguration: nil, videoColorInformation: nil, hlsBaseLayerCodec: nil,
            dimensions: CGSize(width: 1920, height: 1080), frameRate: 29.97)
        let m3u8 = rendition.playlist(baseURL: baseURL, routePrefix: "v0")
        XCTAssertTrue(m3u8.hasPrefix("#EXTM3U\n#EXT-X-VERSION:7\n"))
        XCTAssertTrue(m3u8.contains("#EXT-X-MAP:URI=\"http://127.0.0.1:42424/media/v0/init.mp4\"\n"))
        XCTAssertTrue(m3u8.contains("#EXTINF:4.004000,\nhttp://127.0.0.1:42424/media/v0/segment-0.m4s\n"))
        XCTAssertTrue(m3u8.contains("#EXTINF:4.004000,\nhttp://127.0.0.1:42424/media/v0/segment-49.m4s\n"))
        XCTAssertTrue(m3u8.hasSuffix("#EXT-X-ENDLIST"))

        var routes: [String: HLSProxyRoute] = [:]
        rendition.registerRoutes(routePrefix: "v0", into: &routes)
        XCTAssertEqual(routes.count, 51)
        XCTAssertNotNil(routes["/media/v0/init.mp4"])
        XCTAssertNotNil(routes["/media/v0/segment-49.m4s"])
    }

    func testSIDXParserZeroCopyParsesVersion0AndVersion1WithLeadingBox() throws {
        func appendBE32(_ value: UInt32, to data: inout Data) {
            var be = value.bigEndian
            withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
        }
        func appendBE16(_ value: UInt16, to data: inout Data) {
            var be = value.bigEndian
            withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
        }
        func appendBE64(_ value: UInt64, to data: inout Data) {
            var be = value.bigEndian
            withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
        }

        // Leading dummy 16-byte "free" box followed by v0 "sidx" box with 2 media entries.
        var payload = Data()
        appendBE32(16, to: &payload)
        payload.append(contentsOf: "free".utf8)
        payload.append(Data(repeating: 0, count: 8))

        let sidxV0Size: UInt32 = 12 + 8 + 8 + 4 + 2 * 12  // 56 bytes
        appendBE32(sidxV0Size, to: &payload)
        payload.append(contentsOf: "sidx".utf8)
        payload.append(contentsOf: [0, 0, 0, 0])  // version 0 + flags
        appendBE32(1, to: &payload)  // reference_ID
        appendBE32(1000, to: &payload)  // timescale
        appendBE32(2000, to: &payload)  // earliest_presentation_time = 2.0s
        appendBE32(100, to: &payload)  // first_offset = 100
        appendBE16(0, to: &payload)  // reserved
        appendBE16(2, to: &payload)  // reference_count = 2
        // Entry 0: media, size 500, duration 3000 (3.0s)
        appendBE32(500, to: &payload)
        appendBE32(3000, to: &payload)
        appendBE32(0, to: &payload)
        // Entry 1: media, size 700, duration 4000 (4.0s)
        appendBE32(700, to: &payload)
        appendBE32(4000, to: &payload)
        appendBE32(0, to: &payload)

        let refs = try SIDXParser.parseReferences(from: payload, sidxStartOffset: 1000)
        XCTAssertEqual(refs.count, 2)
        XCTAssertEqual(refs[0].range, HTTPByteRange(start: 1172, endInclusive: 1671))
        XCTAssertEqual(refs[0].duration, 3.0, accuracy: 0.0001)
        XCTAssertEqual(refs[0].startTime, 2.0, accuracy: 0.0001)
        XCTAssertEqual(refs[0].startTimeTicks, 2000)
        XCTAssertEqual(refs[1].range, HTTPByteRange(start: 1672, endInclusive: 2371))
        XCTAssertEqual(refs[1].duration, 4.0, accuracy: 0.0001)
        XCTAssertEqual(refs[1].startTime, 5.0, accuracy: 0.0001)
        XCTAssertEqual(refs[1].startTimeTicks, 5000)

        // Subsegment entries (top bit set) are rejected as unsupportedMedia.
        var subsegmentPayload = Data()
        let subSize: UInt32 = 12 + 8 + 8 + 4 + 12
        appendBE32(subSize, to: &subsegmentPayload)
        subsegmentPayload.append(contentsOf: "sidx".utf8)
        subsegmentPayload.append(contentsOf: [0, 0, 0, 0])
        appendBE32(1, to: &subsegmentPayload)
        appendBE32(1000, to: &subsegmentPayload)
        appendBE32(0, to: &subsegmentPayload)
        appendBE32(0, to: &subsegmentPayload)
        appendBE16(0, to: &subsegmentPayload)
        appendBE16(1, to: &subsegmentPayload)
        appendBE32(0x8000_0000 | 250, to: &subsegmentPayload)
        appendBE32(1000, to: &subsegmentPayload)
        appendBE32(0, to: &subsegmentPayload)
        XCTAssertThrowsError(try SIDXParser.parseReferences(from: subsegmentPayload, sidxStartOffset: 0))

        // Version 1 box (64-bit EPT and first_offset)
        var v1 = Data()
        let sidxV1Size: UInt32 = 12 + 8 + 16 + 4 + 12  // 52 bytes
        appendBE32(sidxV1Size, to: &v1)
        v1.append(contentsOf: "sidx".utf8)
        v1.append(contentsOf: [1, 0, 0, 0])  // version 1
        appendBE32(1, to: &v1)
        appendBE32(90_000, to: &v1)
        appendBE64(90_000, to: &v1)
        appendBE64(0, to: &v1)
        appendBE16(0, to: &v1)
        appendBE16(1, to: &v1)
        appendBE32(1024, to: &v1)
        appendBE32(180_000, to: &v1)
        appendBE32(0, to: &v1)

        let v1Refs = try SIDXParser.parseReferences(from: v1, sidxStartOffset: 500)
        XCTAssertEqual(v1Refs.count, 1)
        XCTAssertEqual(v1Refs[0].range, HTTPByteRange(start: 552, endInclusive: 1575))
        XCTAssertEqual(v1Refs[0].duration, 2.0, accuracy: 0.0001)
        XCTAssertEqual(v1Refs[0].startTime, 1.0, accuracy: 0.0001)
    }

    func testSharedBiliJSONCodersReuseSingletonsAndGuardNonJSONDynamicStrings() throws {
        XCTAssertTrue(JSONDecoder.bili === JSONDecoder.bili)
        XCTAssertTrue(JSONEncoder.bili === JSONEncoder.bili)

        let embeddedLiveJSON = #"{"content":"{\"live_play_info\":{\"room_id\":22637261,\"title\":\"测试直播\",\"live_status\":1}}"}"#
        let live = try JSONDecoder.bili.decode(DynamicLive.self, from: Data(embeddedLiveJSON.utf8))
        XCTAssertEqual(live.roomID, 22637261)
        XCTAssertEqual(live.title, "测试直播")

        let plainDynamicJSON = #"{"id_str":"999","type":"DYNAMIC_TYPE_WORD","modules":{"module_dynamic":{"desc":{"text":"普通文本不含JSON"}}}}"#
        let item = try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(plainDynamicJSON.utf8))
        XCTAssertEqual(item.id, "999")
    }

    func testLibraryStoreColdLaunchMigrationFastPathSkipsOnSubsequentLaunch() {
        let suiteName = "PhaseElevenLibraryMigrationTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let firstStore = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(firstStore.didSkipColdLaunchMigrationOnInit)

        let secondStore = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(secondStore.didSkipColdLaunchMigrationOnInit)
        XCTAssertEqual(secondStore.videoCodecPreference, firstStore.videoCodecPreference)
        XCTAssertEqual(secondStore.appTintColorHex, firstStore.appTintColorHex)
    }
}
